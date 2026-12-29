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
#include <stdlib.h>
#include <math.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "types.h"
#include "map.h"
#include "map_z_dispatch.h"
#include "main.h"
#include "core_lua.h"
#include "script.h"
#include "useshader.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_map_target.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/compat/legacy_texture_draw.h"

#include "assert.h"
#include <float.h>
#include <limits.h>
#include <stdint.h>

static const char IS_HEX_KEY = 'k';
extern bool exit_engine;

/*
static int lua_set_is_hex(lua_State *L)
{
	int val = luaL_checknumber(L, 1);
	lua_pushlightuserdata(L, (void *)&IS_HEX_KEY); // push address as guaranteed unique key
	lua_pushnumber(L, val);
	lua_settable(L, LUA_REGISTRYINDEX);
	return 0;
}
*/

static int lua_is_hex(lua_State *L)
{
	lua_checkstack(L, 4);
	lua_pushlightuserdata(L, (void *)&IS_HEX_KEY); // push address as guaranteed unique key
	lua_gettable(L, LUA_REGISTRYINDEX);  /* retrieve value */
	if (lua_isnil(L, -1)) {
		lua_pop(L, 1); // remove nil
		lua_pushlightuserdata(L, (void *)&IS_HEX_KEY); // push address as guaranteed unique key
		lua_pushnumber(L, 0);
		lua_settable(L, LUA_REGISTRYINDEX);
		lua_pushnumber(L, 0);
	}
	return 1;
}

static int map_object_new(lua_State *L)
{
	long uid = luaL_checknumber(L, 1);
	int nb_textures = luaL_checknumber(L, 2);
	int i;

	map_object *obj = (map_object*)lua_newuserdata(L, sizeof(map_object));
	memset(obj, 0, sizeof(map_object));
	auxiliar_setclass(L, "core{mapobj}", -1);
	obj->textures = calloc(nb_textures, sizeof(GLuint));
	obj->tex_x = calloc(nb_textures, sizeof(GLfloat));
	obj->tex_y = calloc(nb_textures, sizeof(GLfloat));
	obj->tex_factorx = calloc(nb_textures, sizeof(GLfloat));
	obj->tex_factory = calloc(nb_textures, sizeof(GLfloat));
	obj->textures_ref = calloc(nb_textures, sizeof(int));
	obj->textures_is3d = calloc(nb_textures, sizeof(bool));
	obj->nb_textures = nb_textures;
	obj->uid = uid;

	obj->on_seen = lua_toboolean(L, 3);
	obj->on_remember = lua_toboolean(L, 4);
	obj->on_unknown = lua_toboolean(L, 5);

	obj->move_max = 0;
	obj->anim_max = 0;
	obj->flip_x = obj->flip_y = FALSE;

	obj->cb_ref = LUA_NOREF;

	obj->mm_r = -1;
	obj->mm_g = -1;
	obj->mm_b = -1;

	obj->valid = TRUE;
	obj->world_x = obj->world_y = 0;
	obj->dx = luaL_checknumber(L, 6);
	obj->dy = luaL_checknumber(L, 7);
	obj->dw = luaL_checknumber(L, 8);
	obj->dh = luaL_checknumber(L, 9);
	obj->scale = luaL_checknumber(L, 10);
	obj->shader = NULL;
	obj->shader_ref = LUA_NOREF;
	obj->tint_r = obj->tint_g = obj->tint_b = 1;
	for (i = 0; i < nb_textures; i++)
	{
		obj->textures[i] = 0;
		obj->textures_is3d[i] = FALSE;
		obj->textures_ref[i] = LUA_NOREF;
	}

	obj->next = NULL;

	return 1;
}

static int map_object_free(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	int i;

	for (i = 0; i < obj->nb_textures; i++) {
		if (obj->textures_ref[i] != LUA_NOREF)
			luaL_unref(L, LUA_REGISTRYINDEX, obj->textures_ref[i]);
	}

	free(obj->textures);
	free(obj->tex_x);
	free(obj->tex_y);
	free(obj->tex_factorx);
	free(obj->tex_factory);
	free(obj->textures_ref);
	free(obj->textures_is3d);

	if (obj->next)
	{
		luaL_unref(L, LUA_REGISTRYINDEX, obj->next_ref);
		obj->next = NULL;
	}

	if (obj->cb_ref != LUA_NOREF)
	{
		luaL_unref(L, LUA_REGISTRYINDEX, obj->cb_ref);
		obj->cb_ref = LUA_NOREF;
	}

	if (obj->shader_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, obj->shader_ref);
		obj->shader_ref = LUA_NOREF;
	}

	lua_pushnumber(L, 1);
	return 1;
}

static int map_object_cb(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	if (obj->cb_ref != LUA_NOREF) luaL_unref(L, LUA_REGISTRYINDEX, obj->cb_ref);
	if (lua_isfunction(L, 2)) obj->cb_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	else obj->cb_ref = LUA_NOREF;
	return 0;
}

static int map_object_chain(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	map_object *obj2 = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 2);
	if (obj->next) return 0;
	obj->next = obj2;
	lua_pushvalue(L, 2);
	obj->next_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	return 0;
}

static uint64_t te4_map_object_mm_gen = 1;

static int map_object_on_seen(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	if (lua_isboolean(L, 2))
	{
		obj->on_seen = lua_toboolean(L, 2);
		++te4_map_object_mm_gen;
	}
	lua_pushboolean(L, obj->on_seen);
	return 1;
}

static int map_object_texture(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	int i = luaL_checknumber(L, 2);
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 3);
	bool is3d = lua_toboolean(L, 4);
	if (i < 0 || i >= obj->nb_textures) return 0;

	if (obj->textures_ref[i] != LUA_NOREF) luaL_unref(L, LUA_REGISTRYINDEX, obj->textures_ref[i]);

	lua_pushvalue(L, 3); // Get the texture
	obj->textures_ref[i] = luaL_ref(L, LUA_REGISTRYINDEX); // Ref the texture
//	printf("C Map Object setting texture %d = %d (ref %x)\n", i, *t, obj->textures_ref[i]);
	obj->textures[i] = *t;
	obj->textures_is3d[i] = is3d;
	obj->tex_factorx[i] = lua_tonumber(L, 5);
	obj->tex_factory[i] = lua_tonumber(L, 6);
	if (lua_isnumber(L, 7))
	{
		obj->tex_x[i] = lua_tonumber(L, 7);
		obj->tex_y[i] = lua_tonumber(L, 8);
	}
	else
	{
		obj->tex_x[i] = 0;
		obj->tex_y[i] = 0;
	}
	return 0;
}

static int map_object_shader(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	if (obj->shader_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, obj->shader_ref);
		obj->shader_ref = LUA_NOREF;
	}
	if (!lua_isnil(L, 2)) {
		shader_type *s = (shader_type*)lua_touserdata(L, 2);
		obj->shader = s;
		lua_pushvalue(L, 2);
		obj->shader_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	} else {
		obj->shader = NULL;
	}
	return 0;
}

static int map_object_tint(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	float r = luaL_checknumber(L, 2);
	float g = luaL_checknumber(L, 3);
	float b = luaL_checknumber(L, 4);
	obj->tint_r = r;
	obj->tint_g = g;
	obj->tint_b = b;
	return 0;
}

static int map_object_minimap(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	float r = luaL_checknumber(L, 2);
	float g = luaL_checknumber(L, 3);
	float b = luaL_checknumber(L, 4);
	obj->mm_r = r / 255;
	obj->mm_g = g / 255;
	obj->mm_b = b / 255;
	++te4_map_object_mm_gen;
	return 0;
}

static int map_object_flip_x(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	obj->flip_x = lua_toboolean(L, 2);
	return 0;
}

static int map_object_flip_y(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	obj->flip_y = lua_toboolean(L, 2);
	return 0;
}

static int map_object_print(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	printf("Map object texture 0: %d\n", obj->textures[0]);
	return 0;
}

static int map_object_invalid(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	obj->valid = FALSE;
	return 0;
}


static int map_object_set_anim(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);

	obj->anim_step = luaL_checknumber(L, 2);
	obj->anim_max = luaL_checknumber(L, 3);
	obj->anim_speed = luaL_checknumber(L, 4);
	obj->anim_loop = luaL_checknumber(L, 5);
	return 0;
}

static int map_object_reset_move_anim(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	obj->move_max = 0;
	obj->animdx = obj->animdy = 0;
	return 0;
}

static int map_object_set_move_anim(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);

	lua_is_hex(L);
	int is_hex = luaL_checknumber(L, -1);

	// If at rest use starting point
	if (!obj->move_max)
	{
		int ox = luaL_checknumber(L, 2);
		int oy = luaL_checknumber(L, 3);
		obj->oldx = ox;
		obj->oldy = oy + 0.5f*(ox & is_hex);
	}
	// If already moving, compute starting point
	else
	{
		int ox = luaL_checknumber(L, 2);
		int oy = luaL_checknumber(L, 3);
		obj->oldx = obj->animdx + ox;
		obj->oldy = obj->animdy + oy + 0.5f*(ox & is_hex);
	}
	obj->move_step = 0;
	obj->move_max = luaL_checknumber(L, 6);
	obj->move_blur = lua_tonumber(L, 7); // defaults to 0
	obj->move_twitch_dir = lua_tonumber(L, 8); // defaults to 0 (which is equivalent to up or 8)
	obj->move_twitch = lua_tonumber(L, 9); // defaults to 0
	// obj->animdx = obj->animdx - ((float)obj->cur_x - obj->oldx);
	// obj->animdy = obj->animdy - ((float)obj->cur_y - obj->oldy);

	return 0;
}

static uint64_t next_map_display_id = 1u;

static inline bool map_object_was_displayed(const map_type *map, const map_object *obj)
{
	return obj->display_last_map_id == map->map_id &&
		obj->display_last_frame + 1u >= map->display_frame_id;
}

static inline void map_object_mark_displayed(const map_type *map, map_object *obj)
{
	obj->display_last_map_id = map->map_id;
	obj->display_last_frame = map->display_frame_id;
}

static int map_object_get_move_anim(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 2);
	int i = luaL_checknumber(L, 3);
	int j = luaL_checknumber(L, 4);

	float mapdx = 0, mapdy = 0;
	if (map->move_max)
	{
		float adx = (float)map->mx - map->oldmx;
		float ady = (float)map->my - map->oldmy;
		mapdx = -(adx * map->move_step / (float)map->move_max - adx);
		mapdy = -(ady * map->move_step / (float)map->move_max - ady);
	}

	if (!obj->move_max || !map_object_was_displayed(map, obj))
	{
//		printf("==== GET %f x %f\n", mapdx, mapdy);
		lua_pushnumber(L, mapdx);
		lua_pushnumber(L, mapdy);
	}
	else
	{
//		printf("==== GET %f x %f :: %f x %f\n", mapdx, mapdy,obj->animdx,obj->animdy);
		lua_pushnumber(L, mapdx + obj->animdx);
		lua_pushnumber(L, mapdy + obj->animdy);
	}
	return 2;
}

static int map_object_get_world_pos(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	lua_pushnumber(L, obj->world_x);
	lua_pushnumber(L, obj->world_y);
	return 2;
}

static int map_object_is_valid(lua_State *L)
{
	map_object *obj = (map_object*)auxiliar_checkclass(L, "core{mapobj}", 1);
	lua_pushboolean(L, obj->valid);
	return 1;
}

static bool _CheckGL_Error(const char* GLcall, const char* file, const int line)
{
	GLenum errCode;
	if (!renderer_has_native_gl()) return TRUE;
	if((errCode = glGetError())!=GL_NO_ERROR)
	{
		printf("OPENGL ERROR #%i: (%s) in file %s on line %i\n",errCode,gluErrorString(errCode), file, line);
		printf("OPENGL Call: %s\n",GLcall);
		return FALSE;
	}
	return TRUE;
}

//#define _DEBUG
#ifdef _DEBUG
#define CHECKGL( GLcall )                               		\
    GLcall;                                             		\
    if(!_CheckGL_Error( #GLcall, __FILE__, __LINE__))     		\
    exit(-1);
#else
#define CHECKGL( GLcall)        \
    GLcall;
#endif

typedef enum map_objects_renderer_result {
	MAP_OBJECTS_RENDERER_FALLBACK = 0,
	MAP_OBJECTS_RENDERER_SUBMITTED = 1,
	MAP_OBJECTS_RENDERER_FAILED = -1
} map_objects_renderer_result;

static bool map_texture_matches_current_context(uint64_t tex_gen)
{
	return renderer_has_native_gl() && tex_gen != 0 &&
		tex_gen == renderer_native_gl_context_generation();
}

static void map_release_texture_mirror(const void *owner_identity)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_view view;
	te4_renderer_error ignored_error;

	if (!owner_identity || !mirror) return;
	if (te4_renderer_legacy_surface_mirror_lookup(mirror,
			owner_identity, &view)) {
		if (state)
			(void)te4_renderer_legacy_state_clear_texture(state,
				view.view.texture);
		renderer_invalidate_legacy_native_texture_handle(
			view.view.texture);
	}
	(void)te4_renderer_legacy_surface_mirror_remove(mirror,
		owner_identity, &ignored_error);
}

static bool map_renderer_object_binding(lua_State *L,
	const map_object *object,
	uint32_t logical_unit,
	te4_renderer_legacy_surface_mirror *mirror,
	te4_renderer_texture_binding *out_binding);

static void map_mark_non_gl_fallback_unsupported(const char *reason)
{
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();

	if (fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0)
		te4_renderer_legacy_fbo_scope_mark_unsupported(fbo_scope, reason);
}

static void map_sync_non_gl_texture_unit(uint32_t logical_unit,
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

static void map_clear_non_gl_auxiliary_units(void)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	if (!state) return;
	for (uint32_t u = 1; u < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++u) {
		renderer_compat_legacy_texture_unit_invalidate(u);
		(void)te4_renderer_legacy_state_clear_texture_unit(state, u);
	}
}

static void map_sync_non_gl_object_texture_unit(lua_State *L,
	const map_object *object,
	uint32_t logical_unit)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_texture_binding binding;

	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) return;
	if (map_renderer_object_binding(L, object, logical_unit, mirror, &binding))
		map_sync_non_gl_texture_unit(logical_unit, &binding);
	else
		map_sync_non_gl_texture_unit(logical_unit, NULL);
}

static void map_objects_renderer_release_payloads(
	te4_renderer_legacy_map_layer *layers,
	size_t layer_count)
{
	size_t layer_index;

	if (!layers) return;
	for (layer_index = 0; layer_index < layer_count; ++layer_index) {
		te4_renderer_shader_draw_payload_release(
			layers[layer_index].shader_payload);
		layers[layer_index].shader_payload = NULL;
	}
}

static bool map_objects_renderer_payload_profile(
	const te4_renderer_shader_draw_payload *payload,
	uint32_t *out_texture_binding_count)
{
	bool uses_unit_zero = FALSE;
	size_t value_index;

	if (out_texture_binding_count) *out_texture_binding_count = 0;
	if (!payload || !out_texture_binding_count) return FALSE;
	for (value_index = 0;
		value_index < te4_renderer_shader_draw_payload_value_count(payload);
		++value_index) {
		te4_renderer_shader_draw_value_view value;
		uint32_t element;

		if (te4_renderer_shader_draw_payload_value_at(payload, value_index,
			&value) != TE4_RENDERER_OK)
			return FALSE;
		if (!te4_renderer_shader_value_type_is_sampler(value.type))
			continue;
		if ((value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_2D &&
			value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_3D) ||
			!value.logical_texture_units)
			return FALSE;
		for (element = 0; element < value.array_length; ++element) {
			if (value.logical_texture_units[element] != 0)
				return FALSE;
			uses_unit_zero = TRUE;
		}
	}
	*out_texture_binding_count = uses_unit_zero ? 1u : 0u;
	return TRUE;
}

static te4_renderer_status map_objects_renderer_shader_snapshot(
	shader_type *shader,
	te4_renderer_handle *out_program,
	te4_renderer_shader_draw_payload **out_payload,
	uint32_t *out_texture_binding_count)
{
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_state_snapshot snapshot;
	shader_draw_scope scope;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_status status;

	if (out_program) *out_program = te4_renderer_null_handle();
	if (out_payload) *out_payload = NULL;
	if (out_texture_binding_count) *out_texture_binding_count = 0;
	if (!shader || !out_program || !out_payload ||
		!out_texture_binding_count || !companion || !state)
		return TE4_RENDERER_UNSUPPORTED;
	useShaderDrawLocal(&scope, shader, 1, 1, 1, 1,
		0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f, 1.0f);
	status = scope.status;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_snapshot_current(state, &snapshot);
	if (status == TE4_RENDERER_OK) {
		if (snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM ||
			te4_renderer_handle_is_null(snapshot.shader.program))
			status = TE4_RENDERER_UNSUPPORTED;
		else
			status = te4_renderer_legacy_shader_companion_snapshot_active(
				companion, snapshot.shader.program, &payload);
	}
	if (status == TE4_RENDERER_OK) {
		if (map_objects_renderer_payload_profile(payload, out_texture_binding_count)) {
			*out_program = snapshot.shader.program;
			*out_payload = payload;
			payload = NULL;
		} else status = TE4_RENDERER_UNSUPPORTED;
	}
	te4_renderer_shader_draw_payload_release(payload);
	endShaderDrawLocal(&scope);
	return status;
}

static bool map_object_renderer_texture_binding(lua_State *L,
	const map_object *object,
	te4_renderer_legacy_surface_mirror *mirror,
	te4_renderer_texture_binding *out_binding)
{
	te4_renderer_legacy_surface_view view;
	const void *identity;
	bool resolved;

	if (!L || !object || !mirror || !out_binding ||
		object->nb_textures < 1 || !object->textures_ref ||
		!object->textures_is3d ||
		object->textures_ref[0] == LUA_NOREF)
		return FALSE;
	lua_rawgeti(L, LUA_REGISTRYINDEX, object->textures_ref[0]);
	identity = lua_isuserdata(L, -1) ? lua_touserdata(L, -1) : NULL;
	resolved = identity && te4_renderer_legacy_surface_mirror_lookup(
		mirror, identity, &view);
	lua_pop(L, 1);
	if (!resolved || view.dimension != (object->textures_is3d[0] ?
		TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D))
		return FALSE;

	memset(out_binding, 0, sizeof(*out_binding));
	out_binding->logical_unit = 0;
	out_binding->view = view.view;
	/* MapObject UVs are already expressed in POT allocation space. */
	out_binding->view.uv_scale[0] = 1.0f;
	out_binding->view.uv_scale[1] = 1.0f;
	out_binding->view.uv_bias[0] = 0.0f;
	out_binding->view.uv_bias[1] = 0.0f;
	out_binding->sampler = view.sampler;
	return TRUE;
}

static bool map_objects_renderer_layer_count(lua_State *L,
	size_t *out_count)
{
	size_t count = 0;
	int index = 3;

	if (!L || !out_count) return FALSE;
	while (lua_isuserdata(L, index)) {
		map_object *object = (map_object *)auxiliar_checkclass(L,
			"core{mapobj}", index);
		map_object *layer;

		for (layer = object; layer; layer = layer->next) {
			if ((layer != object && layer->shader) ||
				(object->shader && layer->nb_textures != 1) ||
				layer->nb_textures < 1 ||
				!layer->tex_x || !layer->tex_y ||
				!layer->tex_factorx || !layer->tex_factory ||
				!isfinite(object->tex_x[0]) ||
				!isfinite(object->tex_y[0]) ||
				!isfinite(object->tex_factorx[0]) ||
				!isfinite(object->tex_factory[0]) ||
				count == SIZE_MAX)
				return FALSE;
			++count;
		}
		++index;
	}
	*out_count = count;
	return TRUE;
}

