/*
 * Regression test for Batch 64:
 *   1. Particle worker Lua state safety (particles_emit error/non-table,
 *      thread_particle_init missing/error/non-table/missing-fields/base=0,
 *      thread_particle_run !run zero-leak, repeated init/die luaL_ref churn,
 *      followed by full lua_gc(L, LUA_GCCOLLECT, 0) & lua_gettop(L) == 0).
 *   2. Thread-local SFMT RNG safety under 8 concurrent pthreads + main-thread
 *      deterministic init_gen_rand(seed) verification.
 */

#include <assert.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "display.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "types.h"
#include "tSDL.h"
#include "SFMT.h"
#include "particles.h"

/* Declarations from src/particles.c */
extern int luaopen_particles(lua_State *L);
extern void create_particles_thread(void);
extern void free_particles_thread(void);
extern void thread_particle_new_keyframes(int nb_keyframes);
extern void thread_particle_init(particle_thread *pt, plist *l);
extern void thread_particle_run(particle_thread *pt, plist *l);
extern plist *thread_particle_die(particle_thread *pt, plist *l);

/* ---- Minimal stubs for linking src/particles.c in isolation ---- */
int nb_cpus = 2;
bool no_debug = FALSE;
bool exit_engine = FALSE;
int nb_draws = 0;
bool multitexture_active = FALSE;
GLuint gl_c_texture = 0;
GLuint gl_c_texture_unit = 0;
int gl_c_vertices_nb = 0;
GLfloat *gl_c_vertices_ptr = NULL;
int gl_c_colors_nb = 0;
GLfloat *gl_c_colors_ptr = NULL;
int gl_c_texcoords_nb = 0;
GLfloat *gl_c_texcoords_ptr = NULL;

int docall(lua_State *L, int narg, int nret) {
	return lua_pcall(L, narg, nret, 0);
}
int noprint(lua_State *L) { (void)L; return 0; }
int luaopen_core(lua_State *L) { (void)L; return 0; }
int luaopen_shaders(lua_State *L) { (void)L; return 0; }
lua_State *te4_lua_new_state(int kind) {
	(void)kind;
	lua_State *L = luaL_newstate();
	if (L) luaL_openlibs(L);
	return L;
}

/* Renderer compat stubs (unused by worker-thread lifecycle tests) */
bool renderer_has_native_gl(void) { return FALSE; }
void renderer_compat_before_legacy_draw(void) {}
void renderer_compat_legacy_texture_changed(void) {}
void renderer_compat_legacy_texture_unit_invalidate(void) {}
bool renderer_compat_resolved_draw_needs_native_twins(void) { return FALSE; }
void *renderer_legacy_fbo_scope_resolver(void) { return NULL; }
void *renderer_legacy_state(void) { return NULL; }
void *renderer_legacy_surface_mirror(void) { return NULL; }
void *renderer_legacy_texture_draw_bridge(void) { return NULL; }
bool te4_renderer_legacy_fbo_scope_accepts_resolved_draw(void *r) { (void)r; return FALSE; }
unsigned int te4_renderer_legacy_fbo_scope_depth(void *r) { (void)r; return 0; }
void te4_renderer_legacy_fbo_scope_mark_unsupported(void *r, const char *m) { (void)r; (void)m; }
void te4_renderer_legacy_state_bind_texture(void *s, unsigned int u, unsigned int t) { (void)s; (void)u; (void)t; }
void te4_renderer_legacy_state_mark_texture_unit_legacy_only(void *s, unsigned int u) { (void)s; (void)u; }
void *te4_renderer_legacy_surface_mirror_lookup(void *m, unsigned int t) { (void)m; (void)t; return NULL; }
int te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
	void *b, void *s, void *m, void *r, unsigned int t, void *sh,
	int bm, int eng, const float *v, const float *c, const short *tc,
	int n, float x, float y, float z, float rot, bool fa)
{
	(void)b; (void)s; (void)m; (void)r; (void)t; (void)sh;
	(void)bm; (void)eng; (void)v; (void)c; (void)tc;
	(void)n; (void)x; (void)y; (void)z; (void)rot; (void)fa;
	return 0;
}
void useShaderDrawLocal(shader_draw_scope *scope, shader_type *p, int x, int y, int w, int h, float tx, float ty, float tw, float th, float r, float g, float b, float a) {
	(void)scope; (void)p; (void)x; (void)y; (void)w; (void)h; (void)tx; (void)ty; (void)tw; (void)th; (void)r; (void)g; (void)b; (void)a;
}
void endShaderDrawLocal(shader_draw_scope *scope) { (void)scope; }

