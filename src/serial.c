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
#include "display.h"
#include <limits.h>
#include <math.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lua_runtime.h"
#include "lua_serial_format.h"
#include "auxiliar.h"
#include "types.h"
#include "serial.h"
#include "script.h"
#include "main.h"
#include "physfs.h"
#include "physfsrwops.h"
#include <stdint.h>
#ifdef __EMSCRIPTEN__
#include <emscripten/emscripten.h>
#endif

/********************************************************************
 ** Save thread
 * This simply takes a list of buffers & zip files to save and do it
 ********************************************************************/
struct s_save_queue_type {
	char *zfname;
	char *filename;
	char *payload;
	size_t payload_len;
	uint64_t archive_gen;
	bool ok;
	struct s_save_queue_type *next;
};
typedef struct s_save_queue_type save_queue;

typedef struct {
	SDL_Thread *thread;
	bool running;

	/* Protected under lock_iqueue:
	 * - staging_head/tail: written ONLY by push_save(), NEVER read by thread_save()
	 * - ready_head/tail: spliced from staging ONLY by threadSave(), consumed ONLY by thread_save()
	 * - archive generation counters and active worker archive tracking */
	save_queue *staging_head, *staging_tail;
	save_queue *ready_head, *ready_tail;
	SDL_Mutex *lock_iqueue;
	SDL_Semaphore *wait_iqueue;

	uint64_t next_archive_gen;
	uint64_t current_archive_gen;
	char *worker_zipname;
	uint64_t worker_gen;
	bool worker_abort;

	save_queue *oqueue_head, *oqueue_tail;
	SDL_Mutex *lock_oqueue;
	SDL_Condition *cond_oqueue;
} save_type;

static save_type *main_save = NULL;

#ifdef __EMSCRIPTEN__
/* The Web build has no save worker. Resume a MEMFS writer from the pipe's
 * existing completion poll, never from a timer or a second Lua coroutine. */
static void drain_save_queue(unsigned slice_ms);
#endif

static bool push_save(const char *zfname, const char *filename, char *payload, size_t payload_len)
{
	save_queue *q = malloc(sizeof(save_queue));
	if (!q) return FALSE;
	q->zfname = strdup(zfname);
	q->filename = strdup(filename);
	if (!q->zfname || !q->filename) {
		free(q->zfname);
		free(q->filename);
		free(q);
		return FALSE;
	}
	q->payload = payload;
	q->payload_len = payload_len;
	q->archive_gen = 0;
	q->ok = FALSE;
	q->next = NULL;

	SDL_LockMutex(main_save->lock_iqueue);
	q->archive_gen = main_save->current_archive_gen;
	if (!(main_save->staging_tail)) main_save->staging_head = q;
	else main_save->staging_tail->next = q;
	main_save->staging_tail = q;
	SDL_UnlockMutex(main_save->lock_iqueue);

	return TRUE;
}

static save_queue *pop_save_for_archive(const char *cur_zipname)
{
	save_queue *q = NULL;
	SDL_LockMutex(main_save->lock_iqueue);
	if (main_save->ready_head)
	{
		if (cur_zipname != NULL) {
			if (main_save->ready_head->zfname &&
				strcmp(main_save->ready_head->zfname, cur_zipname) == 0 &&
				main_save->ready_head->archive_gen == main_save->worker_gen) {
				q = main_save->ready_head;
				main_save->ready_head = q->next;
				if (!main_save->ready_head) main_save->ready_tail = NULL;
				q->next = NULL;
			}
		} else {
			q = main_save->ready_head;
			main_save->ready_head = q->next;
			if (!main_save->ready_head) main_save->ready_tail = NULL;
			q->next = NULL;
			/* Atomically publish active worker archive before releasing lock_iqueue. */
			main_save->worker_zipname = q->zfname;
			main_save->worker_gen = q->archive_gen;
			main_save->worker_abort = FALSE;
		}
	}
	SDL_UnlockMutex(main_save->lock_iqueue);

	return q;
}

static void push_save_return_node(save_queue *node, char *owned_zipname, bool ok)
{
	if (!owned_zipname) {
		free(node);
		return;
	}
#ifdef STEAM_TE4
	if (ok && !no_steam) steam_write_save(owned_zipname);
#endif

	if (!node) {
		node = malloc(sizeof(save_queue));
		if (!node) {
			free(owned_zipname);
			fprintf(stderr, "Unable to queue completed save: out of memory\n");
			return;
		}
	}
	node->zfname = owned_zipname;
	node->filename = NULL;
	node->payload = NULL;
	node->payload_len = 0;
	node->ok = ok;
	node->next = NULL;

	SDL_LockMutex(main_save->lock_oqueue);
	if (!(main_save->oqueue_tail)) main_save->oqueue_head = node;
	else main_save->oqueue_tail->next = node;
	main_save->oqueue_tail = node;
	if (main_save->cond_oqueue) {
		SDL_BroadcastCondition(main_save->cond_oqueue);
	}
	SDL_UnlockMutex(main_save->lock_oqueue);
}

