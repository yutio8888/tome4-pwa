#if 0
# Run from the repository root with bash web/tests/particle_radial.c.
# Use the original C rng bindings and real Lua generators as the reference.
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
sed -n '/^static int rng_float(/,/^}/p; /^static int rng_range(/,/^}/p; /^static int rng_percent(/,/^}/p' src/core_lua.c > "$d/bindings.h"
${CC:-clang} -O2 -std=gnu11 -ffunction-sections -fdata-sections -Wl,--gc-sections ${CFLAGS:-} \
  -I"$d" -Isrc -Isrc/physfs $(pkg-config --cflags lua5.1 sdl3) \
  "$0" src/SFMT.c $(pkg-config --libs lua5.1 sdl3) -lm -o "$d/test"
"$d/test" $(grep -rl --include='*.lua' 'self.ps:emitRadial(' game/modules/tome/data/gfx/particles)
exit
#endif

#include <assert.h>
#define TE4_TEST_PARTICLE_RADIAL
#include "particles.c"
#include "bindings.h"

static void run(lua_State *L, const char *filename, particles_type *ps, int fast, int seed)
{
	assert(lua_gettop(L) == 0);
	if (luaL_loadfile(L, filename) || lua_pcall(L, 0, 3, 0)) {
		fprintf(stderr, "%s\n", lua_tostring(L, -1));
		abort();
	}
	assert(lua_istable(L, 1) && lua_isfunction(L, 2));
	lua_newtable(L);
	lua_getfield(L, 1, "generator");
	assert(lua_isfunction(L, -1));
	lua_rawseti(L, -2, 1);
	lua_setglobal(L, "__fcts");
	plist list = {.ps=ps, .generator_ref=1};
	lua_newtable(L);
	lua_newtable(L);
	lua_pushlightuserdata(L, &list);
	lua_pushcclosure(L, particles_emit, 1);
	lua_setfield(L, -2, "emit");
	if (fast) {
		lua_pushlightuserdata(L, &list);
		lua_pushboolean(L, 1);
		lua_pushcclosure(L, particles_emit, 2);
		lua_setfield(L, -2, "emitRadial");
		/* Fail if a preset silently uses the per-particle fallback. */
		lua_pushnil(L);
		lua_setfield(L, -2, "emit");
	}
	lua_setfield(L, -2, "ps");
	memset(ps->alive_bits, 0, ps->alive_words * 2 * sizeof(uint64_t));
	memset(ps->particles, 0, ps->nb * sizeof(particle_type));
	/* Both kinds of reserved slots must be left untouched. */
	for (int i = 3; i < ps->nb; i += 97) {
		particle_type slot = {.life=(i % 2 ? -3 : 8)};
		particle_install(ps, i, &slot);
	}
	init_gen_rand(seed);
	for (int step = 0; step < 13; ++step) {
		lua_pushvalue(L, 2);
		lua_pushvalue(L, 4);
		if (lua_pcall(L, 1, 0, 0)) {
			fprintf(stderr, "%s\n", lua_tostring(L, -1));
			abort();
		}
	}
	assert(ps->particles[0].life > 0);
	lua_settop(L, 0);
}

int main(int argc, char **argv)
{
	assert(argc >= 3);
	lua_State *L = luaL_newstate();
	luaL_openlibs(L);
	assert(!luaL_dostring(L, "tx=-4; ty=7; engine={Map={tile_w=32,tile_h=45}}; "
		"core={shader={active=function() return false end, allow=function() return false end}}"));
	lua_newtable(L);
	lua_pushcfunction(L, rng_float); lua_setfield(L, -2, "float");
	lua_pushcfunction(L, rng_range); lua_setfield(L, -2, "range");
	lua_pushcfunction(L, rng_percent); lua_setfield(L, -2, "percent");
	lua_setglobal(L, "rng");

	const int counts[] = {101, 4788, 16000}, densities[] = {1, 60, 100};
	const double radii[] = {1, 6, 10.125};
	int cases = 0;
	for (int file = 1; file < argc; ++file) {
		for (int j = 0; j < 3; ++j) {
			lua_pushnumber(L, radii[j]);
			lua_setglobal(L, "radius");
			particles_type ps = {.init=1, .nb=counts[j], .density=densities[j],
				.lock=SDL_CreateMutex(), .alive_words=(counts[j]+63)/64};
			size_t bytes = ps.nb * sizeof(particle_type);
			size_t bits = ps.alive_words * 2 * sizeof(uint64_t);
			ps.particles = malloc(bytes);
			ps.alive_bits = malloc(bits);
			ps.negative_bits = ps.alive_bits + ps.alive_words;
			particle_type *reference = malloc(bytes);
			uint64_t *mask = malloc(bits);
			assert(ps.lock && ps.particles && ps.alive_bits && reference && mask);
			run(L, argv[file], &ps, 0, 137 + cases);
			memcpy(reference, ps.particles, bytes);
			memcpy(mask, ps.alive_bits, bits);
			uint32_t next = gen_rand32();
			run(L, argv[file], &ps, 1, 137 + cases);
			if (gen_rand32() != next || memcmp(mask, ps.alive_bits, bits)
					|| memcmp(reference, ps.particles, bytes)) {
				fprintf(stderr, "radial mismatch: %s density %d\n", argv[file], ps.density);
				return 1;
			}
			free(mask);
			free(reference);
			free(ps.particles);
			free(ps.alive_bits);
			SDL_DestroyMutex(ps.lock);
			cases++;
		}
	}
	lua_close(L);
	printf("PASS %d radial presets, %d particle and RNG comparisons\n", argc - 1, cases);
	return 0;
}