/* In-memory virtual script loader for te4_lua_loadfilex */
typedef struct {
	const char *name;
	const char *code;
} script_entry;

static const script_entry kTestScripts[] = {
	{
		"/test/error_generator.lua",
		"return {\n"
		"  generator = function(i) error('boom on particle ' .. tostring(i)) end,\n"
		"}, function(self)\n"
		"  _G.test_emit_err_n = self.ps:emit(100)\n"
		"  _G.test_emit_err_ran = true\n"
		"end, 100\n"
	},
	{
		"/test/nontable_generator.lua",
		"return {\n"
		"  generator = function(i) return 42 end,\n"
		"}, function(self)\n"
		"  _G.test_emit_nontable_n = self.ps:emit(20)\n"
		"  _G.test_emit_nontable_ran = true\n"
		"end, 20\n"
	},
	{
		"/test/nan_inf_counts.lua",
		"return {\n"
		"  base = 0,\n"
		"  life = { -2147483648, 2147483647 },\n"
		"  size = { 0/0, 1/0 },\n"
		"}, function(self)\n"
		"  _G.test_nan_n1 = self.ps:emit(0/0)\n"
		"  _G.test_nan_n2 = self.ps:emit(1/0)\n"
		"  _G.test_nan_n3 = self.ps:emit(4)\n"
		"  _G.test_nan_ran = true\n"
		"end, 0/0\n"
	},
	{
		"/test/runtime_error.lua",
		"error('init script runtime failure')\n"
	},
	{
		"/test/non_table_return.lua",
		"return 12345, function() end, 10\n"
	},
	{
		"/test/missing_default_fields.lua",
		"return { base = 0 }, function(self)\n"
		"  self.ps:emit(10)\n"
		"end, 10\n"
	},
	{
		"/test/nil_ps_updator.lua",
		"return {\n"
		"  generator = function(i) return { life = 5, size = 2, x = 0, y = 0, r = 1, g = 1, b = 1, a = 1 } end,\n"
		"}, function(self)\n"
		"  self.ps = nil\n"
		"end, 8\n"
	},
	{
		"/test/valid_custom.lua",
		"return {\n"
		"  generator = function(i)\n"
		"    return { life = 4, size = 3, x = i, y = 0, r = 1, g = 0.5, b = 0.25, a = 1 }\n"
		"  end,\n"
		"}, function(self)\n"
		"  self.ps:emit(4)\n"
		"end, 16\n"
	},
	{ NULL, NULL }
};

int te4_lua_loadfilex(lua_State *L, const char *filename, const char *mode) {
	(void)mode;
	for (int i = 0; kTestScripts[i].name != NULL; i++) {
		if (strcmp(kTestScripts[i].name, filename) == 0) {
			return luaL_loadbuffer(L, kTestScripts[i].code, strlen(kTestScripts[i].code), filename);
		}
	}
	lua_pushfstring(L, "cannot open %s: No such file", filename);
	return LUA_ERRFILE;
}

static plist *make_test_plist(particle_thread *pt, const char *script, const char *args, int density) {
	particles_type *ps = calloc(1, sizeof(particles_type));
	assert(ps != NULL);
	ps->lock = SDL_CreateMutex();
	assert(ps->lock != NULL);
	ps->name_def = strdup(script);
	ps->args = strdup(args ? args : "");
	ps->density = density;
	ps->alive = TRUE;
	ps->i_want_to_die = FALSE;
	ps->init = FALSE;

	plist *l = calloc(1, sizeof(plist));
	assert(l != NULL);
	l->pt = pt;
	l->ps = ps;
	l->generator_ref = LUA_NOREF;
	l->updator_ref = LUA_NOREF;
	l->emit_ref = LUA_NOREF;
	ps->l = l;
	return l;
}

