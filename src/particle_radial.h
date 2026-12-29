/* Numeric kernel for stock radial bursts and breaths. Only the
 * cooperative Web worker opts in. Unlike a Lua generator, this must never
 * call Lua or allocate while holding the emitter lock. */
#ifndef TE4_PARTICLE_RADIAL_H
#define TE4_PARTICLE_RADIAL_H

#include <math.h>
#include "SFMT.h"

typedef struct {
	double radius, distance;
	float angle_min, angle_max;
	int lo[4], hi[4];
	int life, size, filled, gray, fixed_alpha, outward, cone;
	float gv, ga;
} particle_radial;

static int particle_radial_flag(lua_State *L, const char *key)
{
	lua_getfield(L, -1, key);
	int value = lua_toboolean(L, -1);
	lua_pop(L, 1);
	return value;
}

static double particle_radial_number(lua_State *L, const char *key)
{
	lua_getfield(L, -1, key);
	double value = luaL_checknumber(L, -1);
	lua_pop(L, 1);
	if (!isfinite(value) || fabs(value) > 1e10)
		luaL_error(L, "invalid radial particle parameter: %s", key);
	return value;
}

/* Called with the options table on top. Like rng.range and rng.float,
 * accept reversed endpoints (in particular ice and temporal effects). */
static void particle_radial_read(lua_State *L, particle_radial *p)
{
	static const char *channels[] = {"r", "g", "b", "a"};
	luaL_checktype(L, -1, LUA_TTABLE);
	p->gray = particle_radial_flag(L, "gray");
	p->fixed_alpha = particle_radial_flag(L, "fixed_alpha");
	p->outward = particle_radial_flag(L, "outward");
	p->filled = particle_radial_flag(L, "filled");
	p->cone = particle_radial_flag(L, "cone");
	for (int i = 0; i < 4; ++i) {
		if (p->gray && (i == 1 || i == 2)) continue;
		lua_getfield(L, -1, channels[i]);
		luaL_checktype(L, -1, LUA_TTABLE);
		lua_rawgeti(L, -1, 1);
		lua_rawgeti(L, -2, 2);
		int a = particle_lua_to_int_clamped(L, -2, 0, 0, 255);
		int b = particle_lua_to_int_clamped(L, -1, 0, 0, 255);
		p->lo[i] = a < b ? a : b;
		p->hi[i] = a < b ? b : a;
		lua_pop(L, 3);
	}
	lua_getfield(L, -1, "life");
	p->life = particle_lua_to_int_clamped(L, -1, 24, 1, 1000);
	lua_pop(L, 1);
	lua_getfield(L, -1, "size");
	p->size = particle_lua_to_int_clamped(L, -1, 3, 1, 1000);
	lua_pop(L, 1);
	getparticulefield(L, "gv", &p->gv);
	getparticulefield(L, "ga", &p->ga);
	p->radius = particle_radial_number(L, "radius");
	p->distance = particle_radial_number(L, "distance");
	if (p->radius < 0 || p->distance < 0)
		luaL_error(L, "invalid radial particle dimensions");
	if (p->cone) {
		double dir = particle_radial_number(L, "dir");
		double spread = fabs(particle_radial_number(L, "spread"));
		p->angle_min = (float)(dir - spread);
		p->angle_max = (float)(dir + spread);
	} else {
		p->angle_min = 0;
		p->angle_max = 360;
	}
}

static inline float particle_radial_colour(const particle_radial *p, int c)
{
	return (float)((p->lo[c] + rand_div(1 + p->hi[c] - p->lo[c])) / 255.0);
}

static inline particle_type particle_radial_generate(const particle_radial *p, int wave)
{
	/* Match rng.float's float input conversion, math.rad's double precision
	 * and the exact draw order, including the independent alpha draw. */
	const double rad = 3.14159265358979323846 / 180.0;
	const double angle = genrand_real(p->angle_min, p->angle_max) * rad;
	const double r = p->cone ? 0 : p->filled ? genrand_real(0, (float)(p->distance / 2))
		: genrand_real((float)(p->distance - (p->outward ? 12 : 5)), (float)p->distance);
	const int stationary = rand_div(100) < 40;
	particle_type v = {0};
	v.life = p->life;
	v.trail = 1;
	v.size = (float)p->size;
	v.ox = v.x = (float)(r * cos(angle));
	v.oy = v.y = (float)(r * sin(angle));
	v.dir = (float)angle;
	/* Shadow flash draws one shared shade before its direction/velocity. */
	if (p->gray) v.r = v.g = v.b = particle_radial_colour(p, 0);
	if (p->cone) {
		double speed = p->distance * ((24 - wave * 1.4) / 24) / 12;
		v.size = (float)(12 - (12 - wave) * 0.7);
		v.vel = (float)genrand_real((float)(speed * 0.6), (float)(speed * 1.2));
	} else if (p->filled) {
		v.vel = (float)(p->distance / 2 / 10);
	} else if (stationary) {
		v.sizev = 0.05f;
		int turn = 10 + (int)rand_div(11);
		v.dir = (float)(angle + (90 + (p->outward ? turn : -turn)) * rad);
		v.vel = p->outward ? 2 : -2;
		v.vela = p->outward ? 0.01f : -0.01f;
	} else {
		v.sizev = 0.15f;
		v.vel = (float)(0.5 * (-1 - wave) * p->radius / 2.7);
		v.vela = (float)(genrand_real(-0.3f, -0.2f) * 0.3);
	}
	if (!p->gray) {
		v.r = particle_radial_colour(p, 0);
		v.g = particle_radial_colour(p, 1);
		v.b = particle_radial_colour(p, 2);
	}
	v.a = particle_radial_colour(p, 3);
	v.gv = p->gv;
	v.ga = p->ga;
	if (!p->fixed_alpha) {
		v.av = stationary ? -0.034f : 0;
		v.aa = 0.005f;
	}
	return v;
}

#endif
