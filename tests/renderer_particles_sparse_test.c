#if 0
# Run from the repository root with bash tests/renderer_particles_sparse_test.c
# Link both real implementations against the same particle layout and Lua runtime.
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
git show fd7d294826:src/particles.c > "$d/parent.c"
sed -n '/^static void particles_update(/,/^}/p; /^static void do_shift(/,/^}/p; /^static int particles_emit(/,/^}/p' "$d/parent.c" |
    sed -E 's/\b(particles_update|do_shift|particles_emit)\b/old_\1/g' > "$d/reference.c"
cat src/particles.c "$d/reference.c" |
    sed -E 's/^static ((void|int) (old_)?(particles_update|do_shift|particles_emit)\()/\1/' > "$d/kernel.c"
lj=build/deps/luajit/linux-x64/release
${CC:-clang} -O3 -std=gnu11 -ffunction-sections -fdata-sections -Wl,--gc-sections ${CFLAGS:-} \
    -Isrc -Isrc/physfs -I"$lj/include" -DTE4_USE_LUAJIT=1 "$d/kernel.c" "$0" \
    -L"$lj/lib" -lluajit -lSDL3 -lm -ldl -o "$d/test"
"$d/test"
exit
#endif

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <SDL3/SDL.h>
#include <luajit-2.1/lauxlib.h>
#include "particles.h"

void particles_update(particles_type *, bool, bool);
void old_particles_update(particles_type *, bool, bool);
void do_shift(particles_type *, float, float);
void old_do_shift(particles_type *, float, float);
int particles_emit(lua_State *);
int old_particles_emit(lua_State *);

/* Replay identical random inputs and record every generator slot. */
static uint32_t seed;
static int slots[2760], calls;

uint32_t gen_rand32(void)
{
	return seed = seed * 1664525u + 1013904223u;
}

uint32_t rand_div(uint32_t n)
{
	return gen_rand32() % n;
}

static int generate(lua_State *L)
{
	int i = lua_tointeger(L, 1);
	assert(calls < 2760);
	slots[calls++] = i;
	lua_newtable(L);
	lua_pushinteger(L, (int)(gen_rand32() % 9) - 1);
	lua_setfield(L, -2, "life");
	lua_pushinteger(L, i - 1);
	lua_setfield(L, -2, "trail");
	lua_pushinteger(L, i);
	lua_setfield(L, -2, "x");
	return 1;
}

static int emit(lua_State *L, particles_type *ps, lua_CFunction fn, int count, bool custom)
{
	plist list = {.ps = ps, .generator_ref = custom ? 1 : LUA_NOREF};
	calls = 0;
	lua_pushlightuserdata(L, &list);
	lua_pushcclosure(L, fn, 1);
	lua_pushnil(L);
	lua_pushinteger(L, count);
	lua_call(L, 2, 1);
	int result = lua_tointeger(L, -1);
	lua_pop(L, 1);
	return result;
}

static particles_type create(int n, int live, int engine)
{
	particles_type ps = {
		.lock = SDL_CreateMutex(), .init = true, .alive = true, .engine = engine,
		.nb = n, .density = 100, .life_min = 1, .life_max = 5, .size_max = 9,
		.angle_max = 360, .anglev_max = 3, .rotate_v = 0.25f,
		.particles = calloc(n, sizeof(particle_type)), .alive_words = (n + 63) / 64,
		.vertices = calloc(n * 8, sizeof(float)), .colors = calloc(n * 16, sizeof(float)),
		.texcoords = calloc(n * 8, sizeof(int16_t))
	};
	ps.alive_bits = calloc(ps.alive_words * 2, sizeof(uint64_t));
	assert(ps.lock && ps.particles && ps.vertices && ps.colors && ps.texcoords && ps.alive_bits);
	ps.negative_bits = ps.alive_bits + ps.alive_words;
	for (int j = 0; j < live; ++j) {
		int i = j * n / live;
		ps.particles[i] = (particle_type){
			.life = 100000, .trail = engine ? i - 1 : 0, .x = i, .y = -i,
			.xv = 0.75f, .yv = -0.5f, .xa = 0.01f, .size = 2, .sizev = 0.1f,
			.r = 1, .a = 1, .gv = 0.125f, .ba = 0.01f
		};
		ps.alive_bits[i / 64] |= UINT64_C(1) << (i % 64);
	}
	return ps;
}

static void destroy(particles_type *ps)
{
	SDL_DestroyMutex(ps->lock);
	free(ps->particles);
	free(ps->alive_bits);
	free(ps->vertices);
	free(ps->colors);
	free(ps->texcoords);
}

