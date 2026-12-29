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
#include <stdint.h>
#include <stdlib.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lua_runtime.h"
#include "lua_externs.h"
#include "core_lua.h"
#include "auxiliar.h"
#include "types.h"
#include "particles.h"
#include "particle_snapshot_scratch.h"
#include "script.h"
#include <math.h>
#include "SFMT.h"
#include "tSDL.h"
#include "main.h"
#include "useshader.h"
#include "physfs.h"
#include "physfsrwops.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/compat/legacy_texture_draw.h"

static inline int particle_rng(int x, int y)
{
	if (y <= x) return x;
	uint64_t span = (uint64_t)((int64_t)y - (int64_t)x) + 1ULL;
	uint64_t off;
	if (span >= 0x100000000ULL) {
		off = (uint64_t)gen_rand32();
	} else {
		off = (uint64_t)rand_div((uint32_t)span);
	}
	return (int)((int64_t)x + (int64_t)off);
}
#define rng(x, y) particle_rng((x), (y))

static int particle_lua_to_int_clamped(lua_State *L, int idx, int def, int min_v, int max_v)
{
	if (!lua_isnumber(L, idx)) return def;
	double d = (double)lua_tonumber(L, idx);
	if (!isfinite(d)) return def;
	if (d < (double)min_v) return min_v;
	if (d > (double)max_v) return max_v;
	return (int)d;
}

static const char *particle_lua_err_str(lua_State *L, int idx)
{
	if (lua_type(L, idx) == LUA_TSTRING) {
		const char *s = lua_tostring(L, idx);
		return s ? s : "(empty error)";
	}
	return lua_typename(L, lua_type(L, idx));
}

#define PARTICLE_ETERNAL 999999
#define PARTICLES_PER_ARRAY 1000
#define ENGINE_POINTS 0
#define ENGINE_LINES 1
#define BLEND_NORMAL 0
#define BLEND_SHINY 1
#define BLEND_ADDITIVE 2
#define BLEND_MIXED 3

int MAX_THREADS = 1;
extern int nb_cpus;
static particle_thread *threads = NULL;
static int nb_threads = 0;
static int cur_thread = 0;
static lua_fbo *main_fbo = NULL;
static int main_fbo_ref = LUA_NOREF;
static particle_draw_last *pdls_head = NULL;
extern bool exit_engine;
void thread_add(particles_type *ps);

/********************************************
 ** Panic handling
 ********************************************/
static int particles_lua_panic_handler(lua_State *L)
{
	const char *msg = particle_lua_err_str(L, -1);
	fprintf(stderr, "FATAL: Particle thread Lua panic: %s\n", msg);
	return 0;
}
/********************************************/

static void getinitfield(lua_State *L, const char *key, int *min, int *max)
{
	*min = 0;
	*max = 0;
	if (!lua_istable(L, -1)) return;

	lua_pushstring(L, key);
	lua_gettable(L, -2);

	if (lua_istable(L, -1))
	{
		lua_pushnumber(L, 1);
		lua_gettable(L, -2);
		*min = particle_lua_to_int_clamped(L, -1, 0, INT_MIN, INT_MAX);
		lua_pop(L, 1);

		lua_pushnumber(L, 2);
		lua_gettable(L, -2);
		*max = particle_lua_to_int_clamped(L, -1, 0, INT_MIN, INT_MAX);
		lua_pop(L, 1);
	}

	lua_pop(L, 1);
}

static void getparticulefield(lua_State *L, const char *k, float *v)
{
	*v = 0.0f;
	if (!lua_istable(L, -1)) return;

	lua_pushstring(L, k);
	lua_gettable(L, -2);
	if (lua_isnumber(L, -1)) {
		double d = (double)lua_tonumber(L, -1);
		if (isfinite(d)) *v = (float)d;
	}
	lua_pop(L, 1);
}

static int particles_flush_last(lua_State *L)
{
	while (pdls_head) {
		particle_draw_last *pdl = pdls_head;
		pdls_head = pdls_head->next;
		if (pdl->registry_ref != LUA_NOREF)
			luaL_unref(L, LUA_REGISTRYINDEX, pdl->registry_ref);
		free(pdl);
	}
	return 0;
}

static int particles_main_fbo(lua_State *L)
{
	lua_fbo *fbo = NULL;

	/* Validate the replacement before dropping the old registry owner.  A Lua
	 * type error must leave the existing main-FBO pointer/ref pair intact. */
	if (!lua_isnil(L, 1))
		fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	while (pdls_head) {
		particle_draw_last *pdl = pdls_head;
		pdls_head = pdls_head->next;
		if (pdl->registry_ref != LUA_NOREF)
			luaL_unref(L, LUA_REGISTRYINDEX, pdl->registry_ref);
		free(pdl);
	}
	if (main_fbo_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, main_fbo_ref);
		main_fbo_ref = LUA_NOREF;
	}

	if (lua_isnil(L, 1)) {
		main_fbo = NULL;
		return 0;
	}

	main_fbo = fbo;
	lua_pushvalue(L, 1);
	main_fbo_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	return 0;
}

static void particles_retain_lua_resources(lua_State *L,
	particles_type *ps,
	int texture_index,
	int shader_index)
{
	ps->texture_ref = LUA_NOREF;
	ps->shader_ref = LUA_NOREF;
	ps->sub_ref = LUA_NOREF;
	lua_pushvalue(L, texture_index);
	ps->texture_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	if (ps->shader) {
		lua_pushvalue(L, shader_index);
		ps->shader_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	}
}

#ifdef __EMSCRIPTEN__
static void particles_sync_cheat_cache(lua_State *L);
#endif

// Runs into main thread
static int particles_new(lua_State *L)
{
	const char *name_def = luaL_checkstring(L, 1);
	const char *args = luaL_checkstring(L, 2);
	// float zoom = luaL_checknumber(L, 3);
	luaL_checknumber(L, 4);
	int density = particle_lua_to_int_clamped(L, 4, 100, 0, 10000);
	GLuint *texture = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 5);
	shader_type *s = NULL;
	if (lua_isuserdata(L, 6)) s = (shader_type*)lua_touserdata(L, 6);
	bool fboalter = lua_toboolean(L, 7);

	particles_type *ps = (particles_type*)lua_newuserdata(L, sizeof(particles_type));
	memset(ps, 0, sizeof(particles_type));
	ps->texture_ref = LUA_NOREF;
	ps->shader_ref = LUA_NOREF;
	ps->sub_ref = LUA_NOREF;
	ps->zoom = 1.0f;
	auxiliar_setclass(L, "core{particles}", -1);

	ps->lock = SDL_CreateMutex();
	if (!ps->lock) {
		return luaL_error(L, "Unable to create particle mutex");
	}
	ps->name_def = strdup(name_def);
	ps->args = strdup(args);
	if (!ps->name_def || !ps->args) {
		free(ps->name_def); ps->name_def = NULL;
		free(ps->args); ps->args = NULL;
		SDL_DestroyMutex(ps->lock); ps->lock = NULL;
		return luaL_error(L, "Out of memory allocating particle strings");
	}
	ps->density = density;
	ps->alive = TRUE;
	ps->i_want_to_die = FALSE;
	ps->l = NULL;
	ps->owner_pt = NULL;
	ps->texcoords = NULL;
	ps->vertices = NULL;
	ps->colors = NULL;
	ps->particles = NULL;
	ps->init = FALSE;
	ps->texture = *texture;
	ps->shader = s;
	particles_retain_lua_resources(L, ps, 5, 6);
	ps->fboalter = fboalter;
	ps->sub = NULL;
	ps->recompile = FALSE;
#ifdef __EMSCRIPTEN__
	particles_sync_cheat_cache(L);
#endif

	thread_add(ps);
	return 1;
}

static int particles_set_sub(lua_State *L) 
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	particles_type *subps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 2);
	particles_type *cursor = subps;
	int new_ref;
	int old_ref;
	unsigned int depth = 0;

	while (cursor && depth++ < 1024u) {
		if (cursor == ps)
			return luaL_error(L, "Particle sub-emitter cycle is not supported");
		cursor = cursor->sub;
	}
	if (cursor)
		return luaL_error(L, "Particle sub-emitter chain is invalid");
	lua_pushvalue(L, 2);
	new_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	old_ref = ps->sub_ref;
	ps->sub = subps;
	ps->sub_ref = new_ref;
	if (old_ref != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, old_ref);

	return 0;
}

/* All slot and mask accesses share ps->lock. Only scan nonzero words. */
static inline int particle_first_bit(uint64_t word)
{
#if defined(__GNUC__) || defined(__clang__)
	return __builtin_ctzll(word);
#else
	int bit = 0;
	while (!(word & 1)) { word >>= 1; ++bit; }
	return bit;
#endif
}

static int particle_next_free(const particles_type *ps, int start)
{
	if (start >= ps->nb) return ps->nb;
	uint64_t mask = UINT64_MAX << (start & 63);
	for (int w = start >> 6; w < ps->alive_words; ++w) {
		uint64_t slots = mask & ~(ps->alive_bits[w] | ps->negative_bits[w]);
		if (slots) return w * 64 + particle_first_bit(slots);
		mask = UINT64_MAX;
	}
	return ps->nb;
}

/* The caller has verified that the old life is zero. */
static void particle_install(particles_type *ps, int i, const particle_type *value)
{
	ps->particles[i] = *value;
	uint64_t bit = UINT64_C(1) << (i & 63);
	if (value->life > 0) ps->alive_bits[i >> 6] |= bit;
	if (value->life < 0) ps->negative_bits[i >> 6] |= bit;
}

static void particle_slots_free(particles_type *ps)
{
	free(ps->particles);
	free(ps->alive_bits);
	ps->particles = NULL;
	ps->alive_bits = ps->negative_bits = NULL;
	ps->alive_words = 0;
}

static void do_shift(particles_type *ps, float sx, float sy) {
	if (!ps || !ps->lock) return;
	SDL_LockMutex(ps->lock);

	if (ps->init && ps->alive && ps->particles) {
		for (int w = 0; w < ps->alive_words; ++w)
		{
			for (uint64_t word = ps->alive_bits[w]; word; word &= word - 1)
			{
				int slot = w * 64 + particle_first_bit(word);
				particle_type *p = &ps->particles[slot];
				p->x += sx;
				p->ox += sx;
				p->y += sy;
				p->oy += sy;
			}
		}

		ps->recompile = TRUE;
	}

	SDL_UnlockMutex(ps->lock);

	if (ps->sub) do_shift(ps->sub, sx, sy);
}