static int wait_save_return(lua_State *L)
{
	lua_Number raw_timeout = luaL_optnumber(L, 1, 5.0);
	Sint32 timeout_ms;
	bool ready = FALSE;

	if (!isfinite((double)raw_timeout)) {
		timeout_ms = 5;
	} else if (raw_timeout <= 0.0) {
		timeout_ms = 0;
	} else if (raw_timeout >= 100.0) {
		timeout_ms = 100;
	} else {
		timeout_ms = (Sint32)raw_timeout;
	}

	if (!main_save || !main_save->lock_oqueue) {
		if (timeout_ms > 0) SDL_Delay((Uint32)timeout_ms);
		lua_pushboolean(L, 0);
		return 1;
	}

#ifdef __EMSCRIPTEN__
	/* A synchronous forceWait must make progress without sleeping on a
	 * semaphore. No other thread can advance this queue. */
	if (timeout_ms > 0 && !main_save->oqueue_head) drain_save_queue(0);
	timeout_ms = 0;
#endif
	SDL_LockMutex(main_save->lock_oqueue);
	if (main_save->oqueue_head == NULL && timeout_ms > 0) {
		if (main_save->cond_oqueue) {
			SDL_WaitConditionTimeout(main_save->cond_oqueue, main_save->lock_oqueue, timeout_ms);
		} else {
			SDL_UnlockMutex(main_save->lock_oqueue);
			SDL_Delay((Uint32)timeout_ms);
			SDL_LockMutex(main_save->lock_oqueue);
		}
	}
	ready = (main_save->oqueue_head != NULL);
	SDL_UnlockMutex(main_save->lock_oqueue);

	lua_pushboolean(L, ready ? 1 : 0);
	return 1;
}

static int pop_save_return(lua_State *L)
{
	save_queue *q = NULL;
	const char *zfname = NULL;
	bool ok = FALSE;

#ifdef __EMSCRIPTEN__
	/* The pipe can opt in to an active or idle slice. Never allow an argument
	 * to disable the deadline or extend it beyond one idle slice. */
	if (!main_save->oqueue_head) {
		lua_Number ms = lua_type(L, 1) == LUA_TNUMBER ? lua_tonumber(L, 1) : 4;
		drain_save_queue(ms == 2 ? 2 : ms == 6 ? 6 : 4);
	}
#endif
	/* Peek without unlinking so an OOM error in lua_pushstring preserves the completion node. */
	SDL_LockMutex(main_save->lock_oqueue);
	q = main_save->oqueue_head;
	if (q) {
		zfname = q->zfname;
		ok = q->ok;
	}
	SDL_UnlockMutex(main_save->lock_oqueue);

	if (!q) {
		lua_pushnil(L);
		return 1;
	}

	lua_pushstring(L, zfname);
	lua_pushboolean(L, ok);

	SDL_LockMutex(main_save->lock_oqueue);
	if (main_save->oqueue_head == q) {
		main_save->oqueue_head = q->next;
		if (!main_save->oqueue_head) main_save->oqueue_tail = NULL;
	} else {
		q = NULL;
	}
	SDL_UnlockMutex(main_save->lock_oqueue);

	if (q) {
		free(q->zfname);
		free(q);
	}
	return 2;
}


static void finish_zip_owned(char *zipname, bool had_error, bool delete_tmp_on_error, save_queue *reuse_node)
{
	if (!zipname) {
		free(reuse_node);
		return;
	}
	size_t len = strlen(zipname);
	bool is_tmp = (len > 4 && strcmp(zipname + len - 4, ".tmp") == 0);
	if (is_tmp) {
		size_t base_len = len - 4;
		if (had_error) {
			if (delete_tmp_on_error) {
				fprintf(stderr, "[SERIAL] Save archive failed for %s; discarding corrupt temp file\n", zipname);
				PHYSFS_delete(zipname);
			} else {
				fprintf(stderr, "[SERIAL] Save archive failed before opening %s; preserving existing files\n", zipname);
			}
			zipname[base_len] = '\0';
			push_save_return_node(reuse_node, zipname, FALSE);
			return;
		}
		char stack_buf[512];
		char *heap_buf = NULL;
		char *newname = NULL;
		if (base_len < sizeof(stack_buf)) {
			memcpy(stack_buf, zipname, base_len);
			stack_buf[base_len] = '\0';
			newname = stack_buf;
		} else {
			heap_buf = malloc(base_len + 1);
			if (!heap_buf) {
				fprintf(stderr, "[SERIAL] Out of memory finalizing save %s; discarding temp file\n", zipname);
				PHYSFS_delete(zipname);
				zipname[base_len] = '\0';
				push_save_return_node(reuse_node, zipname, FALSE);
				return;
			}
			memcpy(heap_buf, zipname, base_len);
			heap_buf[base_len] = '\0';
			newname = heap_buf;
		}
		/* On POSIX (Linux/Android), rename() atomically replaces an existing target. */
		bool replaced = (PHYSFS_rename(zipname, newname) != 0);
#ifdef _WIN32
		if (!replaced && PHYSFS_exists(newname)) {
			char bak_stack[520];
			char *bak_heap = NULL;
			char *bakname = NULL;
			if (base_len + 4 < sizeof(bak_stack)) {
				memcpy(bak_stack, newname, base_len);
				memcpy(bak_stack + base_len, ".bak", 5);
				bakname = bak_stack;
			} else {
				bak_heap = malloc(base_len + 5);
				if (bak_heap) {
					memcpy(bak_heap, newname, base_len);
					memcpy(bak_heap + base_len, ".bak", 5);
					bakname = bak_heap;
				}
			}
			if (bakname) {
				PHYSFS_delete(bakname);
				if (PHYSFS_rename(newname, bakname)) {
					if (PHYSFS_rename(zipname, newname)) {
						replaced = TRUE;
						PHYSFS_delete(bakname);
					} else if (!PHYSFS_rename(bakname, newname)) {
						fprintf(stderr, "[SERIAL] Failed to restore backup %s -> %s\n", bakname, newname);
					}
				}
			}
			free(bak_heap);
		}
#endif
		if (!replaced) {
			const char *err = PHYSFS_getLastError();
			fprintf(stderr, "[SERIAL] Failed to commit %s -> %s: %s (previous save preserved)\n",
				zipname, newname, err ? err : "unknown error");
			PHYSFS_delete(zipname);
		}
		free(heap_buf);
		zipname[base_len] = '\0';
		push_save_return_node(reuse_node, zipname, replaced);
	}
	else
	{
		if (had_error) {
			fprintf(stderr, "[SERIAL] Save archive failed for %s\n", zipname);
		}
		push_save_return_node(reuse_node, zipname, !had_error);
	}
}