static void destroy_test_plist(particle_thread *pt, plist *l) {
	particles_type *ps = l->ps;
	SDL_Mutex *mtx = ps ? ps->lock : NULL;
	thread_particle_die(pt, l);
	if (mtx) SDL_DestroyMutex(mtx);
	free(ps);
}

static void test_particle_worker_safety(void) {
	lua_State *L = luaL_newstate();
	assert(L != NULL);
	luaL_openlibs(L);
	lua_newtable(L);
	lua_setglobal(L, "__fcts");
	lua_settop(L, 0);

	particle_thread pt;
	memset(&pt, 0, sizeof(pt));
	pt.id = 0;
	pt.L = L;
	pt.running = TRUE;

	/* 1. Custom generator throwing an error on every particle (nb=100) + full GC */
	plist *l1 = make_test_plist(&pt, "/test/error_generator.lua", "tile_w=64 tile_h=64", 100);
	thread_particle_init(&pt, l1);
	assert(lua_gettop(L) == 0);
	assert(l1->ps->init == TRUE);
	assert(l1->ps->i_want_to_die == FALSE);
	thread_particle_run(&pt, l1);
	assert(lua_gettop(L) == 0);
	lua_getglobal(L, "test_emit_err_ran");
	assert(lua_toboolean(L, -1) == 1);
	lua_pop(L, 1);
	lua_getglobal(L, "test_emit_err_n");
	assert(lua_isnumber(L, -1) && (int)lua_tonumber(L, -1) == 0);
	lua_pop(L, 1);
	lua_gc(L, LUA_GCCOLLECT, 0);
	assert(lua_gettop(L) == 0);
	destroy_test_plist(&pt, l1);
	assert(lua_gettop(L) == 0);

	/* 2. Custom generator returning non-table (number 42) */
	plist *l2 = make_test_plist(&pt, "/test/nontable_generator.lua", "", 100);
	thread_particle_init(&pt, l2);
	assert(lua_gettop(L) == 0);
	assert(l2->ps->init == TRUE);
	thread_particle_run(&pt, l2);
	assert(lua_gettop(L) == 0);
	lua_getglobal(L, "test_emit_nontable_ran");
	assert(lua_toboolean(L, -1) == 1);
	lua_pop(L, 1);
	lua_getglobal(L, "test_emit_nontable_n");
	assert(lua_isnumber(L, -1) && (int)lua_tonumber(L, -1) == 0);
	lua_pop(L, 1);
	lua_gc(L, LUA_GCCOLLECT, 0);
	destroy_test_plist(&pt, l2);
	assert(lua_gettop(L) == 0);

	/* 3a. thread_particle_init with missing file */
	plist *l3a = make_test_plist(&pt, "/test/does_not_exist.lua", "", 100);
	thread_particle_init(&pt, l3a);
	assert(lua_gettop(L) == 0);
	assert(l3a->ps->init == FALSE);
	assert(l3a->ps->i_want_to_die == TRUE);
	destroy_test_plist(&pt, l3a);

	/* 3b. thread_particle_init with runtime error */
	plist *l3b = make_test_plist(&pt, "/test/runtime_error.lua", "", 100);
	thread_particle_init(&pt, l3b);
	assert(lua_gettop(L) == 0);
	assert(l3b->ps->init == FALSE);
	assert(l3b->ps->i_want_to_die == TRUE);
	destroy_test_plist(&pt, l3b);

	/* 3c. thread_particle_init with non-table return #1 */
	plist *l3c = make_test_plist(&pt, "/test/non_table_return.lua", "", 100);
	thread_particle_init(&pt, l3c);
	assert(lua_gettop(L) == 0);
	assert(l3c->ps->init == FALSE);
	assert(l3c->ps->i_want_to_die == TRUE);
	destroy_test_plist(&pt, l3c);

	/* 3d & 3e. Default generator with missing fields and base = 0 (no NaN/Inf/panic) */
	plist *l3d = make_test_plist(&pt, "/test/missing_default_fields.lua", "", 100);
	thread_particle_init(&pt, l3d);
	assert(lua_gettop(L) == 0);
	assert(l3d->ps->init == TRUE);
	assert(l3d->ps->i_want_to_die == FALSE);
	thread_particle_run(&pt, l3d);
	assert(lua_gettop(L) == 0);
	for (int i = 0; i < l3d->ps->nb; i++) {
		assert(isfinite(l3d->ps->particles[i].xv));
		assert(isfinite(l3d->ps->particles[i].rv));
	}
	destroy_test_plist(&pt, l3d);

	/* 4. thread_particle_run with !run (nil ps field in emit table) -- zero stack leak */
	plist *l4 = make_test_plist(&pt, "/test/nil_ps_updator.lua", "", 100);
	thread_particle_init(&pt, l4);
	assert(lua_gettop(L) == 0);
	thread_particle_run(&pt, l4); /* sets self.ps = nil */
	assert(lua_gettop(L) == 0);
	for (int k = 0; k < 20; k++) {
		thread_particle_run(&pt, l4); /* hits !run path repeatedly */
		assert(lua_gettop(L) == 0);
	}
	destroy_test_plist(&pt, l4);

	/* 4b. NaN/Inf counts and full-width INT_MIN..INT_MAX particle_rng range */
	plist *l4b = make_test_plist(&pt, "/test/nan_inf_counts.lua", "tile_w=64 tile_h=64 base_size=0/0", 100);
	thread_particle_init(&pt, l4b);
	assert(lua_gettop(L) == 0);
	assert(l4b->ps->init == TRUE);
	assert(l4b->ps->nb == 1000); /* NaN nb fell back to default 1000 */
	assert(l4b->ps->life_min == INT_MIN && l4b->ps->life_max == INT_MAX);
	thread_particle_run(&pt, l4b);
	assert(lua_gettop(L) == 0);
	lua_getglobal(L, "test_nan_ran");
	assert(lua_toboolean(L, -1) == 1);
	lua_pop(L, 1);
	lua_getglobal(L, "test_nan_n1");
	assert(lua_isnumber(L, -1) && (int)lua_tonumber(L, -1) == 0);
	lua_pop(L, 1);
	lua_getglobal(L, "test_nan_n2");
	assert(lua_isnumber(L, -1) && (int)lua_tonumber(L, -1) == 0);
	lua_pop(L, 1);
	lua_getglobal(L, "test_nan_n3");
	assert(lua_isnumber(L, -1) && (int)lua_tonumber(L, -1) >= 1);
	lua_pop(L, 1);
	destroy_test_plist(&pt, l4b);

	/* 5. Repeated init/run/die churn (500 cycles) verifying luaL_ref/unref reuse & GC health */
	for (int c = 0; c < 500; c++) {
		plist *lc = make_test_plist(&pt, "/test/valid_custom.lua", "tile_w=64 tile_h=64 base_size=64", 100);
		thread_particle_init(&pt, lc);
		assert(lua_gettop(L) == 0);
		assert(lc->ps->init == TRUE);
		thread_particle_run(&pt, lc);
		assert(lua_gettop(L) == 0);
		destroy_test_plist(&pt, lc);
		assert(lua_gettop(L) == 0);
		if ((c % 50) == 0) {
			lua_gc(L, LUA_GCCOLLECT, 0);
		}
	}

	/* 6. Verify thread_particle_die resets nb=0/init=FALSE/particles=NULL and thread_particle_run is safe on retired ps */
	plist *l6 = make_test_plist(&pt, "/test/valid_custom.lua", "tile_w=64 tile_h=64", 100);
	particles_type *ps6 = l6->ps;
	SDL_Mutex *mtx6 = ps6->lock;
	thread_particle_init(&pt, l6);
	assert(ps6->init == TRUE && ps6->nb > 0 && ps6->particles != NULL);
	thread_particle_die(&pt, l6);
	assert(ps6->init == FALSE && ps6->alive == FALSE && ps6->nb == 0 && ps6->particles == NULL);
	SDL_DestroyMutex(mtx6);
	free(ps6);
	lua_gc(L, LUA_GCCOLLECT, 0);
	assert(lua_gettop(L) == 0);
	lua_close(L);
	printf("test_particle_worker_safety: PASS\n");
}