// Runs into main thread
static int particles_shift(lua_State *L)
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	if (!ps->lock) return 0;
	SDL_LockMutex(ps->lock);
	float zoom = ps->zoom;
	SDL_UnlockMutex(ps->lock);
	if (!isfinite(zoom) || zoom == 0.0f) zoom = 1.0f;
	float sx = (float)lua_tonumber(L, 2) / zoom;
	float sy = (float)lua_tonumber(L, 3) / zoom;
	if (!sx && !sy) return 0;

	do_shift(ps, sx, sy);

	return 0;
}

// Runs into main thread.
// Strict lock order everywhere: pt->lock (outer) -> ps->lock (inner).
static int particles_free(lua_State *L)
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	particle_thread *owner_pt = ps->owner_pt;
	int texture_ref = ps->texture_ref;
	int shader_ref = ps->shader_ref;
	int sub_ref = ps->sub_ref;

	if (threads && owner_pt && owner_pt->lock) SDL_LockMutex(owner_pt->lock);
	plist *l = ps->l;
	SDL_Mutex *ps_lock = ps->lock;
	if (ps_lock) SDL_LockMutex(ps_lock);

	ps->alive = FALSE;
	ps->init = FALSE;
	ps->nb = 0;
	ps->batch_nb = 0;
	if (l) l->ps = NULL;
	ps->l = NULL;
	ps->owner_pt = NULL;
	ps->lock = NULL;

	if (ps->texcoords) { free(ps->texcoords); ps->texcoords = NULL; }
	if (ps->vertices) { free(ps->vertices); ps->vertices = NULL; }
	if (ps->colors) { free(ps->colors); ps->colors = NULL; }
	particle_slots_free(ps);
	if (ps->name_def) { free(ps->name_def); ps->name_def = NULL; }
	if (ps->args) { free(ps->args); ps->args = NULL; }
	ps->texture_ref = LUA_NOREF;
	ps->shader_ref = LUA_NOREF;
	ps->sub_ref = LUA_NOREF;
	ps->texture = 0;
	ps->shader = NULL;
	ps->sub = NULL;

	if (ps_lock) {
		SDL_UnlockMutex(ps_lock);
		SDL_DestroyMutex(ps_lock);
	}
	if (threads && owner_pt && owner_pt->lock) SDL_UnlockMutex(owner_pt->lock);
	/* Releasing a sub emitter can invoke its __gc and acquire the same worker
	 * list mutex, so registry ownership is dropped only after unlocking. */
	if (texture_ref != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, texture_ref);
	if (shader_ref != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, shader_ref);
	if (sub_ref != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, sub_ref);

	lua_pushnumber(L, 1);
	return 1;
}

// Runs into main thread
static int particles_is_alive(lua_State *L)
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	bool alive = FALSE;
	if (ps->lock) {
		SDL_LockMutex(ps->lock);
		alive = ps->alive;
		SDL_UnlockMutex(ps->lock);
	}
	lua_pushboolean(L, alive);
	return 1;
}

// Runs into main thread
static int particles_die(lua_State *L)
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	if (ps->lock) {
		SDL_LockMutex(ps->lock);
		ps->i_want_to_die = TRUE;
		SDL_UnlockMutex(ps->lock);
	} else {
		ps->i_want_to_die = TRUE;
	}
	return 1;
}

// Runs into particles thread (or main thread recompile with last=TRUE)
static void particles_update(particles_type *ps, bool last, bool no_update)
{
	bool alive = FALSE;
	float zoom = 1;
	int vert_idx = 0, col_idx = 0;
	float i, j;
	float a;
	float lx, ly, lsize;

	if (!ps || !ps->lock) return;

	SDL_LockMutex(ps->lock);
	if (!ps->init || !ps->particles || !ps->vertices || !ps->colors || !ps->texcoords || ps->nb <= 0) {
		SDL_UnlockMutex(ps->lock);
		return;
	}

	ps->recompile = FALSE;

	GLfloat *vertices = ps->vertices;
	GLfloat *colors = ps->colors;
	GLshort *texcoords = ps->texcoords;

	if (!no_update) ps->rotate += ps->rotate_v;

	for (int w = 0; w < ps->alive_words; ++w)
	{
		for (uint64_t word = ps->alive_bits[w]; word; word &= word - 1)
		{
			int slot = w * 64 + particle_first_bit(word);
			particle_type *p = &ps->particles[slot];
			if (!no_update) {
				alive = TRUE;

				/* Still integrate and draw the final tick, including trail heads. */
				if (p->life != PARTICLE_ETERNAL && --p->life == 0)
					ps->alive_bits[w] &= ~(UINT64_C(1) << (slot & 63));

				p->ox = p->x;
				p->oy = p->y;

				p->x += p->xv;
				p->y += p->yv;

				if (p->vel)
				{
					p->x += cos(p->dir) * p->vel;
					p->y += sin(p->dir) * p->vel;
				}

				p->dir += p->dirv;
				p->vel += p->velv;
				p->r += p->rv;
				p->g += p->gv;
				p->b += p->bv;
				p->a += p->av;
				p->size += p->sizev;

				p->xv += p->xa;
				p->yv += p->ya;
				p->dirv += p->dira;
				p->velv += p->vela;
				p->rv += p->ra;
				p->gv += p->ga;
				p->bv += p->ba;
				p->av += p->aa;
				p->sizev += p->sizea;
			}

			if (last)
			{
				if (ps->engine == ENGINE_LINES) {
					if (p->trail < 0 || p->trail >= ps->nb) continue;
					lx = ps->particles[p->trail].x;
					ly = ps->particles[p->trail].y;
					lsize = ps->particles[p->trail].size;
					a = atan2(p->y - ly, p->x - lx) + M_PI_2;
//						printf("%d: trailing from %d: %fx%f(%f) with angle %f to %fx%f(%f)\n",w, p->trail, lx,ly,lsize,a*180/M_PI,p->x,p->y,p->size);

					vertices[vert_idx] = lx + cos(a) * lsize / 2; vertices[vert_idx+1] = ly + sin(a) * lsize / 2;
					vertices[vert_idx+2] = lx - cos(a) * lsize / 2; vertices[vert_idx+3] = ly - sin(a) * lsize / 2;
					vertices[vert_idx+4] = p->x - cos(a) * p->size / 2; vertices[vert_idx+5] = p->y - sin(a) * p->size / 2;
					vertices[vert_idx+6] = p->x + cos(a) * p->size / 2; vertices[vert_idx+7] = p->y + sin(a) * p->size / 2;
				} else {
					if (!p->trail)
					{
						i = p->x * zoom - p->size / 2;
						j = p->y * zoom - p->size / 2;

						vertices[vert_idx] = i; vertices[vert_idx+1] = j;
						vertices[vert_idx+2] = p->size + i; vertices[vert_idx+3] = j;
						vertices[vert_idx+4] = p->size + i; vertices[vert_idx+5] = p->size + j;
						vertices[vert_idx+6] = i; vertices[vert_idx+7] = p->size + j;
					}
					else
					{
						if ((p->ox <= p->x) && (p->oy <= p->y))
						{
							vertices[vert_idx+0] = 0 +  p->ox * zoom; vertices[vert_idx+1] = 0 +  p->oy * zoom;
							vertices[vert_idx+2] = p->size +  p->x * zoom; vertices[vert_idx+3] = 0 +  p->y * zoom;
							vertices[vert_idx+4] = p->size +  p->x * zoom; vertices[vert_idx+5] = p->size +  p->y * zoom;
							vertices[vert_idx+6] = 0 +  p->x * zoom; vertices[vert_idx+7] = p->size +  p->y * zoom;
						}
						else if ((p->ox <= p->x) && (p->oy > p->y))
						{
							vertices[vert_idx+0] = 0 +  p->x * zoom; vertices[vert_idx+1] = 0 +  p->y * zoom;
							vertices[vert_idx+2] = p->size +  p->x * zoom; vertices[vert_idx+3] = 0 +  p->y * zoom;
							vertices[vert_idx+4] = p->size +  p->x * zoom; vertices[vert_idx+5] = p->size +  p->y * zoom;
							vertices[vert_idx+6] = 0 +  p->ox * zoom; vertices[vert_idx+7] = p->size +  p->oy * zoom;
						}
						else if ((p->ox > p->x) && (p->oy <= p->y))
						{
							vertices[vert_idx+0] = 0 +  p->x * zoom; vertices[vert_idx+1] = 0 +  p->y * zoom;
							vertices[vert_idx+2] = p->size +  p->ox * zoom; vertices[vert_idx+3] = 0 +  p->oy * zoom;
							vertices[vert_idx+4] = p->size +  p->x * zoom; vertices[vert_idx+5] = p->size +  p->y * zoom;
							vertices[vert_idx+6] = 0 +  p->x * zoom; vertices[vert_idx+7] = p->size +  p->y * zoom;
						}
						else if ((p->ox > p->x) && (p->oy > p->y))
						{
							vertices[vert_idx+0] = 0 +  p->x * zoom; vertices[vert_idx+1] = 0 +  p->y * zoom;
							vertices[vert_idx+2] = p->size +  p->x * zoom; vertices[vert_idx+3] = 0 +  p->y * zoom;
							vertices[vert_idx+4] = p->size +  p->ox * zoom; vertices[vert_idx+5] = p->size +  p->oy * zoom;
							vertices[vert_idx+6] = 0 +  p->x * zoom; vertices[vert_idx+7] = p->size +  p->y * zoom;
						}
					}
				}

				/* Setup texture coords */
				texcoords[vert_idx] = 0; texcoords[vert_idx+1] = 0;
				texcoords[vert_idx+2] = 1; texcoords[vert_idx+3] = 0;
				texcoords[vert_idx+4] = 1; texcoords[vert_idx+5] = 1;
				texcoords[vert_idx+6] = 0; texcoords[vert_idx+7] = 1;

				/* Setup color */
				colors[col_idx] = p->r; colors[col_idx+1] = p->g; colors[col_idx+2] = p->b; colors[col_idx+3] = p->a;
				colors[col_idx+4] = p->r; colors[col_idx+5] = p->g; colors[col_idx+6] = p->b; colors[col_idx+7] = p->a;
				colors[col_idx+8] = p->r; colors[col_idx+9] = p->g; colors[col_idx+10] = p->b; colors[col_idx+11] = p->a;
				colors[col_idx+12] = p->r; colors[col_idx+13] = p->g; colors[col_idx+14] = p->b; colors[col_idx+15] = p->a;

				vert_idx += 8;
				col_idx += 16;
			}
		}
	}

	if (last)
	{
		ps->batch_nb = vert_idx / 2;
		if (!no_update) ps->alive = alive || ps->no_stop;
	}
	SDL_UnlockMutex(ps->lock);
}