static map_objects_renderer_result map_objects_try_renderer(lua_State *L,
	int w,
	int h,
	uint8_t **out_pixels,
	size_t *out_row_pitch,
	size_t *out_byte_count,
	te4_renderer_handle *out_texture)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_map_layer *layers = NULL;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	size_t layer_count;
	size_t row_pitch;
	size_t byte_count;
	size_t layer_index = 0;
	uint8_t *pixels = NULL;
	int argument = 3;

	if (out_pixels) *out_pixels = NULL;
	if (out_row_pitch) *out_row_pitch = 0;
	if (out_byte_count) *out_byte_count = 0;
	if (out_texture) *out_texture = te4_renderer_null_handle();
	if (!out_pixels || !out_row_pitch || !out_byte_count || !out_texture ||
		!context || !mirror || w <= 0 || h <= 0 ||
		!map_objects_renderer_layer_count(L, &layer_count) ||
		layer_count > SIZE_MAX / sizeof(*layers) ||
		(size_t)w > SIZE_MAX / 4u)
		return MAP_OBJECTS_RENDERER_FALLBACK;
	row_pitch = (size_t)w * 4u;
	if ((size_t)h > SIZE_MAX / row_pitch)
		return MAP_OBJECTS_RENDERER_FALLBACK;
	byte_count = row_pitch * (size_t)h;
	if (layer_count != 0) {
		layers = (te4_renderer_legacy_map_layer *)calloc(layer_count,
			sizeof(*layers));
		if (!layers) return MAP_OBJECTS_RENDERER_FAILED;
	}

	while (lua_isuserdata(L, argument)) {
		map_object *object = (map_object *)auxiliar_checkclass(L,
			"core{mapobj}", argument);
		map_object *layer;
		size_t group_start = layer_index;
		bool can_use_plain = !renderer_has_native_gl();

		/* auxiliar_checkclass raises on an invalid userdata in production, but
		 * keep the compatibility preflight total for static analysis and any
		 * alternate Lua host that reports a null class payload. */
		if (!object) {
			map_objects_renderer_release_payloads(layers, layer_index);
			free(layers);
			return MAP_OBJECTS_RENDERER_FALLBACK;
		}

		for (layer = object; layer; layer = layer->next) {
			if (!map_object_renderer_texture_binding(L, layer, mirror,
				&layers[layer_index].texture)) {
				map_objects_renderer_release_payloads(layers, layer_index);
				free(layers);
				return MAP_OBJECTS_RENDERER_FALLBACK;
			}
			if (layer->textures_is3d[0]) can_use_plain = FALSE;
			/* The legacy producer deliberately uses the head object's UVs. */
			layers[layer_index].u0 = object->tex_x[0];
			layers[layer_index].v0 = object->tex_y[0];
			layers[layer_index].u1 = object->tex_x[0] +
				object->tex_factorx[0];
			layers[layer_index].v1 = object->tex_y[0] +
				object->tex_factory[0];
			++layer_index;
		}
		if (object->shader) {
			te4_renderer_shader_draw_payload *payload = NULL;
			te4_renderer_handle program = te4_renderer_null_handle();
			uint32_t texture_binding_count = 0;
			size_t group_index;

			status = map_objects_renderer_shader_snapshot(object->shader,
				&program, &payload, &texture_binding_count);
			if (status != TE4_RENDERER_OK) {
				if (can_use_plain &&
					(status == TE4_RENDERER_UNSUPPORTED ||
					 status == TE4_RENDERER_INVALID_ARGUMENT) &&
					!te4_renderer_context_is_failed(context)) {
					te4_renderer_legacy_log_degraded("map texture group: using plain sprites");
					++argument;
					continue;
				}
				map_objects_renderer_release_payloads(layers, layer_index);
				free(layers);
				return renderer_has_native_gl() ? MAP_OBJECTS_RENDERER_FALLBACK :
					MAP_OBJECTS_RENDERER_FAILED;
			}
			for (group_index = group_start; group_index < layer_index;
				++group_index) {
				if (group_index != group_start &&
					te4_renderer_shader_draw_payload_retain(payload) !=
						TE4_RENDERER_OK) {
					map_objects_renderer_release_payloads(layers,
						layer_index);
					free(layers);
					return MAP_OBJECTS_RENDERER_FAILED;
				}
				layers[group_index].shader_program = program;
				layers[group_index].optional_custom_shader = can_use_plain;
				layers[group_index].shader_payload = payload;
				layers[group_index].custom_texture_binding_count =
					texture_binding_count;
			}
		}
		++argument;
	}

	if (renderer_has_native_gl()) {
		pixels = (uint8_t *)malloc(byte_count);
		if (!pixels) {
			map_objects_renderer_release_payloads(layers, layer_count);
			free(layers);
			return MAP_OBJECTS_RENDERER_FAILED;
		}
	}
	status = te4_renderer_legacy_map_layers_to_rgba(context, (uint32_t)w,
		(uint32_t)h, layers, layer_count, pixels, row_pitch, byte_count,
		out_texture, &error);
	map_objects_renderer_release_payloads(layers, layer_count);
	free(layers);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] mapObjectsToTexture failed (%s): %s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
		free(pixels);
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	*out_pixels = pixels;
	*out_row_pitch = row_pitch;
	*out_byte_count = byte_count;
	return MAP_OBJECTS_RENDERER_SUBMITTED;
}

static map_objects_renderer_result map_object_toscreen_try_renderer(
	lua_State *L,
	const map_object *m,
	const map_object *dm,
	bool allow_shader,
	int dz,
	const float vertices[12],
	const float texcoords[8],
	float a)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	uint32_t vertex;

	bool has_native_gl = renderer_has_native_gl();

	if (!L || !m || !dm || !vertices || !texcoords ||
		!isfinite(a) || dz < -1001 || dz > 1001 ||
		(has_native_gl && ((allow_shader && (m->shader || dm->shader)) ||
			m->nb_textures > 1 || dm->nb_textures != 1)) ||
		(!has_native_gl && dm->nb_textures < 1) ||
		!dm->textures_is3d || dm->textures_is3d[0] ||
		!context || !state || !mirror || !bridge ||
		!te4_renderer_context_is_frame_active(context) ||
		(fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0 &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope)))
		goto fallback;

	memset(&desc, 0, sizeof(desc));
	desc.require_custom_shader = !has_native_gl && allow_shader && dm != m && dm->shader;
	if (!map_object_renderer_texture_binding(L, dm, mirror, &desc.binding))
		goto fallback;
	desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;

	status = te4_renderer_legacy_state_bind_texture(state, &desc.binding);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map object logical Texture binding failed (%s)\n",
			te4_renderer_status_name(status));
		return MAP_OBJECTS_RENDERER_FAILED;
	}

	/* submit_resolved_quad uses require_snapshot_blend = FALSE, so verify
	 * blend mode and depth/target/shader state (bridge validates scissor). */
	status = te4_renderer_legacy_state_snapshot_current(state, &snapshot);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map object legacy state snapshot failed (%s)\n",
			te4_renderer_status_name(status));
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	if (snapshot.blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot.depth_test ||
		snapshot.target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		(has_native_gl && snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT) ||
		snapshot.model_matrix.elements[2] != 0.0f ||
		snapshot.model_matrix.elements[6] != 0.0f ||
		snapshot.model_matrix.elements[8] != 0.0f ||
		snapshot.model_matrix.elements[9] != 0.0f ||
		(has_native_gl ? snapshot.model_matrix.elements[10] != 1.0f : (!isfinite(snapshot.model_matrix.elements[10]) || fabs((double)snapshot.model_matrix.elements[10] * (double)dz) > 1001.0)) ||
		snapshot.model_matrix.elements[11] != 0.0f ||
		snapshot.model_matrix.elements[14] != 0.0f)
		goto fallback;

	/* te4_renderer_draw_state_2d_logical keeps an identity Z projection with
	 * canonical clip range [0, 1], so passing the legacy stack index dz (>= 8)
	 * would clip the quad. With depth test disabled, scaled dz inside [-1001, 1001],
	 * and no Z coupling in the model matrix, Z = 0.0f preserves painter-order
	 * output (non-GL custom shaders must not depend on the raw legacy dz). */
	for (vertex = 0u; vertex < 4u; ++vertex) {
		float vx = vertices[vertex * 3u];
		float vy = vertices[vertex * 3u + 1u];
		float u = texcoords[vertex * 2u];
		float v = texcoords[vertex * 2u + 1u];

		if (!isfinite(vx) || !isfinite(vy) || !isfinite(u) || !isfinite(v))
			goto fallback;
		desc.quad.position[vertex][0] = vx;
		desc.quad.position[vertex][1] = vy;
		desc.quad.position[vertex][2] = 0.0f;
		desc.quad.color[vertex][0] = 1.0f;
		desc.quad.color[vertex][1] = 1.0f;
		desc.quad.color[vertex][2] = 1.0f;
		desc.quad.color[vertex][3] = a;
		desc.quad.uv[vertex][0] = u;
		desc.quad.uv[vertex][1] = v;
	}

	error.message[0] = '\0';
	result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
		bridge, &desc, &error);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		fprintf(stderr,
			"[RENDERER] map object DrawCommand failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED ||
		result == TE4_RENDERER_LEGACY_DRAW_SKIPPED)
		return MAP_OBJECTS_RENDERER_SUBMITTED;

fallback:
	if (state)
		(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0u);
	return MAP_OBJECTS_RENDERER_FALLBACK;
}

static int map_objects_toscreen(lua_State *L)
{
	double arg_x = luaL_checknumber(L, 1);
	double arg_y = luaL_checknumber(L, 2);
	double arg_w = luaL_checknumber(L, 3);
	double arg_h = luaL_checknumber(L, 4);
	double arg_a = (lua_isnumber(L, 5) ? lua_tonumber(L, 5) : 1.0);
	bool allow_cb = TRUE;
	bool allow_shader = TRUE;
	if (lua_isboolean(L, 6)) allow_cb = lua_toboolean(L, 6);
	if (lua_isboolean(L, 7)) allow_shader = lua_toboolean(L, 7);

	if (!isfinite(arg_x) || !isfinite(arg_y) ||
		!isfinite(arg_w) || !isfinite(arg_h) ||
		arg_x < (double)INT_MIN || arg_x > (double)INT_MAX ||
		arg_y < (double)INT_MIN || arg_y > (double)INT_MAX ||
		arg_w < (double)INT_MIN || arg_w > (double)INT_MAX ||
		arg_h < (double)INT_MIN || arg_h > (double)INT_MAX)
		return 0;

	int x = (int)arg_x;
	int y = (int)arg_y;
	int w = (int)arg_w;
	int h = (int)arg_h;
	if (!isfinite(arg_a) || arg_a < 0.0) arg_a = 0.0;
	else if (arg_a > 1.0) arg_a = 1.0;
	float a = (float)arg_a;

	float vertices[3*4];
	float texcoords[2*4] = {
		0, 0,
		1, 0,
		1, 1,
		0, 1,
	};
	float colors[4*4] = {
		1, 1, 1, a,
		1, 1, 1, a,
		1, 1, 1, a,
		1, 1, 1, a,
	};
	bool pointers_bound = FALSE;
	bool has_native_gl = renderer_has_native_gl();

	/***************************************************
	 * Render
	 ***************************************************/
	int moid = 8;
	while (lua_isuserdata(L, moid))
	{
		map_object *m = (map_object*)auxiliar_checkclass(L, "core{mapobj}", moid);
		map_object *dm;

		int z;
		if (allow_shader && m->shader) useShader(m->shader, 0, 0, w, h, 0, 0, 1, 1, 1, 1, 1, a);
		if (has_native_gl) {
			for (z = (!shaders_active) ? 0 : (m->nb_textures - 1); z >= 0; z--)
			{
				if (multitexture_active && shaders_active) { tglActiveTexture(GL_TEXTURE0+z); }
				tglBindTexture(m->textures_is3d[z] ? GL_TEXTURE_3D : GL_TEXTURE_2D, m->textures[z]);
			}
		} else if (m->nb_textures > 0) {
			for (z = (!shaders_active) ? 0 : (m->nb_textures - 1); z >= 0; z--)
				map_sync_non_gl_object_texture_unit(L, m, (uint32_t)z);
		}

		int nb = 0;
		dm = m;
		while (dm)
		{
			double raw_dx = (double)x + (double)dm->dx * (double)w;
			double raw_dy = (double)y + (double)dm->dy * (double)h;
			double raw_dw = (double)w * (double)dm->dw;
			double raw_dh = (double)h * (double)dm->dh;
			bool coords_valid = isfinite(dm->dx) && isfinite(dm->dy) &&
				isfinite(dm->dw) && isfinite(dm->dh) &&
				isfinite(raw_dx) && isfinite(raw_dy) &&
				isfinite(raw_dw) && isfinite(raw_dh) &&
				raw_dx >= (double)INT_MIN && raw_dx <= (double)INT_MAX &&
				raw_dy >= (double)INT_MIN && raw_dy <= (double)INT_MAX &&
				fabs(raw_dw) <= (double)FLT_MAX &&
				fabs(raw_dh) <= (double)FLT_MAX;
			int dx = 0;
			int dy = 0;
			float dw = 0.0f;
			float dh = 0.0f;
			float x1 = 0.0f;
			float y1 = 0.0f;
			int dz = moid;
			if (coords_valid) {
				float fdx = (float)x + dm->dx * (float)w;
				float fdy = (float)y + dm->dy * (float)h;
				if (isfinite(fdx) && isfinite(fdy) &&
					fdx >= -2147483648.0f && fdx < 2147483648.0f &&
					fdy >= -2147483648.0f && fdy < 2147483648.0f) {
					dx = (int)fdx;
					dy = (int)fdy;
					dw = (float)w * dm->dw;
					dh = (float)h * dm->dh;
					x1 = dw + (float)dx;
					y1 = dh + (float)dy;
					coords_valid = isfinite(dw) && isfinite(dh) &&
						isfinite(x1) && isfinite(y1);
				} else {
					coords_valid = FALSE;
				}
			}

			if (!has_native_gl && dm->nb_textures < 1) {
				/* A callback-only layer has no UV arrays or primary sampler. */
				te4_renderer_legacy_log_degraded("textureless object overlay skipped");
				goto layer_callback;
			}

			if (m != dm && allow_shader && dm->shader) {
				if (has_native_gl) {
					for (z = dm->nb_textures - 1; z > 0; z--)
					{
						if (multitexture_active) { tglActiveTexture(GL_TEXTURE0+z); }
						tglBindTexture(dm->textures_is3d[z] ? GL_TEXTURE_3D : GL_TEXTURE_2D, dm->textures[z]);
					}
					if (dm->nb_textures && multitexture_active) { tglActiveTexture(GL_TEXTURE0); } // Switch back to default texture unit
				} else {
					map_clear_non_gl_auxiliary_units();
					for (z = dm->nb_textures - 1; z > 0; z--)
						map_sync_non_gl_object_texture_unit(L, dm, (uint32_t)z);
				}

		 		useShader(dm->shader, 0, 0, w, h, 0, 0, 1, 1, 1, 1, 1, a);
		 	}

			if (has_native_gl) {
				tglBindTexture(GL_TEXTURE_2D, dm->textures[0]);
			} else {
				map_sync_non_gl_object_texture_unit(L, dm, 0u);
			}

			if (coords_valid) {
				map_objects_renderer_result renderer_result;

				texcoords[0] = dm->tex_x[0]; texcoords[1] = dm->tex_y[0];
				texcoords[2] = dm->tex_x[0] + dm->tex_factorx[0]; texcoords[3] = dm->tex_y[0];
				texcoords[4] = dm->tex_x[0] + dm->tex_factorx[0]; texcoords[5] = dm->tex_y[0] + dm->tex_factory[0];
				texcoords[6] = dm->tex_x[0]; texcoords[7] = dm->tex_y[0] + dm->tex_factory[0];

				vertices[0] = (float)dx; vertices[1] = (float)dy; vertices[2] = (float)dz;
				vertices[3] = x1; vertices[4] = (float)dy; vertices[5] = (float)dz;
				vertices[6] = x1; vertices[7] = y1; vertices[8] = (float)dz;
				vertices[9] = (float)dx; vertices[10] = y1; vertices[11] = (float)dz;

				{
					shader_type *active_shader =
						(!has_native_gl && allow_shader) ?
							((m != dm && dm->shader) ? dm->shader : m->shader) :
							NULL;
					shader_draw_scope shader_scope;

					if (active_shader) {
						memset(&shader_scope, 0, sizeof(shader_scope));
						useShaderDrawLocal(&shader_scope, active_shader,
							0, 0, w, h, 0, 0, 1, 1, 1, 1, 1, a);
					}
					if (te4_renderer_context_is_failed(renderer_current_context()))
						return 0;
					renderer_result = map_object_toscreen_try_renderer(L, m, dm,
						allow_shader, dz, vertices, texcoords, a);
					if (active_shader)
						endShaderDrawLocal(&shader_scope);
				}
				if (renderer_result == MAP_OBJECTS_RENDERER_FAILED) {
					exit_engine = TRUE;
					return 0;
				}
				if (!has_native_gl &&
					renderer_result != MAP_OBJECTS_RENDERER_SUBMITTED) {
					te4_renderer_legacy_fbo_scope_skip_optional_draw(
						renderer_legacy_fbo_scope_resolver(),
						"mapObjectsToScreen fell back without native rendering");
				}
				if (has_native_gl &&
					(renderer_result != MAP_OBJECTS_RENDERER_SUBMITTED ||
						renderer_compat_resolved_draw_needs_native_twin())) {
					if (!pointers_bound) {
						glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
						glColorPointer(4, GL_FLOAT, 0, colors);
						glVertexPointer(3, GL_FLOAT, 0, vertices);
						pointers_bound = TRUE;
					}
					glDrawArrays(GL_QUADS, 0, 4);
				}
			} else {
				te4_renderer_legacy_state_adapter *state =
					renderer_legacy_state();
				if (state)
					(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
						state, 0u);
			}

			if (m != dm) {
		 		if (allow_shader && m->shader) useShader(m->shader, 0, 0, w, h, 0, 0, 1, 1, 1, 1, 1, a);
				else if (has_native_gl) { tglUseProgramObject(0); }
				else { renderer_compat_legacy_program_changed(0); }
		 	}

layer_callback:
			if (!has_native_gl && allow_shader && m != dm && dm->shader) {
				map_clear_non_gl_auxiliary_units();
				for (z = m->nb_textures - 1; shaders_active && z > 0; --z)
					map_sync_non_gl_object_texture_unit(L, m, (uint32_t)z);
			}
			if (coords_valid && allow_cb && (dm->cb_ref != LUA_NOREF))
			{
				if (allow_shader && m->shader) {
					if (has_native_gl) { tglUseProgramObject(0); }
					else { renderer_compat_legacy_program_changed(0); }
				}
				lua_rawgeti(L, LUA_REGISTRYINDEX, dm->cb_ref);
				lua_pushnumber(L, dx);
				lua_pushnumber(L, dy);
				lua_pushnumber(L, dw);
				lua_pushnumber(L, dh);
				lua_pushnumber(L, 1);
				lua_pushboolean(L, FALSE);
				if (lua_pcall(L, 6, 1, 0))
				{
					const char *msg = lua_tostring(L, -1);
					printf("Display callback error: UID %ld: %s\n",
						dm->uid, msg ? msg : "(non-string Lua error)");
					lua_pop(L, 1);
					pointers_bound = FALSE;
				}
				else
				{
					if (lua_isboolean(L, -1))
						pointers_bound = FALSE;
					lua_pop(L, 1);
				}

				if (allow_shader && m->shader) useShader(m->shader, 0, 0, w, h, 0, 0, 1, 1, 1, 1, 1, a);
			}

			dm = dm->next;
			nb++;
		}

		if (allow_shader && m->shader) {
			if (has_native_gl) { tglUseProgramObject(0); }
			else { renderer_compat_legacy_program_changed(0); }
		}

		if (!has_native_gl && allow_shader && m->shader)
			map_clear_non_gl_auxiliary_units();
		moid++;
	}
	/***************************************************
	 ***************************************************/

	return 0;
}

static int map_objects_display(lua_State *L)
{
	int w = luaL_checknumber(L, 1);
	int h = luaL_checknumber(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	uint8_t *renderer_pixels = NULL;
	size_t renderer_row_pitch = 0;
	size_t renderer_byte_count = 0;
	te4_renderer_handle renderer_texture = te4_renderer_null_handle();
	map_objects_renderer_result renderer_result;
	static GLuint fbo = 0;
	if (!fbo_active) return 0;
	renderer_result = map_objects_try_renderer(L, w, h,
		&renderer_pixels, &renderer_row_pitch, &renderer_byte_count,
		&renderer_texture);
	if (renderer_result == MAP_OBJECTS_RENDERER_FAILED) {
		if (!has_native_gl && te4_renderer_context_is_failed(renderer_current_context()))
			exit_engine = TRUE;
		return 0;
	}
	if (!has_native_gl && renderer_result == MAP_OBJECTS_RENDERER_FALLBACK)
		return 0;

	if (renderer_result == MAP_OBJECTS_RENDERER_FALLBACK) {
		// Setup our FBO
		// WARNING: this is a static, only one FBO is ever made, and never deleted, for some reasons
		// deleting it makes the game crash when doing a chain lightning spell under luajit1 ... (yeah I know .. weird)
		if (!fbo) { CHECKGL(glGenFramebuffersEXT(1, &fbo)); }
		CHECKGL(glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo));
	}

	// Now setup a texture to render to
	GLuint img = 0;
	if (has_native_gl) {
		CHECKGL(glGenTextures(1, &img));
		if (!img) {
			te4_renderer_error ignored_error;
			te4_renderer_context *context = renderer_current_context();
			if (context && !te4_renderer_handle_is_null(renderer_texture))
				(void)te4_renderer_context_destroy_texture(context,
					renderer_texture, &ignored_error);
			free(renderer_pixels);
			return 0;
		}
		tfglBindTexture(GL_TEXTURE_2D, img);
		CHECKGL(glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA,
			GL_UNSIGNED_BYTE, renderer_pixels));
		CHECKGL(glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT));
		CHECKGL(glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT));
		CHECKGL(glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR));
	}

	if (renderer_result == MAP_OBJECTS_RENDERER_FALLBACK) {
	CHECKGL(glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, img, 0));

	GLenum framebuffer_status = glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT);
	if(framebuffer_status != GL_FRAMEBUFFER_COMPLETE_EXT) return 0;

	// Set the viewport and save the old one
	CHECKGL(glPushAttrib(GL_VIEWPORT_BIT));

	CHECKGL(glViewport(0, 0, w, h));
	glMatrixMode(GL_PROJECTION);
	CHECKGL(glPushMatrix());
	glLoadIdentity();
	glOrtho(0, w, 0, h, -101, 101);
	glMatrixMode( GL_MODELVIEW );
	CHECKGL(glPushMatrix());
	/* Reset The View */
	glLoadIdentity();


	tglClearColor( 0.0f, 0.0f, 0.0f, 0.0f );
	CHECKGL(glClear(GL_COLOR_BUFFER_BIT));
	//CHECKGL(glLoadIdentity());

	GLfloat vertices[3*4];
	GLfloat texcoords[2*4] = {
		0, 0,
		1, 0,
		1, 1,
		0, 1,
	};
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};

	glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
	glColorPointer(4, GL_FLOAT, 0, colors);
	glVertexPointer(3, GL_FLOAT, 0, vertices);

	/***************************************************
	 * Render to buffer
	 ***************************************************/
	int moid = 3;
	int dz = moid;
	while (lua_isuserdata(L, moid))
	{
		map_object *m = (map_object*)auxiliar_checkclass(L, "core{mapobj}", moid);
		map_object *dm;

		int z;
		if (m->shader) useShader(m->shader, 1, 1, 1, 1, 0, 0, 1, 1, 1, 1, 1, 1);
		for (z = (!shaders_active) ? 0 : (m->nb_textures - 1); z >= 0; z--)
		{
			if (multitexture_active && shaders_active) tglActiveTexture(GL_TEXTURE0+z);
			tglBindTexture(m->textures_is3d[z] ? GL_TEXTURE_3D : GL_TEXTURE_2D, m->textures[z]);
		}

		dm = m;
		while (dm)
		{
			tglBindTexture(GL_TEXTURE_2D, dm->textures[0]);

			int dx = 0, dy = 0;

			texcoords[0] = m->tex_x[0]; texcoords[1] = m->tex_y[0];
			texcoords[2] = m->tex_x[0] + m->tex_factorx[0]; texcoords[3] = m->tex_y[0];
			texcoords[4] = m->tex_x[0] + m->tex_factorx[0]; texcoords[5] = m->tex_y[0] + m->tex_factory[0];
			texcoords[6] = m->tex_x[0]; texcoords[7] = m->tex_y[0] + m->tex_factory[0];

			vertices[0] = dx; vertices[1] = dy; vertices[2] = dz;
			vertices[3] = w + dx; vertices[4] = dy; vertices[5] = dz;
			vertices[6] = w + dx; vertices[7] = h + dy; vertices[8] = dz;
			vertices[9] = dx; vertices[10] = h + dy; vertices[11] = dz;
			glDrawArrays(GL_QUADS, 0, 4);

			dm = dm->next;
			dz++;
		}

		if (m->shader) tglUseProgramObject(0);

		moid++;
	}
	/***************************************************
	 ***************************************************/

	// Unbind texture from FBO and then unbind FBO
	CHECKGL(glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, 0, 0));
	CHECKGL(glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, gl_c_fbo));
	// Restore viewport
	CHECKGL(glPopAttrib());

	// Cleanup
	// No, dot not it's a static, see upwards