void finish_zip(const char *zipname, bool had_error)
{
	if (!zipname) return;
	char *copy = strdup(zipname);
	if (!copy) {
		fprintf(stderr, "[SERIAL] Out of memory copying save filename %s\n", zipname);
		return;
	}
	finish_zip_owned(copy, had_error, TRUE, NULL);
}

static void drain_save_queue(unsigned slice_ms)
{
#ifdef __EMSCRIPTEN__
	/* A yield is permitted only BETWEEN closed members. The worker still
	 * owns zipname and the completion node. Leave unprocessed nodes on the
	 * ready queue so abortSave can discard them by archive generation. */
	static struct {
		zipFile *zip;
		save_queue *node;
		bool error, opened;
	} pending;
	const Uint64 start = SDL_GetTicksNS();
#else
	(void)slice_ms;
#endif
	while (1) {
		save_queue *q;
		char *zipname;
		save_queue *return_node = NULL;
		bool zip_error = FALSE;
		bool opened_tmp = FALSE;
		zipFile *zf = NULL;
#ifdef __EMSCRIPTEN__
		if (pending.node) {
			zipname = main_save->worker_zipname;
			zf = pending.zip;
			return_node = pending.node;
			zip_error = pending.error;
			opened_tmp = pending.opened;
			pending.node = NULL;
			pending.zip = NULL;
			q = pop_save_for_archive(zipname);
		} else
#endif
		{
			q = pop_save_for_archive(NULL);
			if (!q) break;
			/* worker_zipname borrows this until the commit cutoff. */
			zipname = q->zfname;
			q->zfname = NULL;
			printf("Saving zipname %s\n", zipname);

			SDL_LockMutex(main_save->lock_iqueue);
			if (main_save->worker_abort) zip_error = TRUE;
			SDL_UnlockMutex(main_save->lock_iqueue);
			if (!zip_error) {
				zf = zipOpen(zipname, APPEND_STATUS_CREATE);
				if (!zf) {
					fprintf(stderr, "[SERIAL] Could not open save archive %s\n", zipname);
					zip_error = TRUE;
				} else {
					opened_tmp = TRUE;
				}
			}
		}

		while (q) {
			SDL_LockMutex(main_save->lock_iqueue);
			if (main_save->worker_abort) zip_error = TRUE;
			SDL_UnlockMutex(main_save->lock_iqueue);

			if (!zip_error && zf) {
				int err = ZIP_ERRNO;
				int opt_compress_level = 4;
				zip_fileinfo zi;
				unsigned long crcFile = 0;
				zi.tmz_date.tm_sec = zi.tmz_date.tm_min = zi.tmz_date.tm_hour =
				zi.tmz_date.tm_mday = zi.tmz_date.tm_mon = zi.tmz_date.tm_year = 0;
				zi.dosDate = 0;
				zi.internal_fa = 0;
				zi.external_fa = 0;
				err = zipOpenNewFileInZip3(zf, q->filename, &zi,
					NULL, 0, NULL, 0, NULL /* comment */,
					(opt_compress_level != 0) ? Z_DEFLATED : 0,
					opt_compress_level, 0,
					-MAX_WBITS, DEF_MEM_LEVEL, Z_DEFAULT_STRATEGY,
					NULL, crcFile);
				if (err != ZIP_OK) {
					zip_error = TRUE;
				} else {
					if (zipWriteInFileInZip(zf, q->payload, q->payload_len) != ZIP_OK) {
						zip_error = TRUE;
					}
					if (zipCloseFileInZip(zf) != ZIP_OK) {
						zip_error = TRUE;
					}
				}
			}

			free(q->payload);
			free(q->zfname);
			free(q->filename);
			if (!return_node) {
				return_node = q;
			} else {
				free(q);
			}

#ifdef __EMSCRIPTEN__
			if (slice_ms && SDL_GetTicksNS() - start >= slice_ms * 1000000ULL) {
				pending.zip = zf;
				pending.node = return_node;
				pending.error = zip_error;
				pending.opened = opened_tmp;
				return;
			}
#endif
			q = pop_save_for_archive(zipname);
		}

		if (zf) {
			if (zipClose(zf, NULL) != ZIP_OK) zip_error = TRUE;
			zf = NULL;
		}

		/* Atomic cancellation cutoff: sample worker_abort AFTER zipClose and BEFORE commit. */
		SDL_LockMutex(main_save->lock_iqueue);
		if (main_save->worker_abort) zip_error = TRUE;
		main_save->worker_zipname = NULL;
		main_save->worker_gen = 0;
		main_save->worker_abort = FALSE;
		SDL_UnlockMutex(main_save->lock_iqueue);

		printf("Saved zipname %s\n", zipname);
		finish_zip_owned(zipname, zip_error, opened_tmp, return_node);
#ifdef __EMSCRIPTEN__
		if (slice_ms) return;
#endif
	}
}