typedef struct particle_draw_snapshot {
	te4_particle_snapshot_alloc alloc;
	float *vertices;
	float *colors;
	int16_t *texcoords;
	int batch_nb;
	int blend_mode;
	float zoom;
	float rotate;
} particle_draw_snapshot;

/* Main-thread-exclusive reusable snapshot scratch pool (never touched by worker threads). */
static te4_particle_snapshot_pool g_particle_snapshot_pool;

static void particles_release_draw_snapshot(particle_draw_snapshot *snapshot)
{
	if (!snapshot) return;
	te4_particle_snapshot_pool_release(&g_particle_snapshot_pool, &snapshot->alloc);
	snapshot->vertices = NULL;
	snapshot->colors = NULL;
	snapshot->texcoords = NULL;
	snapshot->batch_nb = 0;
	snapshot->blend_mode = 0;
	snapshot->zoom = 0.0f;
	snapshot->rotate = 0.0f;
}

typedef struct particles_snapshot_copy_ctx {
	particles_type *ps;
	particle_draw_snapshot *snapshot;
} particles_snapshot_copy_ctx;

static int particles_try_copy_snapshot_locked(
	void *opaque,
	te4_particle_snapshot_alloc *alloc,
	size_t *out_needed_verts)
{
	particles_snapshot_copy_ctx *ctx = (particles_snapshot_copy_ctx *)opaque;
	particles_type *ps = ctx->ps;
	particle_draw_snapshot *snapshot = ctx->snapshot;
	size_t vertex_count;
	size_t pos_bytes = 0u;
	size_t col_bytes = 0u;
	size_t tex_bytes = 0u;

	SDL_LockMutex(ps->lock);
	if (!ps->alive || !ps->vertices || !ps->colors || !ps->texcoords ||
		ps->batch_nb <= 0) {
		SDL_UnlockMutex(ps->lock);
		return TE4_PARTICLE_SNAPSHOT_TRY_EMPTY;
	}
	vertex_count = (size_t)ps->batch_nb;
	if (!te4_particle_snapshot_check_vertex_count(
		vertex_count, &pos_bytes, &col_bytes, &tex_bytes)) {
		SDL_UnlockMutex(ps->lock);
		return TE4_PARTICLE_SNAPSHOT_TRY_OVERFLOW;
	}
	if (vertex_count <= alloc->vertex_cap) {
		memcpy(alloc->vertices, ps->vertices, pos_bytes);
		memcpy(alloc->colors, ps->colors, col_bytes);
		memcpy(alloc->texcoords, ps->texcoords, tex_bytes);
		snapshot->vertices = alloc->vertices;
		snapshot->colors = alloc->colors;
		snapshot->texcoords = alloc->texcoords;
		snapshot->batch_nb = ps->batch_nb;
		snapshot->blend_mode = ps->blend_mode;
		snapshot->zoom = ps->zoom;
		snapshot->rotate = ps->rotate;
		SDL_UnlockMutex(ps->lock);
		return TE4_PARTICLE_SNAPSHOT_TRY_COPIED;
	}
	SDL_UnlockMutex(ps->lock);

	if (out_needed_verts) *out_needed_verts = vertex_count;
	return TE4_PARTICLE_SNAPSHOT_TRY_NEEDS_GROW;
}

/* Returns 1 for an immutable snapshot, 0 when there is nothing to draw (or when
 * concurrent emitter growth exceeds the bounded retry budget, safely skipping
 * this frame), and -1 on true OOM or host-memory size overflow.
 * Acquires / grows scratch buffers outside ps->lock so no malloc/free ever
 * runs while holding the emitter mutex. */
static int particles_take_draw_snapshot(particles_type *ps,
	particle_draw_snapshot *snapshot,
	te4_renderer_error *error)
{
	particles_snapshot_copy_ctx ctx;
	int rc;

	if (error) error->message[0] = '\0';
	if (!ps || !snapshot || !ps->lock) return 0;
	memset(snapshot, 0, sizeof(*snapshot));
	snapshot->alloc.scratch_slot = -1;

	ctx.ps = ps;
	ctx.snapshot = snapshot;
	rc = te4_particle_snapshot_capture(
		&g_particle_snapshot_pool,
		&snapshot->alloc,
		particles_try_copy_snapshot_locked,
		&ctx,
		TE4_PARTICLE_SNAPSHOT_MAX_GROWS);
	if (rc > 0) return 1;
	if (rc == 0) {
		snapshot->vertices = NULL;
		snapshot->colors = NULL;
		snapshot->texcoords = NULL;
		snapshot->batch_nb = 0;
		return 0;
	}
	if (error) snprintf(error->message, sizeof(error->message),
		rc == TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW
			? "Particle geometry snapshot size overflows host memory"
			: "unable to allocate immutable Particle draw snapshot");
	return -1;
}

static te4_renderer_blend_mode particles_renderer_blend_mode(int blend_mode)
{
	switch (blend_mode) {
	case BLEND_NORMAL: return TE4_RENDERER_BLEND_NORMAL;
	case BLEND_SHINY: return TE4_RENDERER_BLEND_SHINY;
	case BLEND_ADDITIVE: return TE4_RENDERER_BLEND_ADDITIVE;
	case BLEND_MIXED: return TE4_RENDERER_BLEND_MIXED;
	default: return (te4_renderer_blend_mode)0;
	}
}

static bool particles_renderer_texture_binding(lua_State *L,
	const particles_type *ps,
	te4_renderer_texture_binding *out_binding)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_surface_view surface;
	const void *identity;
	bool resolved;

	if (!L || !ps || !out_binding || !mirror ||
		ps->texture_ref == LUA_NOREF)
		return FALSE;
	lua_rawgeti(L, LUA_REGISTRYINDEX, ps->texture_ref);
	identity = lua_isuserdata(L, -1) ? lua_touserdata(L, -1) : NULL;
	resolved = identity && te4_renderer_legacy_surface_mirror_lookup(
		mirror, identity, &surface);
	lua_pop(L, 1);
	if (!resolved || surface.dimension != TE4_RENDERER_TEXTURE_2D)
		return FALSE;
	memset(out_binding, 0, sizeof(*out_binding));
	out_binding->logical_unit = 0;
	out_binding->view = surface.view;
	/* Particle UVs historically address the complete GL allocation. */
	out_binding->view.uv_scale[0] = 1.0f;
	out_binding->view.uv_scale[1] = 1.0f;
	out_binding->view.uv_bias[0] = 0.0f;
	out_binding->view.uv_bias[1] = 0.0f;
	out_binding->sampler = surface.sampler;
	return TRUE;
}

static void particles_sync_non_gl_texture_unit(uint32_t logical_unit,
	const te4_renderer_texture_binding *binding)
{
	te4_renderer_legacy_state_adapter *state;

	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) return;
	renderer_compat_legacy_texture_unit_invalidate(logical_unit);
	state = renderer_legacy_state();
	if (!state) return;
	if (binding)
		(void)te4_renderer_legacy_state_bind_texture(state, binding);
	else
		(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(state,
			logical_unit);
}

static te4_renderer_legacy_draw_result particles_try_renderer_draw(
	lua_State *L,
	const particles_type *ps,
	const particle_draw_snapshot *snapshot,
	float x,
	float y,
	float zoom,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_error *error)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_particle_batch_desc desc;

	if (error) error->message[0] = '\0';
	if (te4_renderer_context_is_failed(renderer_current_context()))
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	/* Candidate FBOs are safe only while their compatibility transaction still
	 * accepts a fully preflighted aggregate draw followed by its exact native
	 * chunk sequence. A main-FBO source stays compatibility-only here: the
	 * bridge resolves it lazily to an identity sampling alias if, and only if,
	 * the immutable Shader payload actually references logical unit 1. */
	if (!L || !ps || !snapshot || !bridge ||
		snapshot->batch_nb <= 0 ||
		blend_mode == 0 ||
		(fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0 &&
		 !te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope)))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	memset(&desc, 0, sizeof(desc));
	desc.positions = snapshot->vertices;
	desc.colors = snapshot->colors;
	desc.integer_uvs = (const int16_t *)snapshot->texcoords;
	desc.vertex_count = (uint32_t)snapshot->batch_nb;
	desc.legacy_chunk_vertex_count = PARTICLES_PER_ARRAY;
	desc.translation[0] = x;
	desc.translation[1] = y;
	desc.uniform_scale = snapshot->zoom * zoom;
	desc.rotation_degrees = snapshot->rotate;
	desc.blend_mode = blend_mode;
	desc.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	if (!particles_renderer_texture_binding(L, ps,
		&desc.available_texture_bindings[0])) {
		if (renderer_has_native_gl()) return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		te4_renderer_legacy_log_degraded("particle skipped: no primary texture");
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	}
	desc.available_texture_binding_count = 1;
	if (main_fbo && multitexture_active) {
		desc.deferred_fbo_owner_identity = main_fbo;
		desc.deferred_fbo_logical_unit = 1;
	}
	return te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
		bridge, &desc, error);
}