//	CHECKGL(glDeleteFramebuffersEXT(1, &fbo));

	CHECKGL(glPopMatrix());
	glMatrixMode(GL_PROJECTION);
	CHECKGL(glPopMatrix());
	glMatrixMode( GL_MODELVIEW );

	tglClearColor( 0.0f, 0.0f, 0.0f, 1.0f );
	}


	// Now register the texture to lua
	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	auxiliar_setclass(L, "gl{texture}", -1);
	*t = img;
	if (renderer_result == MAP_OBJECTS_RENDERER_SUBMITTED) {
		te4_renderer_sampler_key sampler;
		te4_renderer_error error = {0};
		te4_renderer_status status;
		te4_renderer_context *context = renderer_current_context();
		te4_renderer_legacy_surface_mirror *mirror =
			renderer_legacy_surface_mirror();

		memset(&sampler, 0, sizeof(sampler));
		sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
		sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
		sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
		sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
		sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
		memset(&error, 0, sizeof(error));
		status = te4_renderer_legacy_surface_mirror_adopt_texture(mirror, t,
			renderer_texture, (uint32_t)w, (uint32_t)h, &sampler,
			&error);
		if (status != TE4_RENDERER_OK)
			fprintf(stderr,
				"[RENDERER] map Texture companion adoption failed (%s): "
				"%s%s\n",
				te4_renderer_status_name(status),
				error.message[0] ? error.message : "no diagnostic",
				has_native_gl ? "; legacy OpenGL fallback remains available" : "");
		if (status != TE4_RENDERER_OK && context &&
			!te4_renderer_handle_is_null(renderer_texture)) {
			te4_renderer_error ignored_error;
			(void)te4_renderer_context_destroy_texture(context,
				renderer_texture, &ignored_error);
		}
		free(renderer_pixels);
		if (!has_native_gl && status != TE4_RENDERER_OK) {
			lua_pop(L, 1);
			return 0;
		}
	} else if (!has_native_gl) {
		lua_pop(L, 1);
		return 0;
	}

	return 1;
}

static bool map_ensure_seens_native_texture(map_type *map)
{
	if (!map) return FALSE;
	if (map->seens_texture != 0 &&
		!map_texture_matches_current_context(
			map->seens_texture_context_generation)) {
		map->seens_texture = 0;
		map->seens_texture_context_generation = 0;
	}
	if (map->seens_texture != 0)
		return TRUE;
	if (!map->seens_map || map->seens_map_w <= 0 || map->seens_map_h <= 0 ||
		!renderer_has_native_gl() ||
		renderer_native_gl_context_generation() == 0)
		return FALSE;

	glGenTextures(1, &(map->seens_texture));
	map->seens_texture_context_generation = map->seens_texture ?
		renderer_native_gl_context_generation() : 0;
	printf("C Map seens texture: %d (%dx%d)\n", map->seens_texture,
		map->w + 10, map->h + 10);
	if (!map->seens_texture)
		return FALSE;
	tfglBindTexture(GL_TEXTURE_2D, map->seens_texture);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexImage2D(GL_TEXTURE_2D, 0, 4, map->seens_map_w, map->seens_map_h,
		0, GL_BGRA, GL_UNSIGNED_BYTE, map->seens_map);
	return TRUE;
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
unsigned int te4_map_seen_uploads;
#endif

static map_objects_renderer_result map_seens_sync_mirror(
	const map_type *map,
	bool force_upload)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_surface_pixels pixels;
	te4_renderer_legacy_surface_view view;
	te4_renderer_sampler_key sampler;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	size_t width;
	size_t height;
	size_t row_pitch;
	size_t byte_count;

	if (!map || !map->seens_map || map->seens_map_w <= 0 ||
		map->seens_map_h <= 0 || !mirror)
		return MAP_OBJECTS_RENDERER_FALLBACK;

	width = (size_t)map->seens_map_w;
	height = (size_t)map->seens_map_h;
	if (width > SIZE_MAX / 4u || height > SIZE_MAX / (width * 4u))
		return MAP_OBJECTS_RENDERER_FALLBACK;
	row_pitch = width * 4u;
	byte_count = row_pitch * height;

	memset(&pixels, 0, sizeof(pixels));
	pixels.width = (uint32_t)map->seens_map_w;
	pixels.height = (uint32_t)map->seens_map_h;
	pixels.format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	pixels.row_pitch = row_pitch;
	pixels.pixels = map->seens_map;
	pixels.byte_count = byte_count;

	error.message[0] = '\0';
	if (te4_renderer_legacy_surface_mirror_lookup(mirror, &map->seens_texture,
			&view) &&
		view.dimension == TE4_RENDERER_TEXTURE_2D &&
		view.allocation_width == pixels.width &&
		view.allocation_height == pixels.height) {
		if (!force_upload)
			return MAP_OBJECTS_RENDERER_SUBMITTED;
		status = te4_renderer_legacy_surface_mirror_update_texture(mirror,
			&map->seens_texture, &pixels, &error);
		if (status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] map seens Texture update failed (%s): %s\n",
				te4_renderer_status_name(status),
				error.message[0] ? error.message : "no diagnostic");
			map_release_texture_mirror(&map->seens_texture);
			return MAP_OBJECTS_RENDERER_FAILED;
		}
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
		++te4_map_seen_uploads;
#endif
		return MAP_OBJECTS_RENDERER_SUBMITTED;
	}

	memset(&sampler, 0, sizeof(sampler));
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;

	map_release_texture_mirror(&map->seens_texture);
	status = te4_renderer_legacy_surface_mirror_create_texture(mirror,
		&map->seens_texture, pixels.width, pixels.height, &pixels,
		&sampler, &error);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map seens Texture create failed (%s): %s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
		return MAP_OBJECTS_RENDERER_FAILED;
	}
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	++te4_map_seen_uploads;
#endif
	return MAP_OBJECTS_RENDERER_SUBMITTED;
}

static void setup_seens_texture(map_type *map)
{
	map_release_texture_mirror(&map->seens_texture);
	if (map->seens_texture) {
		if (renderer_has_native_gl() && map_texture_matches_current_context(
				map->seens_texture_context_generation))
			glDeleteTextures(1, &(map->seens_texture));
		map->seens_texture = 0;
		map->seens_texture_context_generation = 0;
	}
	if (map->seens_map) {
		free(map->seens_map);
		map->seens_map = NULL;
	}
	map->seens_map_w = 0;
	map->seens_map_h = 0;

	int f = (map->is_hex & 1);
	int max_dim = (16384 - f) / (1 + f) - 10;
	if (map->w <= 0 || map->h <= 0 || map->w > max_dim || map->h > max_dim)
		return;

	int req_w = f + (1 + f) * (map->w + 10);
	int req_h = f + (1 + f) * (map->h + 10);
	int realw = 1;
	while (realw < req_w) realw *= 2;
	int realh = 1;
	while (realh < req_h) realh *= 2;
	size_t pixel_count = (size_t)realw * (size_t)realh;
	if (pixel_count > SIZE_MAX / 4u)
		return;

	map->seens_map = calloc(pixel_count * 4u, sizeof(GLubyte));
	if (!map->seens_map)
		return;
	map->seens_map_w = realw;
	map->seens_map_h = realh;
	map->seen_changed = TRUE;

	// Black it all
	size_t i;
	for (i = 0; i < pixel_count; i++)
	{
		map->seens_map[(i*4)] = 0;
		map->seens_map[(i*4)+1] = 0;
		map->seens_map[(i*4)+2] = 0;
		map->seens_map[(i*4)+3] = 255;
	}

	(void)map_ensure_seens_native_texture(map);
}

#define QUADS_PER_BATCH 5000

static void map_simple_batch_destroy(void *ptr);

static int map_new(lua_State *L)
{
	int w = luaL_checknumber(L, 1);
	int h = luaL_checknumber(L, 2);
	int mx = luaL_checknumber(L, 3);
	int my = luaL_checknumber(L, 4);
	int mwidth = luaL_checknumber(L, 5);
	int mheight = luaL_checknumber(L, 6);
	int tile_w = luaL_checknumber(L, 7);
	int tile_h = luaL_checknumber(L, 8);
	int zdepth = luaL_checknumber(L, 9);
	int is_hex = luaL_checknumber(L, 10);
	int i, j;

	map_type *map = (map_type*)lua_newuserdata(L, sizeof(map_type));
	memset(map, 0, sizeof(*map));
	auxiliar_setclass(L, "core{map}", -1);

	map->obscure_r = map->obscure_g = map->obscure_b = 0.6f;
	map->obscure_a = 1;
	map->shown_r = map->shown_g = map->shown_b = 1;
	map->shown_a = 1;

	map->default_shader = NULL;
	map->default_shader_ref = LUA_NOREF;

	map->minimap = NULL;
	map->mm_texture = 0;
	map->mm_texture_context_generation = 0;
	map->mm_w = map->mm_h = 0;

	map->minimap_gridsize = 4;
	map->minimap_dirty = TRUE;
	map->mm_last_mdx = 0;
	map->mm_last_mdy = 0;
	map->mm_last_mdw = 0;
	map->mm_last_mdh = 0;
	map->mm_last_transp = -1.0f;
	map->mm_last_obj_gen = 0;
	map->map_id = next_map_display_id++;
	map->display_frame_id = 2u;

	map->is_hex = (is_hex > 0);
	lua_pushlightuserdata(L, (void *)&IS_HEX_KEY); // push address as guaranteed unique key
	lua_pushnumber(L, map->is_hex);
	lua_settable(L, LUA_REGISTRYINDEX);

	map->vertices = calloc(2*6*QUADS_PER_BATCH, sizeof(GLfloat)); // 2 coords, 4 vertices per particles
	map->colors = calloc(4*6*QUADS_PER_BATCH, sizeof(GLfloat)); // 4 color data, 4 vertices per particles
	map->texcoords = calloc(4*6*QUADS_PER_BATCH, sizeof(GLfloat));

	map->displayed_x = map->displayed_y = 0;
	map->w = w;
	map->h = h;
	map->zdepth = zdepth;
	map->tile_w = tile_w;
	map->tile_h = tile_h;
	map->move_max = 0;

	// Compute line grids array for fast drawing
	map->nb_grid_lines_vertices = 0;
	map->grid_lines_vertices = NULL;
	map->grid_lines_textures = NULL;
	map->grid_lines_colors = NULL;

	// Make up the map objects list, thus we can iterate them later
	lua_newtable(L);
	map->mo_list_ref = luaL_ref(L, LUA_REGISTRYINDEX); // Ref the table

	// In case we can't support NPOT textures round up to nearest POT
	for (i = 1; i <= 3; i++)
	{
		int tw = tile_w * i;
		int realw=1;
		while (realw < tw) realw *= 2;
		map->tex_tile_w[i-1] = (GLfloat)tw / realw;

		int th = tile_h * i;
		int realh=1;
		while (realh < th) realh *= 2;
		map->tex_tile_h[i-1] = (GLfloat)th / realh;
	}

	map->mx = mx;
	map->my = my;
	map->oldmx = mx;
	map->oldmy = my;
	map->used_mx = mx;
	map->used_my = my;
	map->mwidth = mwidth;
	map->mheight = mheight;
	map->grids = calloc(w, sizeof(map_object***));
	map->grids_ref = calloc(w, sizeof(int**));
	map->grids_seens = calloc(w * h, sizeof(float));
	map->grids_remembers = calloc(w, sizeof(bool*));
	map->grids_lites = calloc(w, sizeof(bool*));
	map->grids_important = calloc(w, sizeof(bool*));
	printf("C Map size %d:%d :: %d\n", mwidth, mheight,mwidth * mheight);

	map->seens_texture = 0;
	map->seens_texture_context_generation = 0;
	map->seens_map = NULL;
	setup_seens_texture(map);

	for (i = 0; i < w; i++)
	{
		map->grids[i] = calloc(h, sizeof(map_object**));
		map->grids_ref[i] = calloc(h, sizeof(int*));
//		map->grids_seens[i] = calloc(h, sizeof(float));
		map->grids_remembers[i] = calloc(h, sizeof(bool));
		map->grids_lites[i] = calloc(h, sizeof(bool));
		map->grids_important[i] = calloc(h, sizeof(bool));
		for (j = 0; j < h; j++)
		{
			map->grids[i][j] = calloc(zdepth, sizeof(map_object*));
			map->grids_ref[i][j] = calloc(zdepth, sizeof(int));
			map->grids_important[i][j] = FALSE;
		}
	}

	map->z_callbacks = calloc(zdepth, sizeof(int));
	for (i = 0; i < zdepth; i++) map->z_callbacks[i] = LUA_NOREF;

	return 1;
}

static int map_free(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int i, j, z;

	for (i = 0; i < map->w; i++)
	{
		for (j = 0; j < map->h; j++)
		{
			/* setGrid() owns a registry reference for every live slot in
			 * addition to the map-wide object list.  Release those roots before
			 * discarding the parallel pointer/ref arrays so MapObject-owned
			 * Shader and Texture userdata can reach their normal __gc path. */
			for (z = 0; z < map->zdepth; z++) {
				if (map->grids[i][j][z])
					luaL_unref(L, LUA_REGISTRYINDEX,
						map->grids_ref[i][j][z]);
			}
			free(map->grids[i][j]);
			free(map->grids_ref[i][j]);
		}
		free(map->grids[i]);
		free(map->grids_ref[i]);
//		free(map->grids_seens[i]);
		free(map->grids_remembers[i]);
		free(map->grids_lites[i]);
		free(map->grids_important[i]);
	}
	free(map->grids);
	free(map->grids_ref);
	free(map->grids_seens);
	free(map->grids_remembers);
	free(map->grids_lites);
	free(map->grids_important);

	for (i = 0; i < map->zdepth; i++) {
		if (map->z_callbacks[i] != LUA_NOREF) luaL_unref(L, LUA_REGISTRYINDEX, map->z_callbacks[i]);
	}
	free(map->z_callbacks);

	free(map->colors);
	free(map->texcoords);
	free(map->vertices);
	map_simple_batch_destroy(map->simple_batch);
	map->simple_batch = NULL;

	if (map->grid_lines_vertices) free(map->grid_lines_vertices);
	if (map->grid_lines_colors) free(map->grid_lines_colors);
	if (map->grid_lines_textures) free(map->grid_lines_textures);

	luaL_unref(L, LUA_REGISTRYINDEX, map->mo_list_ref);
	if (map->default_shader_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, map->default_shader_ref);
		map->default_shader_ref = LUA_NOREF;
		map->default_shader = NULL;
	}

	map_release_texture_mirror(&map->seens_texture);
	if (map->seens_texture) {
		if (renderer_has_native_gl() && map_texture_matches_current_context(
				map->seens_texture_context_generation))
			glDeleteTextures(1, &map->seens_texture);
		map->seens_texture = 0;
		map->seens_texture_context_generation = 0;
	}
	free(map->seens_map);
	map->seens_map = NULL;

	map_release_texture_mirror(&map->mm_texture);
	if (map->minimap) {
		free(map->minimap);
		map->minimap = NULL;
	}
	if (map->mm_texture) {
		if (renderer_has_native_gl() && map_texture_matches_current_context(
				map->mm_texture_context_generation))
			glDeleteTextures(1, &map->mm_texture);
		map->mm_texture = 0;
		map->mm_texture_context_generation = 0;
	}

	lua_pushnumber(L, 1);
	return 1;
}

static int map_define_grid_lines(lua_State *L) {
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int size = luaL_checknumber(L, 2);
	if (!size) {
		if (map->grid_lines_vertices) free(map->grid_lines_vertices);
		if (map->grid_lines_colors) free(map->grid_lines_colors);
		if (map->grid_lines_textures) free(map->grid_lines_textures);
		map->grid_lines_vertices = NULL;
		map->grid_lines_colors = NULL;
		map->grid_lines_textures = NULL;
		map->nb_grid_lines_vertices = 0;
		return 0;
	}

	float r = luaL_checknumber(L, 3);
	float g = luaL_checknumber(L, 4);
	float b = luaL_checknumber(L, 5);
	float a = luaL_checknumber(L, 6);

	if (map->grid_lines_vertices) free(map->grid_lines_vertices);
	if (map->grid_lines_colors) free(map->grid_lines_colors);
	if (map->grid_lines_textures) free(map->grid_lines_textures);

	int mwidth = map->mwidth;
	int mheight = map->mheight;
	int tile_w = map->tile_w;
	int tile_h = map->tile_h;
	int grid_w = 1 + mwidth;
	int grid_h = 1 + mheight;
	map->nb_grid_lines_vertices = grid_w + grid_h;
	map->grid_lines_vertices = calloc(2 * 4 * map->nb_grid_lines_vertices, sizeof(GLfloat)); // 4 coords per lines
	map->grid_lines_textures = calloc(2 * 4 * map->nb_grid_lines_vertices, sizeof(GLfloat)); // 4 coords per lines
	map->grid_lines_colors = calloc(4 * 4 * map->nb_grid_lines_vertices, sizeof(GLfloat)); // 4 coords per lines
	int vi = 0, ci = 0, ti = 0, i;
	// Verticals
	for (i = 0; i < grid_w; i++) {
		map->grid_lines_vertices[vi++] = i * tile_w - size / 2;	map->grid_lines_vertices[vi++] = 0;
		map->grid_lines_vertices[vi++] = i * tile_w + size / 2;	map->grid_lines_vertices[vi++] = 0;
		map->grid_lines_vertices[vi++] = i * tile_w + size / 2;	map->grid_lines_vertices[vi++] = mheight * tile_h;
		map->grid_lines_vertices[vi++] = i * tile_w - size / 2;	map->grid_lines_vertices[vi++] = mheight * tile_h;

		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 

		map->grid_lines_textures[ti++] = 0; map->grid_lines_textures[ti++] = 0; 
		map->grid_lines_textures[ti++] = 1; map->grid_lines_textures[ti++] = 0; 
		map->grid_lines_textures[ti++] = 1; map->grid_lines_textures[ti++] = 1; 
		map->grid_lines_textures[ti++] = 0; map->grid_lines_textures[ti++] = 1; 
	}
	// Horizontals
	for (i = 0; i < grid_h; i++) {
		map->grid_lines_vertices[vi++] = 0;			map->grid_lines_vertices[vi++] = i * tile_h - size / 2;
		map->grid_lines_vertices[vi++] = 0;			map->grid_lines_vertices[vi++] = i * tile_h + size / 2;
		map->grid_lines_vertices[vi++] = mwidth * tile_w;	map->grid_lines_vertices[vi++] = i * tile_h + size / 2;
		map->grid_lines_vertices[vi++] = mwidth * tile_w;	map->grid_lines_vertices[vi++] = i * tile_h - size / 2;

		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 
		map->grid_lines_colors[ci++] = r; map->grid_lines_colors[ci++] = g; map->grid_lines_colors[ci++] = b; map->grid_lines_colors[ci++] = a; 

		map->grid_lines_textures[ti++] = 0; map->grid_lines_textures[ti++] = 0; 
		map->grid_lines_textures[ti++] = 1; map->grid_lines_textures[ti++] = 0; 
		map->grid_lines_textures[ti++] = 1; map->grid_lines_textures[ti++] = 1; 
		map->grid_lines_textures[ti++] = 0; map->grid_lines_textures[ti++] = 1; 
	}
	return 0;
}

static int map_to_screen(lua_State *L);
static int map_get_scroll(lua_State *L);

static int map_set_z_callback(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	double raw_z = luaL_checknumber(L, 2);
	if (!isfinite(raw_z) || floor(raw_z) != raw_z ||
		raw_z < 0.0 || raw_z >= (double)map->zdepth || !map->z_callbacks)
		return luaL_argerror(L, 2, "invalid z layer");
	int z = (int)raw_z;
	int previous = map->z_callbacks[z];
	int ref = LUA_NOREF;
	if (lua_isfunction(L, 3)) {
		lua_pushvalue(L, 3);
		ref = luaL_ref(L, LUA_REGISTRYINDEX);
	}
	map->z_callbacks[z] = ref;
	if (previous != LUA_NOREF) luaL_unref(L, LUA_REGISTRYINDEX, previous);

	/* Acknowledge only the stock methods. Old callers receive no results. */
	if (!z && ref != LUA_NOREF && lua_gettop(L) == 5 &&
		lua_tocfunction(L, 4) == map_to_screen &&
		lua_tocfunction(L, 5) == map_get_scroll) {
		lua_pushlightuserdata(L, &map_z_hint_key);
		return 1;
	}
	return 0;
}

static int map_set_zoom(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int tile_w = luaL_checknumber(L, 2);
	int tile_h = luaL_checknumber(L, 3);
	int mwidth = luaL_checknumber(L, 4);
	int mheight = luaL_checknumber(L, 5);
	map->tile_w = tile_w;
	map->tile_h = tile_h;
	map->mwidth = mwidth;
	map->mheight = mheight;
	map->seen_changed = TRUE;
	setup_seens_texture(map);
	return 0;
}

