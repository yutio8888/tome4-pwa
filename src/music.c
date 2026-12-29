/*

 audio.c, part of the Pipmak Game Engine
 Copyright (c) 2006-2007 Christian Walther

 Modified for:
 TE4 - T-Engine 4
 Copyright (C) 2009 - 2018 Nicolas Casalini

 This program is free software; you can redistribute it and/or modify
 it under the terms of the GNU General Public License as published by
 the Free Software Foundation; either version 2 of the License, or
 (at your option) any later version.

 This program is distributed in the hope that it will be useful,
 but WITHOUT ANY WARRANTY; without even the implied warranty of
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 GNU General Public License for more details.

 You should have received a copy of the GNU General Public License
 along with this program; if not, write to the Free Software
 Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA

 */

#include "music.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "tSDL.h"
#include "physfs.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"


typedef void (ALC_APIENTRY *TE4_LPALCDEVICEPAUSESOFT)(ALCdevice *device);
typedef void (ALC_APIENTRY *TE4_LPALCDEVICERESUMESOFT)(ALCdevice *device);
typedef ALCboolean (ALC_APIENTRY *TE4_LPALCRESETDEVICESOFT)(ALCdevice *device, const ALCint *attribs);

#ifndef ALC_CONNECTED
#define ALC_CONNECTED 0x313
#endif

static ALCdevice *audioDevice;
static ALCcontext *audioContext;
static SDL_InitState audio_lock_init;
static SDL_Mutex *audioLifecycleLock = NULL;
static TE4_LPALCDEVICEPAUSESOFT p_alcDevicePauseSOFT = NULL;
static TE4_LPALCDEVICERESUMESOFT p_alcDeviceResumeSOFT = NULL;
static TE4_LPALCRESETDEVICESOFT p_alcResetDeviceSOFT = NULL;
static int audio_has_disconnect_ext = 0;
static int audio_hold_on_disconnect = 0;
static int audio_bg_paused = 0;
static SDL_AtomicInt audio_bg_device_paused_atomic = { 0 };
static int audio_device_paused = 0;
static int audio_pending_stream_resume = 0;
static int audio_resume_retry_pending = 0;
static int audio_resume_retry_count = 0;
static Uint64 audio_resume_next_retry_ns = 0;
static uint64_t audio_lifecycle_gen = 0;
static SDL_AtomicInt audio_pending_work;
static ALfloat audio_user_gain = 1.0f;
static int audio_user_gain_set = 0;
static SoundSource *live_sources_head = NULL;
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
static int st_force_disconnected = 0;
static int st_stream_resume_alplay_calls = 0;
#endif

#define AUDIO_RESUME_RETRY_MAX 12
#define AUDIO_RESUME_RETRY_INTERVAL_NS 250000000ULL
#define AUDIO_STREAM_RESUME_RETRY_MAX 4

static void update_pending_work_locked(void) {
	int any = (audio_resume_retry_pending || audio_pending_stream_resume) ? 1 : 0;
	SDL_SetAtomicInt(&audio_pending_work, any);
}

static int source_is_live_locked(const SoundSource *target) {
	SoundSource *cur = live_sources_head;
	while (cur != NULL) {
		if (cur == target) return 1;
		cur = cur->next_live;
	}
	return 0;
}

static SDL_Mutex *get_audio_lifecycle_lock(void) {
	if (SDL_ShouldInit(&audio_lock_init)) {
		SDL_Mutex *created = SDL_CreateMutex();
		if (created == NULL) {
			SDL_SetInitialized(&audio_lock_init, false);
			return NULL;
		}
		audioLifecycleLock = created;
		SDL_SetInitialized(&audio_lock_init, true);
		return created;
	}
	return audioLifecycleLock;
}

static Sound *live_streaming_sounds_head = NULL;
static SDL_Condition *audio_join_cond = NULL;
static int audio_active_loader_joins = 0;

/* Caller must hold audioLifecycleLock (respects audioLifecycleLock -> snd->mutex lock order). */
static void wake_all_streaming_loaders_locked(void) {
	Sound *snd = live_streaming_sounds_head;
	while (snd != NULL) {
		if (snd->type == SOUND_STREAMING && snd->mutex != NULL && snd->cond != NULL) {
			SDL_LockMutex(snd->mutex);
			SDL_SignalCondition(snd->cond);
			SDL_UnlockMutex(snd->mutex);
		}
		snd = snd->next_live_sound;
	}
}

static SDL_Condition *get_audio_join_cond_locked(void) {
	if (audio_join_cond == NULL) {
		audio_join_cond = SDL_CreateCondition();
	}
	return audio_join_cond;
}

static void register_live_streaming_sound(Sound *s) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL || s == NULL) return;
	SDL_LockMutex(lock);
	if (!s->in_live_sound_list) {
		s->prev_live_sound = NULL;
		s->next_live_sound = live_streaming_sounds_head;
		if (live_streaming_sounds_head != NULL) {
			live_streaming_sounds_head->prev_live_sound = s;
		}
		live_streaming_sounds_head = s;
		s->in_live_sound_list = 1;
	}
	SDL_UnlockMutex(lock);
}

static void register_live_source(SoundSource *s) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL || s == NULL) return;
	SDL_LockMutex(lock);
	if (!s->in_live_list) {
		s->prev_live = NULL;
		s->next_live = live_sources_head;
		if (live_sources_head != NULL) {
			live_sources_head->prev_live = s;
		}
		live_sources_head = s;
		s->in_live_list = 1;
	}
	SDL_UnlockMutex(lock);
}

static void unregister_live_source(SoundSource *s) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL || s == NULL) return;
	SDL_LockMutex(lock);
	if (s->in_live_list) {
		if (s->prev_live != NULL) s->prev_live->next_live = s->next_live;
		else live_sources_head = s->next_live;
		if (s->next_live != NULL) s->next_live->prev_live = s->prev_live;
		s->prev_live = NULL;
		s->next_live = NULL;
		s->in_live_list = 0;
		s->was_playing_before_bg = 0;
		s->needs_recovery_after_disconnect = 0;
		s->pending_stream_resume = 0;
		s->stream_resume_retries = 0;
	}
	SDL_UnlockMutex(lock);
}

static void note_source_play_intent(SoundSource *s) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL || s == NULL) return;
	SDL_LockMutex(lock);
	s->intent_gen++;
	s->needs_recovery_after_disconnect = 0;
	s->pending_stream_resume = 0;
	s->stream_resume_retries = 0;
	SDL_UnlockMutex(lock);
}

static void clear_source_bg_flags_and_apply(SoundSource *s, int do_stop) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL || s == NULL) return;
	SDL_LockMutex(lock);
	s->was_playing_before_bg = 0;
	s->needs_recovery_after_disconnect = 0;
	s->pending_stream_resume = 0;
	s->stream_resume_retries = 0;
	s->intent_gen++;
	if (s->sound != NULL && s->sound->type == SOUND_STREAMING) {
		if (s->sound->mutex != NULL) {
			SDL_LockMutex(s->sound->mutex);
			s->sound->want_playing = 0;
			if (audioDevice != NULL && audioContext != NULL) {
				if (do_stop) alSourceStop(s->source);
				else alSourcePause(s->source);
			}
			SDL_UnlockMutex(s->sound->mutex);
		} else {
			s->sound->want_playing = 0;
			if (audioDevice != NULL && audioContext != NULL) {
				if (do_stop) alSourceStop(s->source);
				else alSourcePause(s->source);
			}
		}
	} else if (audioDevice != NULL && audioContext != NULL) {
		if (do_stop) alSourceStop(s->source);
		else alSourcePause(s->source);
	}
	SDL_UnlockMutex(lock);
}


static size_t physfsOvRead(void *ptr, size_t size, size_t nmemb, void *datasource) {
	PHYSFS_sint64 result = PHYSFS_read((PHYSFS_file *)datasource, ptr, (PHYSFS_uint32)size, (PHYSFS_uint32)nmemb);
	if (result < 0) return 0;
	else return (size_t)result;
}

static int physfsOvSeek(void *datasource, ogg_int64_t offset, int whence) {
	PHYSFS_uint64 start = 0;
	if (whence == SEEK_CUR) start = PHYSFS_tell((PHYSFS_file *)datasource);
	else if (whence == SEEK_END) start = PHYSFS_fileLength((PHYSFS_file *)datasource);
	return (PHYSFS_seek((PHYSFS_file *)datasource, start + offset)) ? 0 : -1;
}

static int physfsOvClose(void *datasource) {
	PHYSFS_close((PHYSFS_file *)datasource);
	return 0;
}

static long physfsOvTell(void *datasource) {
	return (long)PHYSFS_tell((PHYSFS_file *)datasource);
}

static ov_callbacks physfsOvCallbacks = {
	physfsOvRead,
	physfsOvSeek,
	physfsOvClose,
	physfsOvTell
};

void openal_get_devices()
{
	char *defaultDevice=NULL;
	char *deviceList=NULL;

	if (alcIsExtensionPresent(NULL, (const ALCchar*)"ALC_ENUMERATION_EXT") == AL_TRUE)
	{ // try out enumeration extension
		deviceList = (char *)alcGetString(NULL, ALC_DEVICE_SPECIFIER);

		if (deviceList && strlen(deviceList))
		{
			defaultDevice = (char *)alcGetString(NULL, ALC_DEFAULT_DEVICE_SPECIFIER);
			int numDevices;

			for (numDevices = 0; numDevices < 16; numDevices++)
			{
				if (defaultDevice && strcmp(deviceList, defaultDevice) == 0)
				{
//					devList.numDefaultDevice = numDevices;
				}
				printf("OpenAL device available: %s (default %s)\n", deviceList, defaultDevice ? defaultDevice : "(unknown)");

				deviceList += strlen(deviceList);
				if (deviceList[0] == 0)
				{
					if (deviceList[1] == 0)
					{
						break;
					}
					else
					{
						deviceList++;
					}
				}
			}
		}
	}
}