// Runs into main thread
static void particles_draw(lua_State *L, particles_type *ps,
	float x, float y, float zoom)
{
	particle_draw_snapshot snapshot;
	te4_renderer_blend_mode renderer_blend;
	te4_renderer_legacy_draw_result renderer_result =
		TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	te4_renderer_error renderer_error;
	shader_draw_scope shader_scope;
	bool shader_scope_active = FALSE;
	bool native_draw = FALSE;
	uint32_t native_twin_count;
	int snapshot_result;
	int remaining;

	if (!ps) return;
	/* Keep invalid translations visible to non-GL geometry validation. */
	if (renderer_has_native_gl() || (isfinite(x) && isfinite(y))) {
		if (x < -10000) x = -10000;
		if (x > 10000) x = 10000;
		if (y < -10000) y = -10000;
		if (y > 10000) y = 10000;
	}

	renderer_error.message[0] = '\0';
	snapshot_result = particles_take_draw_snapshot(ps, &snapshot,
		&renderer_error);
	if (snapshot_result <= 0) {
		if (snapshot_result < 0) {
			fprintf(stderr, "[RENDERER] Particle snapshot failed: %s\n",
				renderer_error.message[0] ? renderer_error.message :
					"no diagnostic");
			exit_engine = TRUE;
		}
		return;
	}
	renderer_blend = particles_renderer_blend_mode(snapshot.blend_mode);

	memset(&shader_scope, 0, sizeof(shader_scope));
	if (ps->shader) {
		useShaderDrawLocal(&shader_scope, ps->shader, 1, 1,
			main_fbo ? main_fbo->w : 1,
			main_fbo ? main_fbo->h : 1,
			0, 0, 1, 1, 1, 1, 1, 1);
		shader_scope_active = shader_scope.active;
	}

	renderer_result = particles_try_renderer_draw(L, ps, &snapshot, x, y, zoom,
		renderer_blend, &renderer_error);
	if (renderer_result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		fprintf(stderr, "[RENDERER] Particle batch failed: %s\n",
			renderer_error.message[0] ? renderer_error.message :
				"no diagnostic");
		exit_engine = TRUE;
	}
	bool has_native_gl = renderer_has_native_gl();
	if (has_native_gl) {
		native_draw = renderer_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		native_twin_count = (uint32_t)snapshot.batch_nb /
			(uint32_t)PARTICLES_PER_ARRAY;
		if ((uint32_t)snapshot.batch_nb % (uint32_t)PARTICLES_PER_ARRAY != 0u)
			++native_twin_count;
		if (renderer_result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			renderer_compat_resolved_draw_needs_native_twins(native_twin_count))
			native_draw = TRUE;
	} else if (renderer_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
		te4_renderer_texture_binding binding;
		bool has_binding = particles_renderer_texture_binding(L, ps, &binding);
		te4_renderer_legacy_fbo_scope_skip_optional_draw(
			renderer_legacy_fbo_scope_resolver(),
			"particle batch fell back without native rendering");
		particles_sync_non_gl_texture_unit(0u,
			has_binding ? &binding : NULL);
		if (multitexture_active && main_fbo)
			particles_sync_non_gl_texture_unit(1u, NULL);
	}
	if (native_draw) {
		bool bound_main_fbo = FALSE;

		if (snapshot.blend_mode == BLEND_SHINY)
			glBlendFunc(GL_SRC_ALPHA, GL_ONE);
		else if (snapshot.blend_mode == BLEND_ADDITIVE)
			glBlendFunc(GL_ONE, GL_ONE);
		else if (snapshot.blend_mode == BLEND_MIXED)
			glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);

		if (multitexture_active) tglActiveTexture(GL_TEXTURE0);
		tglBindTexture(GL_TEXTURE_2D, ps->texture);
		if (multitexture_active && main_fbo && main_fbo->textures &&
			main_fbo->nbt > 0) {
			tglActiveTexture(GL_TEXTURE1);
			glBindTexture(GL_TEXTURE_2D, main_fbo->textures[0]);
			renderer_compat_legacy_texture_changed();
			bound_main_fbo = TRUE;
		}
		/* The native fallback consumes the immutable snapshot too. Invalidate
		 * the legacy client-array cache afterwards so no later draw can reuse
		 * storage that this call frees. */
		glTexCoordPointer(2, GL_SHORT, 0,
			(float *)(void *)snapshot.texcoords);
		glColorPointer(4, GL_FLOAT, 0, snapshot.colors);
		glVertexPointer(2, GL_FLOAT, 0, snapshot.vertices);

		glTranslatef(x, y, 0);
		glPushMatrix();
		glScalef(snapshot.zoom * zoom, snapshot.zoom * zoom,
			snapshot.zoom * zoom);
		glRotatef(snapshot.rotate, 0, 0, 1);

		remaining = snapshot.batch_nb;
		while (remaining >= PARTICLES_PER_ARRAY)
		{
			glDrawArrays(GL_QUADS, remaining - PARTICLES_PER_ARRAY,
				PARTICLES_PER_ARRAY);
			remaining -= PARTICLES_PER_ARRAY;
		}
		if (remaining) glDrawArrays(GL_QUADS, 0, remaining);

		glPopMatrix();
		glTranslatef(-x, -y, 0);
		gl_c_vertices_ptr = NULL;
		gl_c_colors_ptr = NULL;
		gl_c_texcoords_ptr = NULL;
		gl_c_vertices_nb = 0;
		gl_c_colors_nb = 0;
		gl_c_texcoords_nb = 0;

		if (snapshot.blend_mode)
			glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
		if (bound_main_fbo)
			tglActiveTexture(GL_TEXTURE0);
	}

	if (shader_scope_active) endShaderDrawLocal(&shader_scope);

	particles_release_draw_snapshot(&snapshot);
}

// Runs into main thread
static int particles_to_screen(lua_State *L)
{
	particles_type *ps = (particles_type*)auxiliar_checkclass(L, "core{particles}", 1);
	float x = luaL_checknumber(L, 2);
	float y = luaL_checknumber(L, 3);
	bool show = lua_toboolean(L, 4);
	float zoom = lua_isnumber(L, 5) ? lua_tonumber(L, 5) : 1;
	if (!show || !ps->lock) return 0;
	SDL_LockMutex(ps->lock);
	bool is_init = ps->init;
	bool need_recompile = ps->recompile;
	SDL_UnlockMutex(ps->lock);
	if (!is_init) return 0;
	if (!ps->texture && (renderer_has_native_gl() || ps->texture_ref == LUA_NOREF)) return 0;

	if (need_recompile) particles_update(ps, TRUE, TRUE);

	if (ps->fboalter) {
		particle_draw_last *pdl = malloc(sizeof(particle_draw_last));
		if (!pdl) return luaL_error(L,
			"unable to retain delayed Particle draw");
		pdl->ps = ps;
		lua_pushvalue(L, 1);
		pdl->registry_ref = luaL_ref(L, LUA_REGISTRYINDEX);
		pdl->x = x;
		pdl->y = y;
		pdl->zoom = zoom;
		pdl->next = pdls_head;
		pdls_head = pdl;
		return 0;
	}
	particles_draw(L, ps, x, y, zoom);

	if (ps->sub) {
		particles_type *parent = ps;

		ps = parent->sub;
		if (ps->fboalter) {
			particle_draw_last *pdl = malloc(sizeof(particle_draw_last));
			if (!pdl) return luaL_error(L,
				"unable to retain delayed sub-Particle draw");
			pdl->ps = ps;
			pdl->registry_ref = LUA_NOREF;
			if (parent->sub_ref != LUA_NOREF) {
				lua_rawgeti(L, LUA_REGISTRYINDEX, parent->sub_ref);
				if (lua_isuserdata(L, -1))
					pdl->registry_ref = luaL_ref(L,
						LUA_REGISTRYINDEX);
				else
					lua_pop(L, 1);
			}
			if (pdl->registry_ref == LUA_NOREF) {
				free(pdl);
				return luaL_error(L,
					"sub-Particle draw has no retained userdata");
			}
			pdl->x = x;
			pdl->y = y;
			pdl->zoom = zoom;
			pdl->next = pdls_head;
			pdls_head = pdl;
		}
		else particles_draw(L, ps, x, y, zoom);
	}
	return 0;
}