static int map_set_default_shader(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	if (map->default_shader_ref != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, map->default_shader_ref);
		map->default_shader_ref = LUA_NOREF;
	}
	if (!lua_isnil(L, 2)) {
		shader_type *s = (shader_type*)lua_touserdata(L, 2);
		map->default_shader = s;
		lua_pushvalue(L, 2);
		map->default_shader_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	} else {
		map->default_shader = NULL;
	}
	return 0;
}

static int map_set_obscure(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	float r = luaL_checknumber(L, 2);
	float g = luaL_checknumber(L, 3);
	float b = luaL_checknumber(L, 4);
	float a = luaL_checknumber(L, 5);
	map->obscure_r = r;
	map->obscure_g = g;
	map->obscure_b = b;
	map->obscure_a = a;
	map->seen_changed = TRUE;
	return 0;
}

static int map_set_shown(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	float r = luaL_checknumber(L, 2);
	float g = luaL_checknumber(L, 3);
	float b = luaL_checknumber(L, 4);
	float a = luaL_checknumber(L, 5);
	map->shown_r = r;
	map->shown_g = g;
	map->shown_b = b;
	map->shown_a = a;
	map->seen_changed = TRUE;
	return 0;
}

static int map_set_minimap_gridsize(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	float s = luaL_checknumber(L, 2);
	map->minimap_gridsize = s;
	return 0;
}

static int map_set_grid(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	if (x < 0 || y < 0 || x >= map->w || y >= map->h) return 0;

	// Get the mo list
	lua_rawgeti(L, LUA_REGISTRYINDEX, map->mo_list_ref);

	int i;
	for (i = 0; i < map->zdepth; i++)
	{
		// Remove the old object if any from the mo list
		// We use the pointer value directly as an index
		if (map->grids[x][y][i])
		{
#if defined(__PTRDIFF_TYPE__)
			if(sizeof(__PTRDIFF_TYPE__) == sizeof(long int))
				lua_pushnumber(L, (unsigned long int)map->grids[x][y][i]);
			else if(sizeof(__PTRDIFF_TYPE__) == sizeof(long long))
				lua_pushnumber(L, (long long)map->grids[x][y][i]);
			else
				lua_pushnumber(L, (int)map->grids[x][y][i]);
#else
			lua_pushnumber(L, (long long)map->grids[x][y][i]);
#endif
			lua_pushnil(L);
			lua_settable(L, 5); // Access the list of all mos for the map

			luaL_unref(L, LUA_REGISTRYINDEX, map->grids_ref[x][y][i]);
		}

		lua_pushnumber(L, i + 1);
		lua_gettable(L, 4); // Access the table of mos for this spot
		map->grids[x][y][i] = lua_isnoneornil(L, -1) ? NULL : (map_object*)auxiliar_checkclass(L, "core{mapobj}", -1);
		if (map->grids[x][y][i])
		{
			map->grids[x][y][i]->cur_x = x;
			map->grids[x][y][i]->cur_y = y;
			lua_pushvalue(L, -1);
			map->grids_ref[x][y][i] = luaL_ref(L, LUA_REGISTRYINDEX);
		}

		// Set the object in the mo list
		// We use the pointer value directly as an index
		lua_pushnumber(L, (long)map->grids[x][y][i]);
		lua_pushvalue(L, -2);
		lua_settable(L, 5); // Access the list of all mos for the map

		// Remove the mo and get the next
		lua_pop(L, 1);
	}

	// Pop the mo list
	lua_pop(L, 1);
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_set_seen(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	float v = lua_tonumber(L, 4);

	if (x < 0 || y < 0 || x >= map->w || y >= map->h) return 0;
	map->grids_seens[y*map->w+x] = v;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_set_remember(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	bool v = lua_toboolean(L, 4);

	if (x < 0 || y < 0 || x >= map->w || y >= map->h) return 0;
	map->grids_remembers[x][y] = v;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_set_lite(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	bool v = lua_toboolean(L, 4);

	if (x < 0 || y < 0 || x >= map->w || y >= map->h) return 0;
	map->grids_lites[x][y] = v;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_set_important(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	bool v = lua_toboolean(L, 4);

	if (x < 0 || y < 0 || x >= map->w || y >= map->h) return 0;
	map->grids_important[x][y] = v;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_clean_seen(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int i, j;

	for (i = 0; i < map->w; i++)
		for (j = 0; j < map->h; j++)
			map->grids_seens[j*map->w+i] = 0;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_clean_remember(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int i, j;

	for (i = 0; i < map->w; i++)
		for (j = 0; j < map->h; j++)
			map->grids_remembers[i][j] = FALSE;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_clean_lite(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int i, j;

	for (i = 0; i < map->w; i++)
		for (j = 0; j < map->h; j++)
			map->grids_lites[i][j] = FALSE;
	map->seen_changed = TRUE;
	map->minimap_dirty = TRUE;
	return 0;
}

static int map_get_seensinfo(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	lua_pushnumber(L, map->tile_w);
	lua_pushnumber(L, map->tile_h);
	lua_pushnumber(L, map->seensinfo_w);
	lua_pushnumber(L, map->seensinfo_h);
	return 4;
}

static void map_update_seen_texture(map_type *map)
{
	if (!map || !map->seens_map || map->w <= 0 || map->h <= 0 ||
		map->seens_map_w <= 0 || map->seens_map_h <= 0)
		return;
	if (renderer_has_native_gl()) {
		if (map_ensure_seens_native_texture(map)) {
			tfglBindTexture(GL_TEXTURE_2D, map->seens_texture);
		}
		gl_c_texture = -1;
	}

	/* playerFOV can clear and rebuild the very same visibility on each
	 * scroll tick. Compare the final alpha, including remembered tiles.
	 * RGB stays black and all four copies of a hex cell change together. */
	bool pixels_changed = FALSE;
	GLubyte *seens = map->seens_map;
	int ptr = 0;
	int f = (map->is_hex & 1);
	int ii, jj;
	map->seensinfo_w = map->w+10;
	map->seensinfo_h = map->h+10;

	for (jj = 0; jj < map->h+10; jj++)
	{
		for (ii = 0; ii < map->w+10; ii++)
		{
			int i = ii, j = jj;
			int ri = i-5, rj = j-5;
			ptr = (((1+f)*j + (ri & f)) * map->seens_map_w + (1+f)*i) * 4;
			ri = (ri < 0) ? 0 : (ri >= map->w) ? map->w-1 : ri;
			rj = (rj < 0) ? 0 : (rj >= map->h) ? map->h-1 : rj;
			if ((i < 0) || (j < 0) || (i >= map->w+10) || (j >= map->h+10))
			{
				seens[ptr] = 0;
				seens[ptr+1] = 0;
				seens[ptr+2] = 0;
				seens[ptr+3] = 255;
				if (f) {
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
					ptr += 4 * map->seens_map_w - 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
				}
				//ptr += 4;
				continue;
			}
			int alpha_index = ptr + 3;
			uint8_t old_alpha = seens[alpha_index];
			float v = map->grids_seens[rj*map->w+ri] * 255;
			if (v)
			{
				if (v > 255) v = 255;
				if (v < 0) v = 0;
				seens[ptr] = (GLubyte)0;
				seens[ptr+1] = (GLubyte)0;
				seens[ptr+2] = (GLubyte)0;
				seens[ptr+3] = (GLubyte)255-v;
				if (f) {
					ptr += 4;
					seens[ptr] = (GLubyte)0;
					seens[ptr+1] = (GLubyte)0;
					seens[ptr+2] = (GLubyte)0;
					seens[ptr+3] = (GLubyte)255-v;
					ptr += 4 * map->seens_map_w - 4;
					seens[ptr] = (GLubyte)0;
					seens[ptr+1] = (GLubyte)0;
					seens[ptr+2] = (GLubyte)0;
					seens[ptr+3] = (GLubyte)255-v;
					ptr += 4;
					seens[ptr] = (GLubyte)0;
					seens[ptr+1] = (GLubyte)0;
					seens[ptr+2] = (GLubyte)0;
					seens[ptr+3] = (GLubyte)255-v;
				}
			}
			else if (map->grids_remembers[ri][rj])
			{
				seens[ptr] = 0;
				seens[ptr+1] = 0;
				seens[ptr+2] = 0;
				seens[ptr+3] = 255 - map->obscure_a * 255;
				if (f) {
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255 - map->obscure_a * 255;
					ptr += 4 * map->seens_map_w - 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255 - map->obscure_a * 255;
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255 - map->obscure_a * 255;
				}
			}
			else
			{
				seens[ptr] = 0;
				seens[ptr+1] = 0;
				seens[ptr+2] = 0;
				seens[ptr+3] = 255;
				if (f) {
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
					ptr += 4 * map->seens_map_w - 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
					ptr += 4;
					seens[ptr] = 0;
					seens[ptr+1] = 0;
					seens[ptr+2] = 0;
					seens[ptr+3] = 255;
				}
			}
			if (old_alpha != seens[alpha_index]) pixels_changed = TRUE;
		}
		// Skip the rest of the texture, silly GPUs not supporting NPOT textures!
		//ptr += (map->seens_map_w - map->w) * 4;
	}
	if (pixels_changed && renderer_has_native_gl() && map->seens_texture != 0 &&
		map_texture_matches_current_context(
			map->seens_texture_context_generation))
		glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, map->seens_map_w,
			map->seens_map_h, GL_BGRA, GL_UNSIGNED_BYTE, seens);
	/* A missing mirror still gets initialized even for all-black fog. */
	map->seen_changed = map_seens_sync_mirror(map, pixels_changed) ==
		MAP_OBJECTS_RENDERER_FAILED;
}

static int map_update_seen_texture_lua(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	map_update_seen_texture(map);
	return 0;
}

static map_objects_renderer_result map_seens_try_renderer(
	const map_type *map,
	const float vertices[8],
	const float texcoords[8],
	const float colors[16])
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_surface_view view;
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	map_objects_renderer_result sync_result;
	uint32_t vertex;

	if (!map || !map->seens_map || map->seens_map_w <= 0 ||
		map->seens_map_h <= 0 || !context || !state || !mirror || !bridge ||
		!te4_renderer_context_is_frame_active(context) ||
		(fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0 &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope)))
		return MAP_OBJECTS_RENDERER_FALLBACK;

	sync_result = map_seens_sync_mirror(map, FALSE);
	if (sync_result != MAP_OBJECTS_RENDERER_SUBMITTED) {
		(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0u);
		return sync_result;
	}
	if (!te4_renderer_legacy_surface_mirror_lookup(mirror, &map->seens_texture,
			&view) ||
		view.dimension != TE4_RENDERER_TEXTURE_2D) {
		(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0u);
		return MAP_OBJECTS_RENDERER_FALLBACK;
	}

	memset(&desc, 0, sizeof(desc));
	desc.binding.logical_unit = 0u;
	desc.binding.view = view.view;
	desc.binding.view.uv_scale[0] = 1.0f;
	desc.binding.view.uv_scale[1] = 1.0f;
	desc.binding.view.uv_bias[0] = 0.0f;
	desc.binding.view.uv_bias[1] = 0.0f;
	desc.binding.sampler = view.sampler;
	desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;

	status = te4_renderer_legacy_state_bind_texture(state, &desc.binding);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map seens logical Texture binding failed (%s)\n",
			te4_renderer_status_name(status));
		return MAP_OBJECTS_RENDERER_FAILED;
	}

	/* submit_resolved_quad passes require_snapshot_blend = FALSE, so check
	 * blend mode explicitly along with legacy-only shader/depth/target state
	 * before submitting (scissor is validated and applied by the bridge). */
	status = te4_renderer_legacy_state_snapshot_current(state, &snapshot);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map seens legacy state snapshot failed (%s)\n",
			te4_renderer_status_name(status));
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	if (snapshot.blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot.depth_test ||
		snapshot.target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		(renderer_has_native_gl() &&
			snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT &&
			snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM))
		return MAP_OBJECTS_RENDERER_FALLBACK;

	for (vertex = 0u; vertex < 4u; ++vertex) {
		if (!isfinite(vertices[vertex * 2u]) ||
			!isfinite(vertices[vertex * 2u + 1u]) ||
			!isfinite(texcoords[vertex * 2u]) ||
			!isfinite(texcoords[vertex * 2u + 1u]) ||
			!isfinite(colors[vertex * 4u]) ||
			!isfinite(colors[vertex * 4u + 1u]) ||
			!isfinite(colors[vertex * 4u + 2u]) ||
			!isfinite(colors[vertex * 4u + 3u]))
			return MAP_OBJECTS_RENDERER_FALLBACK;
		desc.quad.position[vertex][0] = vertices[vertex * 2u];
		desc.quad.position[vertex][1] = vertices[vertex * 2u + 1u];
		desc.quad.position[vertex][2] = 0.0f;
		memcpy(desc.quad.color[vertex], &colors[vertex * 4u],
			sizeof(desc.quad.color[vertex]));
		memcpy(desc.quad.uv[vertex], &texcoords[vertex * 2u],
			sizeof(desc.quad.uv[vertex]));
	}

	error.message[0] = '\0';
	result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
		bridge, &desc, &error);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		fprintf(stderr,
			"[RENDERER] map seens DrawCommand failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED ||
		result == TE4_RENDERER_LEGACY_DRAW_SKIPPED)
		return MAP_OBJECTS_RENDERER_SUBMITTED;
	return MAP_OBJECTS_RENDERER_FALLBACK;
}

static int map_draw_seen_texture(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	double dx = lua_tonumber(L, 2);
	double dy = lua_tonumber(L, 3);
	bool has_native_gl = renderer_has_native_gl();
	map_objects_renderer_result renderer_result;

	if (!map->seens_map || map->seens_map_w <= 0 || map->seens_map_h <= 0 ||
		!isfinite(dx) || !isfinite(dy) ||
		dx < (double)INT_MIN || dx > (double)INT_MAX ||
		dy < (double)INT_MIN || dy > (double)INT_MAX ||
		!isfinite(map->used_animdx) || !isfinite(map->oldmx) ||
		!isfinite(map->used_animdy) || !isfinite(map->oldmy))
		return 0;

	/* Match map_to_screen() truncation before applying the 5-tile fog margin
	 * so positive/negative camera offsets never drift by 1 px across zero. */
	float fx_raw = (float)(int)dx -
		(float)map->tile_w * (map->used_animdx + map->oldmx);
	float fy_raw = (float)(int)dy -
		(float)map->tile_h * (map->used_animdy + map->oldmy);
	if (!isfinite(fx_raw) || !isfinite(fy_raw))
		return 0;
	double x = trunc((double)fx_raw) - (double)map->tile_w * 5.0;
	double y = trunc((double)fy_raw) - (double)map->tile_h * 5.0;
	double w = (double)map->seens_map_w * (double)map->tile_w;
	double h = (double)map->seens_map_h * (double)map->tile_h;
	double x1 = x + w;
	double y1 = y + h;
	if (!isfinite(x) || !isfinite(y) ||
		!isfinite(w) || !isfinite(h) ||
		!isfinite(x1) || !isfinite(y1) ||
		fabs(x) > (double)FLT_MAX || fabs(y) > (double)FLT_MAX ||
		fabs(w) > (double)FLT_MAX || fabs(h) > (double)FLT_MAX ||
		fabs(x1) > (double)FLT_MAX || fabs(y1) > (double)FLT_MAX)
		return 0;

	if (has_native_gl) {
		if (!map_ensure_seens_native_texture(map))
			return 0;
		tfglBindTexture(GL_TEXTURE_2D, map->seens_texture);
	} else {
		map_sync_non_gl_texture_unit(0u, NULL);
	}

	int f = 1 + (map->is_hex & 1);
	float texcoords[2*4] = {
		0, 0,
		0, (float)f,
		(float)f, (float)f,
		(float)f, 0,
	};
	float colors[4*4] = {
		1,1,1,1,
		1,1,1,1,
		1,1,1,1,
		1,1,1,1,
	};
	float fx = (float)x;
	float fy = (float)y;
	float fx1 = (float)x1;
	float fy1 = (float)y1;
	float vertices[2*4] = {
		fx, fy,
		fx, fy1,
		fx1, fy1,
		fx1, fy,
	};

	renderer_result = map_seens_try_renderer(map, vertices, texcoords,
		colors);
	if (renderer_result == MAP_OBJECTS_RENDERER_FAILED) {
		exit_engine = TRUE;
		return 0;
	}
	if (!has_native_gl) {
		if (renderer_result != MAP_OBJECTS_RENDERER_SUBMITTED)
			map_mark_non_gl_fallback_unsupported(
				"map drawSeensTexture fell back without native rendering");
		return 0;
	}
	if (renderer_result == MAP_OBJECTS_RENDERER_SUBMITTED &&
		!renderer_compat_resolved_draw_needs_native_twin())
		return 0;

	glColorPointer(4, GL_FLOAT, 0, colors);
	glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
	glVertexPointer(2, GL_FLOAT, 0, vertices);

	glDrawArrays(GL_QUADS, 0, 4);
	return 0;
}

static int map_bind_seen_texture(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	double dunit = luaL_checknumber(L, 2);
	int unit;
	bool has_native_gl = renderer_has_native_gl();
	te4_renderer_legacy_state_adapter *state;
	te4_renderer_legacy_surface_mirror *mirror;
	te4_renderer_texture_binding binding;
	te4_renderer_status status;

	if (!isfinite(dunit) || dunit < 0.0 ||
		dunit >= (double)TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return 0;
	unit = (int)dunit;
	if (unit > 0 && !multitexture_active) return 0;

	if (has_native_gl && renderer_native_gl_context_generation() != 0) {
		if (unit > 0) { tglActiveTexture(GL_TEXTURE0 + unit); }
		if (map_ensure_seens_native_texture(map)) {
			tfglBindTexture(GL_TEXTURE_2D, map->seens_texture);
		}
		if (unit > 0) { tglActiveTexture(GL_TEXTURE0); }
	} else if (has_native_gl) {
		(void)map_ensure_seens_native_texture(map);
	} else {
		renderer_compat_legacy_texture_unit_invalidate((uint32_t)unit);
	}

	state = renderer_legacy_state();
	if (state && (uint32_t)unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		(void)map_seens_sync_mirror(map, FALSE);
		mirror = renderer_legacy_surface_mirror();
		if (mirror &&
			te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
				mirror, &map->seens_texture, (uint32_t)unit,
				TE4_RENDERER_TEXTURE_2D, &binding)) {
			status = te4_renderer_legacy_state_bind_texture(state, &binding);
		} else {
			status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
				state, (uint32_t)unit);
		}
		if (status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] map seens logical Texture binding failed (%s)\n",
				te4_renderer_status_name(status));
		}
	}

	return 0;
}

static int map_set_scroll(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int smooth = luaL_checknumber(L, 4);

	if (smooth)
	{
		// Not moving, use starting point
		if (!map->move_max)
		{
			map->oldmx = map->mx;
			map->oldmy = map->my;
		}
		// Already moving, compute starting point
		else
		{
			map->oldmx = map->oldmx + map->used_animdx;
			map->oldmy = map->oldmy + map->used_animdy;
		}
	} else {
		map->oldmx = x;
		map->oldmy = y;
	}

	map->move_step = 0;
	map->move_max = smooth;
	map->used_animdx = 0;
	map->used_animdy = 0;
	map->mx = x;
	map->my = y;
	/* Visibility pixels are map-relative and independent of scroll. */
	return 0;
}

static int map_get_scroll(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	lua_pushnumber(L, -map->tile_w*(map->used_animdx + map->oldmx - map->mx));
	lua_pushnumber(L, -map->tile_h*(map->used_animdy + map->oldmy - map->my));
	return 2;
}

#define MAP_RENDERER_REF_CACHE_SIZE 64u

typedef struct map_renderer_ref_cache_entry {
	uint32_t gen;
	int ref;
	bool is3d;
	bool resolved;
	te4_renderer_texture_binding binding;
} map_renderer_ref_cache_entry;