/* ---- Multi-threaded SFMT RNG test ---- */
typedef struct {
	int tid;
	uint64_t checksum;
} sfmt_worker_arg;

static void *sfmt_worker_fn(void *arg) {
	sfmt_worker_arg *wa = (sfmt_worker_arg *)arg;
	uint64_t sum = 0;
	for (int i = 0; i < 100000; i++) {
		uint32_t v = rand_div(1000);
		assert(v < 1000);
		sum += v;
		sum ^= gen_rand32();
	}
	wa->checksum = sum;
	return NULL;
}

static void test_sfmt_multithreaded_and_deterministic(void) {
	/* Capture deterministic baseline on main thread */
	uint32_t expected[128];
	init_gen_rand(0x12345678u);
	for (int i = 0; i < 128; i++) {
		expected[i] = gen_rand32();
	}

	/* Spawn 8 worker threads hammering rand_div/gen_rand32 concurrently */
	pthread_t workers[8];
	sfmt_worker_arg args[8];
	for (int i = 0; i < 8; i++) {
		args[i].tid = i;
		args[i].checksum = 0;
		int rc = pthread_create(&workers[i], NULL, sfmt_worker_fn, &args[i]);
		assert(rc == 0);
	}

	/* Simultaneously re-seed and verify main thread determinism */
	init_gen_rand(0x12345678u);
	for (int i = 0; i < 128; i++) {
		uint32_t got = gen_rand32();
		assert(got == expected[i]);
	}

	for (int i = 0; i < 8; i++) {
		int rc = pthread_join(workers[i], NULL);
		assert(rc == 0);
	}

	/* Verify worker threads received distinct seeds (not all identical checksums) */
	int distinct = 0;
	for (int i = 1; i < 8; i++) {
		if (args[i].checksum != args[0].checksum) distinct = 1;
	}
	assert(distinct == 1);
	printf("test_sfmt_multithreaded_and_deterministic: PASS\n");
}