// Runs into main thread
static int particles_draw_last(lua_State *L)
{
	if (!pdls_head) return 0;
	while (pdls_head) {
		particle_draw_last *pdl = pdls_head;
		particles_draw(L, pdl->ps, pdl->x, pdl->y, pdl->zoom);
		pdls_head = pdls_head->next;
		if (pdl->registry_ref != LUA_NOREF)
			luaL_unref(L, LUA_REGISTRYINDEX, pdl->registry_ref);
		free(pdl);
	}
	return 0;
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
int te4_particles_line_fixture(int trail)
{
	particles_type ps = {0};
	particle_type particles[2] = {0};
	float vertices[16], colors[32];
	int16_t texcoords[16];
	ps.lock = SDL_CreateMutex();
	if (!ps.lock) return -1;
	ps.init = TRUE;
	ps.engine = ENGINE_LINES;
	uint64_t bits[2] = {1, 0};
	ps.alive_bits = bits;
	ps.negative_bits = bits + 1;
	ps.alive_words = 1;
	ps.nb = 2;
	ps.particles = particles;
	ps.vertices = vertices;
	ps.colors = colors;
	ps.texcoords = texcoords;
	particles[0].life = 1;
	particles[0].trail = trail;
	particles_update(&ps, TRUE, TRUE);
	SDL_DestroyMutex(ps.lock);
	return ps.batch_nb;
}

/* Creates a deterministic emitter without starting a worker thread.  The
 * returned userdata still uses the production toScreen/setSub/__gc paths. */
static int particles_renderer_fixture_new(lua_State *L)
{
	static const float quad_vertices[8] = {
		0, 0, 2, 0, 2, 2, 0, 2
	};
	static const int16_t quad_texcoords[8] = {
		0, 0, 1, 0, 1, 1, 0, 1
	};
	unsigned int *texture;
	int blend_mode = (int)luaL_checknumber(L, 2);
	float alpha = (float)luaL_checknumber(L, 3);
	bool fboalter = lua_toboolean(L, 4);
	float rotation = (float)luaL_optnumber(L, 5, 0.0);
	float scale = (float)luaL_optnumber(L, 6, 1.0);
	shader_type *shader = NULL;
	float red = (float)luaL_optnumber(L, 8, 1.0);
	float green = (float)luaL_optnumber(L, 9, 1.0);
	float blue = (float)luaL_optnumber(L, 10, 1.0);
	lua_Number quad_count_value = luaL_optnumber(L, 11, 1.0);
	int quad_count;
	particles_type *ps;
	size_t vertex_count;
	int quad;
	int vertex;

	luaL_checktype(L, 1, LUA_TUSERDATA);
	if (!isfinite((double)quad_count_value) || quad_count_value < 1.0 ||
		quad_count_value > 4096.0 ||
		floor((double)quad_count_value) != (double)quad_count_value)
		return luaL_error(L,
			"Renderer Particle fixture quad count must be an integer in 1..4096");
	quad_count = (int)quad_count_value;
	vertex_count = (size_t)quad_count * 4u;
	texture = (unsigned int *)lua_touserdata(L, 1);
	if (!lua_isnoneornil(L, 7)) {
		luaL_checktype(L, 7, LUA_TUSERDATA);
		shader = (shader_type *)lua_touserdata(L, 7);
	}
	ps = (particles_type *)lua_newuserdata(L, sizeof(*ps));
	memset(ps, 0, sizeof(*ps));
	ps->texture_ref = LUA_NOREF;
	ps->shader_ref = LUA_NOREF;
	ps->sub_ref = LUA_NOREF;
	ps->lock = SDL_CreateMutex();
	ps->vertices = malloc(vertex_count * 2u * sizeof(*ps->vertices));
	ps->colors = malloc(vertex_count * 4u * sizeof(*ps->colors));
	ps->texcoords = malloc(vertex_count * 2u * sizeof(*ps->texcoords));
	if (!ps->lock || !ps->vertices || !ps->colors || !ps->texcoords) {
		if (ps->lock) SDL_DestroyMutex(ps->lock);
		free(ps->vertices);
		free(ps->colors);
		free(ps->texcoords);
		ps->lock = NULL;
		ps->vertices = NULL;
		ps->colors = NULL;
		ps->texcoords = NULL;
		lua_pop(L, 1);
		return luaL_error(L,
			"unable to allocate Renderer Particle fixture");
	}
	for (quad = 0; quad < quad_count; ++quad) {
		memcpy(&ps->vertices[(size_t)quad * 8u], quad_vertices,
			sizeof(quad_vertices));
		memcpy(&ps->texcoords[(size_t)quad * 8u], quad_texcoords,
			sizeof(quad_texcoords));
	}
	for (vertex = 0; vertex < (int)vertex_count; ++vertex) {
		ps->colors[(size_t)vertex * 4u] = red;
		ps->colors[(size_t)vertex * 4u + 1u] = green;
		ps->colors[(size_t)vertex * 4u + 2u] = blue;
		ps->colors[(size_t)vertex * 4u + 3u] = alpha;
	}
	ps->alive = TRUE;
	ps->init = TRUE;
	ps->texture = *texture;
	ps->shader = shader;
	ps->batch_nb = (int)vertex_count;
	ps->zoom = scale;
	ps->rotate = rotation;
	ps->blend_mode = blend_mode;
	ps->fboalter = fboalter;
	auxiliar_setclass(L, "core{particles}", -1);
	particles_retain_lua_resources(L, ps, 1, 7);
	return 1;
}
#endif

#if defined(__EMSCRIPTEN__) || defined(TE4_TEST_PARTICLE_RADIAL)
#include "particle_radial.h"
#endif

// Runs into particles thread (caller holds pt->lock; ps->lock acquired briefly, never across Lua calls)
static int particles_emit(lua_State *L)
{
	plist *l = (plist*)lua_touserdata(L, lua_upvalueindex(1)); // The first upvalue, stored in the closure, is the particle's plist
	if (!l) return 0;
	particles_type *ps = l->ps;
	if (!ps || !ps->lock) return 0;

	luaL_checknumber(L, 2);
	int req_nb = particle_lua_to_int_clamped(L, 2, 0, 0, 1000000);
	if (req_nb <= 0) {
		lua_pushnumber(L, 0);
		return 1;
	}

	SDL_LockMutex(ps->lock);
	if (!ps->init || !ps->particles || ps->nb <= 0) {
		SDL_UnlockMutex(ps->lock);
		return 0;
	}
	int max_nb = ps->nb;
	int density = ps->density;
	float base = (ps->base != 0) ? (float)ps->base : 1.0f;
	SDL_UnlockMutex(ps->lock);

	long long scaled_nb = ((long long)req_nb * (long long)density) / 100LL;
	if (scaled_nb < 1) scaled_nb = 1;
	if (scaled_nb > max_nb) scaled_nb = max_nb;
	int nb = (int)scaled_nb;

	int emited = 0;
#ifdef TE4_PARTICLE_RADIAL_H
	/* The separate emitRadial closure is only used by definitions that
	 * explicitly supply a complete radial preset. Never infer a generator
	 * from a filename or replace an add-on's emit callback. */
	if (lua_toboolean(L, lua_upvalueindex(2))) {
		particle_radial params = {0};
		int wave = particle_lua_to_int_clamped(L, 3, 0, 0, 12);
		lua_settop(L, 4);
		particle_radial_read(L, &params);
		SDL_LockMutex(ps->lock);
		if (ps->init && ps->particles) {
			int i = 0;
			while (emited < nb && (i = particle_next_free(ps, i)) < ps->nb) {
				particle_type value = particle_radial_generate(&params, wave);
				particle_install(ps, i++, &value);
				++emited;
			}
		}
		SDL_UnlockMutex(ps->lock);
		lua_pushnumber(L, emited);
		return 1;
	}
#endif
	int i;
	for (i = 0; i < max_nb; i++)
	{
		SDL_LockMutex(ps->lock);
		/* Resume after the previous attempt even if Lua returned life zero. */
		if (!ps->init || !ps->particles || (i = particle_next_free(ps, i)) >= max_nb || i >= ps->nb) {
			SDL_UnlockMutex(ps->lock);
			break;
		}

		if (l->generator_ref == LUA_NOREF || l->generator_ref == LUA_REFNIL)
		{
			particle_type tmp;
			memset(&tmp, 0, sizeof(tmp));
			tmp.life = rng(ps->life_min, ps->life_max);
			tmp.size = rng(ps->size_min, ps->size_max);
			tmp.sizev = rng(ps->sizev_min, ps->sizev_max);
			tmp.sizea = rng(ps->sizea_min, ps->sizea_max);

			tmp.x = tmp.y = 0;

			float angle = rng(ps->angle_min, ps->angle_max) * M_PI / 180;
			float v = rng(ps->anglev_min, ps->anglev_max) / base;
			float a = rng(ps->anglea_min, ps->anglea_max) / base;
			tmp.xa = cos(angle) * a;
			tmp.ya = sin(angle) * a;
			tmp.xv = cos(angle) * v;
			tmp.yv = sin(angle) * v;

			tmp.r = rng(ps->r_min, ps->r_max) / 255.0f;
			tmp.g = rng(ps->g_min, ps->g_max) / 255.0f;
			tmp.b = rng(ps->b_min, ps->b_max) / 255.0f;
			tmp.a = rng(ps->a_min, ps->a_max) / 255.0f;

			tmp.rv = rng(ps->rv_min, ps->rv_max) / base;
			tmp.gv = rng(ps->gv_min, ps->gv_max) / base;
			tmp.bv = rng(ps->bv_min, ps->bv_max) / base;
			tmp.av = rng(ps->av_min, ps->av_max) / base;

			tmp.ra = rng(ps->ra_min, ps->ra_max) / base;
			tmp.ga = rng(ps->ga_min, ps->ga_max) / base;
			tmp.ba = rng(ps->ba_min, ps->ba_max) / base;
			tmp.aa = rng(ps->aa_min, ps->aa_max) / base;
			tmp.trail = FALSE;
			tmp.ox = tmp.x;
			tmp.oy = tmp.y;

			particle_install(ps, i, &tmp);
			SDL_UnlockMutex(ps->lock);
		}
		else
		{
			/* Release ps->lock before invoking Lua custom generator. */
			SDL_UnlockMutex(ps->lock);

			particle_type tmp;
			memset(&tmp, 0, sizeof(tmp));
			bool generated = FALSE;
			int saved_top = lua_gettop(L);
			lua_getglobal(L, "__fcts");
			if (lua_istable(L, -1))
			{
				lua_rawgeti(L, -1, l->generator_ref);
				if (lua_isfunction(L, -1))
				{
					lua_pushnumber(L, i);
					if (lua_pcall(L, 1, 1, 0) == 0 && lua_istable(L, -1))
					{
						float life = 0.0f;
						float trail = 0.0f;
						getparticulefield(L, "trail", &trail);
						tmp.trail = (trail >= (float)INT_MAX) ? INT_MAX : ((trail <= (float)INT_MIN) ? INT_MIN : (int)trail);

						getparticulefield(L, "life", &life);
						tmp.life = (life >= (float)INT_MAX) ? INT_MAX : ((life <= (float)INT_MIN) ? INT_MIN : (int)life);
						getparticulefield(L, "size", &(tmp.size));
						getparticulefield(L, "sizev", &(tmp.sizev));
						getparticulefield(L, "sizea", &(tmp.sizea));

						getparticulefield(L, "x", &(tmp.x));
						getparticulefield(L, "xv", &(tmp.xv));
						getparticulefield(L, "xa", &(tmp.xa));

						getparticulefield(L, "y", &(tmp.y));
						getparticulefield(L, "yv", &(tmp.yv));
						getparticulefield(L, "ya", &(tmp.ya));

						getparticulefield(L, "dir", &(tmp.dir));
						getparticulefield(L, "dirv", &(tmp.dirv));
						getparticulefield(L, "dira", &(tmp.dira));

						getparticulefield(L, "vel", &(tmp.vel));
						getparticulefield(L, "velv", &(tmp.velv));
						getparticulefield(L, "vela", &(tmp.vela));

						getparticulefield(L, "r", &(tmp.r));
						getparticulefield(L, "rv", &(tmp.rv));
						getparticulefield(L, "ra", &(tmp.ra));

						getparticulefield(L, "g", &(tmp.g));
						getparticulefield(L, "gv", &(tmp.gv));
						getparticulefield(L, "ga", &(tmp.ga));

						getparticulefield(L, "b", &(tmp.b));
						getparticulefield(L, "bv", &(tmp.bv));
						getparticulefield(L, "ba", &(tmp.ba));

						getparticulefield(L, "a", &(tmp.a));
						getparticulefield(L, "av", &(tmp.av));
						getparticulefield(L, "aa", &(tmp.aa));
						tmp.ox = tmp.x;
						tmp.oy = tmp.y;
						generated = TRUE;
					}
				}
			}
			lua_settop(L, saved_top);
			if (!generated) break;

			SDL_LockMutex(ps->lock);
			if (ps->init && ps->particles && i < ps->nb && !ps->particles[i].life)
			{
				particle_install(ps, i, &tmp);
			}
			SDL_UnlockMutex(ps->lock);
		}

		nb--;
		emited++;
		if (!nb) break;
	}
	lua_pushnumber(L, emited);
	return 1;
}

static const struct luaL_Reg particleslib[] =
{
	{"newEmitter", particles_new},
	{"defineFramebuffer", particles_main_fbo},
	{"flushLast", particles_flush_last},
	{"drawAlterings", particles_draw_last},
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	{"__rendererFixtureNew", particles_renderer_fixture_new},
#endif
	{NULL, NULL},
};

static const struct luaL_Reg particles_reg[] =
{
	{"__gc", particles_free},
	{"toScreen", particles_to_screen},
	{"isAlive", particles_is_alive},
	{"setSub", particles_set_sub},
	{"shift", particles_shift},
	{"die", particles_die},
	{NULL, NULL},
};

int luaopen_particles(lua_State *L)
{
	auxiliar_newclass(L, "core{particles}", particles_reg);
	luaL_openlib(L, "core.particles", particleslib, 0);
	lua_pushstring(L, "ETERNAL");
	lua_pushnumber(L, PARTICLE_ETERNAL);
	lua_rawset(L, -3);

	lua_pushstring(L, "ENGINE_LINES");
	lua_pushnumber(L, ENGINE_LINES);
	lua_rawset(L, -3);

	lua_pushstring(L, "ENGINE_POINTS");
	lua_pushnumber(L, ENGINE_POINTS);
	lua_rawset(L, -3);

	lua_pushstring(L, "BLEND_NORMAL");
	lua_pushnumber(L, BLEND_NORMAL);
	lua_rawset(L, -3);

	lua_pushstring(L, "BLEND_SHINY");
	lua_pushnumber(L, BLEND_SHINY);
	lua_rawset(L, -3);

	lua_pushstring(L, "BLEND_ADDITIVE");
	lua_pushnumber(L, BLEND_ADDITIVE);
	lua_rawset(L, -3);

	lua_pushstring(L, "BLEND_MIXED");
	lua_pushnumber(L, BLEND_MIXED);
	lua_rawset(L, -3);

	lua_pop(L, 1);

	return 1;
}

/*********************************************************
 ** Multithread particle code
 *********************************************************/

typedef struct {
	particle_thread *pt;
	plist *l;
} particle_call_ctx;

static int thread_particle_run_protected(lua_State *L)
{
	particle_call_ctx *ctx = (particle_call_ctx *)lua_touserdata(L, 1);
	lua_settop(L, 0);
	if (!ctx || !ctx->l) return 0;
	plist *l = ctx->l;

	if (l->updator_ref == LUA_NOREF || l->updator_ref == LUA_REFNIL
		|| l->emit_ref == LUA_NOREF || l->emit_ref == LUA_REFNIL)
		return 0;

	lua_getglobal(L, "__fcts");
	if (!lua_istable(L, -1))
	{
		lua_settop(L, 0);
		return 0;
	}
	lua_rawgeti(L, -1, l->updator_ref);
	lua_rawgeti(L, -2, l->emit_ref);

	if (lua_isfunction(L, -2) && lua_istable(L, -1))
	{
		bool run = FALSE;
		lua_pushstring(L, "ps");
		lua_rawget(L, -2);
		if (!lua_isnil(L, -1)) run = TRUE;
		lua_pop(L, 1);

		if (run)
		{
			if (lua_pcall(L, 1, 0, 0) != 0)
			{
				lua_pop(L, 1);
			}
		}
	}
	lua_settop(L, 0);
	return 0;
}

// Runs on particles thread (caller holds pt->lock)
void thread_particle_run(particle_thread *pt, plist *l)
{
	if (!pt || !pt->L || !l) return;
	lua_State *L = pt->L;
	particles_type *ps = l->ps;
	if (!ps || !ps->l || !ps->lock) return;
	SDL_LockMutex(ps->lock);
	bool can_run = ps->init && ps->alive && !ps->i_want_to_die;
	SDL_UnlockMutex(ps->lock);
	if (!can_run) return;

	particle_call_ctx ctx;
	ctx.pt = pt;
	ctx.l = l;

	lua_settop(L, 0);
	int status = lua_cpcall(L, thread_particle_run_protected, &ctx);
	if (status != 0)
	{
		printf("Particle thread %d updater protected error: %s\n",
			pt->id, particle_lua_err_str(L, -1));
		lua_settop(L, 0);
		SDL_LockMutex(ps->lock);
		ps->i_want_to_die = TRUE;
		SDL_UnlockMutex(ps->lock);
		return;
	}
	lua_settop(L, 0);

	particles_update(ps, TRUE, FALSE);
}
static int particle_load_chunk(lua_State *L, const char *path);
static int particle_call_chunk(lua_State *L);

static int thread_particle_init_protected(lua_State *L)
{
	particle_call_ctx *ctx = (particle_call_ctx *)lua_touserdata(L, 1);
	lua_settop(L, 0);
	if (!ctx || !ctx->l || !ctx->l->ps) return 0;

	plist *l = ctx->l;
	particles_type *ps = l->ps;
	int tile_w = 0, tile_h = 0;
	int base_size = 0;

	if (!ps->name_def || !ps->args)
	{
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->i_want_to_die = TRUE;
		}
		return 0;
	}

	// Load the particle definition (cached per worker state on Emscripten)
	if (particle_load_chunk(L, ps->name_def) != 0)
	{
		printf("Loading particle definition failed (%s): %s\n",
			ps->name_def, particle_lua_err_str(L, -1));
		lua_settop(L, 0);
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->i_want_to_die = TRUE;
		}
		return 0;
	}
	// Stack: [1] = chunk_fn

	// Make a new table to serve as environment for the function
	lua_newtable(L); // [2] = env
	if (luaL_loadstring(L, ps->args) == 0)
	{
		lua_pushvalue(L, 2); // Copy the env table
		lua_setfenv(L, -2); // Set it as the function env
		if (lua_pcall(L, 0, 0, 0) != 0)
		{
			printf("Particle args init error %p (%s): %s\n",
				(void *)l, ps->args, particle_lua_err_str(L, -1));
			lua_pop(L, 1);
		}
	}
	else
	{
		printf("Loading particle arguments failed: %s\n", ps->args);
		lua_pop(L, 1);
	}

	// Copy tile_w and tile_h for compatibility with old code
	lua_getfield(L, 2, "tile_w");
	tile_w = particle_lua_to_int_clamped(L, -1, 0, 0, 16384);
	lua_pop(L, 1);
	lua_getfield(L, 2, "tile_h");
	tile_h = particle_lua_to_int_clamped(L, -1, 0, 0, 16384);
	lua_pop(L, 1);

	lua_newtable(L); // engine
	lua_newtable(L); // Map
	lua_pushnumber(L, tile_w);
	lua_setfield(L, -2, "tile_w");
	lua_pushnumber(L, tile_h);
	lua_setfield(L, -2, "tile_h");
	lua_setfield(L, -2, "Map");
	lua_setfield(L, 2, "engine");

	// The metatable which references the global space
	lua_newtable(L);
	lua_pushvalue(L, LUA_GLOBALSINDEX);
	lua_setfield(L, -2, "__index");
	lua_setmetatable(L, 2);

	// Set the environment on chunk_fn
	lua_pushvalue(L, 2);
	lua_setfenv(L, 1);

	// Call chunk_fn -> pushes 5 return values at [3..7]
	if (particle_call_chunk(L) != 0)
	{
		printf("Particle run error %p (%s): %s\n",
			(void *)l, ps->args, particle_lua_err_str(L, -1));
		lua_settop(L, 0);
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->i_want_to_die = TRUE;
		}
		return 0;
	}

	// Stack: [1]=chunk_fn, [2]=env, [3]=def_tbl, [4]=updator, [5]=max, [6]=gl, [7]=no_stop
	if (!lua_istable(L, 3))
	{
		printf("Particle definition %s did not return a parameter table\n", ps->name_def);
		lua_settop(L, 0);
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->i_want_to_die = TRUE;
		}
		return 0;
	}

	// Check base size from env
	lua_getfield(L, 2, "base_size");
	base_size = particle_lua_to_int_clamped(L, -1, 0, 0, 16384);
	lua_pop(L, 1);

	int raw_nb = particle_lua_to_int_clamped(L, 5, 1000, 1, 1000000);
	long long scaled_nb = ((long long)raw_nb * (long long)ps->density) / 100LL;
	if (scaled_nb < 1) scaled_nb = 1;
	if (scaled_nb > 1000000LL) scaled_nb = 1000000LL;
	int nb = (int)scaled_nb;
	bool no_stop = lua_toboolean(L, 7);

	float zoom = 1.0f;
	if (base_size > 0)
	{
		zoom = (((float)tile_w + (float)tile_h) / 2.0f) / (float)base_size;
	}

	lua_getglobal(L, "__fcts");
	if (!lua_istable(L, -1))
	{
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->nb = 0;
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->nb = 0;
			ps->i_want_to_die = TRUE;
		}
		lua_settop(L, 0);
		return 0;
	}
	int fcts_idx = lua_gettop(L);

	// Locate the updator
	if (lua_isfunction(L, 4))
	{
		lua_pushvalue(L, 4);
		l->updator_ref = luaL_ref(L, fcts_idx);
	}
	else
	{
		l->updator_ref = LUA_NOREF;
	}

	// Grab all parameters from def_tbl at index 3
	float rotate = 0.0f;
	float rotate_v = 0.0f;
	lua_getfield(L, 3, "system_rotation");
	if (lua_isnumber(L, -1)) {
		double d = (double)lua_tonumber(L, -1);
		if (isfinite(d)) rotate = (float)d;
	}
	lua_pop(L, 1);

	lua_getfield(L, 3, "system_rotationv");
	if (lua_isnumber(L, -1)) {
		double d = (double)lua_tonumber(L, -1);
		if (isfinite(d)) rotate_v = (float)d;
	}
	lua_pop(L, 1);

	lua_getfield(L, 3, "engine");
	int engine = particle_lua_to_int_clamped(L, -1, 0, 0, 16);
	lua_pop(L, 1);

	lua_getfield(L, 3, "blend_mode");
	int blend_mode = particle_lua_to_int_clamped(L, -1, 0, 0, 16);
	lua_pop(L, 1);

	lua_getfield(L, 3, "generator");
	if (lua_isfunction(L, -1))
	{
		l->generator_ref = luaL_ref(L, fcts_idx);
	}
	else
	{
		lua_pop(L, 1);
		l->generator_ref = LUA_NOREF;
	}

	if (l->generator_ref == LUA_NOREF)
	{
		lua_pushvalue(L, 3);
		lua_getfield(L, -1, "base");
		ps->base = particle_lua_to_int_clamped(L, -1, 0, INT_MIN, INT_MAX);
		lua_pop(L, 1);

		getinitfield(L, "life", &(ps->life_min), &(ps->life_max));

		getinitfield(L, "angle", &(ps->angle_min), &(ps->angle_max));
		getinitfield(L, "anglev", &(ps->anglev_min), &(ps->anglev_max));
		getinitfield(L, "anglea", &(ps->anglea_min), &(ps->anglea_max));

		getinitfield(L, "size", &(ps->size_min), &(ps->size_max));
		getinitfield(L, "sizev", &(ps->sizev_min), &(ps->sizev_max));
		getinitfield(L, "sizea", &(ps->sizea_min), &(ps->sizea_max));

		getinitfield(L, "r", &(ps->r_min), &(ps->r_max));
		getinitfield(L, "rv", &(ps->rv_min), &(ps->rv_max));
		getinitfield(L, "ra", &(ps->ra_min), &(ps->ra_max));

		getinitfield(L, "g", &(ps->g_min), &(ps->g_max));
		getinitfield(L, "gv", &(ps->gv_min), &(ps->gv_max));
		getinitfield(L, "ga", &(ps->ga_min), &(ps->ga_max));

		getinitfield(L, "b", &(ps->b_min), &(ps->b_max));
		getinitfield(L, "bv", &(ps->bv_min), &(ps->bv_max));
		getinitfield(L, "ba", &(ps->ba_min), &(ps->ba_max));

		getinitfield(L, "a", &(ps->a_min), &(ps->a_max));
		getinitfield(L, "av", &(ps->av_min), &(ps->av_max));
		getinitfield(L, "aa", &(ps->aa_min), &(ps->aa_max));
		lua_pop(L, 1);
	}

	// Push a special emitter
	lua_newtable(L);
	lua_newtable(L);
	lua_pushlightuserdata(L, l);
	lua_pushcclosure(L, particles_emit, 1);
	lua_setfield(L, -2, "emit");