typedef struct map_renderer_batch_state {
	int empty_z_prefix;
	lua_State *L;
	te4_renderer_legacy_texture_draw_bridge *bridge;
	te4_renderer_legacy_surface_mirror *mirror;
	te4_renderer_texture_binding bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	bool shader_overlay;
	bool binding_resolved[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	bool binding_ref_valid[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	bool unit_synced[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	int binding_refs[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	bool binding_is3d[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	uint32_t ref_cache_gen;
	map_renderer_ref_cache_entry ref_cache[MAP_RENDERER_REF_CACHE_SIZE];
	shader_draw_scope default_shader_scope;
	bool default_shader_scope_active;
	bool failed;
} map_renderer_batch_state;

static bool map_renderer_texture_binding_equal(
	const te4_renderer_texture_binding *left,
	const te4_renderer_texture_binding *right)
{
	return left && right && left->logical_unit == right->logical_unit &&
		te4_renderer_handle_equal(left->view.texture,
			right->view.texture) &&
		left->view.uv_scale[0] == right->view.uv_scale[0] &&
		left->view.uv_scale[1] == right->view.uv_scale[1] &&
		left->view.uv_bias[0] == right->view.uv_bias[0] &&
		left->view.uv_bias[1] == right->view.uv_bias[1] &&
		left->sampler.min_filter == right->sampler.min_filter &&
		left->sampler.mag_filter == right->sampler.mag_filter &&
		left->sampler.address_u == right->sampler.address_u &&
		left->sampler.address_v == right->sampler.address_v &&
		left->sampler.address_w == right->sampler.address_w;
}

static bool map_renderer_object_binding(lua_State *L,
	const map_object *object,
	uint32_t logical_unit,
	te4_renderer_legacy_surface_mirror *mirror,
	te4_renderer_texture_binding *out_binding)
{
	te4_renderer_legacy_surface_view surface;
	const void *identity;
	bool resolved;

	if (!L || !object || !mirror || !out_binding ||
		logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		logical_unit >= (uint32_t)object->nb_textures ||
		!object->textures_ref || !object->textures_is3d ||
		object->textures_ref[logical_unit] == LUA_NOREF)
		return FALSE;
	lua_rawgeti(L, LUA_REGISTRYINDEX,
		object->textures_ref[logical_unit]);
	identity = lua_isuserdata(L, -1) ? lua_touserdata(L, -1) : NULL;
	resolved = identity && te4_renderer_legacy_surface_mirror_lookup(
		mirror, identity, &surface);
	lua_pop(L, 1);
	if (!resolved || surface.dimension !=
			(object->textures_is3d[logical_unit] ?
				TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D))
		return FALSE;
	memset(out_binding, 0, sizeof(*out_binding));
	out_binding->logical_unit = logical_unit;
	out_binding->view = surface.view;
	/* MapObject coordinates already address the padded allocation. */
	out_binding->view.uv_scale[0] = 1.0f;
	out_binding->view.uv_scale[1] = 1.0f;
	out_binding->view.uv_bias[0] = 0.0f;
	out_binding->view.uv_bias[1] = 0.0f;
	out_binding->sampler = surface.sampler;
	return TRUE;
}

static void map_renderer_invalidate_binding_cache(
	map_renderer_batch_state *batch)
{
	uint32_t unit;

	if (!batch) return;
	memset(batch->bindings, 0, sizeof(batch->bindings));
	memset(batch->binding_resolved, 0, sizeof(batch->binding_resolved));
	memset(batch->binding_ref_valid, 0, sizeof(batch->binding_ref_valid));
	memset(batch->binding_is3d, 0, sizeof(batch->binding_is3d));
	memset(batch->unit_synced, 0, sizeof(batch->unit_synced));
	for (unit = 0u; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit)
		batch->binding_refs[unit] = LUA_NOREF;
	if (++batch->ref_cache_gen == 0u) {
		memset(batch->ref_cache, 0, sizeof(batch->ref_cache));
		batch->ref_cache_gen = 1u;
	}
}

static bool map_renderer_object_texture_ref(const map_object *object,
	uint32_t logical_unit,
	int *out_ref,
	bool *out_is3d)
{
	if (!object || logical_unit >= (uint32_t)object->nb_textures ||
		!object->textures_ref || !object->textures_is3d ||
		object->textures_ref[logical_unit] == LUA_NOREF)
		return FALSE;
	*out_ref = object->textures_ref[logical_unit];
	*out_is3d = object->textures_is3d[logical_unit] ? TRUE : FALSE;
	return TRUE;
}

static bool map_renderer_resolve_object_binding_cached(
	map_renderer_batch_state *batch,
	const map_object *object,
	uint32_t logical_unit,
	int ref,
	bool is3d,
	te4_renderer_texture_binding *out_binding)
{
	if (!batch || !out_binding) return FALSE;
	if (logical_unit == 0u && ref >= 0) {
		uint32_t slot = (((uint32_t)ref) ^ ((uint32_t)ref >> 6)) &
			(MAP_RENDERER_REF_CACHE_SIZE - 1u);
		map_renderer_ref_cache_entry *entry = &batch->ref_cache[slot];

		if (entry->gen == batch->ref_cache_gen &&
			entry->ref == ref && entry->is3d == is3d) {
			if (entry->resolved) *out_binding = entry->binding;
			return entry->resolved;
		}
		entry->gen = batch->ref_cache_gen;
		entry->ref = ref;
		entry->is3d = is3d;
		entry->resolved = map_renderer_object_binding(batch->L, object,
			logical_unit, batch->mirror, &entry->binding);
		if (entry->resolved) *out_binding = entry->binding;
		return entry->resolved;
	}
	return map_renderer_object_binding(batch->L, object, logical_unit,
		batch->mirror, out_binding);
}

static bool map_renderer_binding_matches_object(
	map_renderer_batch_state *batch,
	const map_object *object,
	uint32_t logical_unit)
{
	te4_renderer_texture_binding binding;
	int ref = LUA_NOREF;
	bool is3d = FALSE;
	bool has_ref;

	if (!batch || logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		!batch->binding_resolved[logical_unit])
		return FALSE;
	has_ref = map_renderer_object_texture_ref(object, logical_unit, &ref, &is3d);
	if (!has_ref) return FALSE;
	if (batch->binding_ref_valid[logical_unit] &&
		batch->binding_refs[logical_unit] == ref &&
		batch->binding_is3d[logical_unit] == is3d)
		return TRUE;
	if (!map_renderer_resolve_object_binding_cached(batch, object, logical_unit,
			ref, is3d, &binding))
		return FALSE;
	return map_renderer_texture_binding_equal(
		&batch->bindings[logical_unit], &binding);
}

static void map_renderer_bind_object_texture(map_renderer_batch_state *batch,
	const map_object *object,
	uint32_t logical_unit)
{
	te4_renderer_texture_binding binding;
	int ref = LUA_NOREF;
	bool is3d = FALSE;
	bool has_ref;

	if (!batch || logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return;
	has_ref = map_renderer_object_texture_ref(object, logical_unit, &ref, &is3d);
	if (batch->binding_ref_valid[logical_unit] &&
		(renderer_has_native_gl() || batch->unit_synced[logical_unit])) {
		if (has_ref && batch->binding_resolved[logical_unit] &&
			batch->binding_refs[logical_unit] == ref &&
			batch->binding_is3d[logical_unit] == is3d)
			return;
		if (!has_ref && !batch->binding_resolved[logical_unit])
			return;
	}
	if (has_ref && map_renderer_resolve_object_binding_cached(batch, object,
		logical_unit, ref, is3d, &binding)) {
		bool changed = !batch->unit_synced[logical_unit] ||
			!batch->binding_resolved[logical_unit] ||
			!map_renderer_texture_binding_equal(
				&batch->bindings[logical_unit], &binding);
		batch->bindings[logical_unit] = binding;
		batch->binding_resolved[logical_unit] = TRUE;
		batch->binding_ref_valid[logical_unit] = TRUE;
		batch->binding_refs[logical_unit] = ref;
		batch->binding_is3d[logical_unit] = is3d;
		if (changed && !renderer_has_native_gl()) {
			map_sync_non_gl_texture_unit(logical_unit, &binding);
			batch->unit_synced[logical_unit] = TRUE;
		}
	} else {
		bool changed = !batch->unit_synced[logical_unit] ||
			batch->binding_resolved[logical_unit];
		memset(&batch->bindings[logical_unit], 0,
			sizeof(batch->bindings[logical_unit]));
		batch->binding_resolved[logical_unit] = FALSE;
		batch->binding_ref_valid[logical_unit] = TRUE;
		batch->binding_refs[logical_unit] = LUA_NOREF;
		batch->binding_is3d[logical_unit] = FALSE;
		if (changed && !renderer_has_native_gl()) {
			map_sync_non_gl_texture_unit(logical_unit, NULL);
			batch->unit_synced[logical_unit] = TRUE;
		}
	}
}

static void map_renderer_clear_auxiliary_textures(map_renderer_batch_state *batch)
{
	if (!batch || renderer_has_native_gl()) return;
	for (uint32_t u = 1; u < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++u) {
		batch->binding_resolved[u] = FALSE;
		batch->binding_ref_valid[u] = FALSE;
		batch->unit_synced[u] = FALSE;
	}
	map_clear_non_gl_auxiliary_units();
}

static void map_renderer_unbatch(map_renderer_batch_state *batch,
	const float *vertices,
	const float *texcoords,
	const float *colors,
	int *vert_index,
	int *color_index)
{
	te4_renderer_legacy_triangle_batch_desc desc;
	te4_renderer_legacy_draw_result result =
		TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	te4_renderer_error error = {0};
	uint32_t unit;

	if (!vert_index || !color_index) return;
	if (*vert_index > 0) {
		if (te4_renderer_context_is_failed(renderer_current_context())) {
			*vert_index = *color_index = 0;
			if (batch) batch->failed = TRUE;
			exit_engine = TRUE;
			return;
		}
		if (batch && !batch->failed && batch->bridge && vertices &&
			texcoords && colors && *vert_index % 2 == 0 &&
			*color_index == (*vert_index / 2) * 4) {
			memset(&desc, 0, sizeof(desc));
			desc.require_custom_shader = batch->shader_overlay;
			desc.positions = vertices;
			desc.colors = colors;
			desc.uvs = texcoords;
			desc.vertex_count = (uint32_t)(*vert_index / 2);
			desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
			for (unit = 0;
				unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
				if (!batch->binding_resolved[unit]) continue;
				desc.available_texture_bindings[
					desc.available_texture_binding_count++] =
					batch->bindings[unit];
			}
			result =
				te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
					batch->bridge, &desc, &error);
		}
		if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
			fprintf(stderr,
				"[RENDERER] map triangle batch failed: %s\n",
				error.message[0] ? error.message : "no diagnostic");
			if (batch) batch->failed = TRUE;
			exit_engine = TRUE;
		} else if (!renderer_has_native_gl()) {
			if (result == TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
				char reason[TE4_RENDERER_ERROR_CAPACITY + 64];

				if (error.message[0])
					snprintf(reason, sizeof(reason),
						"map triangle batch fell back without native rendering (%s)",
						error.message);
				else
					snprintf(reason, sizeof(reason),
						"map triangle batch fell back without native rendering");
				te4_renderer_legacy_fbo_scope_skip_optional_draw(
					renderer_legacy_fbo_scope_resolver(), reason);
			}
		} else if (result == TE4_RENDERER_LEGACY_DRAW_FALLBACK ||
			renderer_compat_resolved_draw_needs_native_twin()) {
			glDrawArrays(GL_TRIANGLES, 0, *vert_index / 2);
		}
	}
	*vert_index = 0;
	*color_index = 0;
}

#define useDefaultShaderNative(map) { \
	if (renderer_has_native_gl()) { \
		if (map->default_shader) { tglUseProgramObject(map->default_shader->shader); } \
		else { tglUseProgramObject(0); } \
	} else if (map->default_shader) { \
		te4_renderer_legacy_state_adapter *default_shader_state = renderer_legacy_state(); \
		if (default_shader_state) \
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(default_shader_state); \
	} else { \
		renderer_compat_legacy_program_changed(0); \
	} \
}

#define useNoShader() { \
	if (renderer_has_native_gl()) { tglUseProgramObject(0); } \
	else { renderer_compat_legacy_program_changed(0); } \
}

#define unbatchQuads(batch, vert, col) \
	map_renderer_unbatch((batch), vertices, texcoords, colors, \
		&(vert), &(col))

#define setMapGLArrays(vertices, texcoords, colors) { \
	if (renderer_has_native_gl()) { \
		glTexCoordPointer(2, GL_FLOAT, 0, texcoords); \
		glVertexPointer(2, GL_FLOAT, 0, vertices); \
		glColorPointer(4, GL_FLOAT, 0, colors); \
	} \
}

static void map_renderer_begin_default_shader(
	map_renderer_batch_state *batch,
	const map_type *map)
{
	if (!batch || !map || batch->default_shader_scope_active) return;
	if (map->default_shader) {
		useShaderDrawLocalCurrentOnly(&batch->default_shader_scope,
			map->default_shader);
		batch->default_shader_scope_active =
			batch->default_shader_scope.active;
	} else {
		useNoShader();
	}
}

static void map_renderer_end_default_shader(
	map_renderer_batch_state *batch)
{
	if (!batch || !batch->default_shader_scope_active) return;
	endShaderDrawLocal(&batch->default_shader_scope);
	batch->default_shader_scope_active = FALSE;
}

static void do_quad(const map_object *m, const map_object *dm,
		const map_type *map,
		map_renderer_batch_state *renderer_batch,
		float *vertices, float *texcoords, float *colors, int *vert_idx, int
		*col_idx, float anim, float dx, float dy, float dw, float dh,
		float r, float g, float b, float a, int force)
{
	int idx = 0, row;

	idx = *vert_idx;

	float x1, x2, y1, y2;

	if (m->flip_x) { // Check m and not dm so the whole thing flips
		x2 = dx; x1 = map->tile_w * dw * dm->scale + dx;
	} else {
		x1 = dx; x2 = map->tile_w * dw * dm->scale + dx;
	}
	if (m->flip_y) { // Check m and not dm so the whole thing flips
		y2 = dy; y1 = map->tile_h * dh * dm->scale + dy;
	} else {
		y1 = dy; y2 = map->tile_h * dh * dm->scale + dy;
	}


	vertices[idx + 0] = x1;   vertices[idx + 1] = y1;
	vertices[idx + 2] = x2;   vertices[idx + 3] = y1;
	vertices[idx + 4] = x2;   vertices[idx + 5] = y2;
	vertices[idx + 6] = x1;   vertices[idx + 7] = y1;
	vertices[idx + 8] = x2;   vertices[idx + 9] = y2;
	vertices[idx +10] = x1;   vertices[idx +11] = y2;

	float tx1 = dm->tex_x[0] + anim, tx2 = dm->tex_x[0] + anim + dm->tex_factorx[0];
	float ty1 = dm->tex_y[0] + anim, ty2 = dm->tex_y[0] + anim + dm->tex_factory[0];
	texcoords[idx + 0] = tx1; texcoords[idx + 1] = ty1;
	texcoords[idx + 2] = tx2; texcoords[idx + 3] = ty1;
	texcoords[idx + 4] = tx2; texcoords[idx + 5] = ty2;
	texcoords[idx + 6] = tx1; texcoords[idx + 7] = ty1;
	texcoords[idx + 8] = tx2; texcoords[idx + 9] = ty2;
	texcoords[idx +10] = tx1; texcoords[idx +11] = ty2;

	idx = *col_idx;

	for (row = 0; row < 6; row++) {
		colors[idx + (4 * row + 0)] = r;
		colors[idx + (4 * row + 1)] = g;
		colors[idx + (4 * row + 2)] = b;
		colors[idx + (4 * row + 3)] = a;
	}

	(*vert_idx) += 2 * 6;
	(*col_idx) += 4 * 6;
	renderer_batch->shader_overlay = m != dm && dm->shader && !renderer_has_native_gl();
	if (renderer_batch->shader_overlay || (*vert_idx) >= 2 * 6 * QUADS_PER_BATCH ||
		force || dm->cb_ref != LUA_NOREF) {
		unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
		renderer_batch->shader_overlay = FALSE;
		// printf(" -- unbatch1 %d %d\n", force, dm->cb_ref != LUA_NOREF);
	}
}

static void map_call_display_callback(lua_State *L, const map_object *dm,
	const map_type *map, float *vertices, float *texcoords, float *colors,
	float x, float y, float tldx, float tldy, float dw, float dh)
{
	int callback_status;

	if (!L || !dm || !map || dm->cb_ref == LUA_NOREF) return;
	lua_rawgeti(L, LUA_REGISTRYINDEX, dm->cb_ref);
	lua_checkstack(L, 8);
	lua_pushnumber(L, x);
	lua_pushnumber(L, y);
	lua_pushnumber(L, map->tile_w * dw * dm->scale);
	lua_pushnumber(L, map->tile_h * dh * dm->scale);
	lua_pushnumber(L, dm->scale);
	lua_pushboolean(L, TRUE);
	lua_pushnumber(L, tldx);
	lua_pushnumber(L, tldy);
	callback_status = lua_pcall(L, 8, 1, 0);
	if (callback_status) {
		printf("Display callback error: UID %ld: %s\n", dm->uid,
			lua_tostring(L, -1));
		lua_pop(L, 1);
		return;
	}
	if (lua_isboolean(L, -1))
		setMapGLArrays(vertices, texcoords, colors);
	lua_pop(L, 1);
}

static void map_select_draw_shader(shader_draw_scope *scope,
	bool renderer_scoped,
	shader_type *shader,
	int x,
	int y,
	int w,
	int h,
	float tx,
	float ty,
	float tw,
	float th,
	float r,
	float g,
	float b,
	float a)
{
	if (!shader) return;
	if (renderer_scoped)
		useShaderDrawLocal(scope, shader, x, y, w, h, tx, ty, tw, th,
			r, g, b, a);
	else
		useShader(shader, x, y, w, h, tx, ty, tw, th, r, g, b, a);
}

static void map_end_draw_shader(shader_draw_scope *scope,
	bool renderer_scoped)
{
	if (renderer_scoped) endShaderDrawLocal(scope);
}

static void map_finish_quad_shader_state(lua_State *L,
	map_type *map,
	map_renderer_batch_state *renderer_batch,
	const map_object *m,
	const map_object *dm,
	shader_draw_scope *parent_shader_scope,
	shader_draw_scope *child_shader_scope,
	int shader_x,
	int shader_y,
	float draw_x,
	float draw_y,
	float tldx,
	float tldy,
	float dw,
	float dh,
	float r,
	float g,
	float b,
	float a,
	float *vertices,
	float *texcoords,
	float *colors)
{
	bool had_callback = dm && dm->cb_ref != LUA_NOREF;

	if (!map || !m || !dm || !parent_shader_scope ||
		!child_shader_scope)
		return;
	if (had_callback) {
		/* Lua can populate this very layer before its z callback. */
		renderer_batch->empty_z_prefix = 0;
		map_renderer_clear_auxiliary_textures(renderer_batch);
		/* No compatibility Shader scope may cross re-entrant Lua.  The old
		 * display callback explicitly runs with native program 0, then the
		 * Map parent/default Shader is selected again for subsequent layers. */
		if (child_shader_scope->active)
			map_end_draw_shader(child_shader_scope, TRUE);
		if (parent_shader_scope->active)
			map_end_draw_shader(parent_shader_scope, TRUE);
		map_renderer_end_default_shader(renderer_batch);
		useNoShader();
		map_call_display_callback(L, dm, map, vertices, texcoords, colors,
			draw_x, draw_y, tldx, tldy, dw, dh);
		map_renderer_invalidate_binding_cache(renderer_batch);
		map_renderer_begin_default_shader(renderer_batch, map);
	}

	if (!renderer_has_native_gl() && (had_callback || (m != dm && dm->shader))) {
		map_renderer_clear_auxiliary_textures(renderer_batch);
		for (int unit = m->nb_textures - 1; shaders_active && unit > 0; --unit)
			map_renderer_bind_object_texture(renderer_batch, m, (uint32_t)unit);
	}
	if (m != dm) {
		if (child_shader_scope->active)
			map_end_draw_shader(child_shader_scope, TRUE);
		if (m->shader) {
			if (parent_shader_scope->active)
				map_end_draw_shader(parent_shader_scope, TRUE);
			map_select_draw_shader(parent_shader_scope, TRUE, m->shader,
				shader_x, shader_y, map->tile_w, map->tile_h,
				dm->tex_x[0], dm->tex_y[0], dm->tex_factorx[0],
				dm->tex_factory[0], r, g, b, a);
		}
	} else if (had_callback && m->shader) {
		map_select_draw_shader(parent_shader_scope, TRUE, m->shader,
			(int)draw_x, (int)draw_y, map->tile_w, map->tile_h,
			dm->tex_x[0], dm->tex_y[0], dm->tex_factorx[0],
			dm->tex_factory[0], r, g, b, a);
	}
}

static float map_advance_dm_anim(map_object *dm, int nb_keyframes)
{
	int prev_anim_max;
	int anim_step;
	double next_step;
	float anim;

	if (!dm || dm->anim_max <= 0) return 0.0f;
	prev_anim_max = dm->anim_max;
	if (!isfinite(dm->anim_step) || !isfinite(dm->anim_speed)) {
		dm->anim_step = 0.0f;
		return 0.0f;
	}
	next_step = (double)dm->anim_step +
		(double)dm->anim_speed * (double)nb_keyframes;
	if (!isfinite(next_step) || next_step <= 0.0) {
		dm->anim_step = 0.0f;
		anim_step = 0;
	} else if (next_step >= (double)prev_anim_max) {
		/* Stop on frame 0 (matching subsequent frames after anim_max becomes 0)
		 * and divide by the saved positive prev_anim_max so UV stays finite. */
		dm->anim_step = 0.0f;
		if (dm->anim_loop == 0) dm->anim_max = 0;
		else if (dm->anim_loop > 0) dm->anim_loop--;
		anim_step = 0;
	} else {
		dm->anim_step = (float)next_step;
		anim_step = (int)next_step;
		if (anim_step < 0) anim_step = 0;
		else if (anim_step >= prev_anim_max) anim_step = prev_anim_max - 1;
	}
	anim = (float)anim_step / (float)prev_anim_max;
	return isfinite(anim) ? anim : 0.0f;
}

inline void display_map_quad(lua_State *L, int *vert_idx, int *col_idx,
	map_type *map, map_renderer_batch_state *renderer_batch, int scrollx,
	int scrolly, int bdx, int bdy, float dz, map_object *m, int i, int j,
	float a, float seen, int nb_keyframes, bool always_show,
	int is_hex) ALWAYS_INLINE;
void display_map_quad(lua_State *L, int *vert_idx, int *col_idx,
	map_type *map, map_renderer_batch_state *renderer_batch, int scrollx,
	int scrolly, int bdx, int bdy, float dz, map_object *m, int i, int j,
	float a, float seen, int nb_keyframes, bool always_show, int is_hex)
{
	map_object *dm;
	float r, g, b;
	GLfloat *vertices = map->vertices;
	GLfloat *colors = map->colors;
	GLfloat *texcoords = map->texcoords;
	bool up_important = FALSE;
	float anim;
	int zc;
	int dx = scrollx + bdx;
	int dy = scrolly + bdy;
	bool has_native_gl = renderer_has_native_gl();
	shader_draw_scope parent_shader_scope;

	memset(&parent_shader_scope, 0, sizeof(parent_shader_scope));

	/********************************************************
	 ** Select the color to use
	 ********************************************************/
	if (always_show)
	{
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1)
		{
			r = (map->shown_r + m->tint_r)/2; g = (map->shown_g + m->tint_g)/2; b = (map->shown_b + m->tint_b)/2;
		}
		else
		{
			r = map->shown_r; g = map->shown_g; b = map->shown_b;
		}
		a = 1;
	}
	else if (seen)
	{
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1)
		{
			r = (map->shown_r + m->tint_r)/2; g = (map->shown_g + m->tint_g)/2; b = (map->shown_b + m->tint_b)/2;
		}
		else
		{
			r = map->shown_r; g = map->shown_g; b = map->shown_b;
		}
		r *= seen;
		g *= seen;
		b *= seen;
		a = seen;
	}
	else
	{
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1)
		{
			r = (map->obscure_r + m->tint_r)/2; g = (map->obscure_g + m->tint_g)/2; b = (map->obscure_b + m->tint_b)/2;
		}
		else
		{
			r = map->obscure_r; g = map->obscure_g; b = map->obscure_b;
		}
		a = map->obscure_r;
	}

	/* Reset vertices&all buffers, we are changing texture/shader */
	if ((has_native_gl && gl_c_texture != m->textures[0]) ||
		!map_renderer_binding_matches_object(renderer_batch, m, 0) ||
		m->shader || (m->nb_textures > 1))
	{
		/* Draw remaining ones */
		unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
		// printf(" -- unbatch2 %d %d %d :: %d!=%d\n", (gl_c_texture != m->textures[0]), m->shader != 0, (m->nb_textures > 1), gl_c_texture, m->textures[0]);
	}
	if (has_native_gl && gl_c_texture != m->textures[0])
	{
		tglBindTexture(GL_TEXTURE_2D, m->textures[0]);
	}
	map_renderer_bind_object_texture(renderer_batch, m, 0);

	/********************************************************
	 ** Setup all textures we need
	 ********************************************************/
	a = (a > 1) ? 1 : ((a < 0) ? 0 : a);
	int z;
	if (m->shader)
		map_select_draw_shader(&parent_shader_scope,
			TRUE, m->shader, dx, dy, map->tile_w,
			map->tile_h, m->tex_x[0], m->tex_y[0],
			m->tex_factorx[0], m->tex_factory[0], r, g, b, a);
	for (z = (!shaders_active) ? 0 : (m->nb_textures - 1); z > 0; z--)
	{
		if (has_native_gl) {
			if (multitexture_active && shaders_active) { tglActiveTexture(GL_TEXTURE0+z); }
			tglBindTexture(m->textures_is3d[z] ? GL_TEXTURE_3D : GL_TEXTURE_2D, m->textures[z]);
		}
		map_renderer_bind_object_texture(renderer_batch, m, (uint32_t)z);
	}
	if (has_native_gl && m->nb_textures && multitexture_active && shaders_active) { tglActiveTexture(GL_TEXTURE0); } // Switch back to default texture unit

	/********************************************************
	 ** Compute/display movement and motion blur
	 ********************************************************/
	float animdx = 0, animdy = 0;
	float tlanimdx = 0, tlanimdy = 0;
	if (!map_object_was_displayed(map, m)) m->move_max = 0;
	if (m->move_max)
	{
		m->move_step += nb_keyframes;
		if (m->move_step >= m->move_max) m->move_max = 0; // Reset once in place
		if (!map_object_was_displayed(map, m)) map_object_mark_displayed(map, m);

		if (m->move_max)
		{
			float adx = (float)i - m->oldx;
			float ady = (float)j - m->oldy + 0.5f*(i & is_hex);

			// Motion bluuuurr!
			if (m->move_blur)
			{
				int step;
				for (z = 1; z <= m->move_blur; z++)
				{
					step = m->move_step - z;
					if (step >= 0)
					{
						animdx = tlanimdx = map->tile_w * (adx * step / (float)m->move_max - adx);
						animdy = tlanimdy = map->tile_h * (ady * step / (float)m->move_max - ady);
						dm = m;
						while (dm)
						{
							shader_draw_scope child_shader_scope;

							memset(&child_shader_scope, 0,
								sizeof(child_shader_scope));
							if (m != dm && dm->shader) {
								unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
								map_renderer_clear_auxiliary_textures(renderer_batch);
								// printf(" -- unbatch3\n");

								for (zc = dm->nb_textures - 1; zc > 0; zc--)
								{
									if (has_native_gl) {
										if (multitexture_active) { tglActiveTexture(GL_TEXTURE0+zc); }
										tglBindTexture(dm->textures_is3d[zc] ? GL_TEXTURE_3D : GL_TEXTURE_2D, dm->textures[zc]);
									}
									map_renderer_bind_object_texture(renderer_batch,
										dm, (uint32_t)zc);
								}
								if (has_native_gl && dm->nb_textures && multitexture_active) { tglActiveTexture(GL_TEXTURE0); } // Switch back to default texture unit

								map_select_draw_shader(&child_shader_scope,
									TRUE, dm->shader, dx, dy,
									map->tile_w, map->tile_h, dm->tex_x[0],
									dm->tex_y[0], dm->tex_factorx[0],
									dm->tex_factory[0], r, g, b, a);
							}

							if ((has_native_gl && gl_c_texture != dm->textures[0]) ||
								!map_renderer_binding_matches_object(
									renderer_batch, dm, 0)) {
								unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
								// printf(" -- unbatch6\n");
								if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, dm->textures[0]); }
							}
							map_renderer_bind_object_texture(renderer_batch,
								dm, 0);
							do_quad(m, dm, map, renderer_batch,
								vertices, texcoords, colors,
								vert_idx,
								col_idx,
								0,
								dx + dm->dx * map->tile_w + animdx,
								dy + dm->dy * map->tile_h + animdy,
								dm->dw,
								dm->dh,
								r, g, b, a,
								(dm->shader && dm->shader != m->shader) ? 1 : 0);
							map_finish_quad_shader_state(L, map,
								renderer_batch, m, dm, &parent_shader_scope,
								&child_shader_scope, dx, dy,
								dx + dm->dx * map->tile_w + animdx,
								dy + dm->dy * map->tile_h + animdy,
								dx + dm->dx * map->tile_w + tlanimdx,
								dy + dm->dy * map->tile_h + tlanimdy,
								dm->dw, dm->dh, r, g, b, a,
								vertices, texcoords, colors);
							dm = dm->next;
						}
					}
				}
			}

			// Final step
			animdx = tlanimdx = adx * m->move_step / (float)m->move_max - adx;
			animdy = tlanimdy = ady * m->move_step / (float)m->move_max - ady;

			if (m->move_twitch) {
				float where = (0.5 - fabsf(m->move_step / (float)m->move_max - 0.5)) * 2;
				if (m->move_twitch_dir == 4) animdx -= m->move_twitch * where;
				else if (m->move_twitch_dir == 6) animdx += m->move_twitch * where;
				else if (m->move_twitch_dir == 2) animdy += m->move_twitch * where;
				else if (m->move_twitch_dir == 1) { animdx -= m->move_twitch * where; animdy += m->move_twitch * where; }
				else if (m->move_twitch_dir == 3) { animdx += m->move_twitch * where; animdy += m->move_twitch * where; }
				else if (m->move_twitch_dir == 7) { animdx -= m->move_twitch * where; animdy -= m->move_twitch * where; }
				else if (m->move_twitch_dir == 9) { animdx += m->move_twitch * where; animdy -= m->move_twitch * where; }
				else animdy -= m->move_twitch * where;
			}