int init_openal() {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL) return 0;
	SDL_LockMutex(lock);
	if (audioDevice != NULL && audioContext != NULL) {
		SDL_UnlockMutex(lock);
		return 1;
	}
	openal_get_devices();
	p_alcDevicePauseSOFT = NULL;
	p_alcDeviceResumeSOFT = NULL;
	p_alcResetDeviceSOFT = NULL;
	audio_has_disconnect_ext = 0;
	audio_hold_on_disconnect = 0;
	audio_bg_paused = 0;
	SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 0);
	audio_device_paused = 0;
	audio_pending_stream_resume = 0;
	audio_resume_retry_pending = 0;
	audio_resume_retry_count = 0;
	audio_resume_next_retry_ns = 0;
	update_pending_work_locked();

	audioDevice = alcOpenDevice(NULL);
	if (audioDevice == NULL) {
		SDL_UnlockMutex(lock);
		return 0;
	}
	audioContext = alcCreateContext(audioDevice, NULL);
	if (audioContext == NULL) {
		alcCloseDevice(audioDevice);
		audioDevice = NULL;
		SDL_UnlockMutex(lock);
		return 0;
	}
	if (!alcMakeContextCurrent(audioContext)) {
		alcDestroyContext(audioContext);
		audioContext = NULL;
		alcCloseDevice(audioDevice);
		audioDevice = NULL;
		SDL_UnlockMutex(lock);
		return 0;
	}
	alDistanceModel(AL_NONE);
	if (audio_user_gain_set) {
		alListenerf(AL_GAIN, audio_user_gain);
	}

	if (alcIsExtensionPresent(audioDevice, (const ALCchar *)"ALC_SOFT_pause_device") == ALC_TRUE) {
		p_alcDevicePauseSOFT = (TE4_LPALCDEVICEPAUSESOFT)alcGetProcAddress(
			audioDevice, (const ALCchar *)"alcDevicePauseSOFT");
		p_alcDeviceResumeSOFT = (TE4_LPALCDEVICERESUMESOFT)alcGetProcAddress(
			audioDevice, (const ALCchar *)"alcDeviceResumeSOFT");
		if (p_alcDevicePauseSOFT == NULL || p_alcDeviceResumeSOFT == NULL) {
			p_alcDevicePauseSOFT = NULL;
			p_alcDeviceResumeSOFT = NULL;
		}
	}
	if (alcIsExtensionPresent(audioDevice, (const ALCchar *)"ALC_EXT_disconnect") == ALC_TRUE) {
		audio_has_disconnect_ext = 1;
		p_alcResetDeviceSOFT = (TE4_LPALCRESETDEVICESOFT)alcGetProcAddress(
			audioDevice, (const ALCchar *)"alcResetDeviceSOFT");
	}
	(void)alGetError();
	{
		ALenum stop_on_disc = alGetEnumValue("AL_STOP_SOURCES_ON_DISCONNECT_SOFT");
		if (alGetError() == AL_NO_ERROR && stop_on_disc != 0 && stop_on_disc != AL_NONE) {
			alDisable(stop_on_disc);
			if (alGetError() == AL_NO_ERROR && alIsEnabled(stop_on_disc) == AL_FALSE) {
				audio_hold_on_disconnect = 1;
			}
		}
	}
	SDL_UnlockMutex(lock);
	return 1;
}

void deinit_openal() {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	SoundSource *cur;
	if (lock == NULL) return;

	/* First stop and join all active streaming loader threads outside audioLifecycleLock
	 * so no worker thread can touch OpenAL concurrently with context/device teardown. */
	for (;;) {
		Sound *sounds[32];
		SDL_Thread *threads[32];
		int count = 0;
		SDL_LockMutex(lock);
		while (live_streaming_sounds_head != NULL && count < 32) {
			Sound *snd = live_streaming_sounds_head;
			live_streaming_sounds_head = snd->next_live_sound;
			if (live_streaming_sounds_head != NULL) {
				live_streaming_sounds_head->prev_live_sound = NULL;
			}
			snd->prev_live_sound = NULL;
			snd->next_live_sound = NULL;
			snd->in_live_sound_list = 0;
			if (snd->mutex != NULL) {
				SDL_LockMutex(snd->mutex);
				snd->want_playing = 0;
				snd->loaderShouldExit = 1;
				if (snd->cond != NULL) SDL_SignalCondition(snd->cond);
				SDL_UnlockMutex(snd->mutex);
			} else {
				snd->want_playing = 0;
				snd->loaderShouldExit = 1;
				if (snd->cond != NULL) SDL_SignalCondition(snd->cond);
			}
			if (snd->loaderThread != NULL) {
				snd->loader_joining = 1;
				audio_active_loader_joins++;
				sounds[count] = snd;
				threads[count] = snd->loaderThread;
				snd->loaderThread = NULL;
				count++;
			}
		}
		SDL_UnlockMutex(lock);
		if (count == 0) break;
		for (int i = 0; i < count; i++) {
			SDL_WaitThread(threads[i], NULL);
		}
		SDL_LockMutex(lock);
		for (int i = 0; i < count; i++) {
			sounds[i]->loader_joining = 0;
			audio_active_loader_joins--;
		}
		if (get_audio_join_cond_locked() != NULL) {
			SDL_BroadcastCondition(audio_join_cond);
		}
		SDL_UnlockMutex(lock);
	}

	SDL_LockMutex(lock);
	while (audio_active_loader_joins > 0) {
		SDL_Condition *jc = get_audio_join_cond_locked();
		if (jc != NULL) {
			SDL_WaitCondition(jc, lock);
		} else {
			SDL_UnlockMutex(lock);
			SDL_Delay(1);
			SDL_LockMutex(lock);
		}
	}
	cur = live_sources_head;
	while (cur != NULL) {
		SoundSource *next = cur->next_live;
		if (audioDevice != NULL && audioContext != NULL) {
			alSourceStop(cur->source);
		}
		cur->prev_live = NULL;
		cur->next_live = NULL;
		cur->in_live_list = 0;
		cur->was_playing_before_bg = 0;
		cur->needs_recovery_after_disconnect = 0;
		cur->pending_stream_resume = 0;
		cur->stream_resume_retries = 0;
		cur = next;
	}
	live_sources_head = NULL;
	if (audioContext != NULL) {
		alcMakeContextCurrent(NULL);
		alcDestroyContext(audioContext);
		audioContext = NULL;
	}
	if (audioDevice != NULL) {
		alcCloseDevice(audioDevice);
		audioDevice = NULL;
	}
	p_alcDevicePauseSOFT = NULL;
	p_alcDeviceResumeSOFT = NULL;
	p_alcResetDeviceSOFT = NULL;
	audio_has_disconnect_ext = 0;
	audio_hold_on_disconnect = 0;
	audio_bg_paused = 0;
	SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 0);
	audio_device_paused = 0;
	audio_pending_stream_resume = 0;
	audio_resume_retry_pending = 0;
	audio_resume_retry_count = 0;
	audio_resume_next_retry_ns = 0;
	audio_lifecycle_gen++;
	update_pending_work_locked();
	SDL_UnlockMutex(lock);
}

static void schedule_resume_retry_locked(void) {
	if (audio_resume_retry_count < AUDIO_RESUME_RETRY_MAX) {
		audio_resume_retry_count++;
		audio_resume_retry_pending = 1;
		audio_resume_next_retry_ns = SDL_GetTicksNS() + AUDIO_RESUME_RETRY_INTERVAL_NS;
	} else {
		audio_resume_retry_pending = 0;
	}
	update_pending_work_locked();
}