#ifdef TE4_PARTICLE_RADIAL_H
	lua_pushlightuserdata(L, l);
	lua_pushboolean(L, 1);
	lua_pushcclosure(L, particles_emit, 2);
	lua_setfield(L, -2, "emitRadial");
#endif
	lua_setfield(L, -2, "ps");
	l->emit_ref = luaL_ref(L, fcts_idx);

	lua_settop(L, 0);

	// Allocate native particle arrays ONLY AFTER all potentially throwing Lua API calls succeed (R1).
	size_t batch = (size_t)nb;
	GLfloat *vertices = calloc(2u * 4u * batch, sizeof(GLfloat)); // 2 coords, 4 vertices per particle
	GLfloat *colors = calloc(4u * 4u * batch, sizeof(GLfloat)); // 4 color data, 4 vertices per particle
	GLshort *texcoords = calloc(2u * 4u * batch, sizeof(GLshort));
	particle_type *particles = calloc(batch, sizeof(particle_type));
	/* nb is clamped to [1, 1000000]. Allocate both masks as one block. */
	size_t words = (batch + 63u) / 64u;
	uint64_t *bits = calloc(words, 2 * sizeof(*bits));
	if (!vertices || !colors || !texcoords || !particles || !bits)
	{
		free(vertices);
		free(colors);
		free(texcoords);
		free(particles);
		free(bits);
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->nb = 0;
			ps->i_want_to_die = TRUE;
			SDL_UnlockMutex(ps->lock);
		} else {
			ps->nb = 0;
			ps->i_want_to_die = TRUE;
		}
		return 0;
	}

	// Publish buffers and initialized state under ps->lock (pt->lock is already held).
	if (ps->lock) SDL_LockMutex(ps->lock);
	ps->nb = nb;
	ps->no_stop = no_stop;
	ps->zoom = zoom;
	ps->batch_nb = 0;
	ps->vertices = vertices;
	ps->colors = colors;
	ps->texcoords = texcoords;
	ps->particles = particles;
	ps->alive_bits = bits;
	ps->negative_bits = bits + words;
	ps->alive_words = (int)words;
	ps->rotate = rotate;
	ps->rotate_v = rotate_v;
	ps->engine = engine;
	ps->blend_mode = blend_mode;
	free(ps->name_def);
	free(ps->args);
	ps->name_def = ps->args = NULL;
	ps->init = TRUE;
	if (ps->lock) SDL_UnlockMutex(ps->lock);
	return 0;
}