#ifndef __EMSCRIPTEN__
int thread_save(void *data)
{
	(void)data;
	while (1)
	{
		SDL_WaitSemaphore(main_save->wait_iqueue);

		drain_save_queue(0);
	}
	return 0;
}
#endif

// Runs on main thread
void create_save_thread()
{
	if (main_save) return;

	save_type *save = calloc(1, sizeof(save_type));
	main_save = save;

	save->running = TRUE;
	save->staging_head = save->staging_tail = NULL;
	save->ready_head = save->ready_tail = NULL;
	save->lock_iqueue = SDL_CreateMutex();
	save->lock_oqueue = SDL_CreateMutex();
#ifndef __EMSCRIPTEN__
	save->cond_oqueue = SDL_CreateCondition();
	save->wait_iqueue = SDL_CreateSemaphore(0);
	SDL_Thread *thread = SDL_CreateThread(thread_save, "save", save);
	if (thread == NULL) {
		printf("Unable to create save thread: %s\n", SDL_GetError());
		return;
	}
	save->thread = thread;

	printf("Creating save thread\n");
#endif
	return;
}


/********************************************************************
 ** Main thread
 * Takes a table, serialiaze it to memory and register it in the save thread
 ********************************************************************/
static int serial_new(lua_State *L)
{
	const char *zfname = lua_tostring(L, 1);
	serial_type *s;
	if (!zfname) return luaL_error(L, "argument 1 must be a save filename");
	lua_settop(L, 6);
	luaL_checktype(L, 2, LUA_TFUNCTION);
	luaL_checktype(L, 3, LUA_TFUNCTION);
	if (!lua_isnil(L, 4) && !lua_istable(L, 4)) { lua_pushstring(L, "argument 4 is not nil or table"); lua_error(L); }
	if (!lua_isnil(L, 5) && !lua_istable(L, 5)) { lua_pushstring(L, "argument 5 is not nil or table"); lua_error(L); }
	if (!lua_isnil(L, 6) && !lua_istable(L, 6)) { lua_pushstring(L, "argument 6 is not nil or table"); lua_error(L); }

	int d2_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	int d_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	int a_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	int fadd_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	int fname_ref = luaL_ref(L, LUA_REGISTRYINDEX);

	s = (serial_type*)lua_newuserdata(L, sizeof(serial_type));
	memset(s, 0, sizeof(*s));
	auxiliar_setclass(L, "core{serial}", -1);
	s->fname = fname_ref;
	s->fadd = fadd_ref;
	s->allow = a_ref;
	s->disallow = d_ref;
	s->disallow2 = d2_ref;
	s->zfname = strdup(zfname);
	if (!s->zfname) return luaL_error(L, "out of memory copying save filename");

	return 1;
}

#define TE4_SERIAL_MAX_GEN ((uint64_t)9007199254740991ULL) /* 2^53 - 1 */

static int serial_begin_archive(lua_State *L)
{
	uint64_t gen = 0;
	if (main_save && main_save->lock_iqueue) {
		SDL_LockMutex(main_save->lock_iqueue);
		if (main_save->next_archive_gen >= TE4_SERIAL_MAX_GEN) {
			main_save->next_archive_gen = 0;
		}
		gen = ++main_save->next_archive_gen;
		main_save->current_archive_gen = gen;
		SDL_UnlockMutex(main_save->lock_iqueue);
	}
	lua_pushnumber(L, (lua_Number)gen);
	return 1;
}

static int serial_end_archive(lua_State *L)
{
	(void)L;
	if (main_save && main_save->lock_iqueue) {
		SDL_LockMutex(main_save->lock_iqueue);
		main_save->current_archive_gen = 0;
		SDL_UnlockMutex(main_save->lock_iqueue);
	}
	return 0;
}

static bool unlink_matching_nodes(
	save_queue **head_ptr, save_queue **tail_ptr,
	save_queue **removed_head, save_queue **removed_tail,
	bool has_zfname, const char *zfname,
	bool has_gen, uint64_t gen)
{
	bool removed = FALSE;
	save_queue *prev = NULL;
	save_queue *cur = *head_ptr;
	while (cur) {
		save_queue *next = cur->next;
		bool match = (!has_zfname || (cur->zfname && strcmp(cur->zfname, zfname) == 0))
			&& (!has_gen || cur->archive_gen == gen);
		if (match) {
			if (prev) prev->next = next;
			else *head_ptr = next;
			if (*tail_ptr == cur) *tail_ptr = prev;
			cur->next = NULL;
			if (!(*removed_tail)) *removed_head = cur;
			else (*removed_tail)->next = cur;
			*removed_tail = cur;
			removed = TRUE;
		} else {
			prev = cur;
		}
		cur = next;
	}
	return removed;
}