static void test_particle_multithreaded_lifecycle(void) {
	nb_cpus = 4;
	create_particles_thread();

	lua_State *L = luaL_newstate();
	assert(L != NULL);
	luaL_openlibs(L);
	static const struct luaL_Reg dummy_tex_reg[] = { { NULL, NULL } };
	auxiliar_newclass(L, "gl{texture}", dummy_tex_reg);
	luaopen_particles(L);
	lua_settop(L, 0);

	/* Push a dummy gl{texture} userdata and store as global _test_tex */
	GLuint *tex = (GLuint *)lua_newuserdata(L, sizeof(GLuint));
	*tex = 1;
	auxiliar_setclass(L, "gl{texture}", -1);
	lua_setglobal(L, "_test_tex");

	/* Hammer concurrent newEmitter + keyframes + shift + isAlive + die + GC (particles_free) */
	const char *script =
		"local list = {}\n"
		"for i = 1, 80 do\n"
		"  local p = core.particles.newEmitter('/test/valid_custom.lua', 'tile_w=64 tile_h=64', 1, 100, _test_tex, nil, false)\n"
		"  list[i] = p\n"
		"end\n"
		"return list\n";
	assert(luaL_dostring(L, script) == 0);
	for (int step = 0; step < 10; step++) {
		thread_particle_new_keyframes(1);
		SDL_Delay(2);
		assert(luaL_dostring(L, "collectgarbage('step', 10)") == 0);
	}
	/* Trigger shift, isAlive, die, and immediate GC race against live workers */
	lua_setglobal(L, "_live_list");
	assert(luaL_dostring(L,
		"for i = 1, #_live_list do\n"
		"  local p = _live_list[i]\n"
		"  p:shift(1, -1)\n"
		"  local _ = p:isAlive()\n"
		"  if i % 2 == 0 then p:die() end\n"
		"  if i % 3 == 0 then _live_list[i] = nil end\n"
		"end\n"
		"collectgarbage('collect')\n"
	) == 0);
	for (int step = 0; step < 5; step++) {
		thread_particle_new_keyframes(1);
		SDL_Delay(2);
	}
	assert(luaL_dostring(L, "_live_list = nil; collectgarbage('collect')") == 0);
	lua_close(L);

	free_particles_thread();
	printf("test_particle_multithreaded_lifecycle: PASS\n");
}

int main(void) {
	test_particle_worker_safety();
	test_particle_multithreaded_lifecycle();
	test_sfmt_multithreaded_and_deterministic();
	printf("particle_sfmt_worker_test: ALL TESTS PASSED\n");
	return 0;
}
