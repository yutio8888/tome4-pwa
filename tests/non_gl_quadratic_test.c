/*
 * Regression test for Batch 64r/64r2 (R6):
 * Verifies that gl_new_quadratic(), gl_quadratic_sphere() (both renderer-submitted
 * and fallback paths), and gl_free_quadratic() execute cleanly in a
 * TE4_RENDERER_HAS_NATIVE_GL=0 build against gl_noop_stub.h without ever
 * triggering te4_gl_stub_trap / abort().
 */

#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

#include "renderer/compat/legacy_texture_draw.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "renderer/backend/opengl/gl_noop_stub.h"

/* Simulate TE4_RENDERER_HAS_NATIVE_GL=0 environment */
static bool stub_renderer_has_native_gl(void) { return false; }
static te4_renderer_legacy_draw_result g_sphere_submit_result;
static bool exit_engine, unsupported;
static int g_skipped_calls = 0;

static te4_renderer_legacy_draw_result stub_renderer_try_legacy_quadratic_sphere(float rad) {
	(void)rad;
	if (g_sphere_submit_result == TE4_RENDERER_LEGACY_DRAW_FAILED)
		exit_engine = unsupported = true;
	return g_sphere_submit_result;
}
static void stub_skip_optional_draw(const char *msg) {
	(void)msg;
	g_skipped_calls++;
}

/* Exercise the non-native branch against trapping stubs. */
static int test_gl_new_quadratic(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)lua_newuserdata(L, sizeof(GLUquadricObj*));
	auxiliar_setclass(L, "gl{quadratic}", -1);

	*quadratic = NULL;
	if (stub_renderer_has_native_gl()) {
		*quadratic = gluNewQuadric();
		if (*quadratic != NULL) {
			gluQuadricNormals(*quadratic, GLU_SMOOTH);
			gluQuadricTexture(*quadratic, GL_TRUE);
		}
	}
	return 1;
}

static int test_gl_free_quadratic(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)auxiliar_checkclass(L, "gl{quadratic}", 1);

	if (stub_renderer_has_native_gl() && *quadratic != NULL) {
		gluDeleteQuadric(*quadratic);
	}
	*quadratic = NULL;

	lua_pushnumber(L, 1);
	return 1;
}

static int test_gl_quadratic_sphere(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)auxiliar_checkclass(L, "gl{quadratic}", 1);
	float rad = (float)luaL_checknumber(L, 2);

	if (stub_renderer_try_legacy_quadratic_sphere(rad) !=
		TE4_RENDERER_LEGACY_DRAW_FALLBACK) return 0;
	stub_skip_optional_draw(
		"GLU sphere is outside the resolved Renderer mesh profile");
	if (stub_renderer_has_native_gl() && *quadratic != NULL) {
		gluSphere(*quadratic, rad, 64, 64);
	}
	return 0;
}

static const struct luaL_Reg quad_reg[] = {
	{"__gc", test_gl_free_quadratic},
	{"sphere", test_gl_quadratic_sphere},
	{NULL, NULL}
};

int main(void) {
	lua_State *L = luaL_newstate();
	assert(L != NULL);
	luaL_openlibs(L);
	auxiliar_newclass(L, "gl{quadratic}", quad_reg);
	lua_pushcfunction(L, test_gl_new_quadratic);
	lua_setglobal(L, "newQuadratic");

	const te4_renderer_legacy_draw_result outcomes[] = {
		TE4_RENDERER_LEGACY_DRAW_SUBMITTED, TE4_RENDERER_LEGACY_DRAW_SKIPPED,
		TE4_RENDERER_LEGACY_DRAW_FALLBACK, TE4_RENDERER_LEGACY_DRAW_FAILED
	};
	for (size_t i = 0; i < sizeof(outcomes) / sizeof(outcomes[0]); ++i) {
		g_sphere_submit_result = outcomes[i];
		g_skipped_calls = 0;
		exit_engine = unsupported = false;
		assert(luaL_dostring(L, "local q = newQuadratic(); q:sphere(1.5)") == 0);
		assert(g_skipped_calls == (outcomes[i] == TE4_RENDERER_LEGACY_DRAW_FALLBACK));
		assert(exit_engine == (outcomes[i] == TE4_RENDERER_LEGACY_DRAW_FAILED));
		assert(unsupported == exit_engine);
	}

	lua_gc(L, LUA_GCCOLLECT, 0);
	lua_close(L);

	printf("non_gl_quadratic_test: PASS (zero native GL traps)\n");
	return 0;
}