static int serial_abort_save(lua_State *L)
{
	const char *zfname = NULL;
	bool has_zfname = FALSE;
	uint64_t gen = 0;
	bool has_gen = FALSE;

	if (!lua_isnoneornil(L, 1)) {
		zfname = luaL_checkstring(L, 1);
		has_zfname = TRUE;
	}
	if (!lua_isnoneornil(L, 2)) {
		lua_Number n = luaL_checknumber(L, 2);
		if (!isfinite(n) || n < 1.0 || n >= 9007199254740992.0 || floor(n) != n) {
			return luaL_argerror(L, 2, "invalid archive generation token");
		}
		gen = (uint64_t)n;
		has_gen = TRUE;
	}
	if (!has_zfname && !has_gen) {
		return luaL_error(L, "abortSave requires a save filename or archive generation token");
	}

	save_queue *removed_head = NULL;
	save_queue *removed_tail = NULL;
	bool matched_worker = FALSE;
	bool had_removed = FALSE;

	if (main_save && main_save->lock_iqueue) {
		SDL_LockMutex(main_save->lock_iqueue);
		if (unlink_matching_nodes(&main_save->staging_head, &main_save->staging_tail,
				&removed_head, &removed_tail, has_zfname, zfname, has_gen, gen)) {
			had_removed = TRUE;
		}
		if (unlink_matching_nodes(&main_save->ready_head, &main_save->ready_tail,
				&removed_head, &removed_tail, has_zfname, zfname, has_gen, gen)) {
			had_removed = TRUE;
		}
		if (main_save->worker_zipname != NULL &&
			(!has_zfname || strcmp(main_save->worker_zipname, zfname) == 0) &&
			(!has_gen || main_save->worker_gen == gen)) {
			/* Worker thread exclusively owns the active zipFile*; signal it to abort and discard .tmp. */
			main_save->worker_abort = TRUE;
			matched_worker = TRUE;
		}
		SDL_UnlockMutex(main_save->lock_iqueue);
	}

	while (removed_head) {
		save_queue *next = removed_head->next;
		free(removed_head->payload);
		free(removed_head->zfname);
		free(removed_head->filename);
		free(removed_head);
		removed_head = next;
	}

	lua_pushboolean(L, had_removed || matched_worker);
	return 1;
}

static int serial_free(lua_State *L)
{
	serial_type *s = (serial_type*)auxiliar_checkclass(L, "core{serial}", 1);
	free(s->zfname);
	s->zfname = NULL;
	free(s->buf);
	s->buf = NULL;
	luaL_unref(L, LUA_REGISTRYINDEX, s->fname);
	luaL_unref(L, LUA_REGISTRYINDEX, s->fadd);
	luaL_unref(L, LUA_REGISTRYINDEX, s->allow);
	luaL_unref(L, LUA_REGISTRYINDEX, s->disallow);
	luaL_unref(L, LUA_REGISTRYINDEX, s->disallow2);
	s->fname = s->fadd = s->allow = s->disallow = s->disallow2 = LUA_NOREF;
	lua_pushnumber(L, 1);
	return 1;
}

static char *get_name_copy(lua_State *L, serial_type *s, int idx)
{
	char *copy = NULL;
	lua_rawgeti(L, LUA_REGISTRYINDEX, s->fname);
	lua_pushvalue(L, idx - 1);
	lua_call(L, 1, 1);
	const char *name = lua_tostring(L, -1);
	if (name) copy = strdup(name);
	lua_pop(L, 1);
	if (!copy) luaL_error(L, "save object has no filename or memory is exhausted");
	return copy;
}

static void add_process(lua_State *L, serial_type *s, int idx)
{
	lua_rawgeti(L, LUA_REGISTRYINDEX, s->fadd);
	lua_pushvalue(L, idx - 1);
	lua_call(L, 1, 0);
}

static void writeTblFixed(serial_type *s, const char *data, long len) {
	long required;
	long newlen;
	char *newbuf;
	if (s->buffer_failed) return;
	if (len < 0 || s->bufpos > LONG_MAX - len) { s->buffer_failed = 1; return; }
	required = s->bufpos + len;
	if (required >= s->buflen) {
		newlen = s->buflen;
		while (required >= newlen) {
			if (newlen > LONG_MAX / 2) { s->buffer_failed = 1; return; }
			newlen *= 2;
		}
		newbuf = realloc(s->buf, (size_t)newlen);
		if (!newbuf) { s->buffer_failed = 1; return; }
		s->buf = newbuf;
		s->buflen = newlen;
	}
	memcpy(s->buf + s->bufpos, data, len);
	s->bufpos += len;
}
#define writeTbl(s, data) { writeTblFixed(s, data, strlen(data)); }

static void tbl_dump_string(serial_type *s, const char *str, size_t l)
{
	while (l--) {
		switch (*str) {
		case '"': case '\\': case '\n': {
			writeTblFixed(s, "\\", 1);
			writeTblFixed(s, str, 1);
			break;
		}
		case '\r': {
			writeTblFixed(s, "\\r", 2);
			break;
		}
		case '\0': {
			writeTblFixed(s, "\\000", 4);
			break;
		}
		default: {
			writeTblFixed(s, str, 1);
			break;
		}
		}
		str++;
	}
}

static int tbl_dump_function(lua_State *L, const void* p, size_t sz, void* ud)
{
	serial_type *s = (serial_type*)ud;
//	fwrite(p, sz, 1, stdout);
//	zipWriteInFileInZip(s->zf, p, sz);
	tbl_dump_string(s, p, sz);
	return 0;
}

static bool serial_type_supported(int t)
{
	return (t == LUA_TBOOLEAN) || (t == LUA_TNUMBER) || (t == LUA_TSTRING) || (t == LUA_TFUNCTION) || (t == LUA_TTABLE);
}

