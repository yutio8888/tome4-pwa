/*
    TE4 - T-Engine 4
    Copyright (C) 2009 - 2018 Nicolas Casalini

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.

    Nicolas Casalini "DarkGod"
    darkgod@te4.org
*/
#ifndef _MUSIC_H_
#define _MUSIC_H_

#ifndef __EMSCRIPTEN__
#ifdef __APPLE__
#include <OpenAL/al.h>
#include <OpenAL/alc.h>
#else
#include <AL/al.h>
#include <AL/alc.h>
#endif
#include <stdint.h>
#include <vorbis/vorbisfile.h>
#include "tSDL.h"

#include "lua.h"
#include "lauxlib.h"
#include "types.h"


typedef struct Sound {
	enum { SOUND_STATIC, SOUND_STREAMING } type;
	char *path;
	ALuint static_source;
	ALuint buffers[2];
	unsigned char loop;
	unsigned char loaderShouldExit;
	unsigned char want_playing;
	SDL_Thread *loaderThread;
	SDL_Mutex *mutex; /*used by cond, held by the loader thread while it is working*/
	SDL_Condition *cond; /*used by the main thread to wake up the loader thread, and by the loader thread to signal the main thread that it is done*/
	OggVorbis_File *vorbisFile;
	struct Sound *prev_live_sound;
	struct Sound *next_live_sound;
	unsigned char in_live_sound_list;
	int loader_joining;
} Sound;

typedef struct SoundSource {
	int sound_ref;
	Sound *sound;
	ALuint source;
	bool is_static_source;
	struct SoundSource *prev_live;
	struct SoundSource *next_live;
	unsigned char in_live_list;
	int was_playing_before_bg;
	int needs_recovery_after_disconnect;
	int pending_stream_resume;
	int stream_resume_retries;
	uint64_t intent_gen;
} SoundSource;
#endif

int init_openal();
void deinit_openal();
void pause_openal(void);
void resume_openal(void);
void openal_service_pending_resume(void);
int openal_is_background_paused(void);
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
int openal_selftest_audio_lifecycle(void);
#endif

#endif