#ifdef __EMSCRIPTEN__
static char particle_chunk_cache_key;
static char particle_chunk_count_key;
static bool particle_chunk_cache_bypass = FALSE;
#define PARTICLE_CHUNK_CACHE_LIMIT 256

static void particles_clear_worker_chunk_caches(void)
{
	if (!threads) return;
	for (int i = 0; i < MAX_THREADS; ++i)
	{
		particle_thread *pt = &threads[i];
		if (!pt->L) continue;
		if (pt->lock) SDL_LockMutex(pt->lock);
		lua_pushlightuserdata(pt->L, &particle_chunk_cache_key);
		lua_pushnil(pt->L);
		lua_rawset(pt->L, LUA_REGISTRYINDEX);
		lua_pushlightuserdata(pt->L, &particle_chunk_count_key);
		lua_pushinteger(pt->L, 0);
		lua_rawset(pt->L, LUA_REGISTRYINDEX);
		if (pt->lock) SDL_UnlockMutex(pt->lock);
	}
}

static void particles_sync_cheat_cache(lua_State *L)
{
	bool cheat = FALSE;
	int top = lua_gettop(L);
	lua_getglobal(L, "config");
	if (lua_istable(L, -1))
	{
		lua_getfield(L, -1, "settings");
		if (lua_istable(L, -1))
		{
			lua_getfield(L, -1, "cheat");
			cheat = lua_toboolean(L, -1) ? TRUE : FALSE;
		}
	}
	lua_settop(L, top);
	if (cheat)
	{
		if (!particle_chunk_cache_bypass)
			particles_clear_worker_chunk_caches();
		particle_chunk_cache_bypass = TRUE;
	}
	else
	{
		particle_chunk_cache_bypass = FALSE;
	}
}
#endif

static int particle_load_chunk(lua_State *L, const char *path)
{
#ifdef __EMSCRIPTEN__
	if (particle_chunk_cache_bypass)
		return te4_lua_loadfilex(L, path, NULL);
	lua_pushlightuserdata(L, &particle_chunk_cache_key);
	lua_rawget(L, LUA_REGISTRYINDEX);
	if (lua_istable(L, -1))
	{
		lua_getfield(L, -1, path);
		if (lua_isfunction(L, -1))
		{
			lua_remove(L, -2);
			return 0;
		}
		lua_pop(L, 1);
	}
	lua_pop(L, 1);

	int err = te4_lua_loadfilex(L, path, NULL);
	if (err != 0) return err;

	if (lua_isfunction(L, -1))
	{
		if (lua_getupvalue(L, -1, 1) != NULL)
		{
			lua_pop(L, 1);
			return 0;
		}
		int fn_idx = lua_gettop(L);
		lua_pushlightuserdata(L, &particle_chunk_count_key);
		lua_rawget(L, LUA_REGISTRYINDEX);
		int count = (int)lua_tointeger(L, -1);
		lua_pop(L, 1);

		lua_pushlightuserdata(L, &particle_chunk_cache_key);
		lua_rawget(L, LUA_REGISTRYINDEX);
		if (!lua_istable(L, -1) || count >= PARTICLE_CHUNK_CACHE_LIMIT)
		{
			lua_pop(L, 1);
			lua_newtable(L);
			lua_pushlightuserdata(L, &particle_chunk_cache_key);
			lua_pushvalue(L, -2);
			lua_rawset(L, LUA_REGISTRYINDEX);
			count = 0;
		}
		lua_pushvalue(L, fn_idx);
		lua_setfield(L, -2, path);
		lua_pop(L, 1);

		lua_pushlightuserdata(L, &particle_chunk_count_key);
		lua_pushinteger(L, count + 1);
		lua_rawset(L, LUA_REGISTRYINDEX);
	}
	return 0;
#else
	return te4_lua_loadfilex(L, path, NULL);
#endif
}

static int particle_call_chunk(lua_State *L)
{
	lua_pushvalue(L, 1);
	int err = lua_pcall(L, 0, 5, 0);
#ifdef __EMSCRIPTEN__
	/* Reset cached chunk's environment so it never retains temporary args. */
	lua_pushvalue(L, LUA_GLOBALSINDEX);
	lua_setfenv(L, 1);
#endif
	return err;
}

// Runs on particles thread (caller holds pt->lock)
extern int docall (lua_State *L, int narg, int nret);
void thread_particle_init(particle_thread *pt, plist *l)
{
	if (!pt || !pt->L || !l || !l->ps) return;
	lua_State *L = pt->L;
	particle_call_ctx ctx;
	ctx.pt = pt;
	ctx.l = l;

	lua_settop(L, 0);
	int status = lua_cpcall(L, thread_particle_init_protected, &ctx);
	if (status != 0)
	{
		printf("Particle thread %d init protected error: %s\n",
			pt->id, particle_lua_err_str(L, -1));
		if (l->ps) {
			if (l->ps->lock) {
				SDL_LockMutex(l->ps->lock);
				l->ps->i_want_to_die = TRUE;
				SDL_UnlockMutex(l->ps->lock);
			} else {
				l->ps->i_want_to_die = TRUE;
			}
		}
	}
	lua_settop(L, 0);
}

static int thread_particle_die_unref_protected(lua_State *L)
{
	plist *l = (plist *)lua_touserdata(L, 1);
	lua_settop(L, 0);
	if (!l) return 0;

	lua_getglobal(L, "__fcts");
	if (lua_istable(L, -1))
	{
		int fcts_idx = lua_gettop(L);
		if (l->emit_ref != LUA_NOREF && l->emit_ref != LUA_REFNIL)
			luaL_unref(L, fcts_idx, l->emit_ref);
		if (l->updator_ref != LUA_NOREF && l->updator_ref != LUA_REFNIL)
			luaL_unref(L, fcts_idx, l->updator_ref);
		if (l->generator_ref != LUA_NOREF && l->generator_ref != LUA_REFNIL)
			luaL_unref(L, fcts_idx, l->generator_ref);
	}
	lua_settop(L, 0);
	return 0;
}

// Runs on particles thread (caller holds pt->lock)
plist * thread_particle_die(particle_thread *pt, plist *l)
{
	plist *lnext = l->next;
	lua_State *L = pt ? pt->L : NULL;
	particles_type *ps = l->ps;

	if (L)
	{
		lua_settop(L, 0);
		int status = lua_cpcall(L, thread_particle_die_unref_protected, l);
		if (status != 0)
		{
			fprintf(stderr, "Particle thread %d unref error: %s\n",
				pt ? pt->id : -1, particle_lua_err_str(L, -1));
		}
		lua_settop(L, 0);
	}
	l->emit_ref = LUA_NOREF;
	l->updator_ref = LUA_NOREF;
	l->generator_ref = LUA_NOREF;

	if (ps)
	{
		if (ps->lock) SDL_LockMutex(ps->lock);
		if (ps->texcoords) { free(ps->texcoords); ps->texcoords = NULL; }
		if (ps->vertices) { free(ps->vertices); ps->vertices = NULL; }
		if (ps->colors) { free(ps->colors); ps->colors = NULL; }
		particle_slots_free(ps);
		if (ps->args) { free(ps->args); ps->args = NULL; }
		if (ps->name_def) { free(ps->name_def); ps->name_def = NULL; }
		ps->init = FALSE;
		ps->alive = FALSE;
		ps->nb = 0;
		ps->batch_nb = 0;
		ps->l = NULL;
		if (ps->lock) SDL_UnlockMutex(ps->lock);
	}

	free(l);
	return lnext;
}