static int try_resume_openal_locked(int is_auto_retry) {
	int did_reset = 0;
	if (audioDevice == NULL || audioContext == NULL || !audio_bg_paused) {
		audio_resume_retry_pending = 0;
		update_pending_work_locked();
		return 0;
	}
	if (!is_auto_retry) {
		audio_resume_retry_pending = 0;
		audio_resume_retry_count = 0;
		audio_resume_next_retry_ns = 0;
	}
	if (p_alcDeviceResumeSOFT != NULL && SDL_GetAtomicInt(&audio_bg_device_paused_atomic) != 0) {
		ALCenum err;
		ALCint connected = ALC_TRUE;
		if (audio_has_disconnect_ext) {
			alcGetIntegerv(audioDevice, ALC_CONNECTED, 1, &connected);
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
			if (st_force_disconnected) connected = ALC_FALSE;
#endif
			if (connected == ALC_FALSE) {
				if (p_alcResetDeviceSOFT == NULL) {
					fprintf(stderr, "[AUDIO] resume_openal: device disconnected without alcResetDeviceSOFT\n");
					schedule_resume_retry_locked();
					return 0;
				}
				if (p_alcResetDeviceSOFT(audioDevice, NULL) == ALC_FALSE) {
					fprintf(stderr, "[AUDIO] resume_openal: alcResetDeviceSOFT failed\n");
					schedule_resume_retry_locked();
					return 0;
				}
				did_reset = 1;
			}
		}
		(void)alcGetError(audioDevice);
		p_alcDeviceResumeSOFT(audioDevice);
		audio_device_paused = 0;
		err = alcGetError(audioDevice);
		connected = ALC_TRUE;
		if (audio_has_disconnect_ext) {
			alcGetIntegerv(audioDevice, ALC_CONNECTED, 1, &connected);
		}
		if (err != ALC_NO_ERROR || (audio_has_disconnect_ext && connected == ALC_FALSE)) {
			fprintf(stderr, "[AUDIO] resume_openal: alcDeviceResumeSOFT failed (err=0x%x connected=%d)\n",
				(unsigned int)err, (int)connected);
			schedule_resume_retry_locked();
			return 0;
		}
		audio_bg_paused = 0;
		SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 0);
		audio_resume_retry_pending = 0;
		audio_resume_retry_count = 0;
		audio_resume_next_retry_ns = 0;
		audio_lifecycle_gen++;
		{
			SoundSource *cur = live_sources_head;
			/* Even when audio_hold_on_disconnect is active, defensively verify any
			 * source that still ended up AL_STOPPED after a disconnect reset. */
			(void)audio_hold_on_disconnect;
			while (cur != NULL) {
				if (cur->was_playing_before_bg) {
					if (did_reset || cur->needs_recovery_after_disconnect) {
						ALint st = AL_STOPPED;
						alGetSourcei(cur->source, AL_SOURCE_STATE, &st);
						if (st == AL_PLAYING) {
							cur->was_playing_before_bg = 0;
							cur->needs_recovery_after_disconnect = 0;
							cur->pending_stream_resume = 0;
							cur->stream_resume_retries = 0;
						} else if (st == AL_STOPPED) {
							if (cur->sound != NULL && cur->sound->type == SOUND_STREAMING) {
								cur->needs_recovery_after_disconnect = 1;
								cur->pending_stream_resume = 1;
								cur->stream_resume_retries = 0;
								audio_pending_stream_resume = 1;
							} else {
								(void)alGetError();
								alSourcePlay(cur->source);
								if (alGetError() == AL_NO_ERROR) {
									cur->was_playing_before_bg = 0;
									cur->needs_recovery_after_disconnect = 0;
									cur->pending_stream_resume = 0;
								} else {
									cur->needs_recovery_after_disconnect = 1;
								}
							}
						}
					} else {
						cur->was_playing_before_bg = 0;
					}
				}
				cur = cur->next_live;
			}
		}
	} else {
		SoundSource *cur = live_sources_head;
		alListenerf(AL_GAIN, audio_user_gain);
		audio_device_paused = 0;
		audio_bg_paused = 0;
		SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 0);
		audio_resume_retry_pending = 0;
		audio_resume_retry_count = 0;
		audio_resume_next_retry_ns = 0;
		audio_lifecycle_gen++;
		while (cur != NULL) {
			cur->was_playing_before_bg = 0;
			cur->needs_recovery_after_disconnect = 0;
			cur->pending_stream_resume = 0;
			cur->stream_resume_retries = 0;
			cur = cur->next_live;
		}
	}
	wake_all_streaming_loaders_locked();
	update_pending_work_locked();
	return 1;
}

void pause_openal(void) {
	Uint64 start_ns = SDL_GetTicksNS();
	Uint64 elapsed_ms;
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL) return;
	SDL_LockMutex(lock);
	if (audioDevice == NULL || audioContext == NULL) {
		SDL_UnlockMutex(lock);
		return;
	}
	audio_resume_retry_pending = 0;
	audio_resume_retry_count = 0;
	audio_resume_next_retry_ns = 0;
	if (audio_bg_paused && audio_device_paused) {
		update_pending_work_locked();
		SDL_UnlockMutex(lock);
		return;
	}
	audio_lifecycle_gen++;
	{
		SoundSource *cur = live_sources_head;
		while (cur != NULL) {
			ALint st = AL_STOPPED;
			alGetSourcei(cur->source, AL_SOURCE_STATE, &st);
			cur->was_playing_before_bg = (cur->was_playing_before_bg ||
				cur->needs_recovery_after_disconnect ||
				cur->pending_stream_resume ||
				st == AL_PLAYING) ? 1 : 0;
			cur->pending_stream_resume = 0;
			cur = cur->next_live;
		}
		audio_pending_stream_resume = 0;
	}
	{
		int paused_device = 0;
		if (p_alcDevicePauseSOFT != NULL) {
			if (!audio_device_paused) {
				ALCenum pause_err;
				(void)alcGetError(audioDevice);
				p_alcDevicePauseSOFT(audioDevice);
				pause_err = alcGetError(audioDevice);
				if (pause_err == ALC_NO_ERROR) {
					audio_device_paused = 1;
					paused_device = 1;
				} else {
					fprintf(stderr, "[AUDIO] pause_openal: alcDevicePauseSOFT failed (err=0x%x), falling back to mute\n",
						(unsigned int)pause_err);
				}
			} else if (SDL_GetAtomicInt(&audio_bg_device_paused_atomic) != 0) {
				paused_device = 1;
			}
		}
		if (paused_device) {
			SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 1);
		} else {
			if (!audio_user_gain_set) {
				ALfloat cur_gain = 1.0f;
				alGetListenerf(AL_GAIN, &cur_gain);
				audio_user_gain = cur_gain;
				audio_user_gain_set = 1;
			}
			alListenerf(AL_GAIN, 0.0f);
			audio_device_paused = 1;
			/* Gain=0 mute fallback keeps OpenAL draining buffers; do NOT mark device paused. */
			SDL_SetAtomicInt(&audio_bg_device_paused_atomic, 0);
		}
	}
	audio_bg_paused = 1;
	update_pending_work_locked();
	SDL_UnlockMutex(lock);
	elapsed_ms = (SDL_GetTicksNS() - start_ns) / 1000000ULL;
	if (elapsed_ms > 200ULL) {
		fprintf(stderr, "[AUDIO] pause_openal took %llu ms\n", (unsigned long long)elapsed_ms);
	}
}

void resume_openal(void) {
	Uint64 start_ns = SDL_GetTicksNS();
	Uint64 elapsed_ms;
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL) return;
	SDL_LockMutex(lock);
	(void)try_resume_openal_locked(0);
	SDL_UnlockMutex(lock);
	elapsed_ms = (SDL_GetTicksNS() - start_ns) / 1000000ULL;
	if (elapsed_ms > 200ULL) {
		fprintf(stderr, "[AUDIO] resume_openal took %llu ms\n", (unsigned long long)elapsed_ms);
	}
}

void openal_service_pending_resume(void) {
	SDL_Mutex *lock;
	typedef struct {
		SoundSource *src;
		uint64_t intent_gen;
	} PendingStreamItem;
	PendingStreamItem pending[16];
	int count = 0;
	int more = 1;
	uint64_t gen = 0;

	if (SDL_GetAtomicInt(&audio_pending_work) == 0) return;
	lock = get_audio_lifecycle_lock();
	if (lock == NULL) return;

	SDL_LockMutex(lock);
	if (audio_resume_retry_pending && audioDevice != NULL && audioContext != NULL && audio_bg_paused) {
		Uint64 now_ns = SDL_GetTicksNS();
		if (now_ns >= audio_resume_next_retry_ns) {
			(void)try_resume_openal_locked(1);
		}
	}
	SDL_UnlockMutex(lock);

	while (more) {
		SoundSource *cur;
		int i;
		count = 0;
		more = 0;
		SDL_LockMutex(lock);
		if (!audio_pending_stream_resume || audioDevice == NULL || audioContext == NULL || audio_bg_paused) {
			update_pending_work_locked();
			SDL_UnlockMutex(lock);
			return;
		}
		gen = audio_lifecycle_gen;
		cur = live_sources_head;
		while (cur != NULL) {
			if (cur->pending_stream_resume) {
				if (count < 16) {
					cur->pending_stream_resume = 0;
					pending[count].src = cur;
					pending[count].intent_gen = cur->intent_gen;
					count++;
				} else {
					more = 1;
					break;
				}
			}
			cur = cur->next_live;
		}
		if (!more) audio_pending_stream_resume = 0;
		update_pending_work_locked();
		SDL_UnlockMutex(lock);

		for (i = 0; i < count; ++i) {
			SoundSource *s = pending[i].src;
			uint64_t saved_intent = pending[i].intent_gen;
			bool signaled = false;
			if (s == NULL || s->sound == NULL || s->sound->type != SOUND_STREAMING ||
					s->sound->mutex == NULL || s->sound->cond == NULL) {
				continue;
			}
			SDL_LockMutex(s->sound->mutex);
			if (!s->sound->loaderShouldExit) {
				SDL_SignalCondition(s->sound->cond);
				signaled = SDL_WaitConditionTimeout(s->sound->cond, s->sound->mutex, 100);
			}
			SDL_UnlockMutex(s->sound->mutex);

			SDL_LockMutex(lock);
			if (audioDevice != NULL && audioContext != NULL && !audio_bg_paused &&
					audio_lifecycle_gen == gen && source_is_live_locked(s) &&
					s->intent_gen == saved_intent && s->was_playing_before_bg) {
				int played_ok = 0;
				Sound *snd = s->sound;
				if (snd != NULL && snd->type == SOUND_STREAMING &&
						snd->mutex != NULL && snd->cond != NULL) {
					/* Strict lock order: audioLifecycleLock -> snd->mutex.
					 * Coordinates state check and alSourcePlay() exclusively
					 * against streamingLoader(). */
					ALint st = AL_STOPPED;
					ALint queued = 0;
					SDL_LockMutex(snd->mutex);
					(void)alGetError();
					alGetSourcei(s->source, AL_SOURCE_STATE, &st);
					alGetSourcei(s->source, AL_BUFFERS_QUEUED, &queued);
					if (alGetError() == AL_NO_ERROR) {
						if (st == AL_PLAYING) {
							/* Already playing (e.g. recovered by streamingLoader):
							 * treat as recovered without calling alSourcePlay() again. */
							played_ok = 1;
						} else if ((signaled || queued > 0) && queued > 0) {
							(void)alGetError();
							alSourcePlay(s->source);
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
							st_stream_resume_alplay_calls++;
#endif
							if (alGetError() == AL_NO_ERROR) {
								played_ok = 1;
							}
						}
					}
					if (played_ok) {
						snd->want_playing = 1;
						SDL_SignalCondition(snd->cond);
					}
					SDL_UnlockMutex(snd->mutex);
				}
				if (played_ok) {
					s->was_playing_before_bg = 0;
					s->needs_recovery_after_disconnect = 0;
					s->pending_stream_resume = 0;
					s->stream_resume_retries = 0;
				} else {
					s->was_playing_before_bg = 1;
					s->needs_recovery_after_disconnect = 1;
					if (s->stream_resume_retries < AUDIO_STREAM_RESUME_RETRY_MAX) {
						s->stream_resume_retries++;
						s->pending_stream_resume = 1;
						audio_pending_stream_resume = 1;
					}
				}
				update_pending_work_locked();
			}
			SDL_UnlockMutex(lock);
		}
	}
}