//			printf("==computing %f x %f : %f x %f // %d/%d\n", animdx, animdy, adx, ady, m->move_step, m->move_max);
		}
	}

//	if ((j - 1 >= 0) && map->grids_important[i][j - 1] && map->grids[i][j-1][9] && !map->grids[i][j-1][9]->move_max) up_important = TRUE;

	/********************************************************
	 ** Display the entity
	 ********************************************************/
	dm = m;
	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, m->textures[0]); }
	map_renderer_bind_object_texture(renderer_batch, m, 0);
	while (dm)
	{
		shader_draw_scope child_shader_scope;

		memset(&child_shader_scope, 0, sizeof(child_shader_scope));
		anim = map_advance_dm_anim(dm, nb_keyframes);
		dm->world_x = bdx + (dm->dx + animdx) * map->tile_w;
		dm->world_y = bdy + (dm->dy + animdy) * map->tile_h;

		if (m != dm && dm->shader) {
			unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
			map_renderer_clear_auxiliary_textures(renderer_batch);
			// printf(" -- unbatch3\n");

			for (zc = dm->nb_textures - 1; zc > 0; zc--)
			{
				if (has_native_gl) {
					if (multitexture_active) { tglActiveTexture(GL_TEXTURE0+zc); }
					tglBindTexture(dm->textures_is3d[zc] ? GL_TEXTURE_3D : GL_TEXTURE_2D, dm->textures[zc]);
				}
				map_renderer_bind_object_texture(renderer_batch, dm,
					(uint32_t)zc);
			}
			if (has_native_gl && dm->nb_textures && multitexture_active) { tglActiveTexture(GL_TEXTURE0); } // Switch back to default texture unit

			map_select_draw_shader(&child_shader_scope,
				TRUE, dm->shader, dx, dy,
				map->tile_w, map->tile_h, dm->tex_x[0], dm->tex_y[0],
				dm->tex_factorx[0], dm->tex_factory[0], r, g, b, a);
		}

		if ((has_native_gl && gl_c_texture != dm->textures[0]) ||
			!map_renderer_binding_matches_object(renderer_batch, dm, 0)) {
			unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
			// printf(" -- unbatch6\n");
			if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, dm->textures[0]); }
		}
		map_renderer_bind_object_texture(renderer_batch, dm, 0);

		do_quad(m, dm, map, renderer_batch, vertices, texcoords, colors,
			vert_idx,
			col_idx,
			anim,
			dx + (dm->dx + animdx) * map->tile_w,
			dy + (dm->dy + animdy) * map->tile_h,
			dm->dw,
			dm->dh,
			r, g, b, ((dm->dy < 0) && up_important) ? a / 3 : a,
			(dm->shader && dm->shader != m->shader) ? 1 : 0);
		map_finish_quad_shader_state(L, map, renderer_batch, m, dm,
			&parent_shader_scope, &child_shader_scope, dx, dy,
			dx + (dm->dx + animdx) * map->tile_w,
			dy + (dm->dy + animdy) * map->tile_h,
			dx + (dm->dx + tlanimdx) * map->tile_w,
			dy + (dm->dy + tlanimdy) * map->tile_h,
			dm->dw, dm->dh, r, g, b, a,
			vertices, texcoords, colors);
		dm->animdx = animdx;
		dm->animdy = animdy;
		dm = dm->next;
	}

	/********************************************************
	 ** Cleanup
	 ********************************************************/
	if (m->shader || m->nb_textures > 1)
	{
		/* Draw remaining ones */
		unbatchQuads(renderer_batch, (*vert_idx), (*col_idx));
			// printf(" -- unbatch4 %d %d %d\n", m->shader != 0, m->nb_textures > 1, m->next !=0);
	}
	if (m->shader) {
		map_end_draw_shader(&parent_shader_scope, TRUE);
	}
	map_renderer_clear_auxiliary_textures(renderer_batch);
	map_object_mark_displayed(map, m);
}

#define MIN(a,b) ((a < b) ? a : b)

/* Strictly painter-order-equivalent AABB-aware batching for non-hex maps on the
 * renderer bridge path. Within a contiguous run of simple (no-shader, single
 * 2D texture, no-callback, non-moving) tiles on one z-layer, each quad is
 * assigned the minimum layer L such that every earlier overlapping quad p
 * satisfies L >= p.layer + (p.binding != q.binding ? 1 : 0). Non-overlapping
 * quads (including shared edges under the top-left fill rule) are commutative,
 * while overlapping quads preserve exact relative order (by strictly greater
 * layer for different textures, or FIFO list order within the same bucket). */
#define MAP_SIMPLE_MAX_DEPTH 16u
#define MAP_SIMPLE_MAX_LAYERS 32u
#define MAP_SIMPLE_MAX_BINDINGS 256u
#define MAP_SIMPLE_TEX_HASH_SIZE 512u
#define MAP_SIMPLE_GRID_PAD 2
#define MAP_SIMPLE_MAX_CELL_SPAN 16

typedef struct map_simple_quad {
	int next;
	uint16_t bidx;
	uint8_t layer;
	float x1, y1, x2, y2;
	float min_x, min_y, max_x, max_y;
	float tx1, ty1, tx2, ty2;
	float r, g, b, a;
} map_simple_quad;

typedef struct map_simple_cell_node {
	int quad_idx;
	int next;
} map_simple_cell_node;

typedef struct map_simple_batch {
	map_simple_quad *quads;
	size_t quad_count;
	size_t quad_capacity;
	map_simple_cell_node *cell_nodes;
	size_t node_count;
	size_t node_capacity;
	int *cell_head;
	uint32_t *cell_gen;
	size_t cell_capacity;
	double origin_x;
	double origin_y;
	int grid_w;
	int grid_h;
	te4_renderer_texture_binding bindings[MAP_SIMPLE_MAX_BINDINGS];
	uint32_t binding_count;
	uint32_t max_layer;
	uint32_t pool_gen;
	uint32_t tex_hash_gen[MAP_SIMPLE_TEX_HASH_SIZE];
	uint16_t tex_hash_idx[MAP_SIMPLE_TEX_HASH_SIZE];
	int bucket_head[MAP_SIMPLE_MAX_LAYERS][MAP_SIMPLE_MAX_BINDINGS];
	int bucket_tail[MAP_SIMPLE_MAX_LAYERS][MAP_SIMPLE_MAX_BINDINGS];
	bool has_last_binding;
	te4_renderer_texture_binding last_binding;
} map_simple_batch;

static void map_simple_batch_destroy(void *ptr)
{
	map_simple_batch *sb = (map_simple_batch *)ptr;

	if (!sb) return;
	free(sb->quads);
	free(sb->cell_nodes);
	free(sb->cell_head);
	free(sb->cell_gen);
	free(sb);
}

static map_simple_batch *map_simple_batch_ensure(map_type *map,
	int scrollx, int scrolly, int mini, int maxi, int minj, int maxj)
{
	map_simple_batch *sb;
	int gw;
	int gh;
	size_t cells;

	if (!map || map->tile_w <= 0 || map->tile_h <= 0 ||
		maxi <= mini || maxj <= minj)
		return NULL;
	{
		int64_t gw64 = ((int64_t)maxi - (int64_t)mini) +
			(int64_t)MAP_SIMPLE_GRID_PAD * 2;
		int64_t gh64 = ((int64_t)maxj - (int64_t)minj) +
			(int64_t)MAP_SIMPLE_GRID_PAD * 2;
		if (gw64 <= 0 || gh64 <= 0 || gw64 > 4096 || gh64 > 4096)
			return NULL;
		gw = (int)gw64;
		gh = (int)gh64;
	}
	cells = (size_t)gw * (size_t)gh;
	sb = (map_simple_batch *)map->simple_batch;
	if (!sb) {
		sb = (map_simple_batch *)calloc(1, sizeof(*sb));
		if (!sb) return NULL;
		sb->pool_gen = 1u;
		map->simple_batch = sb;
	}
	if (cells > sb->cell_capacity) {
		int *head;
		uint32_t *gen;

		if (cells > SIZE_MAX / sizeof(*head) ||
			cells > SIZE_MAX / sizeof(*gen))
			return NULL;
		head = (int *)malloc(cells * sizeof(*head));
		gen = (uint32_t *)calloc(cells, sizeof(*gen));
		if (!head || !gen) {
			free(head);
			free(gen);
			return NULL;
		}
		free(sb->cell_head);
		free(sb->cell_gen);
		sb->cell_head = head;
		sb->cell_gen = gen;
		sb->cell_capacity = cells;
	}
	sb->origin_x = (double)scrollx +
		(double)(mini - MAP_SIMPLE_GRID_PAD) * (double)map->tile_w;
	sb->origin_y = (double)scrolly +
		(double)(minj - MAP_SIMPLE_GRID_PAD) * (double)map->tile_h;
	sb->grid_w = gw;
	sb->grid_h = gh;
	return sb;
}

static int map_simple_batch_find_binding(const map_simple_batch *sb,
	const te4_renderer_texture_binding *binding)
{
	uint64_t h;
	uint32_t slot;
	uint32_t probe;

	h = binding->view.texture.opaque * 11400714819323198485ull;
	slot = (uint32_t)(h >> 55) & (MAP_SIMPLE_TEX_HASH_SIZE - 1u);
	for (probe = 0u; probe < MAP_SIMPLE_TEX_HASH_SIZE; ++probe) {
		uint32_t pos = (slot + probe) & (MAP_SIMPLE_TEX_HASH_SIZE - 1u);
		uint32_t idx;
		if (sb->tex_hash_gen[pos] != sb->pool_gen)
			return -1;
		idx = sb->tex_hash_idx[pos];
		if (map_renderer_texture_binding_equal(&sb->bindings[idx], binding))
			return (int)idx;
	}
	return -1;
}

static int map_simple_batch_intern_binding(map_simple_batch *sb,
	const te4_renderer_texture_binding *binding)
{
	uint64_t h;
	uint32_t slot;
	uint32_t probe;
	uint32_t idx;
	uint32_t l;

	h = binding->view.texture.opaque * 11400714819323198485ull;
	slot = (uint32_t)(h >> 55) & (MAP_SIMPLE_TEX_HASH_SIZE - 1u);
	for (probe = 0u; probe < MAP_SIMPLE_TEX_HASH_SIZE; ++probe) {
		uint32_t pos = (slot + probe) & (MAP_SIMPLE_TEX_HASH_SIZE - 1u);
		if (sb->tex_hash_gen[pos] != sb->pool_gen) {
			if (sb->binding_count >= MAP_SIMPLE_MAX_BINDINGS)
				return -1;
			idx = sb->binding_count++;
			sb->bindings[idx] = *binding;
			for (l = 0u; l < MAP_SIMPLE_MAX_LAYERS; ++l) {
				sb->bucket_head[l][idx] = -1;
				sb->bucket_tail[l][idx] = -1;
			}
			sb->tex_hash_gen[pos] = sb->pool_gen;
			sb->tex_hash_idx[pos] = (uint16_t)idx;
			return (int)idx;
		}
		idx = sb->tex_hash_idx[pos];
		if (map_renderer_texture_binding_equal(&sb->bindings[idx], binding))
			return (int)idx;
	}
	return -1;
}

static void map_simple_batch_reset(map_simple_batch *sb)
{
	sb->quad_count = 0u;
	sb->node_count = 0u;
	sb->binding_count = 0u;
	sb->max_layer = 0u;
	sb->has_last_binding = FALSE;
	memset(&sb->last_binding, 0, sizeof(sb->last_binding));
	if (++sb->pool_gen == 0u) {
		memset(sb->tex_hash_gen, 0, sizeof(sb->tex_hash_gen));
		if (sb->cell_gen && sb->cell_capacity > 0u)
			memset(sb->cell_gen, 0, sb->cell_capacity * sizeof(*sb->cell_gen));
		sb->pool_gen = 1u;
	}
}

static void map_simple_batch_flush(map_simple_batch *sb,
	map_renderer_batch_state *batch,
	float *vertices,
	float *texcoords,
	float *colors,
	int *vert_idx,
	int *col_idx)
{
	uint32_t l;
	uint32_t b;

	if (!sb || sb->quad_count == 0u) return;
	for (l = 0u; l <= sb->max_layer; ++l) {
		for (b = 0u; b < sb->binding_count; ++b) {
			int qidx = sb->bucket_head[l][b];
			if (qidx < 0) continue;
			if ((!renderer_has_native_gl() && !batch->unit_synced[0]) ||
				!batch->binding_resolved[0] ||
				!map_renderer_texture_binding_equal(
					&batch->bindings[0], &sb->bindings[b])) {
				unbatchQuads(batch, (*vert_idx), (*col_idx));
				batch->bindings[0] = sb->bindings[b];
				batch->binding_resolved[0] = TRUE;
				batch->binding_ref_valid[0] = FALSE;
				batch->binding_refs[0] = LUA_NOREF;
				batch->binding_is3d[0] = FALSE;
				if (!renderer_has_native_gl()) {
					map_sync_non_gl_texture_unit(0u, &sb->bindings[b]);
					batch->unit_synced[0] = TRUE;
				}
			}
			while (qidx >= 0) {
				const map_simple_quad *q = &sb->quads[qidx];
				int idx = *vert_idx;
				int cidx = *col_idx;
				int row;

				vertices[idx + 0] = q->x1;  vertices[idx + 1] = q->y1;
				vertices[idx + 2] = q->x2;  vertices[idx + 3] = q->y1;
				vertices[idx + 4] = q->x2;  vertices[idx + 5] = q->y2;
				vertices[idx + 6] = q->x1;  vertices[idx + 7] = q->y1;
				vertices[idx + 8] = q->x2;  vertices[idx + 9] = q->y2;
				vertices[idx +10] = q->x1;  vertices[idx +11] = q->y2;

				texcoords[idx + 0] = q->tx1; texcoords[idx + 1] = q->ty1;
				texcoords[idx + 2] = q->tx2; texcoords[idx + 3] = q->ty1;
				texcoords[idx + 4] = q->tx2; texcoords[idx + 5] = q->ty2;
				texcoords[idx + 6] = q->tx1; texcoords[idx + 7] = q->ty1;
				texcoords[idx + 8] = q->tx2; texcoords[idx + 9] = q->ty2;
				texcoords[idx +10] = q->tx1; texcoords[idx +11] = q->ty2;

				for (row = 0; row < 6; ++row) {
					colors[cidx + 4 * row + 0] = q->r;
					colors[cidx + 4 * row + 1] = q->g;
					colors[cidx + 4 * row + 2] = q->b;
					colors[cidx + 4 * row + 3] = q->a;
				}
				(*vert_idx) += 2 * 6;
				(*col_idx) += 4 * 6;
				if ((*vert_idx) >= 2 * 6 * QUADS_PER_BATCH)
					unbatchQuads(batch, (*vert_idx), (*col_idx));
				qidx = q->next;
			}
		}
	}
	if (sb->has_last_binding &&
		((!renderer_has_native_gl() && !batch->unit_synced[0]) ||
		!batch->binding_resolved[0] ||
		!map_renderer_texture_binding_equal(
			&batch->bindings[0], &sb->last_binding))) {
		/* Flush the last emitted bucket with its own texture before restoring
		 * the final logical unit-0 binding from original submission order. */
		unbatchQuads(batch, (*vert_idx), (*col_idx));
		batch->bindings[0] = sb->last_binding;
		batch->binding_resolved[0] = TRUE;
		batch->binding_ref_valid[0] = FALSE;
		batch->binding_refs[0] = LUA_NOREF;
		batch->binding_is3d[0] = FALSE;
		if (!renderer_has_native_gl()) {
			map_sync_non_gl_texture_unit(0u, &sb->last_binding);
			batch->unit_synced[0] = TRUE;
		}
	}
	map_simple_batch_reset(sb);
}