/* Native workers and the cooperative browser loop use the same Lua state
 * setup and exactly one particle simulation step per keyframe. */
static int init_particle_worker(particle_thread *pt)
{
	lua_State *L = te4_lua_new_state(TE4_LUA_STATE_PARTICLE);
	if (!L) {
		fprintf(stderr, "Unable to initialize a particle Lua state\n");
		SDL_LockMutex(pt->lock);
		pt->startup_ok = FALSE;
		pt->running = FALSE;
		SDL_UnlockMutex(pt->lock);
		if (pt->startup_sem) SDL_SignalSemaphore(pt->startup_sem);
		return -1;
	}
	lua_pushlightuserdata(L, pt);
	lua_setglobal(L, "__threaddata");
	lua_atpanic(L, particles_lua_panic_handler);
	luaopen_core(L);
	luaopen_particles(L);
	luaopen_shaders(L);
	pt->L = L;
	lua_newtable(L);
	lua_setglobal(L, "__fcts");
	luaL_dostring(L, "os.execute = nil os.getenv = nil os.remove = nil os.rename = nil");
	luaL_dostring(L, "function core.shader.allow() return true end");

	// Override "print" if requested
	if (no_debug)
	{
		lua_pushcfunction(L, noprint);
		lua_setglobal(L, "print");
	}

	// And run the lua engine pre init scripts
	if (!te4_lua_loadfilex(L, "/loader/pre-init.lua", NULL)) docall(L, 0, 0);
	else lua_pop(L, 1);
	lua_settop(L, 0);

	SDL_LockMutex(pt->lock);
	pt->startup_ok = TRUE;
	SDL_UnlockMutex(pt->lock);
	if (pt->startup_sem) SDL_SignalSemaphore(pt->startup_sem);

	return 0;
}

static bool step_particle_worker(particle_thread *pt)
{
	plist *prev, *l;
	SDL_LockMutex(pt->lock);
	if (!pt->running)
	{
		SDL_UnlockMutex(pt->lock);
		return false;
	}
	l = pt->list;
	prev = NULL;
	while (l)
	{
		bool should_process = FALSE;
		bool is_init = FALSE;
		if (l->ps && l->ps->lock)
		{
			SDL_LockMutex(l->ps->lock);
			should_process = l->ps->alive && !l->ps->i_want_to_die;
			is_init = l->ps->init;
			SDL_UnlockMutex(l->ps->lock);
		}
		if (should_process)
		{
			if (is_init) thread_particle_run(pt, l);
			else thread_particle_init(pt, l);

			prev = l;
			l = l->next;
		}
		else
		{
			plist *lnext = thread_particle_die(pt, l);

			// Remove dead ones
			if (!prev) pt->list = lnext;
			else prev->next = lnext;

			l = lnext;
		}
	}
	SDL_UnlockMutex(pt->lock);
	return true;
}

static void destroy_particle_worker(particle_thread *pt)
{
	plist *l;
	printf("Cleaning up particle thread %d\n", pt->id);

	// Cleanup
	SDL_LockMutex(pt->lock);
	l = pt->list;
	while (l)
		l = thread_particle_die(pt, l);
	pt->list = NULL;
	SDL_UnlockMutex(pt->lock);

	lua_close(pt->L);

	if (pt->keyframes) SDL_DestroySemaphore(pt->keyframes);
	SDL_DestroyMutex(pt->lock);
	printf("Cleaned up particle thread %d\n", pt->id);
}

#ifndef __EMSCRIPTEN__
int thread_particles(void *data)
{
	particle_thread *pt = data;
	if (init_particle_worker(pt)) return -1;
	for (;;)
	{
		SDL_LockMutex(pt->lock);
		bool keep_running = pt->running;
		SDL_UnlockMutex(pt->lock);
		if (!keep_running) break;

		// Wait for a keyframe
		SDL_WaitSemaphore(pt->keyframes);

		if (!step_particle_worker(pt)) break;
	}
	destroy_particle_worker(pt);
	return 0;
}
#endif

// Runs on main thread
// Signals all particles threads that some new keyframes have arrived
void thread_particle_new_keyframes(int nb_keyframes)
{
	if (!threads || MAX_THREADS <= 0) return;
	int i, j;
	for (i = 0; i < MAX_THREADS; i++)
	{
		for (j = 0; j < nb_keyframes; j++) {
#ifdef __EMSCRIPTEN__
			if (!step_particle_worker(&threads[i])) break;
#else
			SDL_SignalSemaphore(threads[i].keyframes);
#endif
		}
	}
}

// Runs on main thread
void thread_add(particles_type *ps)
{
	if (!threads || MAX_THREADS <= 0)
	{
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			ps->alive = FALSE;
			SDL_UnlockMutex(ps->lock);
		}
		return;
	}
	particle_thread *pt = &threads[cur_thread];

	// Insert it at the head of the list
	SDL_LockMutex(pt->lock);
	plist *l = malloc(sizeof(plist));
	if (!l)
	{
		SDL_UnlockMutex(pt->lock);
		if (ps->lock) {
			SDL_LockMutex(ps->lock);
			ps->i_want_to_die = TRUE;
			ps->alive = FALSE;
			SDL_UnlockMutex(ps->lock);
		}
		return;
	}
	l->pt = pt;
	l->ps = ps;
	l->generator_ref = LUA_NOREF;
	l->updator_ref = LUA_NOREF;
	l->emit_ref = LUA_NOREF;
	l->next = pt->list;
	pt->list = l;
	ps->l = l;
	ps->owner_pt = pt;
	SDL_UnlockMutex(pt->lock);

	cur_thread++;
	if (cur_thread >= MAX_THREADS) cur_thread = 0;
}

// Runs on main thread
void free_particles_thread()
{
	if (!threads) {
		te4_particle_snapshot_pool_destroy(&g_particle_snapshot_pool);
		return;
	}

	int i;
	for (i = 0; i < MAX_THREADS; i++)
	{
		particle_thread *pt = &threads[i];
#ifdef __EMSCRIPTEN__
		destroy_particle_worker(pt);
#else
		int status;
		if (!pt->thread) continue;

		printf("Destroying particle thread %d (waiting for mutex)\n", i);
		SDL_LockMutex(pt->lock);
		pt->running = FALSE;
		SDL_UnlockMutex(pt->lock);

		printf("Destroying particle thread %d\n", i);
		SDL_SignalSemaphore(pt->keyframes);
		printf("Destroying particle thread %d (waiting for thread %p)\n",
			i, (void *)pt->thread);
		SDL_WaitThread(pt->thread, &status);
		printf("Destroyed particle thread %d (%d)\n", i, status);
#endif
	}
	nb_threads = 0;
	MAX_THREADS = 0;
	free(threads);
	threads = NULL;
	te4_particle_snapshot_pool_destroy(&g_particle_snapshot_pool);
}

// Runs on main thread
void create_particles_thread()
{
	int i;

	// Previous ones
	if (threads)
	{
		free_particles_thread();
	}

	int requested = nb_cpus - 1;
	requested = (requested < 1) ? 1 : requested;
	threads = calloc((size_t)requested, sizeof(particle_thread));
	if (!threads)
	{
		fprintf(stderr, "Unable to allocate particle thread pool\n");
		MAX_THREADS = 0;
		return;
	}

	cur_thread = 0;
	int active = 0;
	for (i = 0; i < requested; i++)
	{
		particle_thread *pt = &threads[active];

		pt->id = nb_threads;
		pt->list = NULL;
		pt->lock = SDL_CreateMutex();
		pt->running = TRUE;
#ifdef __EMSCRIPTEN__
		if (!pt->lock || init_particle_worker(pt)) {
			if (pt->lock) SDL_DestroyMutex(pt->lock);
			pt->lock = NULL;
			pt->running = FALSE;
			continue;
		}
#else
		SDL_Thread *thread;
		pt->keyframes = SDL_CreateSemaphore(0);
		pt->startup_sem = SDL_CreateSemaphore(0);
		pt->startup_ok = FALSE;
		pt->thread = NULL;

		if (!pt->lock || !pt->keyframes || !pt->startup_sem)
		{
			fprintf(stderr, "Unable to create particle thread sync primitives\n");
			if (pt->startup_sem) { SDL_DestroySemaphore(pt->startup_sem); pt->startup_sem = NULL; }
			if (pt->keyframes) { SDL_DestroySemaphore(pt->keyframes); pt->keyframes = NULL; }
			if (pt->lock) { SDL_DestroyMutex(pt->lock); pt->lock = NULL; }
			pt->running = FALSE;
			continue;
		}

		thread = SDL_CreateThread(thread_particles, "particles", pt);
		if (thread == NULL)
		{
			printf("Unable to create particle thread: %s\n", SDL_GetError());
			SDL_DestroySemaphore(pt->startup_sem); pt->startup_sem = NULL;
			SDL_DestroySemaphore(pt->keyframes); pt->keyframes = NULL;
			SDL_DestroyMutex(pt->lock); pt->lock = NULL;
			pt->running = FALSE;
			continue;
		}
		SDL_WaitSemaphore(pt->startup_sem);
		SDL_DestroySemaphore(pt->startup_sem);
		pt->startup_sem = NULL;

		SDL_LockMutex(pt->lock);
		bool started = pt->startup_ok;
		SDL_UnlockMutex(pt->lock);
		if (!started)
		{
			int status = 0;
			SDL_WaitThread(thread, &status);
			SDL_DestroySemaphore(pt->keyframes); pt->keyframes = NULL;
			SDL_DestroyMutex(pt->lock); pt->lock = NULL;
			pt->running = FALSE;
			continue;
		}
		pt->thread = thread;
#endif
		nb_threads++;
		active++;

		printf("Creating particles thread %d\n", pt->id);
	}
	MAX_THREADS = active;
	if (MAX_THREADS == 0)
	{
		free(threads);
		threads = NULL;
	}
}
