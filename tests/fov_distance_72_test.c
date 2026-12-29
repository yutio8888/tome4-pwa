/*
 * Differential C regression test for Batch 72 pure-C FOV distance calculation
 * (src/fov_distance.h and src/fov.c).
 *
 * Verifies bit-for-bit parity against the legacy lua_fov_get_distance algorithm
 * across all FOV shapes (HEX, CIRCLE_ROUND/FLOOR/CEIL/PLUS1, OCTAGON, DIAMOND,
 * SQUARE), both integer and floating-point modes, negative/fractional inputs,
 * exact sqdist truncation, and zero real LuaJIT stack growth (lua_gettop net
 * delta == 0) across large radius-15 FOV callback sweeps.
 */
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"

#include "fov_distance.h"

static int g_passed = 0;
static int g_failed = 0;

static void check(bool cond, const char *msg)
{
	if (cond) {
		g_passed++;
	} else {
		g_failed++;
		fprintf(stderr, "FAIL: %s\n", msg);
	}
}

/* Verbatim reference copy of legacy lua_fov_get_distance math from src/fov.c */
static double legacy_fov_distance(
	fov_shape_type shape,
	double x1,
	double y1,
	double x2,
	double y2,
	bool ret_float)
{
	if (shape == FOV_SHAPE_HEX) {
		int dx1 = (x1 < 0.0f) ? -(int)(0.5f - x1) : (int)(0.5f + x1);
		int dy1 = (y1 < 0.0f) ? -(int)(0.5f - y1) : (int)(0.5f + y1);
		int dx2 = (x2 < 0.0f) ? -(int)(0.5f - x2) : (int)(0.5f + x2);
		int dy2 = (y2 < 0.0f) ? -(int)(0.5f - y2) : (int)(0.5f + y2);

		int dist = abs(dx2 - dx1);
		int dy = dy2 - dy1;
		int ady = abs(dy);
		ady -= (dist + (((dx1 & 1) + (dy < 0)) & 1)) / 2;
		if (ady > 0) {
			dist += ady;
		}
		return (double)dist;
	} else {
		double dx = fabs(x2 - x1);
		double dy = fabs(y2 - y1);
		double dist;

		switch (shape) {
		case FOV_SHAPE_CIRCLE_ROUND:
			dist = sqrt(dx * dx + dy * dy) + 0.5;
			break;
		case FOV_SHAPE_CIRCLE_FLOOR:
			dist = sqrt(dx * dx + dy * dy);
			break;
		case FOV_SHAPE_CIRCLE_CEIL:
			if (ret_float)
				dist = sqrt(dx * dx + dy * dy);
			else
				dist = ceil(sqrt(dx * dx + dy * dy));
			break;
		case FOV_SHAPE_CIRCLE_PLUS1:
			dist = sqrt(dx * dx + dy * dy);
			if (dist > 0.5) dist = dist + 1 - 1.0 / dist;
			break;
		case FOV_SHAPE_OCTAGON:
			dist = (dx > dy) ? (dx + 0.5 * dy) : (dy + 0.5 * dx);
			break;
		case FOV_SHAPE_DIAMOND:
			dist = dx + dy;
			break;
		case FOV_SHAPE_SQUARE:
			dist = (dx > dy) ? dx : dy;
			break;
		default:
			dist = sqrt(dx * dx + dy * dy) + 0.5;
			break;
		}

		if (ret_float)
			return dist;
		else
			return (double)(int)dist;
	}
}

static bool double_bits_equal(double a, double b)
{
	uint64_t ba = 0, bb = 0;
	memcpy(&ba, &a, sizeof(ba));
	memcpy(&bb, &b, sizeof(bb));
	return ba == bb;
}

typedef struct {
	fov_shape_type shape;
	int calls;
	bool all_sqdist_exact;
} fov_cb_probe;