static bool tbl_basic_serialize(lua_State *L, serial_type *s, int type, int idx)
{
	if (s->buffer_failed || s->cycle_or_depth_failed) return FALSE;
	int abs_idx = (idx < 0) ? (lua_gettop(L) + idx + 1) : idx;

	if (type == LUA_TBOOLEAN) {
		if (lua_toboolean(L, abs_idx)) { writeTblFixed(s, "true", 4); }
		else { writeTblFixed(s, "false", 5); }
		return TRUE;
	} else if (type == LUA_TNUMBER) {
		lua_Number num = lua_tonumber(L, abs_idx);
		if (isnan(num)) {
			writeTblFixed(s, "(0/0)", 5);
		} else if (isinf(num)) {
			if (num > 0) writeTblFixed(s, "(1/0)", 5);
			else writeTblFixed(s, "(-1/0)", 6);
		} else {
			char numbuf[64];
			int nlen = snprintf(numbuf, sizeof(numbuf), "%.17g", (double)num);
			if (nlen > 0 && nlen < (int)sizeof(numbuf)) {
				for (int i = 0; i < nlen; i++) {
					if (numbuf[i] == ',') numbuf[i] = '.';
				}
				writeTblFixed(s, numbuf, nlen);
			} else {
				s->buffer_failed = 1;
				return FALSE;
			}
		}
		return TRUE;
	} else if (type == LUA_TSTRING) {
		size_t len;
		const char *str = lua_tolstring(L, abs_idx, &len);
		writeTblFixed(s, "\"", 1);
		tbl_dump_string(s, str, len);
		writeTblFixed(s, "\"", 1);
		return TRUE;
	} else if (type == LUA_TFUNCTION) {
		long saved_pos = s->bufpos;
		lua_pushvalue(L, abs_idx);
		writeTblFixed(s, "loadstring(\"", 12);
		int dump_rc = lua_dump(L, tbl_dump_function, s);
		lua_pop(L, 1);
		if (dump_rc != 0) {
			s->bufpos = saved_pos;
			printf("*WARNING* cannot serialize C/fast function\n");
			return FALSE;
		}
		writeTblFixed(s, "\")", 2);
		return TRUE;
	} else if (type == LUA_TTABLE) {
		lua_pushlstring(L, "__CLASSNAME", 11);
		lua_rawget(L, abs_idx);
		// This is an object, register for saving later
		if (!lua_isnil(L, -1))
		{
			char *name;
			lua_pop(L, 1);
			lua_pushvalue(L, abs_idx);
			name = get_name_copy(L, s, -1);
			writeTblFixed(s, "loadObject('", 12);
			writeTbl(s, name);
			writeTblFixed(s, "')", 2);
			free(name);
			add_process(L, s, -1);
			lua_pop(L, 1);
			return TRUE;
		}
		// This is just a table, save it
		else
		{
			lua_pop(L, 1);
			const void *tptr = lua_topointer(L, abs_idx);
			for (int i = 0; i < s->table_depth; i++) {
				if (s->table_stack[i] == tptr) {
					s->cycle_or_depth_failed = 1;
					return FALSE;
				}
			}
			if (s->table_depth >= TE4_SERIAL_MAX_TABLE_DEPTH) {
				s->cycle_or_depth_failed = 1;
				return FALSE;
			}
			s->table_stack[s->table_depth++] = tptr;

			int ktype, etype;

			writeTblFixed(s, "{", 1);
			/* table is in the stack at index 'abs_idx' */
			lua_pushnil(L);  /* first key */

			while (lua_next(L, abs_idx) != 0)
			{
				ktype = lua_type(L, -2);
				etype = lua_type(L, -1);

				// Only save allowed types (and skip NaN keys)
				if (serial_type_supported(ktype) && serial_type_supported(etype) &&
					!(ktype == LUA_TNUMBER && isnan(lua_tonumber(L, -2))))
				{
					long entry_pos = s->bufpos;
					writeTblFixed(s, "[", 1);
					if (tbl_basic_serialize(L, s, ktype, -2)) {
						writeTblFixed(s, "]=", 2);
						if (!tbl_basic_serialize(L, s, etype, -1)) {
							if (s->buffer_failed || s->cycle_or_depth_failed) {
								lua_pop(L, 2);
								s->table_depth--;
								return FALSE;
							}
							writeTblFixed(s, "nil", 3);
						}
						writeTblFixed(s, ",\n", 2);
					} else {
						if (s->buffer_failed || s->cycle_or_depth_failed) {
							lua_pop(L, 2);
							s->table_depth--;
							return FALSE;
						}
						s->bufpos = entry_pos;
					}
				}

				/* removes 'value'; keeps 'key' for next iteration */
				lua_pop(L, 1);
			}
			s->table_depth--;
			writeTblFixed(s, "}\n", 2);
			return TRUE;
		}
	} else {
		printf("*WARNING* can not save value of type %s\n", lua_typename(L, type));
		return FALSE;
	}
}