static bool map_simple_batch_try_enqueue(map_simple_batch *sb,
	map_renderer_batch_state *batch,
	const map_type *map,
	map_object *m,
	int scrollx,
	int scrolly,
	int bdx,
	int bdy,
	float seen,
	int nb_keyframes,
	bool always_show)
{
	te4_renderer_texture_binding chain_bindings[MAP_SIMPLE_MAX_DEPTH];
	float chain_x1[MAP_SIMPLE_MAX_DEPTH];
	float chain_y1[MAP_SIMPLE_MAX_DEPTH];
	float chain_x2[MAP_SIMPLE_MAX_DEPTH];
	float chain_y2[MAP_SIMPLE_MAX_DEPTH];
	float chain_minx[MAP_SIMPLE_MAX_DEPTH];
	float chain_miny[MAP_SIMPLE_MAX_DEPTH];
	float chain_maxx[MAP_SIMPLE_MAX_DEPTH];
	float chain_maxy[MAP_SIMPLE_MAX_DEPTH];
	int chain_c0x[MAP_SIMPLE_MAX_DEPTH];
	int chain_c0y[MAP_SIMPLE_MAX_DEPTH];
	int chain_c1x[MAP_SIMPLE_MAX_DEPTH];
	int chain_c1y[MAP_SIMPLE_MAX_DEPTH];
	uint32_t chain_layer[MAP_SIMPLE_MAX_DEPTH];
	map_object *dm;
	uint32_t depth = 0u;
	uint32_t d;
	uint32_t prev_d;
	size_t total_nodes = 0u;
	float base_x = (float)((double)scrollx + (double)bdx);
	float base_y = (float)((double)scrolly + (double)bdy);
	double tw;
	double th;
	float r, g, b, a;
	size_t needed_quads;
	size_t needed_nodes;

	if (!sb || !batch || !map || !m || map->tile_w <= 0 || map->tile_h <= 0 ||
		map->default_shader || map->default_shader_ref != LUA_NOREF ||
		m->move_max || m->shader || m->nb_textures != 1 ||
		!isfinite(base_x) || !isfinite(base_y))
		return FALSE;
	tw = (double)map->tile_w;
	th = (double)map->tile_h;

	/* Validate the entire chain, compute exact non-overlapping layer, and
	 * resolve textures before any mutation. */
	for (dm = m; dm != NULL; dm = dm->next) {
		int ref = LUA_NOREF;
		bool is3d = FALSE;
		float qx, qy, qw, qh, x1, x2, y1, y2, minx, miny, maxx, maxy;
		int c0x, c0y, c1x, c1y, cx, cy, span;
		int existing_bidx;
		uint32_t min_layer = 0u;

		if (depth >= MAP_SIMPLE_MAX_DEPTH || dm->shader ||
			dm->nb_textures != 1 || dm->cb_ref != LUA_NOREF)
			return FALSE;
		if (!(isfinite(dm->dx) && isfinite(dm->dy) && isfinite(dm->dw) &&
			isfinite(dm->dh) && isfinite(dm->scale) &&
			dm->dw > 0.0f && dm->dh > 0.0f && dm->scale > 0.0f))
			return FALSE;
		qx = base_x + dm->dx * map->tile_w;
		qy = base_y + dm->dy * map->tile_h;
		qw = map->tile_w * dm->dw * dm->scale;
		qh = map->tile_h * dm->dh * dm->scale;
		if (m->flip_x) { x2 = qx; x1 = qw + qx; minx = x2; maxx = x1; }
		else { x1 = qx; x2 = qw + qx; minx = x1; maxx = x2; }
		if (m->flip_y) { y2 = qy; y1 = qh + qy; miny = y2; maxy = y1; }
		else { y1 = qy; y2 = qh + qy; miny = y1; maxy = y2; }
		if (!isfinite(x1) || !isfinite(x2) || !isfinite(y1) || !isfinite(y2) ||
			!(maxx > minx && maxy > miny))
			return FALSE;
		{
			double fx0 = ((double)minx - sb->origin_x) / tw;
			double fy0 = ((double)miny - sb->origin_y) / th;
			double fx1 = ((double)maxx - sb->origin_x) / tw;
			double fy1 = ((double)maxy - sb->origin_y) / th;
			if (!(fx0 >= 0.0 && fy0 >= 0.0 &&
				fx1 <= (double)sb->grid_w && fy1 <= (double)sb->grid_h))
				return FALSE;
			c0x = (int)floor(fx0);
			c0y = (int)floor(fy0);
			c1x = (int)ceil(fx1) - 1;
			c1y = (int)ceil(fy1) - 1;
		}
		if (c1x < c0x) c1x = c0x;
		if (c1y < c0y) c1y = c0y;
		if (c0x < 0 || c0y < 0 || c1x >= sb->grid_w || c1y >= sb->grid_h)
			return FALSE;
		span = (c1x - c0x + 1) * (c1y - c0y + 1);
		if (span <= 0 || span > MAP_SIMPLE_MAX_CELL_SPAN)
			return FALSE;
		if (!map_renderer_object_texture_ref(dm, 0u, &ref, &is3d) || is3d)
			return FALSE;
		if (!map_renderer_resolve_object_binding_cached(batch, dm, 0u, ref,
				FALSE, &chain_bindings[depth]))
			return FALSE;
		existing_bidx = map_simple_batch_find_binding(sb,
			&chain_bindings[depth]);
		for (cy = c0y; cy <= c1y; ++cy) {
			int row_off = cy * sb->grid_w;
			for (cx = c0x; cx <= c1x; ++cx) {
				int cell = row_off + cx;
				int nidx;
				if (sb->cell_gen[cell] != sb->pool_gen) continue;
				for (nidx = sb->cell_head[cell]; nidx >= 0;
					nidx = sb->cell_nodes[nidx].next) {
					const map_simple_quad *p =
						&sb->quads[sb->cell_nodes[nidx].quad_idx];
					uint32_t req = (uint32_t)p->layer +
						((existing_bidx >= 0 &&
							(int)p->bidx == existing_bidx) ? 0u : 1u);
					if (req <= min_layer) continue;
					if (minx < p->max_x && p->min_x < maxx &&
						miny < p->max_y && p->min_y < maxy)
						min_layer = req;
				}
			}
		}
		for (prev_d = 0u; prev_d < depth; ++prev_d) {
			bool same = map_renderer_texture_binding_equal(
				&chain_bindings[prev_d], &chain_bindings[depth]);
			uint32_t req = chain_layer[prev_d] + (same ? 0u : 1u);
			if (req <= min_layer) continue;
			if (minx < chain_maxx[prev_d] && chain_minx[prev_d] < maxx &&
				miny < chain_maxy[prev_d] && chain_miny[prev_d] < maxy)
				min_layer = req;
		}
		if (min_layer >= MAP_SIMPLE_MAX_LAYERS)
			return FALSE;
		chain_x1[depth] = x1; chain_y1[depth] = y1;
		chain_x2[depth] = x2; chain_y2[depth] = y2;
		chain_minx[depth] = minx; chain_miny[depth] = miny;
		chain_maxx[depth] = maxx; chain_maxy[depth] = maxy;
		chain_c0x[depth] = c0x; chain_c0y[depth] = c0y;
		chain_c1x[depth] = c1x; chain_c1y[depth] = c1y;
		chain_layer[depth] = min_layer;
		total_nodes += (size_t)span;
		++depth;
	}
	if (depth == 0u || sb->quad_count > (size_t)INT_MAX - depth ||
		sb->node_count > (size_t)INT_MAX - total_nodes)
		return FALSE;
	if (sb->binding_count + depth > MAP_SIMPLE_MAX_BINDINGS)
		return FALSE;

	needed_quads = sb->quad_count + depth;
	if (needed_quads > sb->quad_capacity) {
		size_t cap = sb->quad_capacity ? sb->quad_capacity : 1024u;
		map_simple_quad *resized;

		while (cap < needed_quads) {
			if (cap > SIZE_MAX / 2u) { cap = needed_quads; break; }
			cap *= 2u;
		}
		if (cap > SIZE_MAX / sizeof(*resized))
			return FALSE;
		resized = (map_simple_quad *)realloc(sb->quads,
			cap * sizeof(*resized));
		if (!resized) return FALSE;
		sb->quads = resized;
		sb->quad_capacity = cap;
	}
	needed_nodes = sb->node_count + total_nodes;
	if (needed_nodes > sb->node_capacity) {
		size_t cap = sb->node_capacity ? sb->node_capacity : 2048u;
		map_simple_cell_node *resized;

		while (cap < needed_nodes) {
			if (cap > SIZE_MAX / 2u) { cap = needed_nodes; break; }
			cap *= 2u;
		}
		if (cap > SIZE_MAX / sizeof(*resized))
			return FALSE;
		resized = (map_simple_cell_node *)realloc(sb->cell_nodes,
			cap * sizeof(*resized));
		if (!resized) return FALSE;
		sb->cell_nodes = resized;
		sb->node_capacity = cap;
	}

	if (always_show) {
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1) {
			r = (map->shown_r + m->tint_r) / 2;
			g = (map->shown_g + m->tint_g) / 2;
			b = (map->shown_b + m->tint_b) / 2;
		} else {
			r = map->shown_r; g = map->shown_g; b = map->shown_b;
		}
		a = 1.0f;
	} else if (seen) {
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1) {
			r = (map->shown_r + m->tint_r) / 2;
			g = (map->shown_g + m->tint_g) / 2;
			b = (map->shown_b + m->tint_b) / 2;
		} else {
			r = map->shown_r; g = map->shown_g; b = map->shown_b;
		}
		r *= seen; g *= seen; b *= seen; a = seen;
	} else {
		if (m->tint_r < 1 || m->tint_g < 1 || m->tint_b < 1) {
			r = (map->obscure_r + m->tint_r) / 2;
			g = (map->obscure_g + m->tint_g) / 2;
			b = (map->obscure_b + m->tint_b) / 2;
		} else {
			r = map->obscure_r; g = map->obscure_g; b = map->obscure_b;
		}
		a = map->obscure_r;
	}
	a = (a > 1.0f) ? 1.0f : ((a < 0.0f) ? 0.0f : a);

	for (dm = m, d = 0u; d < depth; dm = dm->next, ++d) {
		int bidx = map_simple_batch_intern_binding(sb, &chain_bindings[d]);
		uint32_t layer = chain_layer[d];
		int qidx = (int)sb->quad_count++;
		map_simple_quad *q = &sb->quads[qidx];
		float anim;
		int cx, cy;

		anim = map_advance_dm_anim(dm, nb_keyframes);
		dm->world_x = bdx + dm->dx * map->tile_w;
		dm->world_y = bdy + dm->dy * map->tile_h;
		dm->animdx = 0.0f;
		dm->animdy = 0.0f;

		q->next = -1;
		q->bidx = (uint16_t)bidx;
		q->layer = (uint8_t)layer;
		q->x1 = chain_x1[d]; q->y1 = chain_y1[d];
		q->x2 = chain_x2[d]; q->y2 = chain_y2[d];
		q->min_x = chain_minx[d]; q->min_y = chain_miny[d];
		q->max_x = chain_maxx[d]; q->max_y = chain_maxy[d];
		q->tx1 = dm->tex_x[0] + anim;
		q->ty1 = dm->tex_y[0] + anim;
		q->tx2 = q->tx1 + dm->tex_factorx[0];
		q->ty2 = q->ty1 + dm->tex_factory[0];
		q->r = r; q->g = g; q->b = b; q->a = a;

		if (sb->bucket_tail[layer][bidx] >= 0)
			sb->quads[sb->bucket_tail[layer][bidx]].next = qidx;
		else
			sb->bucket_head[layer][bidx] = qidx;
		sb->bucket_tail[layer][bidx] = qidx;
		if (layer > sb->max_layer) sb->max_layer = layer;
		sb->last_binding = chain_bindings[d];
		sb->has_last_binding = TRUE;

		for (cy = chain_c0y[d]; cy <= chain_c1y[d]; ++cy) {
			int row_off = cy * sb->grid_w;
			for (cx = chain_c0x[d]; cx <= chain_c1x[d]; ++cx) {
				int cell = row_off + cx;
				int nidx = (int)sb->node_count++;
				sb->cell_nodes[nidx].quad_idx = qidx;
				if (sb->cell_gen[cell] != sb->pool_gen) {
					sb->cell_gen[cell] = sb->pool_gen;
					sb->cell_nodes[nidx].next = -1;
				} else {
					sb->cell_nodes[nidx].next = sb->cell_head[cell];
				}
				sb->cell_head[cell] = nidx;
			}
		}
	}
	map_object_mark_displayed(map, m);
	return TRUE;
}

/* Keep both lookup and invocation inside one protected Lua frame.  Looking up
 * game.updateFOV can itself run __index (or fail when game is not a table), so
 * protecting only the function body would still let a Lua longjmp bypass the
 * producer selection cleanup in map_to_screen(). */
static int map_call_update_fov(lua_State *L)
{
	lua_getglobal(L, "game");
	lua_pushliteral(L, "updateFOV");
	lua_gettable(L, -2);
	if (lua_isfunction(L, -1)) {
		lua_pushvalue(L, -2);
		lua_call(L, 1, 0);
	}
	else lua_pop(L, 1);
	lua_pop(L, 1);
	return 0;
}

static int map_to_screen(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int nb_keyframes = luaL_checknumber(L, 4);
	bool always_show = lua_toboolean(L, 5);
	bool changed = lua_toboolean(L, 6);
	// id 7 is fbo to be passed back to z-callbacks
	int i = 0, j = 0, z = 0;
	int vert_idx = 0;
	int col_idx = 0;
	int update_fov_status = 0;
	int mx = map->mx;
	int my = map->my;
	map_renderer_batch_state renderer_batch;
	shader_selection_scope map_shader_selection;

	memset(&renderer_batch, 0, sizeof(renderer_batch));
	memset(&map_shader_selection, 0, sizeof(map_shader_selection));
	renderer_batch.L = L;
	renderer_batch.empty_z_prefix = map_empty_z_prefix(L, map->zdepth);
	renderer_batch.bridge = renderer_legacy_texture_draw_bridge();
	renderer_batch.mirror = renderer_legacy_surface_mirror();
	map_renderer_invalidate_binding_cache(&renderer_batch);

	/* Enables Depth Testing */
	//glEnable(GL_DEPTH_TEST);

	GLfloat *vertices = map->vertices;
	GLfloat *colors = map->colors;
	GLfloat *texcoords = map->texcoords;
	setMapGLArrays(vertices, texcoords, colors);
	beginShaderSelectionScope(L, &map_shader_selection);
	map_renderer_begin_default_shader(&renderer_batch, map);

	// nb_draws = 0;

	// Smooth scrolling
	// If we use shaders for FOV display it means we must uses fbos for smooth scroll too
	float animdx = 0, animdy = 0;
	if (map->move_max)
	{
		map->move_step += nb_keyframes;
		if (map->move_step >= map->move_max)
		{
			map->move_max = 0;
			map->oldmx = map->mx;
			map->oldmy = map->my;
		}

		if (map->move_max)
		{
			float adx = (float)map->mx - map->oldmx;
			float ady = (float)map->my - map->oldmy;
			animdx = adx * map->move_step / (float)map->move_max;
			animdy = ady * map->move_step / (float)map->move_max;
			mx = (int)(map->oldmx + animdx);
			my = (int)(map->oldmy + animdy);
		}
		changed = TRUE;
	}
	x -= map->tile_w * (animdx + map->oldmx);
	y -= map->tile_h * (animdy + map->oldmy);
	map->used_animdx = animdx;
	map->used_animdy = animdy;
	map->displayed_x = x;
	map->displayed_y = y;

	map->used_mx = mx;
	map->used_my = my;

	int mini, maxi, minj, maxj;
	{
		int64_t mini64 = (int64_t)mx - 1;
		int64_t maxi64 = (int64_t)mx + (int64_t)map->mwidth + 2;
		int64_t minj64 = (int64_t)my - 1;
		int64_t maxj64 = (int64_t)my + (int64_t)map->mheight + 2;
		if (mini64 < 0) mini64 = 0;
		if (minj64 < 0) minj64 = 0;
		if (maxi64 > (int64_t)map->w) maxi64 = (int64_t)map->w;
		if (maxj64 > (int64_t)map->h) maxj64 = (int64_t)map->h;
		if (mini64 > (int64_t)map->w) mini64 = (int64_t)map->w;
		if (minj64 > (int64_t)map->h) minj64 = (int64_t)map->h;
		mini = (int)mini64;
		maxi = (int)maxi64;
		minj = (int)minj64;
		maxj = (int)maxj64;
	}

	int is_hex = 0;
	lua_is_hex(L);
	is_hex = (int)luaL_checknumber(L, -1);
	lua_pop(L, 1);

	map_simple_batch *simple_batch = (!map->is_hex && !map->default_shader &&
		map->default_shader_ref == LUA_NOREF && !renderer_has_native_gl() &&
		renderer_batch.bridge != NULL) ?
		map_simple_batch_ensure(map, x, y, mini, maxi, minj, maxj) : NULL;

	// Always display some more of the map to make sure we always see it all
	for (z = 0; z < map->zdepth; z++)
	{
		for (j = minj; j < maxj; j++)
		{
			for (i = mini; i < maxi; i++)
			{
				int64_t dx64 = (int64_t)i * (int64_t)map->tile_w;
				int64_t dy64 = (int64_t)j * (int64_t)map->tile_h +
					((int64_t)(i & map->is_hex) * (int64_t)map->tile_h) / 2;
				int dx;
				int dy;
				map_object *mo;

				if (dx64 < INT_MIN || dx64 > INT_MAX ||
					dy64 < INT_MIN || dy64 > INT_MAX)
					continue;
				dx = (int)dx64;
				dy = (int)dy64;
				mo = map->grids[i][j][z];
				if (!mo) continue;

				if ((mo->on_seen && map->grids_seens[j*map->w+i]) || (mo->on_remember && (always_show || map->grids_remembers[i][j])) || mo->on_unknown)
				{
					float seen_val = map->grids_seens[j*map->w+i] ?
						(float)map->grids_seens[j*map->w+i] : 0.0f;
					if (simple_batch && !renderer_batch.failed &&
						map_simple_batch_try_enqueue(simple_batch,
							&renderer_batch, map, mo, x, y, dx, dy,
							seen_val, nb_keyframes, always_show))
						continue;
					if (simple_batch)
						map_simple_batch_flush(simple_batch, &renderer_batch,
							vertices, texcoords, colors, &vert_idx, &col_idx);
					display_map_quad(L, &vert_idx, &col_idx, map,
						&renderer_batch, x, y, dx, dy, z, mo, i, j,
						1, seen_val, nb_keyframes, always_show, is_hex);
				}
			}
		}
		if (simple_batch)
			map_simple_batch_flush(simple_batch, &renderer_batch,
				vertices, texcoords, colors, &vert_idx, &col_idx);

		if (map->z_callbacks[z] == LUA_NOREF) {
			renderer_batch.empty_z_prefix = 0;
		} else {
			int callback_status;

			/* Draw remaining ones */
			unbatchQuads(&renderer_batch, vert_idx, col_idx);
				// printf(" -- unbatch5\n");
			/* Unlike object display callbacks, the legacy z callback starts
			 * with the Map default native program selected.  Drop the logical
			 * scope so arbitrary Lua transitions remain visible, then reopen a
			 * fresh current-only scope for subsequent Map batches. */
			map_renderer_end_default_shader(&renderer_batch);
			useDefaultShaderNative(map);

			lua_rawgeti(L, LUA_REGISTRYINDEX, map->z_callbacks[z]);
			lua_checkstack(L, 4);
			if (renderer_batch.failed) renderer_batch.empty_z_prefix = 0;
			callback_status = map_dispatch_z(L, &renderer_batch.empty_z_prefix, z, nb_keyframes);
			if (callback_status)
			{
				printf("Map z-callback error: Z %d: %s\n", z, lua_tostring(L, -1));
				lua_pop(L, 1);
			}
			else {
				if (lua_isboolean(L, -1) && renderer_has_native_gl()) {
					glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
					glVertexPointer(2, GL_FLOAT, 0, vertices);
					glColorPointer(4, GL_FLOAT, 0, colors);
				}
				lua_pop(L, 1);
			}
			map_renderer_invalidate_binding_cache(&renderer_batch);
			map_renderer_begin_default_shader(&renderer_batch, map);
		}
	}

	/* Display any leftovers */
	unbatchQuads(&renderer_batch, vert_idx, col_idx);
	map_renderer_end_default_shader(&renderer_batch);
	/* The legacy tail, including updateFOV below, observes program 0.  The
	 * caller's persistent selection is restored only when the whole producer
	 * call is ready to return. */
	useNoShader();

	// printf("draws %d\n", nb_draws);

	// "Decay" displayed status for all mos in O(1) via frame generation
	map->display_frame_id++;

	/* Disables Depth Testing, we do not need it for the rest of the display */
	//glDisable(GL_DEPTH_TEST);


	if (always_show && changed)
	{
		lua_pushcfunction(L, map_call_update_fov);
		update_fov_status = lua_pcall(L, 0, 0, 0);
		/* Setup marks new storage dirty. Check after Lua, which can
		 * change visibility or explicitly refresh the texture itself. */
		if (!update_fov_status && map->seen_changed)
			map_update_seen_texture(map);
	}

	endShaderSelectionScope(L, &map_shader_selection);
	if (update_fov_status)
		return lua_error(L);
	return 0;
}

extern int gl_tex_white;