int openal_is_background_paused(void) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	int paused = 0;
	if (lock == NULL) return 0;
	SDL_LockMutex(lock);
	if (audioDevice != NULL && audioContext != NULL && audio_bg_paused) {
		paused = 1;
	}
	SDL_UnlockMutex(lock);
	return paused;
}

typedef enum te4_stream_wait_action {
	TE4_STREAM_WAIT_INDEFINITE = 0,
	TE4_STREAM_WAIT_TIMED = 1,
} te4_stream_wait_action;

/* Pure post-refill streaming wait & underrun recovery policy.
 * - On genuine non-looping EOF with no queued buffers remaining (hit_eof && queued_buffers <= 0),
 *   clears want_playing and waits indefinitely.
 * - When want_playing is true, not exiting, and OpenAL device is not paused:
 *   - AL_PLAYING -> timed refill wait (400 ms), including draining a final queued tail chunk at EOF.
 *   - AL_STOPPED with queued_buffers > 0 -> buffer underrun (including a freshly queued final tail chunk
 *     at EOF): restart alSourcePlay and use timed wait until the tail finishes and is unqueued.
 * - Otherwise (user pause/stop, real alcDevicePauseSOFT pause, OpenAL error, or empty queue) -> indefinite wait.
 */
static te4_stream_wait_action te4_stream_evaluate_post_refill(
	int want_playing,
	int loader_exiting,
	int bg_device_paused,
	int hit_eof,
	ALint source_state,
	ALint queued_buffers,
	int al_error_ok,
	int *out_should_restart_play,
	int *io_want_playing)
{
	if (out_should_restart_play != NULL) *out_should_restart_play = 0;
	if (io_want_playing != NULL) *io_want_playing = want_playing ? 1 : 0;

	if (hit_eof && queued_buffers <= 0) {
		if (io_want_playing != NULL) *io_want_playing = 0;
		return TE4_STREAM_WAIT_INDEFINITE;
	}
	if (!want_playing || loader_exiting || bg_device_paused != 0 || !al_error_ok) {
		return TE4_STREAM_WAIT_INDEFINITE;
	}
	if (source_state == AL_PLAYING) {
		return TE4_STREAM_WAIT_TIMED;
	}
	if (source_state == AL_STOPPED && queued_buffers > 0) {
		if (out_should_restart_play != NULL) *out_should_restart_play = 1;
		return TE4_STREAM_WAIT_TIMED;
	}
	return TE4_STREAM_WAIT_INDEFINITE;
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
static int st_reset_should_fail = 0;
static int st_reset_called = 0;
static int st_resume_called = 0;

static ALCboolean ALC_APIENTRY st_mock_reset_device(ALCdevice *dev, const ALCint *attribs) {
	(void)dev;
	(void)attribs;
	st_reset_called++;
	return st_reset_should_fail ? ALC_FALSE : ALC_TRUE;
}

static void ALC_APIENTRY st_mock_resume_device(ALCdevice *dev) {
	(void)dev;
	st_resume_called++;
	/* Inject an invalid enum ALC error on the device to verify alcGetError check. */
	(void)alcGetString(dev, (ALCenum)0x7FFF);
}

static void ALC_APIENTRY st_mock_pause_device_fail(ALCdevice *dev) {
	/* Inject an invalid enum ALC error to verify pause_openal() falls back to gain=0 mute. */
	(void)alcGetString(dev, (ALCenum)0x7FFF);
}

int openal_selftest_audio_lifecycle(void) {
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	ALfloat gain = -1.0f;
	ALuint buf = 0, src = 0;
	ALint st = AL_STOPPED;
	short silence[1024];
	int ok = 1;
	if (lock == NULL) return 0;

	/* 1. Verify user mute (AL_GAIN == 0.0f) survives pause/resume and re-init. */
	SDL_LockMutex(lock);
	audio_user_gain = 0.0f;
	audio_user_gain_set = 1;
	alListenerf(AL_GAIN, 0.0f);
	SDL_UnlockMutex(lock);

	pause_openal();
	resume_openal();
	alGetListenerf(AL_GAIN, &gain);
	if (gain != 0.0f) {
		fprintf(stderr, "[SELFTEST] audio: user mute not preserved across pause/resume (gain=%f)\n", gain);
		ok = 0;
		goto restore;
	}
	deinit_openal();
	if (!init_openal()) {
		fprintf(stderr, "[SELFTEST] audio: re-init failed during mute persistence check\n");
		ok = 0;
		goto restore;
	}
	alGetListenerf(AL_GAIN, &gain);
	if (gain != 0.0f) {
		fprintf(stderr, "[SELFTEST] audio: user mute not preserved across re-init (gain=%f)\n", gain);
		ok = 0;
		goto restore;
	}

	/* 2. Verify AL_STOP_SOURCES_ON_DISCONNECT_SOFT is disabled on OpenAL Soft. */
	{
		ALenum stop_on_disc = alGetEnumValue("AL_STOP_SOURCES_ON_DISCONNECT_SOFT");
		if (stop_on_disc != 0 && stop_on_disc != AL_NONE) {
			if (!audio_hold_on_disconnect || alIsEnabled(stop_on_disc) != AL_FALSE) {
				fprintf(stderr, "[SELFTEST] audio: AL_STOP_SOURCES_ON_DISCONNECT_SOFT not disabled\n");
				ok = 0;
				goto restore;
			}
		}
	}

	/* 3. Verify a real playing looping silent AL source stays AL_PLAYING across pause/resume. */
	memset(silence, 0, sizeof(silence));
	alGenBuffers(1, &buf);
	alGenSources(1, &src);
	alBufferData(buf, AL_FORMAT_MONO16, silence, (ALsizei)sizeof(silence), 22050);
	alSourcei(src, AL_BUFFER, (ALint)buf);
	alSourcei(src, AL_LOOPING, AL_TRUE);
	alSourcePlay(src);
	alGetSourcei(src, AL_SOURCE_STATE, &st);
	if (st != AL_PLAYING) {
		fprintf(stderr, "[SELFTEST] audio: test source did not enter AL_PLAYING (st=0x%x)\n", (unsigned int)st);
		ok = 0;
		goto restore;
	}
	pause_openal();
	resume_openal();
	alGetSourcei(src, AL_SOURCE_STATE, &st);
	if (st != AL_PLAYING) {
		fprintf(stderr, "[SELFTEST] audio: test source lost AL_PLAYING after pause/resume (st=0x%x)\n", (unsigned int)st);
		ok = 0;
		goto restore;
	}

	/* 4. Verify failed alcResetDeviceSOFT and failed alcDeviceResumeSOFT keep paused == 1 until retry succeeds. */
	if (p_alcDevicePauseSOFT != NULL && p_alcDeviceResumeSOFT != NULL) {
		TE4_LPALCDEVICERESUMESOFT saved_resume = p_alcDeviceResumeSOFT;
		TE4_LPALCRESETDEVICESOFT saved_reset = p_alcResetDeviceSOFT;
		pause_openal();
		if (audio_has_disconnect_ext) {
			SDL_LockMutex(lock);
			st_force_disconnected = 1;
			st_reset_should_fail = 1;
			st_reset_called = 0;
			p_alcResetDeviceSOFT = st_mock_reset_device;
			SDL_UnlockMutex(lock);

			resume_openal();
			SDL_LockMutex(lock);
			st_force_disconnected = 0;
			p_alcResetDeviceSOFT = saved_reset;
			SDL_UnlockMutex(lock);
			if (st_reset_called != 1 || openal_is_background_paused() != 1) {
				fprintf(stderr, "[SELFTEST] audio: failed alcResetDeviceSOFT cleared paused state (called=%d paused=%d)\n",
					st_reset_called, openal_is_background_paused());
				ok = 0;
				goto restore;
			}
		}
		SDL_LockMutex(lock);
		st_resume_called = 0;
		p_alcDeviceResumeSOFT = st_mock_resume_device;
		SDL_UnlockMutex(lock);

		resume_openal();
		SDL_LockMutex(lock);
		p_alcDeviceResumeSOFT = saved_resume;
		SDL_UnlockMutex(lock);
		if (st_resume_called != 1 || openal_is_background_paused() != 1) {
			fprintf(stderr, "[SELFTEST] audio: failed resume cleared paused state (called=%d paused=%d)\n",
				st_resume_called, openal_is_background_paused());
			ok = 0;
			goto restore;
		}

		/* 4b. Verify openal_service_pending_resume() auto-retries and succeeds once due. */
		SDL_LockMutex(lock);
		if (!audio_resume_retry_pending || SDL_GetAtomicInt(&audio_pending_work) == 0) {
			SDL_UnlockMutex(lock);
			fprintf(stderr, "[SELFTEST] audio: failed resume did not arm auto-retry\n");
			ok = 0;
			goto restore;
		}
		audio_resume_next_retry_ns = 0;
		SDL_UnlockMutex(lock);

		openal_service_pending_resume();
		if (openal_is_background_paused() != 0 || audio_resume_retry_pending != 0) {
			fprintf(stderr, "[SELFTEST] audio: openal_service_pending_resume did not recover paused state\n");
			ok = 0;
			goto restore;
		}

		/* 5. Verify registered SOUND_STATIC SoundSource recovers to AL_PLAYING after disconnect reset. */
		{
			Sound mock_static_sound;
			SoundSource mock_static_src;
			memset(&mock_static_sound, 0, sizeof(mock_static_sound));
			memset(&mock_static_src, 0, sizeof(mock_static_src));
			mock_static_sound.type = SOUND_STATIC;
			mock_static_src.sound = &mock_static_sound;
			mock_static_src.source = src;
			mock_static_src.is_static_source = TRUE;
			register_live_source(&mock_static_src);

			alSourcePlay(src);
			pause_openal();
			/* Simulate backend disconnect stopping the source while backgrounded. */
			alSourceStop(src);
			if (audio_has_disconnect_ext) {
				SDL_LockMutex(lock);
				st_force_disconnected = 1;
				st_reset_should_fail = 0;
				st_reset_called = 0;
				p_alcResetDeviceSOFT = st_mock_reset_device;
				SDL_UnlockMutex(lock);
				resume_openal();
				SDL_LockMutex(lock);
				st_force_disconnected = 0;
				p_alcResetDeviceSOFT = saved_reset;
				SDL_UnlockMutex(lock);
				alGetSourcei(src, AL_SOURCE_STATE, &st);
				if (st != AL_PLAYING || mock_static_src.was_playing_before_bg != 0) {
					fprintf(stderr, "[SELFTEST] audio: static source did not recover after disconnect reset (st=0x%x)\n", (unsigned int)st);
					unregister_live_source(&mock_static_src);
					ok = 0;
					goto restore;
				}
			} else {
				resume_openal();
			}
			unregister_live_source(&mock_static_src);
		}

		/* 6. Verify rapid background toggle preserves streaming recovery intent, while user pause clears it. */
		{
			Sound mock_stream_sound;
			SoundSource mock_stream_src;
			memset(&mock_stream_sound, 0, sizeof(mock_stream_sound));
			memset(&mock_stream_src, 0, sizeof(mock_stream_src));
			mock_stream_sound.type = SOUND_STREAMING;
			mock_stream_src.sound = &mock_stream_sound;
			mock_stream_src.source = src;
			mock_stream_src.is_static_source = TRUE;
			register_live_source(&mock_stream_src);

			alSourceStop(src);
			SDL_LockMutex(lock);
			mock_stream_src.was_playing_before_bg = 1;
			mock_stream_src.needs_recovery_after_disconnect = 1;
			mock_stream_src.pending_stream_resume = 1;
			audio_pending_stream_resume = 1;
			update_pending_work_locked();
			SDL_UnlockMutex(lock);

			pause_openal();
			if (mock_stream_src.was_playing_before_bg != 1 ||
					mock_stream_src.needs_recovery_after_disconnect != 1 ||
					mock_stream_src.pending_stream_resume != 0) {
				fprintf(stderr, "[SELFTEST] audio: rapid pause lost streaming recovery intent\n");
				unregister_live_source(&mock_stream_src);
				resume_openal();
				ok = 0;
				goto restore;
			}
			resume_openal();
			if (mock_stream_src.pending_stream_resume != 1 || mock_stream_src.was_playing_before_bg != 1) {
				fprintf(stderr, "[SELFTEST] audio: resume did not re-queue streaming recovery\n");
				unregister_live_source(&mock_stream_src);
				ok = 0;
				goto restore;
			}
			/* User pause/stop clears recovery intent cleanly under lock. */
			clear_source_bg_flags_and_apply(&mock_stream_src, 0);
			if (mock_stream_src.was_playing_before_bg != 0 ||
					mock_stream_src.needs_recovery_after_disconnect != 0 ||
					mock_stream_src.pending_stream_resume != 0) {
				fprintf(stderr, "[SELFTEST] audio: user pause did not clear streaming recovery intent\n");
				unregister_live_source(&mock_stream_src);
				ok = 0;
				goto restore;
			}
			unregister_live_source(&mock_stream_src);
		}

		/* 7. Verify streaming wait & underrun recovery policy. */
		{
			int restart = 0;
			int wp = 1;
			/* Underrun: want_playing=1, AL_STOPPED, queued=2 -> restart play & timed wait */
			if (te4_stream_evaluate_post_refill(1, 0, 0, 0, AL_STOPPED, 2, 1, &restart, &wp) != TE4_STREAM_WAIT_TIMED ||
					restart != 1 || wp != 1) {
				fprintf(stderr, "[SELFTEST] audio: streaming underrun did not trigger restart + timed wait\n");
				ok = 0;
				goto restore;
			}
			/* Active playback: AL_PLAYING -> timed wait, no restart */
			if (te4_stream_evaluate_post_refill(1, 0, 0, 0, AL_PLAYING, 2, 1, &restart, &wp) != TE4_STREAM_WAIT_TIMED ||
					restart != 0 || wp != 1) {
				fprintf(stderr, "[SELFTEST] audio: active streaming did not choose timed wait\n");
				ok = 0;
				goto restore;
			}
			/* User pause/stop: want_playing=0 -> indefinite wait */
			if (te4_stream_evaluate_post_refill(0, 0, 0, 0, AL_PAUSED, 2, 1, &restart, &wp) != TE4_STREAM_WAIT_INDEFINITE ||
					restart != 0 || wp != 0) {
				fprintf(stderr, "[SELFTEST] audio: paused streaming did not choose indefinite wait\n");
				ok = 0;
				goto restore;
			}
			/* Tail chunk queued + EOF (underrun): queued=1 -> restart play & timed wait, keep want_playing=1 */
			wp = 1;
			if (te4_stream_evaluate_post_refill(1, 0, 0, 1, AL_STOPPED, 1, 1, &restart, &wp) != TE4_STREAM_WAIT_TIMED ||
					restart != 1 || wp != 1) {
				fprintf(stderr, "[SELFTEST] audio: EOF with queued tail chunk did not restart + timed wait\n");
				ok = 0;
				goto restore;
			}
			/* Tail chunk still playing at EOF: timed wait, no restart, keep want_playing=1 */
			wp = 1;
			if (te4_stream_evaluate_post_refill(1, 0, 0, 1, AL_PLAYING, 1, 1, &restart, &wp) != TE4_STREAM_WAIT_TIMED ||
					restart != 0 || wp != 1) {
				fprintf(stderr, "[SELFTEST] audio: playing tail chunk at EOF did not choose timed wait\n");
				ok = 0;
				goto restore;
			}
			/* Genuine non-looping EOF after all buffers drained (queued=0): clears want_playing & waits indefinitely */
			wp = 1;
			if (te4_stream_evaluate_post_refill(1, 0, 0, 1, AL_STOPPED, 0, 1, &restart, &wp) != TE4_STREAM_WAIT_INDEFINITE ||
					restart != 0 || wp != 0) {
				fprintf(stderr, "[SELFTEST] audio: fully drained EOF did not clear want_playing + indefinite wait\n");
				ok = 0;
				goto restore;
			}
			/* Real alcDevicePauseSOFT background pause: indefinite wait, preserves want_playing */
			wp = 1;
			if (te4_stream_evaluate_post_refill(1, 0, 1, 0, AL_PLAYING, 2, 1, &restart, &wp) != TE4_STREAM_WAIT_INDEFINITE ||
					restart != 0 || wp != 1) {
				fprintf(stderr, "[SELFTEST] audio: bg device pause did not choose indefinite wait\n");
				ok = 0;
				goto restore;
			}
		}

		/* 8. Verify pause_openal() mute fallback (no ALC_SOFT_pause_device AND failing alcDevicePauseSOFT). */
		{
			TE4_LPALCDEVICEPAUSESOFT saved_pause = p_alcDevicePauseSOFT;
			TE4_LPALCDEVICERESUMESOFT saved_res = p_alcDeviceResumeSOFT;

			SDL_LockMutex(lock);
			audio_user_gain = 1.0f;
			audio_user_gain_set = 1;
			alListenerf(AL_GAIN, 1.0f);
			p_alcDevicePauseSOFT = NULL;
			p_alcDeviceResumeSOFT = NULL;
			SDL_UnlockMutex(lock);

			pause_openal();
			alGetListenerf(AL_GAIN, &gain);
			if (openal_is_background_paused() != 1 || gain != 0.0f ||
					SDL_GetAtomicInt(&audio_bg_device_paused_atomic) != 0) {
				fprintf(stderr, "[SELFTEST] audio: mute fallback without pause ext failed (gain=%f dev_paused=%d)\n",
					gain, SDL_GetAtomicInt(&audio_bg_device_paused_atomic));
				SDL_LockMutex(lock);
				p_alcDevicePauseSOFT = saved_pause;
				p_alcDeviceResumeSOFT = saved_res;
				SDL_UnlockMutex(lock);
				ok = 0;
				goto restore;
			}
			resume_openal();
			alGetListenerf(AL_GAIN, &gain);
			if (openal_is_background_paused() != 0 || gain != 1.0f) {
				fprintf(stderr, "[SELFTEST] audio: mute fallback resume did not restore gain (gain=%f)\n", gain);
				SDL_LockMutex(lock);
				p_alcDevicePauseSOFT = saved_pause;
				p_alcDeviceResumeSOFT = saved_res;
				SDL_UnlockMutex(lock);
				ok = 0;
				goto restore;
			}

			/* Failing alcDevicePauseSOFT must also fall back to gain=0 mute and keep dev_paused=0. */
			SDL_LockMutex(lock);
			p_alcDevicePauseSOFT = st_mock_pause_device_fail;
			p_alcDeviceResumeSOFT = saved_res;
			SDL_UnlockMutex(lock);

			pause_openal();
			alGetListenerf(AL_GAIN, &gain);
			if (openal_is_background_paused() != 1 || gain != 0.0f ||
					SDL_GetAtomicInt(&audio_bg_device_paused_atomic) != 0) {
				fprintf(stderr, "[SELFTEST] audio: failing alcDevicePauseSOFT did not fall back to mute (gain=%f dev_paused=%d)\n",
					gain, SDL_GetAtomicInt(&audio_bg_device_paused_atomic));
				SDL_LockMutex(lock);
				p_alcDevicePauseSOFT = saved_pause;
				p_alcDeviceResumeSOFT = saved_res;
				SDL_UnlockMutex(lock);
				ok = 0;
				goto restore;
			}
			resume_openal();
			alGetListenerf(AL_GAIN, &gain);
			SDL_LockMutex(lock);
			p_alcDevicePauseSOFT = saved_pause;
			p_alcDeviceResumeSOFT = saved_res;
			SDL_UnlockMutex(lock);
			if (openal_is_background_paused() != 0 || gain != 1.0f) {
				fprintf(stderr, "[SELFTEST] audio: failing alcDevicePauseSOFT resume did not restore gain (gain=%f)\n", gain);
				ok = 0;
				goto restore;
			}
		}

		/* 9. Verify openal_service_pending_resume() does NOT redundantly call alSourcePlay() when already AL_PLAYING. */
		{
			Sound mock_stream_sound;
			SoundSource mock_stream_src;
			memset(&mock_stream_sound, 0, sizeof(mock_stream_sound));
			memset(&mock_stream_src, 0, sizeof(mock_stream_src));
			mock_stream_sound.type = SOUND_STREAMING;
			mock_stream_sound.loaderShouldExit = 1;
			mock_stream_sound.mutex = SDL_CreateMutex();
			mock_stream_sound.cond = SDL_CreateCondition();
			mock_stream_src.sound = &mock_stream_sound;
			mock_stream_src.source = src;
			mock_stream_src.is_static_source = TRUE;
			if (mock_stream_sound.mutex == NULL || mock_stream_sound.cond == NULL) {
				if (mock_stream_sound.cond) SDL_DestroyCondition(mock_stream_sound.cond);
				if (mock_stream_sound.mutex) SDL_DestroyMutex(mock_stream_sound.mutex);
				fprintf(stderr, "[SELFTEST] audio: failed to create mutex/cond for test 9\n");
				ok = 0;
				goto restore;
			}
			register_live_source(&mock_stream_src);

			alSourcePlay(src);
			alGetSourcei(src, AL_SOURCE_STATE, &st);
			SDL_LockMutex(lock);
			st_stream_resume_alplay_calls = 0;
			mock_stream_src.was_playing_before_bg = 1;
			mock_stream_src.needs_recovery_after_disconnect = 1;
			mock_stream_src.pending_stream_resume = 1;
			audio_pending_stream_resume = 1;
			update_pending_work_locked();
			SDL_UnlockMutex(lock);

			openal_service_pending_resume();
			if (st != AL_PLAYING || st_stream_resume_alplay_calls != 0 ||
					mock_stream_src.pending_stream_resume != 0 ||
					mock_stream_src.was_playing_before_bg != 0 ||
					mock_stream_sound.want_playing != 1) {
				fprintf(stderr, "[SELFTEST] audio: pending resume redundantly called alSourcePlay or failed when already playing (calls=%d pending=%d wp=%u)\n",
					st_stream_resume_alplay_calls, mock_stream_src.pending_stream_resume,
					(unsigned int)mock_stream_sound.want_playing);
				unregister_live_source(&mock_stream_src);
				SDL_DestroyCondition(mock_stream_sound.cond);
				SDL_DestroyMutex(mock_stream_sound.mutex);
				ok = 0;
				goto restore;
			}
			unregister_live_source(&mock_stream_src);
			SDL_DestroyCondition(mock_stream_sound.cond);
			SDL_DestroyMutex(mock_stream_sound.mutex);
		}
	}

restore:
	SDL_LockMutex(lock);
	st_force_disconnected = 0;
	audio_pending_stream_resume = 0;
	audio_resume_retry_pending = 0;
	audio_resume_retry_count = 0;
	audio_resume_next_retry_ns = 0;
	update_pending_work_locked();
	SDL_UnlockMutex(lock);
	if (src != 0 && audioDevice != NULL && audioContext != NULL) {
		alSourceStop(src);
		alDeleteSources(1, &src);
	}
	if (buf != 0 && audioDevice != NULL && audioContext != NULL) {
		alDeleteBuffers(1, &buf);
	}
	SDL_LockMutex(lock);
	audio_user_gain = 1.0f;
	audio_user_gain_set = 0;
	if (audioDevice != NULL && audioContext != NULL) {
		alListenerf(AL_GAIN, 1.0f);
	}
	SDL_UnlockMutex(lock);
	return ok;
}
#endif

static int readSoundData(Sound *sound, ALvoid *data, ALsizei size) {
	int section, readBytes, result;
	readBytes = 0;
	while ((ALsizei)readBytes < size) {
		result = ov_read(sound->vorbisFile, (char *)data + readBytes, size - readBytes, (SDL_BYTEORDER == SDL_BIG_ENDIAN) ? 1 : 0, 2, 1, &section);
		if (result == 0) {
			if (sound->loop) ov_raw_seek_lap(sound->vorbisFile, 0);
			else break;
		}
		if (result < 0 && result != OV_HOLE) break;
		readBytes += result;
	}
	return readBytes;
}

static int staticLoader(void *sound) {
	int bufferSize;
	vorbis_info *info;
	ALvoid *data;

	info = ov_info(((Sound *)sound)->vorbisFile, -1);
	bufferSize = 2*info->channels*(int)ov_pcm_total(((Sound *)sound)->vorbisFile, -1);
	data = malloc(bufferSize);
	if (data == NULL) return 1;
	bufferSize = readSoundData((Sound *)sound, data, bufferSize);
	alBufferData(((Sound *)sound)->buffers[0], (info->channels > 1) ? AL_FORMAT_STEREO16 : AL_FORMAT_MONO16, data, bufferSize, info->rate);
//	printf("==statuic buffer : %s\n",  alGetString(alGetError()));
	free(data);
	ov_clear(((Sound *)sound)->vorbisFile);
	free(((Sound *)sound)->vorbisFile);
	((Sound *)sound)->vorbisFile = NULL;
	return 0;
}

static int streamingLoader(void *sound) {
#define STREAMING_BUFFER_SIZE (1*2*2*44100)
	Sound *snd = (Sound *)sound;
	ALint i = 0;
	ALuint buffer;
	vorbis_info *info;
	ALvoid *data;
	int readBytes;
	int hit_eof;
	int al_ok;
	te4_stream_wait_action wait_action;

	data = malloc(STREAMING_BUFFER_SIZE);
	if (data == NULL) return 1;
	SDL_LockMutex(snd->mutex);
	info = ov_info(snd->vorbisFile, -1);

	do {
		hit_eof = 0;
		al_ok = 1;
		i = 0;
		alGetError();
		alGetSourcei(snd->static_source, AL_BUFFERS_QUEUED, &i);
		if (alGetError() != AL_NO_ERROR) {
			i = 0;
			al_ok = 0;
		} else if (i == 0) { /*fill and queue initial buffers*/
			ALuint to_queue[2];
			ALsizei n_queue = 0;
			readBytes = readSoundData(snd, data, STREAMING_BUFFER_SIZE);
			if (readBytes > 0) {
				alBufferData(snd->buffers[0], (info->channels > 1) ? AL_FORMAT_STEREO16 : AL_FORMAT_MONO16, data, readBytes, info->rate);
				to_queue[n_queue++] = snd->buffers[0];
				readBytes = readSoundData(snd, data, STREAMING_BUFFER_SIZE);
				if (readBytes > 0) {
					alBufferData(snd->buffers[1], (info->channels > 1) ? AL_FORMAT_STEREO16 : AL_FORMAT_MONO16, data, readBytes, info->rate);
					to_queue[n_queue++] = snd->buffers[1];
				} else if (!snd->loop) {
					hit_eof = 1;
				}
			} else if (!snd->loop) {
				hit_eof = 1;
			}
			if (n_queue > 0) {
				alSourceQueueBuffers(snd->static_source, n_queue, to_queue);
			}
		}
		else { /*refill processed buffers*/
			i = 0;
			alGetError();
			alGetSourcei(snd->static_source, AL_BUFFERS_PROCESSED, &i);
			if (alGetError() != AL_NO_ERROR || i < 0) {
				i = 0;
				al_ok = 0;
			}
			while (i-- > 0) {
				if (hit_eof) {
					alSourceUnqueueBuffers(snd->static_source, 1, &buffer);
					continue;
				}
				readBytes = readSoundData(snd, data, STREAMING_BUFFER_SIZE);
				alSourceUnqueueBuffers(snd->static_source, 1, &buffer);
				if (readBytes == 0) {
					if (!snd->loop) hit_eof = 1;
				} else {
					alBufferData(buffer, (info->channels > 1) ? AL_FORMAT_STEREO16 : AL_FORMAT_MONO16, data, readBytes, info->rate);
					alSourceQueueBuffers(snd->static_source, 1, &buffer);
				}
			}
		}
		SDL_SignalCondition(snd->cond); /*tell the main thread we're done, in case it's waiting for us*/
		{
			ALint src_state = AL_STOPPED;
			ALint queued = 0;
			int should_restart = 0;
			int want_playing_next = snd->want_playing ? 1 : 0;
			if (al_ok && snd->want_playing && !snd->loaderShouldExit &&
					SDL_GetAtomicInt(&audio_bg_device_paused_atomic) == 0) {
				alGetError();
				alGetSourcei(snd->static_source, AL_SOURCE_STATE, &src_state);
				alGetSourcei(snd->static_source, AL_BUFFERS_QUEUED, &queued);
				if (alGetError() != AL_NO_ERROR) {
					al_ok = 0;
				}
			}
			wait_action = te4_stream_evaluate_post_refill(
				snd->want_playing ? 1 : 0,
				snd->loaderShouldExit ? 1 : 0,
				SDL_GetAtomicInt(&audio_bg_device_paused_atomic),
				hit_eof,
				src_state,
				queued,
				al_ok,
				&should_restart,
				&want_playing_next);
			snd->want_playing = want_playing_next ? 1 : 0;
			if (should_restart) {
				(void)alGetError();
				alSourcePlay(snd->static_source);
				if (alGetError() != AL_NO_ERROR) {
					wait_action = TE4_STREAM_WAIT_INDEFINITE;
				}
			}
		}
		if (!snd->loaderShouldExit) {
			if (wait_action == TE4_STREAM_WAIT_TIMED) {
				SDL_WaitConditionTimeout(snd->cond, snd->mutex, 400);
			} else {
				/* Event-driven indefinite wait when paused/stopped/EOF/device-paused
				 * (eliminates periodic 400ms idle wakeups). */
				SDL_WaitCondition(snd->cond, snd->mutex);
			}
		}
	} while (!(snd->loaderShouldExit));

	SDL_UnlockMutex(snd->mutex);
	free(data);

	return 0;
}

static int loadsoundLua(lua_State *L) {
	PHYSFS_file *file;
	const char *s;

	luaL_checktype(L, 1, LUA_TSTRING);
	s = lua_tostring(L, 1);
	bool is_stream = lua_toboolean(L, 2);

	Sound *sound = (Sound*)lua_newuserdata(L, sizeof(Sound));
	memset(sound, 0, sizeof(Sound));
	auxiliar_setclass(L, "sound{buffer}", -1);
	sound->type = SOUND_STATIC;
	sound->path = malloc(strlen(s) + 1);
	if (sound->path == NULL) luaL_error(L, "out of memory");
	strcpy(sound->path, s);
	alGenBuffers(2, sound->buffers);
	sound->vorbisFile = malloc(sizeof(OggVorbis_File));
	if (sound->vorbisFile == NULL) luaL_error(L, "out of memory");
	if ((file = PHYSFS_openRead(s)) == NULL) {
		free(sound->vorbisFile);
		sound->vorbisFile = NULL;
		luaL_error(L, "Error loading sound \"%s\": %s", s, PHYSFS_getLastError());
	}
	if (ov_open_callbacks(file, sound->vorbisFile, NULL, 0, physfsOvCallbacks) < 0) {
		free(sound->vorbisFile);
		sound->vorbisFile = NULL;
		PHYSFS_close(file);
		luaL_error(L, "Error loading sound \"%s\": not an Ogg Vorbis file", s);
	}

	if (ov_streams(sound->vorbisFile) > 1) luaL_error(L, "Error loading sound \"%s\": Ogg files containing multiple logical bitstreams are not supported", s);

	if (is_stream) {
		SDL_Mutex *lock = get_audio_lifecycle_lock();
		int have_join_cond = 0;
		if (lock != NULL) {
			SDL_LockMutex(lock);
			have_join_cond = (get_audio_join_cond_locked() != NULL);
			SDL_UnlockMutex(lock);
		}
		if (!have_join_cond) luaL_error(L, "out of memory");
		alGetError();
		alGenSources(1, &sound->static_source);
		if (alGetError() != AL_NO_ERROR || sound->static_source == 0) {
			if (lock != NULL) {
				SDL_LockMutex(lock);
				if (audioDevice != NULL && audioContext != NULL) {
					if (sound->static_source != 0) {
						alSourceStop(sound->static_source);
						alSourcei(sound->static_source, AL_BUFFER, AL_NONE);
						alDeleteSources(1, &sound->static_source);
						sound->static_source = 0;
					}
					if (sound->buffers[0] != 0 || sound->buffers[1] != 0) {
						alDeleteBuffers(2, sound->buffers);
						sound->buffers[0] = 0;
						sound->buffers[1] = 0;
					}
				}
				SDL_UnlockMutex(lock);
			}
			if (sound->vorbisFile != NULL) {
				ov_clear(sound->vorbisFile);
				free(sound->vorbisFile);
				sound->vorbisFile = NULL;
			}
			if (sound->path != NULL) {
				free(sound->path);
				sound->path = NULL;
			}
			luaL_error(L, "Error loading sound \"%s\": unable to allocate OpenAL source", s);
		}
		sound->type = SOUND_STREAMING;
		sound->mutex = SDL_CreateMutex();
		if (sound->mutex == NULL) luaL_error(L, "out of memory");
		sound->cond = SDL_CreateCondition();
		if (sound->cond == NULL) luaL_error(L, "out of memory");
		sound->loaderThread = SDL_CreateThread(streamingLoader, "steamer", sound);
		if (sound->loaderThread == NULL) {
			if (sound->cond != NULL) {
				SDL_DestroyCondition(sound->cond);
				sound->cond = NULL;
			}
			if (sound->mutex != NULL) {
				SDL_DestroyMutex(sound->mutex);
				sound->mutex = NULL;
			}
			if (lock != NULL) {
				SDL_LockMutex(lock);
				if (audioDevice != NULL && audioContext != NULL) {
					if (sound->static_source != 0) {
						alSourceStop(sound->static_source);
						alSourcei(sound->static_source, AL_BUFFER, AL_NONE);
						alDeleteSources(1, &sound->static_source);
						sound->static_source = 0;
					}
					alDeleteBuffers(2, sound->buffers);
					sound->buffers[0] = 0;
					sound->buffers[1] = 0;
				}
				SDL_UnlockMutex(lock);
			}
			if (sound->vorbisFile != NULL) {
				ov_clear(sound->vorbisFile);
				free(sound->vorbisFile);
				sound->vorbisFile = NULL;
			}
			if (sound->path != NULL) {
				free(sound->path);
				sound->path = NULL;
			}
			luaL_error(L, "Error loading sound \"%s\": unable to create streaming thread", s);
		}
		register_live_streaming_sound(sound);
	}
	else {
		sound->static_source = 0;
		staticLoader(sound);
	}

	return 1;
}

static int audio_enable(lua_State *L) {
	bool v = lua_toboolean(L, 1);
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	if (lock == NULL) return 0;
	SDL_LockMutex(lock);
	audio_user_gain = v ? 1.0f : 0.0f;
	audio_user_gain_set = 1;
	if (audioDevice != NULL && audioContext != NULL) {
		if (!audio_bg_paused || SDL_GetAtomicInt(&audio_bg_device_paused_atomic) != 0) {
			alListenerf(AL_GAIN, audio_user_gain);
		}
		alListener3f(AL_POSITION, 0, 0, 0);
		alDistanceModel(AL_INVERSE_DISTANCE_CLAMPED);
	}
	SDL_UnlockMutex(lock);
	return 0;
}

const luaL_Reg soundlib[] = {
	{"load", loadsoundLua},
	{"enable", audio_enable},
	{NULL, NULL}
};

static int soundTostringLua(lua_State *L) {
	Sound *s;
	s = (Sound*)auxiliar_checkclass(L, "sound{buffer}", 1);
	lua_pushfstring(L, "sound \"%s\" : %s", s->path, (s->type == SOUND_STREAMING) ? "<stream>" : "<static>");
	return 1;
}

static int soundCollectLua(lua_State *L) {
	Sound *s = (Sound*)auxiliar_checkclass(L, "sound{buffer}", 1);
	SDL_Mutex *lock = get_audio_lifecycle_lock();
	SDL_Thread *thread_to_join = NULL;

	if (lock != NULL) {
		SDL_LockMutex(lock);
		if (s->in_live_sound_list) {
			if (s->prev_live_sound != NULL) s->prev_live_sound->next_live_sound = s->next_live_sound;
			else live_streaming_sounds_head = s->next_live_sound;
			if (s->next_live_sound != NULL) s->next_live_sound->prev_live_sound = s->prev_live_sound;
			s->prev_live_sound = NULL;
			s->next_live_sound = NULL;
			s->in_live_sound_list = 0;
		}
		if (s->type == SOUND_STREAMING) {
			if (s->mutex != NULL) {
				SDL_LockMutex(s->mutex);
				s->want_playing = 0;
				s->loaderShouldExit = 1;
				if (s->cond != NULL) SDL_SignalCondition(s->cond);
				SDL_UnlockMutex(s->mutex);
			} else {
				s->want_playing = 0;
				s->loaderShouldExit = 1;
				if (s->cond != NULL) SDL_SignalCondition(s->cond);
			}
		}
		if (s->loaderThread != NULL) {
			s->loader_joining = 1;
			audio_active_loader_joins++;
			thread_to_join = s->loaderThread;
			s->loaderThread = NULL;
		}
		SDL_UnlockMutex(lock);
	} else {
		thread_to_join = s->loaderThread;
		s->loaderThread = NULL;
		if (s->type == SOUND_STREAMING) {
			s->want_playing = 0;
			s->loaderShouldExit = 1;
			if (s->cond != NULL) SDL_SignalCondition(s->cond);
		}
	}

	if (thread_to_join != NULL) {
		SDL_WaitThread(thread_to_join, NULL);
		if (lock != NULL) {
			SDL_LockMutex(lock);
			s->loader_joining = 0;
			audio_active_loader_joins--;
			if (get_audio_join_cond_locked() != NULL) {
				SDL_BroadcastCondition(audio_join_cond);
			}
			SDL_UnlockMutex(lock);
		}
	} else if (lock != NULL) {
		/* Wait if deinit_openal() is currently joining this Sound's loaderThread. */
		SDL_LockMutex(lock);
		while (s->loader_joining) {
			SDL_Condition *jc = get_audio_join_cond_locked();
			if (jc != NULL) {
				SDL_WaitCondition(jc, lock);
			} else {
				SDL_UnlockMutex(lock);
				SDL_Delay(1);
				SDL_LockMutex(lock);
			}
		}
		SDL_UnlockMutex(lock);
	}

	if (s->cond != NULL) {
		SDL_DestroyCondition(s->cond);
		s->cond = NULL;
	}
	if (s->mutex != NULL) {
		SDL_DestroyMutex(s->mutex);
		s->mutex = NULL;
	}

	if (lock != NULL) {
		SDL_LockMutex(lock);
		if (audioDevice != NULL && audioContext != NULL) {
			if (s->type == SOUND_STREAMING && s->static_source != 0) {
				alSourceStop(s->static_source);
				alSourcei(s->static_source, AL_BUFFER, AL_NONE);
				alDeleteSources(1, &s->static_source);
				s->static_source = 0;
			}
			if (s->buffers[0] != 0 || s->buffers[1] != 0) {
				alDeleteBuffers(2, s->buffers);
				s->buffers[0] = 0;
				s->buffers[1] = 0;
			}
		}
		SDL_UnlockMutex(lock);
	}
	if (s->path != NULL) {
		free(s->path);
		s->path = NULL;
	}
	if (s->vorbisFile != NULL) {
		ov_clear(s->vorbisFile);
		free(s->vorbisFile);
		s->vorbisFile = NULL;
	}
	return 0;
}

static int sourceCollectLua(lua_State *L) {
	SoundSource *s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	SDL_Mutex *lock = get_audio_lifecycle_lock();

	unregister_live_source(s);
	if (!s->is_static_source && s->source != 0 && lock != NULL) {
		SDL_LockMutex(lock);
		if (audioDevice != NULL && audioContext != NULL) {
			alDeleteSources(1, &s->source);
			s->source = 0;
		}
		SDL_UnlockMutex(lock);
	}
	if (s->sound_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, s->sound_ref);
		s->sound_ref = LUA_NOREF;
	}

	return 0;
}