static void compare(const particles_type *a, const particles_type *b)
{
	int n = a->nb;
	assert(a->batch_nb == b->batch_nb && a->alive == b->alive);
	assert(a->rotate == b->rotate && a->recompile == b->recompile);
	assert(!memcmp(a->particles, b->particles, n * sizeof(particle_type)));
	assert(!memcmp(a->vertices, b->vertices, n * 8 * sizeof(float)));
	assert(!memcmp(a->colors, b->colors, n * 16 * sizeof(float)));
	assert(!memcmp(a->texcoords, b->texcoords, n * 8 * sizeof(int16_t)));
	for (int i = 0; i < b->alive_words * 64; ++i) {
		int life = i < n ? b->particles[i].life : 0;
		uint64_t bit = UINT64_C(1) << (i % 64);
		assert(!!(b->alive_bits[i / 64] & bit) == (life > 0));
		assert(!!(b->negative_bits[i / 64] & bit) == (life < 0));
	}
}

static void stress(lua_State *L, int n, int engine)
{
	particles_type a = create(n, n, engine), b = create(n, n, engine);
	for (int i = 0; i < n; ++i) {
		particle_type *p = a.particles + i;
		p->life = 1 + i % 5;
		p->vel = 0.5f;
		p->dirv = 0.2f;
		if (i == 2) p->trail = n;
		if (i == 3) p->trail = n - 1;
		if (i == 4) p->life = 999999;
		b.particles[i] = *p;
	}
	for (int tick = 0; tick < 300; ++tick) {
		if (tick > 6) {
			int trace[2760], count = tick % 7 ? n / 8 + 1 : n;
			bool custom = tick % 3 == 0;
			seed = tick;
			int result = emit(L, &a, old_particles_emit, count, custom);
			uint32_t expected = seed;
			int length = calls;
			memcpy(trace, slots, length * sizeof(int));
			seed = tick;
			assert(emit(L, &b, particles_emit, count, custom) == result);
			assert(seed == expected && length == calls && !memcmp(trace, slots, length * sizeof(int)));
			compare(&a, &b);
		}
		a.no_stop = b.no_stop = tick % 3 == 0;
		old_particles_update(&a, true, false);
		particles_update(&b, true, false);
		compare(&a, &b);
		old_do_shift(&a, 1, -2);
		do_shift(&b, 1, -2);
		old_particles_update(&a, true, true);
		particles_update(&b, true, true);
		compare(&a, &b);
	}
	destroy(&a);
	destroy(&b);
}

static double measure(particles_type *group, void (*update)(particles_type *, bool, bool))
{
	clock_t start = clock();
	for (int i = 0; i < 300; ++i)
		for (int j = 0; j < 9; ++j) update(group + j, true, false);
	return (clock() - start) * 1e6 / CLOCKS_PER_SEC / 300;
}

static double median(double values[7])
{
	for (int i = 1; i < 7; ++i)
		for (int j = i; j && values[j] < values[j-1]; --j) {
			double tmp = values[j];
			values[j] = values[j-1];
			values[j-1] = tmp;
		}
	return values[3];
}

static void benchmark(int live)
{
	particles_type a[9], b[9];
	double full[7], sparse[7];
	for (int j = 0; j < 9; ++j) {
		a[j] = create(2760, live, 0);
		b[j] = create(2760, live, 0);
	}
	for (int i = 0; i < 7; ++i) {
		if (i % 2) sparse[i] = measure(b, particles_update);
		full[i] = measure(a, old_particles_update);
		if (!(i % 2)) sparse[i] = measure(b, particles_update);
		for (int j = 0; j < 9; ++j) compare(a + j, b + j);
	}
	double before = median(full), after = median(sparse);
	printf("%4d live/emitter: %.3f -> %.3f us per nine emitters (%.3fx)\n",
		live, before, after, before / after);
	for (int j = 0; j < 9; ++j) {
		destroy(a + j);
		destroy(b + j);
	}
}

int main(void)
{
	lua_State *L = luaL_newstate();
	assert(L);
	lua_newtable(L);
	lua_pushcfunction(L, generate);
	lua_rawseti(L, -2, 1);
	lua_setglobal(L, "__fcts");
	int sizes[] = {1, 63, 64, 65, 2760}, loads[] = {0, 1, 36, 400, 2760};
	for (int i = 0; i < 5; ++i) {
		stress(L, sizes[i], 0);
		stress(L, sizes[i], 1);
	}
	lua_close(L);
	for (int i = 0; i < 5; ++i) benchmark(loads[i]);
	puts("Particle equivalence passed");
	return 0;
}