static te4_renderer_legacy_draw_result map_line_grids_submit_chunk(
	size_t first, uint32_t quads,
	const map_type *map,
	const void *texture_identity,
	bool keep_current,
	float ox,
	float oy)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_draw_result result =
		TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	uint32_t vertex_count;

	if (!map || !map->grid_lines_vertices || !map->grid_lines_colors ||
		!map->grid_lines_textures || map->nb_grid_lines_vertices <= 0 ||
		!context || !state || !bridge ||
		!te4_renderer_context_is_frame_active(context) ||
		(fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0 &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope)))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	/* Keep-current binding provenance is tracked inside core_lua.c; fall back
	 * unless the caller binds an explicit texture or the built-in white one. */
	if (keep_current)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	vertex_count = quads * 4u;
	error.message[0] = '\0';
	if (texture_identity) {
		te4_renderer_legacy_surface_view surface;
		te4_renderer_texture_binding binding;
		te4_renderer_legacy_texture_quad_batch_desc desc;

		if (!mirror ||
			!te4_renderer_legacy_surface_mirror_lookup(mirror,
				texture_identity, &surface) ||
			surface.dimension != TE4_RENDERER_TEXTURE_2D)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		memset(&binding, 0, sizeof(binding));
		binding.logical_unit = 0u;
		binding.view = surface.view;
		binding.sampler = surface.sampler;
		status = te4_renderer_legacy_state_bind_texture(state, &binding);
		if (status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] map line grids logical Texture binding failed (%s)\n",
				te4_renderer_status_name(status));
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		memset(&desc, 0, sizeof(desc));
		desc.owner_identity = texture_identity;
		desc.use_resolved_ambient_texture_units = TE4_RENDERER_FALSE;
		desc.positions = map->grid_lines_vertices + first * 8u;
		desc.colors = map->grid_lines_colors + first * 16u;
		desc.uvs = map->grid_lines_textures + first * 8u;
		desc.vertex_count = vertex_count;
		desc.translation_x = ox;
		desc.translation_y = oy;
		result =
			te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
				bridge, &desc, &error);
	} else {
		te4_renderer_legacy_custom_white_quad_batch_desc custom_desc;
		te4_renderer_legacy_vertex_color_quad_batch_desc vc_desc;

		status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0u);
		if (status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] map line grids logical Texture reset failed (%s)\n",
				te4_renderer_status_name(status));
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		memset(&custom_desc, 0, sizeof(custom_desc));
		custom_desc.positions = map->grid_lines_vertices + first * 8u;
		custom_desc.colors = map->grid_lines_colors + first * 16u;
		custom_desc.uvs = map->grid_lines_textures + first * 8u;
		custom_desc.vertex_count = vertex_count;
		custom_desc.translation_x = ox;
		custom_desc.translation_y = oy;
		result =
			te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
				bridge, &custom_desc, &error);
		if (result == TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
			error.message[0] = '\0';
			memset(&vc_desc, 0, sizeof(vc_desc));
			vc_desc.positions = map->grid_lines_vertices + first * 8u;
			vc_desc.colors = map->grid_lines_colors + first * 16u;
			vc_desc.uvs = map->grid_lines_textures + first * 8u;
			vc_desc.vertex_count = vertex_count;
			vc_desc.translation_x = ox;
			vc_desc.translation_y = oy;
			result =
				te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
					bridge, &vc_desc, &error);
		}
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		fprintf(stderr,
			"[RENDERER] map line grids DrawCommand failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
	}
	return result;
}

static int map_line_grids(lua_State *L) {
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	if (!map->grid_lines_vertices || !map->grid_lines_colors ||
		!map->grid_lines_textures || map->nb_grid_lines_vertices <= 0)
		return 0;

	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	GLuint *texture = NULL;
	bool keep_current = false;
	float ox = (float)x - map->used_animdx * (float)map->tile_w;
	float oy = (float)y - map->used_animdy * (float)map->tile_h;
	bool has_native_gl = renderer_has_native_gl();
	te4_renderer_legacy_draw_result renderer_result = TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	bool submitted_any = false;

	if (lua_isuserdata(L, 4))
		texture = auxiliar_checkclass(L, "gl{texture}", 4);
	else if (lua_toboolean(L, 4))
		keep_current = true;

	/* Preserve native texture-unit binding side effects for subsequent
	 * keep_current consumers while OpenGL coexistence stays active. */
	if (texture)
	{
		if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *texture); }
		else { map_sync_non_gl_texture_unit(0u, NULL); }
	}
	else if (keep_current)
	{
		// Do nothing, we keep the currently bound texture
	}
	else
	{
		if (has_native_gl) { tfglBindTexture(GL_TEXTURE_2D, gl_tex_white); }
		else { map_sync_non_gl_texture_unit(0u, NULL); }
	}

	const uint32_t limit = (UINT16_MAX + 1u) / 4u;
	const size_t total = (size_t)map->nb_grid_lines_vertices;
	for (size_t first = 0; first < total; first += limit) {
		uint32_t count = total - first > limit ? limit : (uint32_t)(total - first);
		renderer_result = map_line_grids_submit_chunk(first, count, map,
			texture, keep_current, ox, oy);
		if (renderer_result == TE4_RENDERER_LEGACY_DRAW_SKIPPED) continue;
		if (renderer_result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			submitted_any = true;
			continue;
		}
		/* A whole-grid replay would blend the submitted prefix twice. */
		if (submitted_any && renderer_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK)
			renderer_result = TE4_RENDERER_LEGACY_DRAW_FAILED;
		if (renderer_result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
			const char *reason = "map grid chunk submission failed";
			fprintf(stderr, "[RENDERER] %s at quad %zu of %zu\n", reason, first, total);
			te4_renderer_legacy_fbo_scope_mark_unsupported(
				renderer_legacy_fbo_scope_resolver(), reason);
			exit_engine = TRUE;
			return 0;
		}
		break;
	}
	if (!has_native_gl) {
		if (renderer_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK)
			te4_renderer_legacy_fbo_scope_skip_optional_draw(
				renderer_legacy_fbo_scope_resolver(),
				"map line grids fell back without native rendering");
		return 0;
	}
	if (renderer_result != TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		!renderer_compat_resolved_draw_needs_native_twin())
		return 0;

	glTranslatef(ox, oy, 0);
	glVertexPointer(2, GL_FLOAT, 0, map->grid_lines_vertices);
	glColorPointer(4, GL_FLOAT, 0, map->grid_lines_colors);
	glTexCoordPointer(2, GL_FLOAT, 0, map->grid_lines_textures);
	glDrawArrays(GL_QUADS, 0, map->nb_grid_lines_vertices * 4);
	glTranslatef(-ox, -oy, 0);
	return 0;
}

static map_objects_renderer_result map_minimap_try_renderer(
	const map_type *map,
	const float vertices[2 * 4],
	const float texcoords[2 * 4],
	const float colors[4 * 4],
	bool upload_pixels)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_surface_pixels pixels;
	te4_renderer_sampler_key sampler;
	te4_renderer_legacy_surface_view view;
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	size_t row_pitch;
	size_t byte_count;
	uint32_t vertex;

	if (!map || !map->minimap || map->mm_rw <= 0 || map->mm_rh <= 0 ||
		!context || !state || !mirror || !bridge ||
		!te4_renderer_context_is_frame_active(context) ||
		(fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0 &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope)))
		return MAP_OBJECTS_RENDERER_FALLBACK;

	row_pitch = (size_t)map->mm_rw * 4u;
	byte_count = row_pitch * (size_t)map->mm_rh;
	memset(&pixels, 0, sizeof(pixels));
	pixels.width = (uint32_t)map->mm_rw;
	pixels.height = (uint32_t)map->mm_rh;
	pixels.format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	pixels.row_pitch = row_pitch;
	pixels.pixels = map->minimap;
	pixels.byte_count = byte_count;

	memset(&sampler, 0, sizeof(sampler));
	sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;

	error.message[0] = '\0';
	if (te4_renderer_legacy_surface_mirror_lookup(mirror, &map->mm_texture,
			&view) &&
		view.dimension == TE4_RENDERER_TEXTURE_2D &&
		view.allocation_width == pixels.width &&
		view.allocation_height == pixels.height) {
		if (upload_pixels) {
			status = te4_renderer_legacy_surface_mirror_update_texture(mirror,
				&map->mm_texture, &pixels, &error);
			if (status != TE4_RENDERER_OK) {
				fprintf(stderr,
					"[RENDERER] map minimap Texture update failed (%s): %s\n",
					te4_renderer_status_name(status),
					error.message[0] ? error.message : "no diagnostic");
				return MAP_OBJECTS_RENDERER_FAILED;
			}
		}
	} else {
		map_release_texture_mirror(&map->mm_texture);
		status = te4_renderer_legacy_surface_mirror_create_texture(mirror,
			&map->mm_texture, pixels.width, pixels.height, &pixels,
			&sampler, &error);
		if (status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] map minimap Texture create failed (%s): %s\n",
				te4_renderer_status_name(status),
				error.message[0] ? error.message : "no diagnostic");
			return MAP_OBJECTS_RENDERER_FAILED;
		}
		if (!te4_renderer_legacy_surface_mirror_lookup(mirror,
				&map->mm_texture, &view)) {
			fprintf(stderr,
				"[RENDERER] map minimap Texture lookup failed after create\n");
			return MAP_OBJECTS_RENDERER_FAILED;
		}
	}

	memset(&desc, 0, sizeof(desc));
	desc.binding.logical_unit = 0u;
	desc.binding.view = view.view;
	desc.binding.view.uv_scale[0] = 1.0f;
	desc.binding.view.uv_scale[1] = 1.0f;
	desc.binding.view.uv_bias[0] = 0.0f;
	desc.binding.view.uv_bias[1] = 0.0f;
	desc.binding.sampler = sampler;
	desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	for (vertex = 0u; vertex < 4u; ++vertex) {
		desc.quad.position[vertex][0] = vertices[vertex * 2u];
		desc.quad.position[vertex][1] = vertices[vertex * 2u + 1u];
		desc.quad.position[vertex][2] = 0.0f;
		memcpy(desc.quad.color[vertex], &colors[vertex * 4u],
			sizeof(desc.quad.color[vertex]));
		memcpy(desc.quad.uv[vertex], &texcoords[vertex * 2u],
			sizeof(desc.quad.uv[vertex]));
	}
	status = te4_renderer_legacy_state_bind_texture(state, &desc.binding);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] map minimap logical Texture binding failed (%s)\n",
			te4_renderer_status_name(status));
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	error.message[0] = '\0';
	result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
		bridge, &desc, &error);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		fprintf(stderr,
			"[RENDERER] map minimap DrawCommand failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		return MAP_OBJECTS_RENDERER_FAILED;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED ||
		result == TE4_RENDERER_LEGACY_DRAW_SKIPPED)
		return MAP_OBJECTS_RENDERER_SUBMITTED;
	return MAP_OBJECTS_RENDERER_FALLBACK;
}

static int minimap_to_screen(lua_State *L)
{
	map_type *map = (map_type*)auxiliar_checkclass(L, "core{map}", 1);
	double dx = luaL_checknumber(L, 2);
	double dy = luaL_checknumber(L, 3);
	double dmdx = luaL_checknumber(L, 4);
	double dmdy = luaL_checknumber(L, 5);
	double dmdw = luaL_checknumber(L, 6);
	double dmdh = luaL_checknumber(L, 7);
	double dtransp = luaL_checknumber(L, 8);
	if (!isfinite(dtransp) || dtransp < 0.0) dtransp = 0.0;
	else if (dtransp > 1.0) dtransp = 1.0;
	float transp = (float)dtransp;
	int x, y, mdx, mdy, mdw, mdh;
	int z = 0, i = 0, j = 0;
	float r, g, b, a;
	bool has_native_gl = renderer_has_native_gl();
	map_objects_renderer_result renderer_result;

	int f = (map->is_hex & 1);
	int max_mdh = (16384 - f) / (1 + f);
	int req_h;
	if (!isfinite(dx) || !isfinite(dy) || !isfinite(dmdx) || !isfinite(dmdy) ||
		!isfinite(dmdw) || !isfinite(dmdh) ||
		dx < (double)INT_MIN || dx > (double)INT_MAX ||
		dy < (double)INT_MIN || dy > (double)INT_MAX ||
		dmdx < (double)INT_MIN || dmdx > (double)INT_MAX ||
		dmdy < (double)INT_MIN || dmdy > (double)INT_MAX ||
		dmdw < 1.0 || dmdw > 16384.0 ||
		dmdh < 1.0 || dmdh > (double)max_mdh)
		return 0;
	x = (int)dx;
	y = (int)dy;
	mdx = (int)dmdx;
	mdy = (int)dmdy;
	mdw = (int)dmdw;
	mdh = (int)dmdh;
	req_h = f + (1 + f) * mdh;

	// Create/recreate the minimap data if needed
	if (map->mm_w != mdw || map->mm_h != mdh)
	{
		if (map->mm_texture) {
			if (has_native_gl && map_texture_matches_current_context(
					map->mm_texture_context_generation))
				glDeleteTextures(1, &(map->mm_texture));
			map->mm_texture = 0;
			map->mm_texture_context_generation = 0;
		}
		map_release_texture_mirror(&map->mm_texture);
		if (map->minimap) {
			free(map->minimap);
			map->minimap = NULL;
		}
		map->mm_w = map->mm_h = map->mm_rw = map->mm_rh = 0;

		// In case we can't support NPOT textures round up to nearest POT
		int realw=1;
		int realh=1;
		while (realw < mdw) realw *= 2;
		while (realh < req_h) realh *= 2;

		map->minimap = calloc((size_t)realw * (size_t)realh * 4u,
			sizeof(uint8_t));
		if (!map->minimap) return 0;
		map->mm_w = mdw;
		map->mm_h = mdh;
		map->mm_rw = realw;
		map->mm_rh = realh;
		map->minimap_dirty = TRUE;
	}

	uint8_t *mm = map->minimap;
	bool mm_pixels_dirty = map->minimap_dirty ||
		map->mm_last_mdx != mdx || map->mm_last_mdy != mdy ||
		map->mm_last_mdw != mdw || map->mm_last_mdh != mdh ||
		map->mm_last_transp != transp ||
		map->mm_last_obj_gen != te4_map_object_mm_gen;

	if (mm_pixels_dirty) {
		int ptr;
		memset(mm, 0, (size_t)map->mm_rh * (size_t)map->mm_rw * 4u * sizeof(uint8_t));

		int64_t mini64 = (int64_t)mdx;
		int64_t maxi64 = (int64_t)mdx + (int64_t)mdw;
		int64_t minj64 = (int64_t)mdy;
		int64_t maxj64 = (int64_t)mdy + (int64_t)mdh;
		int mini = mini64 < 0 ? 0 : (mini64 > map->w ? map->w : (int)mini64);
		int maxi = maxi64 < 0 ? 0 : (maxi64 > map->w ? map->w : (int)maxi64);
		int minj = minj64 < 0 ? 0 : (minj64 > map->h ? map->h : (int)minj64);
		int maxj = maxj64 < 0 ? 0 : (maxj64 > map->h ? map->h : (int)maxj64);

		for (z = 0; z < map->zdepth; z++)
		{
			for (j = minj; j < maxj; j++)
			{
				for (i = mini; i < maxi; i++)
				{
					map_object *mo = map->grids[i][j][z];
					if (!mo || mo->mm_r < 0) continue;
					ptr = (((1+f)*(j-mdy) + (i & f)) * map->mm_rw + (i-mdx)) * 4;

					if ((mo->on_seen && map->grids_seens[j*map->w+i]) || (mo->on_remember && map->grids_remembers[i][j]) || mo->on_unknown)
					{
						if (map->grids_seens[j*map->w+i])
						{
							r = mo->mm_r; g = mo->mm_g; b = mo->mm_b; a = transp;
						}
						else
						{
							r = mo->mm_r * 0.6; g = mo->mm_g * 0.6; b = mo->mm_b * 0.6; a = transp * 0.6;
						}
						mm[ptr] = b * 255;
						mm[ptr+1] = g * 255;
						mm[ptr+2] = r * 255;
						mm[ptr+3] = a * 255;
						if (f) {
							ptr += 4 * map->mm_rw;
							mm[ptr] = b * 255;
							mm[ptr+1] = g * 255;
							mm[ptr+2] = r * 255;
							mm[ptr+3] = a * 255;
						}
					}
				}
			}
		}
	}

	// Display it
	float texcoords[2*4] = {
		0, 0,
		0, (float)((1+f)*mdh)/(float)map->mm_rh,
		(float)mdw/(float)map->mm_rw, (float)((1+f)*mdh)/(float)map->mm_rh,
		(float)mdw/(float)map->mm_rw, 0,
	};
	float colors[4*4] = {
		1,1,1,1,
		1,1,1,1,
		1,1,1,1,
		1,1,1,1,
	};
	float fx = (float)x;
	float fy = (float)y;
	float x1 = (float)((double)x + (double)mdw * (double)map->minimap_gridsize);
	float y1 = (float)((double)y + (double)mdh * (double)map->minimap_gridsize);
	float vertices[2*4] = {
		fx, fy,
		fx, y1,
		x1, y1,
		x1, fy,
	};

	/* Preserve native texture creation, binding, and pixel contents for
	 * subsequent keep_current consumers while OpenGL coexistence stays active. */
	bool mm_tex_created = FALSE;
	bool mm_gl_uploaded = FALSE;
	if (has_native_gl) {
		if (map->mm_texture != 0 &&
			!map_texture_matches_current_context(
				map->mm_texture_context_generation)) {
			map->mm_texture = 0;
			map->mm_texture_context_generation = 0;
		}
		if (!map->mm_texture) {
			if (renderer_native_gl_context_generation() == 0)
				return 0;
			glGenTextures(1, &(map->mm_texture));
			map->mm_texture_context_generation = map->mm_texture ?
				renderer_native_gl_context_generation() : 0;
			printf("C Map minimap texture: %d (%dx%d; %dx%d)\n", map->mm_texture, mdw, mdh, map->mm_rw, map->mm_rh);
			if (!map->mm_texture)
				return 0;
			tfglBindTexture(GL_TEXTURE_2D, map->mm_texture);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
			glTexImage2D(GL_TEXTURE_2D, 0, 4, map->mm_rw, map->mm_rh, 0, GL_BGRA, GL_UNSIGNED_BYTE, NULL);
			mm_tex_created = TRUE;
		}
		tfglBindTexture(GL_TEXTURE_2D, map->mm_texture);
		if (mm_pixels_dirty || mm_tex_created) {
			glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, map->mm_rw, map->mm_rh, GL_BGRA, GL_UNSIGNED_BYTE, mm);
			mm_gl_uploaded = TRUE;
		}
	} else {
		map_sync_non_gl_texture_unit(0u, NULL);
	}

	renderer_result = map_minimap_try_renderer(map, vertices, texcoords,
		colors, mm_pixels_dirty || mm_tex_created);
	if (renderer_result == MAP_OBJECTS_RENDERER_FAILED) {
		exit_engine = TRUE;
		return 0;
	}
	if (mm_pixels_dirty && (renderer_result == MAP_OBJECTS_RENDERER_SUBMITTED || mm_gl_uploaded)) {
		map->minimap_dirty = FALSE;
		map->mm_last_mdx = mdx;
		map->mm_last_mdy = mdy;
		map->mm_last_mdw = mdw;
		map->mm_last_mdh = mdh;
		map->mm_last_transp = transp;
		map->mm_last_obj_gen = te4_map_object_mm_gen;
	}
	if (!has_native_gl) {
		if (renderer_result != MAP_OBJECTS_RENDERER_SUBMITTED)
			te4_renderer_legacy_fbo_scope_skip_optional_draw(
				renderer_legacy_fbo_scope_resolver(),
				"map minimap fell back without native rendering");
		return 0;
	}
	if (renderer_result == MAP_OBJECTS_RENDERER_SUBMITTED &&
		!renderer_compat_resolved_draw_needs_native_twin())
		return 0;

	glColorPointer(4, GL_FLOAT, 0, colors);
	glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
	glVertexPointer(2, GL_FLOAT, 0, vertices);
	glDrawArrays(GL_QUADS, 0, 4);
//	printf("display mm %dx%d :: %dx%d\n",x,y,mdw,mdh);
	return 0;
}

static const struct luaL_Reg maplib[] =
{
	{"newMap", map_new},
	{"newObject", map_object_new},
	{"mapObjectsToTexture", map_objects_display},
	{"mapObjectsToScreen", map_objects_toscreen},
	{NULL, NULL},
};

static const struct luaL_Reg map_reg[] =
{
	{"__gc", map_free},
	{"close", map_free},
	{"updateSeensTexture", map_update_seen_texture_lua},
	{"bindSeensTexture", map_bind_seen_texture},
	{"drawSeensTexture", map_draw_seen_texture},
	{"setZoom", map_set_zoom},
	{"setShown", map_set_shown},
	{"setObscure", map_set_obscure},
	{"setGrid", map_set_grid},
	{"zCallback", map_set_z_callback},
	{"cleanSeen", map_clean_seen},
	{"cleanRemember", map_clean_remember},
	{"cleanLite", map_clean_lite},
	{"setDefaultShader", map_set_default_shader},
	{"setSeen", map_set_seen},
	{"setRemember", map_set_remember},
	{"setLite", map_set_lite},
	{"setImportant", map_set_important},
	{"getSeensInfo", map_get_seensinfo},
	{"setScroll", map_set_scroll},
	{"getScroll", map_get_scroll},
	{"toScreen", map_to_screen},
	{"toScreenMiniMap", minimap_to_screen},
	{"toScreenLineGrids", map_line_grids},
	{"setupGridLines", map_define_grid_lines},
	{"setupMiniMapGridSize", map_set_minimap_gridsize},
	{NULL, NULL},
};

static const struct luaL_Reg map_object_reg[] =
{
	{"__gc", map_object_free},
	{"texture", map_object_texture},
	{"displayCallback", map_object_cb},
	{"chain", map_object_chain},
	{"tint", map_object_tint},
	{"shader", map_object_shader},
	{"print", map_object_print},
	{"invalidate", map_object_invalid},
	{"isValid", map_object_is_valid},
	{"onSeen", map_object_on_seen},
	{"minimap", map_object_minimap},
	{"resetMoveAnim", map_object_reset_move_anim},
	{"setMoveAnim", map_object_set_move_anim},
	{"getMoveAnim", map_object_get_move_anim},
	{"getWorldPos", map_object_get_world_pos},
	{"setAnim", map_object_set_anim},
	{"flipX", map_object_flip_x},
	{"flipY", map_object_flip_y},
	{NULL, NULL},
};

int luaopen_map(lua_State *L)
{
	auxiliar_newclass(L, "core{map}", map_reg);
	auxiliar_newclass(L, "core{mapobj}", map_object_reg);
	luaL_openlib(L, "core.map", maplib, 0);
	lua_pop(L, 1);
	return 1;
}