static int soundNewSource(lua_State *L) {
	Sound *s = (Sound*)auxiliar_checkclass(L, "sound{buffer}", 1);
	lua_pushvalue(L, 1);
	int ref = luaL_ref(L, LUA_REGISTRYINDEX);

	SoundSource *source = (SoundSource*)lua_newuserdata(L, sizeof(SoundSource));
	auxiliar_setclass(L, "sound{source}", -1);

	source->sound_ref = ref;
	source->sound = s;
	source->prev_live = NULL;
	source->next_live = NULL;
	source->in_live_list = 0;
	source->was_playing_before_bg = 0;
	source->needs_recovery_after_disconnect = 0;
	source->pending_stream_resume = 0;
	source->stream_resume_retries = 0;
	source->intent_gen = 0;
	source->source = 0;
	source->is_static_source = FALSE;
	if (s->static_source)
	{
		source->source = s->static_source;
		source->is_static_source = TRUE;
	}
	else
	{
		alGenSources(1, &source->source);
		if (source->source == 0) {
			(void)alGetError();
			if (source->sound_ref != LUA_NOREF) {
				luaL_unref(L, LUA_REGISTRYINDEX, source->sound_ref);
				source->sound_ref = LUA_NOREF;
			}
			lua_pop(L, 1);
			lua_pushnil(L);
			return 1;
		}
//	printf("==source : %s\n",  alGetString(alGetError()));
		source->is_static_source = FALSE;
		alSourcei(source->source, AL_BUFFER, s->buffers[0]);
//	printf("==source buffer assigned : %s\n",  alGetString(alGetError()));
	}
	register_live_source(source);

	return 1;
}