static int serial_tozip(lua_State *L)
{
	serial_type *s = (serial_type*)auxiliar_checkclass(L, "core{serial}", 1);

	int ktype, etype;
	bool skip;

	/* Allows & disallows */
	lua_rawgeti(L, LUA_REGISTRYINDEX, s->allow);     // -5
	int allow_idx = lua_gettop(L);
	lua_rawgeti(L, LUA_REGISTRYINDEX, s->disallow);  // -4
	int disallow_idx = lua_gettop(L);
	lua_rawgeti(L, LUA_REGISTRYINDEX, s->disallow2); // -3
	int disallow2_idx = lua_gettop(L);

	/* table is in the stack at index 't' */
	lua_pushvalue(L, 2);  /* table */
	int tbl_idx = lua_gettop(L);
	lua_pushnil(L);  /* first key */

	char *filename = get_name_copy(L, s, -2);

	/* Init the buffer */
	s->buf = malloc(2 * 1024);
	s->buflen = 2 * 1024;
	s->bufpos = 0;
	s->buffer_failed = s->buf == NULL;
	s->cycle_or_depth_failed = 0;
	s->table_depth = 0;

	writeTblFixed(s, te4_serial_format_header(),
		(long)te4_serial_format_header_length());
	writeTblFixed(s, "d={}\n", 5);
	writeTblFixed(s, "setLoaded('", 11);
	writeTbl(s, filename);
	writeTblFixed(s, "', d)\n", 6);

	/* Emit __CLASSNAME first (when it is a string) so cyclic child loads always
	 * see the parent's class boundary before any subtables or child references
	 * are traversed. */
	bool emitted_classname = FALSE;
	lua_pushlstring(L, "__CLASSNAME", 11);
	lua_pushvalue(L, -1);
	lua_rawget(L, tbl_idx);
	if (lua_type(L, -1) == LUA_TSTRING)
	{
		skip = FALSE;
		if (s->allow != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, allow_idx);
			skip = lua_isnil(L, -1); lua_pop(L, 1);
		}
		else if (s->disallow != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, disallow_idx);
			skip = !lua_isnil(L, -1); lua_pop(L, 1);
		}
		if (s->disallow2 != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, disallow2_idx);
			if (!lua_isnil(L, -1)) skip = TRUE;
			lua_pop(L, 1);
		}
		if (!skip)
		{
			writeTblFixed(s, "d[", 2);
			tbl_basic_serialize(L, s, LUA_TSTRING, -2);
			writeTblFixed(s, "]=", 2);
			tbl_basic_serialize(L, s, LUA_TSTRING, -1);
			writeTblFixed(s, "\n", 1);
		}
		emitted_classname = TRUE;
	}
	lua_pop(L, 2);

	while (lua_next(L, tbl_idx) != 0)
	{
		skip = FALSE;
		ktype = lua_type(L, -2);
		etype = lua_type(L, -1);

		if (emitted_classname && ktype == LUA_TSTRING)
		{
			size_t klen = 0;
			const char *kstr = lua_tolstring(L, -2, &klen);
			if (klen == 11 && memcmp(kstr, "__CLASSNAME", 11) == 0)
			{
				lua_pop(L, 1);
				continue;
			}
		}

		if (s->allow != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, allow_idx);
			skip = lua_isnil(L, -1); lua_pop(L, 1);
		}
		else if (s->disallow != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, disallow_idx);
			skip = !lua_isnil(L, -1); lua_pop(L, 1);
		}
		if (s->disallow2 != LUA_REFNIL)
		{
			lua_pushvalue(L, -2); lua_rawget(L, disallow2_idx);
			if (!lua_isnil(L, -1)) skip = TRUE;
			lua_pop(L, 1);
		}

		if (!skip)
		{
			if (!serial_type_supported(ktype) || !serial_type_supported(etype) ||
				(ktype == LUA_TNUMBER && isnan(lua_tonumber(L, -2))))
			{
				printf("*WARNING* skipping unsupported top-level save field (key=%s, val=%s)\n",
					lua_typename(L, ktype), lua_typename(L, etype));
			}
			else
			{
				long entry_pos = s->bufpos;
				writeTblFixed(s, "d[", 2);
				if (tbl_basic_serialize(L, s, ktype, -2)) {
					writeTblFixed(s, "]=", 2);
					if (!tbl_basic_serialize(L, s, etype, -1)) {
						if (s->buffer_failed || s->cycle_or_depth_failed) {
							lua_pop(L, 2);
							break;
						}
						writeTblFixed(s, "nil", 3);
					}
					writeTblFixed(s, "\n", 1);
				} else {
					if (s->buffer_failed || s->cycle_or_depth_failed) {
						lua_pop(L, 2);
						break;
					}
					s->bufpos = entry_pos;
				}
			}
		}

		/* removes 'value'; keeps 'key' for next iteration */
		lua_pop(L, 1);
	}
	writeTblFixed(s, "\nreturn d", 9);
	if (s->cycle_or_depth_failed) {
		free(s->buf);
		s->buf = NULL;
		free(filename);
		return luaL_error(L, "cyclic or overly deep plain table while serializing save data");
	}
	if (s->buffer_failed) {
		free(s->buf);
		s->buf = NULL;
		free(filename);
		return luaL_error(L, "out of memory while serializing save data");
	}

	if (!push_save(s->zfname, filename, s->buf, s->bufpos)) {
		free(s->buf);
		s->buf = NULL;
		free(filename);
		return luaL_error(L, "out of memory queueing serialized save data");
	}
	s->buf = NULL;
	free(filename);

	lua_pushboolean(L, TRUE);
	return 1;
}

static int serial_order_realsave(lua_State *L)
{
	(void)L;
	bool has_work = FALSE;
	if (main_save && main_save->lock_iqueue) {
		SDL_LockMutex(main_save->lock_iqueue);
		if (main_save->staging_head != NULL) {
			if (!main_save->ready_tail) {
				main_save->ready_head = main_save->staging_head;
			} else {
				main_save->ready_tail->next = main_save->staging_head;
			}
			main_save->ready_tail = main_save->staging_tail;
			main_save->staging_head = NULL;
			main_save->staging_tail = NULL;
			has_work = TRUE;
		}
		SDL_UnlockMutex(main_save->lock_iqueue);
	}
	if (has_work) {
#ifdef __EMSCRIPTEN__
		/* Unmodified callers still get an inline MEMFS write. */
		if (!lua_isboolean(L, 1) || !lua_toboolean(L, 1)) drain_save_queue(0);
#else
		SDL_SignalSemaphore(main_save->wait_iqueue);
#endif
	}
	return 0;
}