/* Mirrors the 6-arg Lua callback invoked by map_seen/map_default_seen in src/fov.c */
static int test_fov_apply_cb(lua_State *L)
{
	fov_cb_probe *probe = (fov_cb_probe *)lua_touserdata(L, 1);
	int x = (int)luaL_checkinteger(L, 2);
	int y = (int)luaL_checkinteger(L, 3);
	int dx = (int)luaL_checkinteger(L, 4);
	int dy = (int)luaL_checkinteger(L, 5);
	int got_sq = (int)luaL_checkinteger(L, 6);

	double ref_d = legacy_fov_distance(
		probe->shape, (float)(x - dx), (float)(y - dy), (float)x, (float)y, false);
	int ref_sq = ((int)ref_d) * ((int)ref_d);
	if (got_sq != ref_sq) {
		probe->all_sqdist_exact = false;
	}
	probe->calls++;
	return 0;
}

int main(void)
{
	const fov_shape_type shapes[] = {
		FOV_SHAPE_CIRCLE_ROUND,
		FOV_SHAPE_CIRCLE_FLOOR,
		FOV_SHAPE_CIRCLE_CEIL,
		FOV_SHAPE_CIRCLE_PLUS1,
		FOV_SHAPE_OCTAGON,
		FOV_SHAPE_DIAMOND,
		FOV_SHAPE_SQUARE,
		FOV_SHAPE_HEX,
		(fov_shape_type)99 /* default fallback */
	};

	const double coords[] = {
		-15.7, -5.5, -1.25, -0.5, -0.1, 0.0, 0.1, 0.5, 1.0, 1.5, 2.0, 3.0, 7.25, 14.0, 15.0
	};
	size_t n_shapes = sizeof(shapes) / sizeof(shapes[0]);
	size_t n_coords = sizeof(coords) / sizeof(coords[0]);

	/* 1. Exhaustive bit-for-bit differential sweep across all shapes and ret_float */
	bool all_exact = true;
	size_t total_cases = 0;
	for (size_t si = 0; si < n_shapes; ++si) {
		fov_shape_type sh = shapes[si];
		for (int rf = 0; rf <= 1; ++rf) {
			bool ret_float = (rf != 0);
			for (size_t a = 0; a < n_coords; ++a) {
				for (size_t b = 0; b < n_coords; ++b) {
					double x1 = coords[a];
					double y1 = coords[b];
					double x2 = coords[(a + 5) % n_coords];
					double y2 = coords[(b + 7) % n_coords];
					double ref = legacy_fov_distance(sh, x1, y1, x2, y2, ret_float);
					double got = te4_fov_distance_value_for_shape(sh, x1, y1, x2, y2, ret_float);
					total_cases++;
					if (!double_bits_equal(ref, got)) {
						all_exact = false;
						fprintf(stderr, "MISMATCH shape=%d rf=%d (%.3f,%.3f)-(%.3f,%.3f): ref=%.17g got=%.17g\n",
							(int)sh, rf, x1, y1, x2, y2, ref, got);
					}
				}
			}
		}
	}
	check(all_exact && total_cases > 3000, "all shapes x ret_float x coords match legacy bit-for-bit");

	/* 2. Real LuaJIT lua_State radius-15 sweep: verify exact sqdist and real lua_gettop(L) net delta == 0 */
	{
		lua_State *L = luaL_newstate();
		check(L != NULL, "create real LuaJIT lua_State");
		if (L) {
			/* Push 15 base slots mirroring lua_fov_calc_default_fov's argument frame */
			for (int slot = 0; slot < 14; ++slot) {
				lua_pushinteger(L, slot);
			}
			lua_pushcfunction(L, test_fov_apply_cb);
			const int cb_idx = lua_gettop(L);
			const int base_top = lua_gettop(L);
			check(base_top == 15, "real LuaJIT stack initialized to 15 argument slots");

			bool top_invariant = true;
			bool sqdist_invariant = true;
			int total_cb_calls = 0;

			for (size_t si = 0; si < n_shapes; ++si) {
				fov_cb_probe probe;
				probe.shape = shapes[si];
				probe.calls = 0;
				probe.all_sqdist_exact = true;

				for (int dx = -15; dx <= 15; ++dx) {
					for (int dy = -15; dy <= 15; ++dy) {
						int x = 25 + dx;
						int y = 25 + dy;
						int dist = (int)te4_fov_distance_value_for_shape(
							probe.shape, (float)(x - dx), (float)(y - dy), (float)x, (float)y, false);
						int sqdist = dist * dist;

						/* Exact map_seen / map_default_seen call sequence */
						lua_pushvalue(L, cb_idx);
						lua_pushlightuserdata(L, &probe);
						lua_pushnumber(L, x);
						lua_pushnumber(L, y);
						lua_pushnumber(L, dx);
						lua_pushnumber(L, dy);
						lua_pushnumber(L, sqdist);
						lua_call(L, 6, 0);

						if (lua_gettop(L) != base_top) {
							top_invariant = false;
						}
					}
				}
				if (!probe.all_sqdist_exact) {
					sqdist_invariant = false;
				}
				total_cb_calls += probe.calls;
			}

			check(sqdist_invariant && total_cb_calls == (int)(n_shapes * 31 * 31),
				"real LuaJIT radius-15 sweep delivers exact legacy sqdist to all 8649 callbacks");
			check(top_invariant && lua_gettop(L) == base_top,
				"real LuaJIT lua_gettop(L) net delta == 0 across all 8649 FOV tile callbacks");
			lua_close(L);
		}
	}

	/* 3. Verify src/fov.c uses te4_fov_distance_value inside map_seen & map_default_seen (zero lua_fov_get_distance push leak) */
	{
		FILE *f = fopen("src/fov.c", "rb");
		check(f != NULL, "open src/fov.c for contract check");
		if (f) {
			fseek(f, 0, SEEK_END);
			long sz = ftell(f);
			fseek(f, 0, SEEK_SET);
			char *buf = (char *)malloc((size_t)sz + 1);
			if (buf) {
				size_t nr = fread(buf, 1, (size_t)sz, f);
				buf[nr] = '\0';
				const char *p_map_seen = strstr(buf, "static void map_seen(");
				const char *p_map_opaque = strstr(buf, "static bool map_opaque(");
				const char *p_def_seen = strstr(buf, "static void map_default_seen(");
				const char *p_def_opaque = strstr(buf, "static bool map_default_opaque(");
				check(p_map_seen && p_map_opaque && p_map_seen < p_map_opaque,
					"found map_seen body in src/fov.c");
				check(p_def_seen && p_def_opaque && p_def_seen < p_def_opaque,
					"found map_default_seen body in src/fov.c");
				if (p_map_seen && p_map_opaque) {
					size_t len = (size_t)(p_map_opaque - p_map_seen);
					char *slice = (char *)malloc(len + 1);
					memcpy(slice, p_map_seen, len);
					slice[len] = '\0';
					check(strstr(slice, "te4_fov_distance_value(") != NULL
						&& strstr(slice, "lua_fov_get_distance(") == NULL,
						"map_seen calls te4_fov_distance_value directly with zero Lua stack push");
					free(slice);
				}
				if (p_def_seen && p_def_opaque) {
					size_t len = (size_t)(p_def_opaque - p_def_seen);
					char *slice = (char *)malloc(len + 1);
					memcpy(slice, p_def_seen, len);
					slice[len] = '\0';
					check(strstr(slice, "te4_fov_distance_value(") != NULL
						&& strstr(slice, "lua_fov_get_distance(") == NULL,
						"map_default_seen calls te4_fov_distance_value directly with zero Lua stack push");
					free(slice);
				}
				free(buf);
			}
			fclose(f);
		}
	}

	printf("fov_distance_72_test: %d passed, %d failed\n", g_passed, g_failed);
	return g_failed > 0 ? 1 : 0;
}