static int soundPlayLua(lua_State *L) {
	SoundSource *s;
	ALint i = AL_STOPPED;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	note_source_play_intent(s);
	if (s->sound->type == SOUND_STREAMING) {
		if (s->sound->mutex != NULL && s->sound->cond != NULL) {
			SDL_LockMutex(s->sound->mutex);
			s->sound->want_playing = 0;
			alGetSourcei(s->source, AL_SOURCE_STATE, &i);
			switch (i) {
				case AL_PLAYING:
					alSourceStop(s->source);
					/* fallthrough */
				case AL_STOPPED:
					if (s->sound->vorbisFile != NULL) {
						ov_raw_seek(s->sound->vorbisFile, 0);
					}
					alSourcei(s->source, AL_BUFFER, AL_NONE); /* unqueue all buffers */
					/* fallthrough */
				case AL_INITIAL:
				case AL_PAUSED:
					if (!s->sound->loaderShouldExit) {
						SDL_SignalCondition(s->sound->cond); /* wake up loader */
						SDL_WaitCondition(s->sound->cond, s->sound->mutex); /* wait until loader has queued initial buffers */
					}
					alSourcePlay(s->source);
					s->sound->want_playing = 1;
					SDL_SignalCondition(s->sound->cond); /* wake up loader again now that want_playing is set */
					break;
			}
			SDL_UnlockMutex(s->sound->mutex);
		}
	}
	else {
		alSourcePlay(s->source);
	}
	return 0;
}