static int serial_vm_format(lua_State *L)
{
	lua_createtable(L, 0, 5);
	lua_pushinteger(L, 2);
	lua_setfield(L, -2, "format");
	lua_pushstring(L, te4_lua_vm_name());
	lua_setfield(L, -2, "vm");
	lua_pushstring(L, te4_lua_vm_version());
	lua_setfield(L, -2, "version");
	lua_pushboolean(L, te4_lua_is_gc64(L));
	lua_setfield(L, -2, "gc64");
	lua_pushstring(L, te4_lua_upstream_commit());
	lua_setfield(L, -2, "upstream");
	return 1;
}

static int serial_header(lua_State *L)
{
	lua_pushlstring(L, te4_serial_format_header(),
		te4_serial_format_header_length());
	return 1;
}

static int serial_check_format(lua_State *L)
{
	size_t length;
	const char *data = luaL_checklstring(L, 1, &length);
	const char *code;
	const char *message;
	te4_serial_format_result result = te4_serial_format_validate(data, length,
		&code, &message);
	if (result == TE4_SERIAL_FORMAT_OK) {
		lua_pushboolean(L, TRUE);
		return 1;
	}
	lua_pushnil(L);
	lua_pushstring(L, code);
	lua_pushstring(L, message);
	return 3;
}

static int serial_load_error(lua_State *L, const char *message,
	const char *code)
{
	lua_pushnil(L);
	lua_pushstring(L, message);
	lua_pushstring(L, code);
	return 3;
}

static int serial_load_file(lua_State *L)
{
	const char *pathname = luaL_checkstring(L, 1);
	PHYSFS_File *file;
	PHYSFS_sint64 file_length;
	PHYSFS_sint64 read_length;
	char *data;
	const char *code;
	const char *message;
	te4_serial_format_result format_result;
	int load_result;

	file = PHYSFS_openRead(pathname);
	if (!file) {
		const char *reason = PHYSFS_getLastError();
		lua_pushfstring(L, "cannot open %s: %s", pathname,
			reason ? reason : "unknown PhysFS error");
		return serial_load_error(L, lua_tostring(L, -1), "open_error");
	}
	file_length = PHYSFS_fileLength(file);
	if (file_length < 0 || file_length > 128 * 1024 * 1024) {
		PHYSFS_close(file);
		return serial_load_error(L, "serialized file has an invalid size",
			"read_error");
	}
	data = (char *)malloc((size_t)file_length + 1);
	if (!data) {
		PHYSFS_close(file);
		return luaL_error(L, "out of memory reading %s", pathname);
	}
	read_length = PHYSFS_read(file, data, 1, (PHYSFS_uint32)file_length);
	PHYSFS_close(file);
	if (read_length != file_length) {
		free(data);
		return serial_load_error(L, "could not read the complete serialized file",
			"read_error");
	}
	data[file_length] = '\0';
	format_result = te4_serial_format_validate(data, (size_t)file_length,
		&code, &message);
	if (format_result != TE4_SERIAL_FORMAT_OK) {
		free(data);
		return serial_load_error(L, message, code);
	}
	load_result = luaL_loadbuffer(L, data, (size_t)file_length, pathname);
	free(data);
	if (load_result != 0) {
		if (!lua_isstring(L, -1)) {
			lua_pop(L, 1);
			lua_pushliteral(L, "serialized file could not be compiled");
		}
		lua_pushnil(L);
		lua_insert(L, -2);
		lua_pushliteral(L, "compile_error");
		return 3;
	}
	return 1;
}


#ifdef __EMSCRIPTEN__
static int browser_save_state(lua_State *L)
{
	EM_ASM({ Module['onSaveState']($0, $1); }, lua_toboolean(L, 1), lua_toboolean(L, 2));
	return 0;
}

static int browser_save_failed(lua_State *L)
{
	(void)L;
	emscripten_pause_main_loop();
	EM_ASM({ Module['onSaveError'](); });
	return 0;
}
#endif

static const struct luaL_Reg seriallib[] =
{
#ifdef __EMSCRIPTEN__
	{"saveState", browser_save_state},
	{"saveFailed", browser_save_failed},
#endif

	{"new", serial_new},
	{"beginArchive", serial_begin_archive},
	{"endArchive", serial_end_archive},
	{"abortSave", serial_abort_save},
	{"threadSave", serial_order_realsave},
	{"popSaveReturn", pop_save_return},
	{"waitSaveReturn", wait_save_return},
	{"vmFormat", serial_vm_format},
	{"header", serial_header},
	{"checkFormat", serial_check_format},
	{"loadFile", serial_load_file},
	{NULL, NULL},
};

static const struct luaL_Reg serial_reg[] =
{
	{"__gc", serial_free},
	{"toZip", serial_tozip},
	{NULL, NULL},
};

int luaopen_serial(lua_State *L)
{
	auxiliar_newclass(L, "core{serial}", serial_reg);
	luaL_openlib(L, "core.serial", seriallib, 0);
	lua_pop(L, 1);

	create_save_thread();

	return 1;
}