static int soundPauseLua(lua_State *L) {
	SoundSource *s;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	clear_source_bg_flags_and_apply(s, 0);
	return 0;
}

static int soundStopLua(lua_State *L) {
	SoundSource *s;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	clear_source_bg_flags_and_apply(s, 1);
	return 0;
}

static int soundLoopLua(lua_State *L) {
	SoundSource *s;
	ALint old;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	alGetSourcei(s->source, AL_LOOPING, &old);
	if (!lua_isnone(L, 2)) {
		if (s->sound->type == SOUND_STATIC) {
			alSourcei(s->source, AL_LOOPING, lua_toboolean(L, 2));
		} else if (s->sound->mutex != NULL) {
			SDL_LockMutex(s->sound->mutex);
			s->sound->loop = lua_toboolean(L, 2) ? 1 : 0;
			SDL_UnlockMutex(s->sound->mutex);
		} else {
			s->sound->loop = lua_toboolean(L, 2) ? 1 : 0;
		}
	}
	lua_pushboolean(L, old);
	return 1;
}

static int soundVolumeLua(lua_State *L) {
	SoundSource *s;
	ALfloat old, new;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	new = (ALfloat)luaL_optnumber(L, 2, -2893.0);
	alGetSourcef(s->source, AL_GAIN, &old);
	if (new != -2893.0) {
		alSourcef(s->source, AL_GAIN, new);
	}
	lua_pushnumber(L, old);
	return 1;
}

static int soundPitchLua(lua_State *L) {
	SoundSource *s;
	ALfloat old, new;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	new = (ALfloat)luaL_optnumber(L, 2, -2893.0);
	alGetSourcef(s->source, AL_PITCH, &old);
	if (new != -2893.0) {
		alSourcef(s->source, AL_PITCH, new);
	}
	lua_pushnumber(L, old);
	return 1;
}

static int soundLocationLua(lua_State *L) {
	SoundSource *s;
	ALfloat x, y, z;
	ALfloat nx, ny, nz;
	float oldaz, oldel, newaz = 0, newel = 0;
	int choice;

	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	if (lua_isnoneornil(L, 2)) {
		choice = 0;
	}
	else if (lua_isboolean(L, 2) && !lua_toboolean(L, 2)) {
		choice = 1;
	}
	else if (!lua_isnumber(L, 4)) {
		newaz = (float)luaL_checknumber(L, 2)*M_PI/180;
		newel = (float)luaL_checknumber(L, 3)*M_PI/180;
		choice = 2;
	}
	else {
		nx = luaL_checknumber(L, 2);
		ny = luaL_checknumber(L, 3);
		nz = luaL_checknumber(L, 4);
		choice = 3;
	}

	alGetSource3f(s->source, AL_POSITION, &x, &y, &z);
	if (x == 0 && y == 0 && z == 0) {
		lua_pushboolean(L, 0);
		lua_pushnil(L);
	}
	else {
		oldaz = atan2(x, -z)/M_PI*180;
		if (oldaz < 0) oldaz += 360;
		oldel = atan2(y, sqrt(x*x+z*z))/M_PI*180;
		lua_pushnumber(L, oldaz);
		lua_pushnumber(L, oldel);
	}

	if (choice == 1) {
		alSource3f(s->source, AL_POSITION, 0, 0, 0);
	}
	else if (choice == 2) {
		alSource3f(s->source, AL_POSITION, cosf(newel)*sinf(newaz), sinf(newel), -cosf(newel)*cosf(newaz));
	}
	else if (choice == 3) {
		alSource3f(s->source, AL_POSITION, nx, ny, nz);
		if (lua_isnumber(L, 5)) alSourcef(s->source, AL_MAX_DISTANCE, lua_tonumber(L, 5));
		else alSourcef(s->source, AL_MAX_DISTANCE, 10.0);
	}
	return 2;
}

static int soundPlayingLua(lua_State *L) {
	SoundSource *s;
	ALint i;
	s = (SoundSource*)auxiliar_checkclass(L, "sound{source}", 1);
	alGetSourcei(s->source, AL_SOURCE_STATE, &i);
	lua_pushboolean(L, (i == AL_PLAYING));
	return 1;
}

const luaL_Reg soundFuncs[] = {
	{"__tostring", soundTostringLua},
	{"__gc", soundCollectLua},
	{"use", soundNewSource},
	{NULL, NULL}
};

const luaL_Reg sourceFuncs[] = {
	{"__gc", sourceCollectLua},
	{"play", soundPlayLua},
	{"pause", soundPauseLua},
	{"stop", soundStopLua},
	{"loop", soundLoopLua},
	{"volume", soundVolumeLua},
	{"pitch", soundPitchLua},
	{"location", soundLocationLua},
	{"playing", soundPlayingLua},
	{NULL, NULL}
};

int luaopen_sound(lua_State *L)
{
	auxiliar_newclass(L, "sound{buffer}", soundFuncs);
	auxiliar_newclass(L, "sound{source}", sourceFuncs);
	luaL_openlib(L, "core.sound", soundlib, 0);
	lua_pop(L, 1);
	return 1;
}
