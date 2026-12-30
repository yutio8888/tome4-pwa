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
#include <limits.h>
#include <stdlib.h>
#include <ctype.h>

#include "display.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "types.h"
#include "script.h"
#include "useshader.h"
#include "main.h"
#include "shaders.h"
#include "libtcod.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/compat/legacy_shader_driver.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

bool shaders_active = TRUE;
extern bool exit_engine;

static uint64_t renderer_next_shader_object_id = 0;

typedef struct legacy_shader_object {
	uint64_t id;
	unsigned int shader;
	bool vertex;
	char *source;
	size_t source_size;
} legacy_shader_object;

typedef struct s_legacy_shader_attachment {
	uint64_t shader_id;
	unsigned int shader;
	bool vertex;
	char *source;
	size_t source_size;
	struct s_legacy_shader_attachment *next;
} legacy_shader_attachment;

static char *renderer_shader_copy_source(const char *source,
	size_t source_size)
{
	char *copy;

	if (!source || source_size == SIZE_MAX) return NULL;
	copy = (char *)malloc(source_size + 1u);
	if (!copy) return NULL;
	memcpy(copy, source, source_size);
	copy[source_size] = '\0';
	return copy;
}

static void renderer_shader_free_attachments(shader_type *program)
{
	legacy_shader_attachment *attachment;

	if (!program) return;
	while (program->renderer_attachments) {
		attachment = program->renderer_attachments;
		program->renderer_attachments = attachment->next;
		free(attachment->source);
		free(attachment);
	}
}

static bool renderer_shader_attach_source(shader_type *program,
	const legacy_shader_object *shader)
{
	legacy_shader_attachment *attachment;
	legacy_shader_attachment **tail;

	if (!program || !shader || !shader->source) return FALSE;
	for (attachment = program->renderer_attachments; attachment;
		attachment = attachment->next) {
		if (attachment->shader_id == shader->id) return TRUE;
	}
	attachment = (legacy_shader_attachment *)calloc(1,
		sizeof(*attachment));
	if (!attachment) return FALSE;
	attachment->source = renderer_shader_copy_source(shader->source,
		shader->source_size);
	if (!attachment->source) {
		free(attachment);
		return FALSE;
	}
	attachment->shader_id = shader->id;
	attachment->shader = shader->shader;
	attachment->vertex = shader->vertex;
	attachment->source_size = shader->source_size;
	tail = &program->renderer_attachments;
	while (*tail) tail = &(*tail)->next;
	*tail = attachment;
	return TRUE;
}

static void renderer_shader_detach_source(shader_type *program,
	uint64_t shader_id)
{
	legacy_shader_attachment **cursor;

	if (!program) return;
	cursor = &program->renderer_attachments;
	while (*cursor) {
		legacy_shader_attachment *attachment = *cursor;
		if (attachment->shader_id == shader_id) {
			*cursor = attachment->next;
			free(attachment->source);
			free(attachment);
			return;
		}
		cursor = &attachment->next;
	}
}

static shader_draw_scope *renderer_active_draw_scope;
static shader_selection_scope *renderer_active_selection_scope;
static char renderer_manual_program_registry_key;
static shader_type *renderer_manual_program;

static void renderer_shader_set_native_program(unsigned int native_program)
{
	if (renderer_has_native_gl()) {
		tglUseProgramObject(native_program);
	}
}

static void renderer_shader_set_manual_program(lua_State *L,
	shader_type *program)
{
	/* A registry value keeps the legacy native fallback alive for exactly as
	 * long as the persistent logical selection. Replacing the value releases
	 * the previous userdata without exposing the reference to Lua. */
	renderer_manual_program = program;
	lua_pushlightuserdata(L, &renderer_manual_program_registry_key);
	if (program)
		lua_pushvalue(L, 1);
	else
		lua_pushnil(L);
	lua_rawset(L, LUA_REGISTRYINDEX);
}

static void renderer_shader_restore_manual_program(lua_State *L,
	shader_type *program, int registry_ref)
{
	if (!L) return;
	renderer_manual_program = program;
	lua_pushlightuserdata(L, &renderer_manual_program_registry_key);
	if (program && registry_ref >= 0)
		lua_rawgeti(L, LUA_REGISTRYINDEX, registry_ref);
	else
		lua_pushnil(L);
	lua_rawset(L, LUA_REGISTRYINDEX);
}

static void renderer_shader_mark_native_program(unsigned int native_program)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	if (!state) return;
	if (native_program == 0)
		(void)te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle());
	else
		(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
}

void renderer_compat_legacy_program_changed(unsigned int native_program)
{
	/* A scoped transition updates the adapter explicitly with an opaque
	 * program. Generic raw transitions remain conservative but do not destroy
	 * the independently retained persistent logical selection. */
	if (renderer_active_draw_scope) return;
	renderer_shader_mark_native_program(native_program);
}

static void renderer_shader_upload_draw_values(shader_type *p,
	int x, int y, int w, int h, float tx, float ty, float tw, float th,
	float r, float g, float b, float a)
{
	GLfloat t = cur_frame_tick;
	GLfloat d[4];
	GLfloat c[2];
	shader_reset_uniform *ru;

	if (!renderer_has_native_gl()) return;
	renderer_shader_set_native_program(p->shader);
	glUniform1fvARB(p->p_tick, 1, &t);
	d[0] = r;
	d[1] = g;
	d[2] = b;
	d[3] = a;
	glUniform4fvARB(p->p_color, 1, d);

	c[0] = x;
	c[1] = y;
	glUniform2fvARB(p->p_mapcoord, 1, c);

	c[0] = w;
	c[1] = h;
	glUniform2fvARB(p->p_texsize, 1, c);

	d[0] = tx;
	d[1] = ty;
	d[2] = tw;
	d[3] = th;
	glUniform4fvARB(p->p_texcoord, 1, d);

	ru = p->reset_uniforms;
	while (ru) {
		switch (ru->kind) {
			case UNIFORM_NUMBER:
				glUniform1fvARB(ru->p, 1, &ru->data.number);
				break;
			case UNIFORM_VEC2:
				glUniform2fvARB(ru->p, 1, ru->data.vec2);
				break;
			case UNIFORM_VEC3:
				glUniform3fvARB(ru->p, 1, ru->data.vec3);
				break;
			case UNIFORM_VEC4:
				glUniform4fvARB(ru->p, 1, ru->data.vec4);
				break;
			case UNIFORM_TEXTURE:
				te4_renderer_legacy_shader_driver_set_sampler_unit(
					ru->p, ru->data.texture_unit);
				break;
		}
		ru = ru->next;
	}
}

static size_t renderer_shader_add_draw_override(
	te4_renderer_legacy_shader_program *program,
	const char *name,
	te4_renderer_shader_value_type type,
	const float *values,
	size_t value_count,
	te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	size_t override_capacity)
{
	const te4_renderer_shader_program_artifact *artifact;
	const te4_renderer_shader_symbol_info *symbol;
	size_t symbol_index;

	if (!program || !name || !values || !overrides ||
		override_count >= override_capacity)
		return override_count;
	artifact = te4_renderer_legacy_shader_program_artifact(program);
	if (!artifact || !te4_renderer_shader_program_artifact_find_symbol(
		artifact, name, &symbol_index))
		return override_count;
	symbol = te4_renderer_shader_program_artifact_symbol_at(artifact,
		symbol_index);
	if (!symbol || symbol->type != type || symbol->array_length == 0 ||
		te4_renderer_shader_value_component_count(type) != value_count)
		return override_count;
	memset(&overrides[override_count], 0, sizeof(overrides[0]));
	overrides[override_count].symbol_index = symbol_index;
	overrides[override_count].element_count = 1;
	overrides[override_count].float_values = values;
	overrides[override_count].float_value_count = value_count;
	return override_count + 1u;
}

void useShader(shader_type *p, int x, int y, int w, int h, float tx,
	float ty, float tw, float th, float r, float g, float b, float a)
{
	/* Unmigrated producers explicitly remain legacy-only even when the same
	 * native program happens to be current. */
	if (renderer_has_native_gl()) {
		renderer_shader_mark_native_program(p ? p->shader : 0);
	} else {
		te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
		if (state) {
			if (p)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			else
				(void)te4_renderer_legacy_state_set_shader_program(state,
					te4_renderer_null_handle());
		}
	}
	if (!p) return;
	renderer_shader_upload_draw_values(p, x, y, w, h, tx, ty, tw, th,
		r, g, b, a);
}

/* Never expose a failed allocation as a native-only shader. The previous
 * scope stays active until the new payload has been prepared successfully
 * or the program was explicitly classified as unsupported. */
static bool renderer_shader_scope_failed(shader_draw_scope *scope,
	te4_renderer_status status, const te4_renderer_error *error)
{
	te4_renderer_context *context = renderer_current_context();

	scope->status = te4_renderer_context_record_failure(context, status);
	if (te4_renderer_context_is_failed(context)) {
		fprintf(stderr, "[RENDERER] fatal Shader scope failure (%s): %s\n",
			te4_renderer_status_name(status), error->message);
		exit_engine = TRUE;
		return TRUE;
	}
	scope->previous_scope = renderer_active_draw_scope;
	scope->active = TRUE;
	renderer_active_draw_scope = scope;
	return FALSE;
}

void useShaderDrawLocal(shader_draw_scope *scope, shader_type *p,
	int x, int y, int w, int h, float tx, float ty, float tw, float th,
	float r, float g, float b, float a)
{
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_shader_mode prev_mode;
	te4_renderer_handle prev_program;
	te4_renderer_shader_draw_override overrides[5];
	float values[5][4] = {
		{ cur_frame_tick, 0.0f, 0.0f, 0.0f },
		{ r, g, b, a },
		{ (float)x, (float)y, 0.0f, 0.0f },
		{ (float)w, (float)h, 0.0f, 0.0f },
		{ tx, ty, tw, th }
	};
	static const char *const names[5] = {
		"tick", "displayColor", "mapCoord", "texSize", "texCoord"
	};
	static const te4_renderer_shader_value_type types[5] = {
		TE4_RENDERER_SHADER_VALUE_FLOAT,
		TE4_RENDERER_SHADER_VALUE_VEC4,
		TE4_RENDERER_SHADER_VALUE_VEC2,
		TE4_RENDERER_SHADER_VALUE_VEC2,
		TE4_RENDERER_SHADER_VALUE_VEC4
	};
	static const size_t value_counts[5] = { 1, 4, 2, 2, 4 };
	te4_renderer_handle handle = te4_renderer_null_handle();
	te4_renderer_error error;
	te4_renderer_status status = TE4_RENDERER_UNSUPPORTED;
	size_t override_count = 0;
	size_t index;

	if (!scope || !p) return;
	memset(scope, 0, sizeof(*scope));
	scope->previous_native_program = gl_c_shader;
	scope->previous_shader_mode = UINT_MAX;
	if (state && te4_renderer_legacy_state_get_shader(state,
		&prev_mode, &prev_program)) {
		scope->previous_shader_mode = (unsigned int)prev_mode;
		scope->previous_shader_program = prev_program.opaque;
	}
	for (index = 0; index < 5; ++index)
		override_count = renderer_shader_add_draw_override(
			p->renderer_companion, names[index], types[index], values[index],
			value_counts[index], overrides, override_count, 5);
	error.message[0] = '\0';
	if (companion && p->renderer_companion)
		status = te4_renderer_legacy_shader_companion_begin_draw_scope(
			companion, p->renderer_companion, overrides, override_count,
			&scope->renderer_scope, &handle, &error);
	if (renderer_shader_scope_failed(scope, status, &error)) return;
	if (state) {
		if (status == TE4_RENDERER_OK)
			(void)te4_renderer_legacy_state_set_shader_program(state, handle);
		else
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
	}
	if (status != TE4_RENDERER_OK &&
		(status != TE4_RENDERER_UNSUPPORTED ||
			(!renderer_has_native_gl() && !p->non_gl_unsupported_logged))) {
		if (status == TE4_RENDERER_UNSUPPORTED && !renderer_has_native_gl())
			p->non_gl_unsupported_logged = true;
		fprintf(stderr, "[RENDERER] draw-local Shader scope failed (%s)%s%s\n",
			te4_renderer_status_name(status), error.message[0] ? ": " : "",
			error.message);
	}
	renderer_shader_upload_draw_values(p, x, y, w, h, tx, ty, tw, th,
		r, g, b, a);
}

void useShaderDrawLocalCurrentOnly(shader_draw_scope *scope, shader_type *p)
{
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_shader_mode prev_mode;
	te4_renderer_handle prev_program;
	te4_renderer_handle handle = te4_renderer_null_handle();
	te4_renderer_error error;
	te4_renderer_status status = TE4_RENDERER_UNSUPPORTED;

	if (!scope || !p) return;
	memset(scope, 0, sizeof(*scope));
	scope->previous_native_program = gl_c_shader;
	scope->previous_shader_mode = UINT_MAX;
	if (state && te4_renderer_legacy_state_get_shader(state,
		&prev_mode, &prev_program)) {
		scope->previous_shader_mode = (unsigned int)prev_mode;
		scope->previous_shader_program = prev_program.opaque;
	}
	error.message[0] = '\0';
	if (companion && p->renderer_companion)
		status =
			te4_renderer_legacy_shader_companion_begin_current_only_draw_scope(
				companion, p->renderer_companion, &scope->renderer_scope,
				&handle, &error);
	if (renderer_shader_scope_failed(scope, status, &error)) return;
	if (state) {
		if (status == TE4_RENDERER_OK)
			(void)te4_renderer_legacy_state_set_shader_program(state, handle);
		else
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
	}
	if (status != TE4_RENDERER_OK &&
		(status != TE4_RENDERER_UNSUPPORTED ||
			(!renderer_has_native_gl() && !p->non_gl_unsupported_logged))) {
		if (status == TE4_RENDERER_UNSUPPORTED && !renderer_has_native_gl())
			p->non_gl_unsupported_logged = true;
		fprintf(stderr,
			"[RENDERER] current-only Shader scope failed (%s)%s%s\n",
			te4_renderer_status_name(status), error.message[0] ? ": " : "",
			error.message);
	}
	/* A Map default Shader historically binds the existing native program
	 * values verbatim.  In particular, reset uniforms and useShader builtins
	 * are not uploaded at this boundary. */
	renderer_shader_set_native_program(p->shader);
}

void endShaderDrawLocal(shader_draw_scope *scope)
{
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_handle previous_program;
	te4_renderer_status status = TE4_RENDERER_OK;

	if (!scope || !scope->active) return;
	if (renderer_active_draw_scope != scope) {
		if (state)
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
		fprintf(stderr, "[RENDERER] draw-local Shader scope ended out of order\n");
		return;
	}
	if (scope->renderer_scope && companion)
		status = te4_renderer_legacy_shader_companion_end_draw_scope(companion,
			scope->renderer_scope);
	scope->renderer_scope = NULL;
	renderer_active_draw_scope = scope->previous_scope;
	if (renderer_has_native_gl()) {
		tglUseProgramObject(scope->previous_native_program);
	}
	if (state && scope->previous_shader_mode != UINT_MAX) {
		previous_program.opaque = scope->previous_shader_program;
		switch ((te4_renderer_legacy_shader_mode)
			scope->previous_shader_mode) {
		case TE4_RENDERER_LEGACY_SHADER_DEFAULT:
			(void)te4_renderer_legacy_state_set_shader_program(state,
				te4_renderer_null_handle());
			break;
		case TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM:
			(void)te4_renderer_legacy_state_set_shader_program(state,
				previous_program);
			break;
		case TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM:
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			break;
		default:
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			break;
		}
	}
	if (status != TE4_RENDERER_OK)
		fprintf(stderr, "[RENDERER] draw-local Shader scope restore failed (%s)\n",
			te4_renderer_status_name(status));
	scope->previous_scope = NULL;
	scope->active = FALSE;
}

void beginShaderSelectionScope(lua_State *L,
	shader_selection_scope *scope)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_shader_mode prev_mode;
	te4_renderer_handle prev_program;

	if (!scope) return;
	memset(scope, 0, sizeof(*scope));
	scope->previous_shader_mode = UINT_MAX;
	scope->previous_manual_registry_ref = LUA_NOREF;
	if (!L) return;
	scope->previous_native_program = gl_c_shader;
	scope->previous_draw_scope = renderer_active_draw_scope;
	scope->previous_scope = renderer_active_selection_scope;
	if (state && te4_renderer_legacy_state_get_shader(state,
		&prev_mode, &prev_program)) {
		scope->previous_shader_mode = (unsigned int)prev_mode;
		scope->previous_shader_program = prev_program.opaque;
	}
	scope->previous_manual_program = renderer_manual_program;
	if (renderer_manual_program) {
		lua_pushlightuserdata(L, &renderer_manual_program_registry_key);
		lua_rawget(L, LUA_REGISTRYINDEX);
		if (lua_type(L, -1) == LUA_TUSERDATA &&
			lua_touserdata(L, -1) == renderer_manual_program) {
			scope->previous_manual_registry_ref =
				luaL_ref(L, LUA_REGISTRYINDEX);
		} else {
			lua_pop(L, 1);
			fprintf(stderr,
				"[RENDERER] persistent Shader registry state was inconsistent\n");
			scope->previous_manual_program = NULL;
		}
	}
	scope->active = TRUE;
	renderer_active_selection_scope = scope;
}

void endShaderSelectionScope(lua_State *L,
	shader_selection_scope *scope)
{
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_handle selected_handle = te4_renderer_null_handle();
	te4_renderer_handle previous_handle;
	te4_renderer_error error;
	te4_renderer_status select_status = TE4_RENDERER_OK;
	bool previous_handle_valid = FALSE;

	if (!scope || !scope->active || !L) return;
	if (renderer_active_selection_scope != scope) {
		if (state)
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
		fprintf(stderr,
			"[RENDERER] Shader selection scope ended out of order\n");
		return;
	}
	if (renderer_active_draw_scope != scope->previous_draw_scope) {
		if (state)
			(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
		fprintf(stderr,
			"[RENDERER] Shader selection scope ended with an open draw scope\n");
		return;
	}

	error.message[0] = '\0';
	if (scope->previous_manual_program) {
		if (companion &&
			scope->previous_manual_program->renderer_companion) {
			select_status = te4_renderer_legacy_shader_companion_select(
				companion,
				scope->previous_manual_program->renderer_companion,
				&selected_handle, &error);
		} else {
			select_status = TE4_RENDERER_UNSUPPORTED;
		}
		if (select_status != TE4_RENDERER_OK)
			te4_renderer_legacy_shader_companion_clear_selection(companion);
	} else {
		te4_renderer_legacy_shader_companion_clear_selection(companion);
	}
	renderer_shader_restore_manual_program(L,
		scope->previous_manual_program,
		scope->previous_manual_registry_ref);
	renderer_shader_set_native_program(scope->previous_native_program);

	previous_handle.opaque = scope->previous_shader_program;
	if (te4_renderer_context_is_failed(renderer_current_context()))
		exit_engine = TRUE;
	else if (scope->previous_shader_mode != UINT_MAX) {
		switch ((te4_renderer_legacy_shader_mode)
			scope->previous_shader_mode) {
		case TE4_RENDERER_LEGACY_SHADER_DEFAULT:
			if (state)
				(void)te4_renderer_legacy_state_set_shader_program(state,
					te4_renderer_null_handle());
			break;
		case TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM:
			/* A pre-existing draw scope owns the captured handle.  Otherwise
			 * the restored persistent selection must materialize to the exact
			 * handle captured on entry before it can be exposed again. */
			previous_handle_valid = scope->previous_draw_scope != NULL ||
				(select_status == TE4_RENDERER_OK &&
				 selected_handle.opaque == previous_handle.opaque);
			if (state && previous_handle_valid)
				(void)te4_renderer_legacy_state_set_shader_program(state,
					previous_handle);
			else if (state)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			if (!previous_handle_valid)
				fprintf(stderr,
					"[RENDERER] persistent Shader handle changed during restore\n");
			break;
		case TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM:
			if (state)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			break;
		default:
			if (state)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			break;
		}
	}
	if (scope->previous_manual_program &&
		select_status != TE4_RENDERER_OK &&
		select_status != TE4_RENDERER_UNSUPPORTED) {
		fprintf(stderr,
			"[RENDERER] persistent Shader selection restore failed (%s)%s%s\n",
			te4_renderer_status_name(select_status),
			error.message[0] ? ": " : "", error.message);
	}
	if (scope->previous_manual_registry_ref >= 0)
		luaL_unref(L, LUA_REGISTRYINDEX,
			scope->previous_manual_registry_ref);
	renderer_active_selection_scope = scope->previous_scope;
	scope->previous_manual_registry_ref = LUA_NOREF;
	scope->previous_manual_program = NULL;
	scope->previous_draw_scope = NULL;
	scope->previous_scope = NULL;
	scope->active = FALSE;
}

static GLuint loadShader(const char* code, GLuint type)
{
	if (!renderer_has_native_gl()) return 0;
	GLuint v = glCreateShaderObjectARB(type);
	glShaderSourceARB(v, 1, &code, 0);
	glCompileShaderARB(v);
	CHECKGLSLCOMPILE(v, "inline");
	printf("New GL Shader %d of type %d\n", v, type);
	return v;
}

static int shader_new(lua_State *L)
{
	if (!shaders_active) return 0;
	const char *code = luaL_checkstring(L, 1);
	bool vertex = lua_toboolean(L, 2);

	legacy_shader_object *s = (legacy_shader_object*)lua_newuserdata(L,
		sizeof(*s));
	memset(s, 0, sizeof(*s));
	auxiliar_setclass(L, "gl{shader}", -1);

	s->id = ++renderer_next_shader_object_id;
	s->shader = loadShader(code,
		vertex ? GL_VERTEX_SHADER : GL_FRAGMENT_SHADER);
	s->vertex = vertex;
	s->source_size = strlen(code);
	s->source = renderer_shader_copy_source(code, s->source_size);

	return 1;
}

static int shader_free(lua_State *L)
{
	legacy_shader_object *s = (legacy_shader_object*)auxiliar_checkclass(L,
		"gl{shader}", 1);

	if (renderer_has_native_gl() && s->shader != 0)
		glDeleteObjectARB(s->shader);
	s->shader = 0;
	free(s->source);
	s->source = NULL;

	lua_pushnumber(L, 1);
	return 1;
}

static int program_new(lua_State *L)
{
	if (!shaders_active) return 0;

	shader_type *p = (shader_type*)lua_newuserdata(L, sizeof(shader_type));
	memset(p, 0, sizeof(*p));
	auxiliar_setclass(L, "gl{program}", -1);

	p->shader = renderer_has_native_gl() ? glCreateProgramObjectARB() : 0;
	p->clone = FALSE;

	printf("New GL Shader program %d\n", p->shader);

	return 1;
}

static int program_free(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	te4_renderer_legacy_shader_companion *companion;
	te4_renderer_legacy_state_adapter *state;

	printf("Deleting shader %d (is clone %d)\n", p->shader, p->clone);
	if (renderer_manual_program == p) {
		renderer_manual_program = NULL;
		renderer_shader_set_native_program(0);
		companion = renderer_legacy_shader_companion();
		state = renderer_legacy_state();
		te4_renderer_legacy_shader_companion_clear_selection(companion);
		if (state)
			(void)te4_renderer_legacy_state_set_shader_program(state,
				te4_renderer_null_handle());
	}
	te4_renderer_legacy_shader_program_release(p->renderer_companion);
	p->renderer_companion = NULL;
	if (!p->clone && renderer_has_native_gl() && p->shader != 0)
		glDeleteObjectARB(p->shader);
	p->shader = 0;
	renderer_shader_free_attachments(p);

	while (p->reset_uniforms) {
		shader_reset_uniform *ru = p->reset_uniforms;
		p->reset_uniforms = p->reset_uniforms->next;
		free(ru);
	}
	lua_pushnumber(L, 1);
	return 1;
}

static int program_remove_resets(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);

	while (p->reset_uniforms) {
		shader_reset_uniform *ru = p->reset_uniforms;
		p->reset_uniforms = p->reset_uniforms->next;
		free(ru);
	}
	(void)te4_renderer_legacy_shader_program_clear_layer(
		p->renderer_companion, TE4_RENDERER_SHADER_VALUE_LAYER_RESET);

	return 0;
}

static int program_attach(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	legacy_shader_object *s = (legacy_shader_object*)auxiliar_checkclass(L,
		"gl{shader}", 2);

	if (renderer_has_native_gl()) glAttachObjectARB(p->shader, s->shader);
	if (!renderer_shader_attach_source(p, s))
		fprintf(stderr,
			"[RENDERER] legacy Shader source mirror allocation failed\n");

	return 0;
}

static int program_detach(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	legacy_shader_object *s = (legacy_shader_object*)auxiliar_checkclass(L,
		"gl{shader}", 2);

	if (renderer_has_native_gl()) glDetachObjectARB(p->shader, s->shader);
	renderer_shader_detach_source(p, s->id);

	return 0;
}

static int program_clone(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);

	shader_type *np = (shader_type*)lua_newuserdata(L, sizeof(shader_type)); // 2
	memset(np, 0, sizeof(*np));
	auxiliar_setclass(L, "gl{program}", -1);

	np->clone = TRUE;
	np->shader = p->shader;
	np->p_tick = p->p_tick;
	np->p_color = p->p_color;
	np->p_mapcoord = p->p_mapcoord;
	np->p_texsize = p->p_texsize;
	np->p_texcoord = p->p_texcoord;
	np->reset_uniforms = NULL;
	if (p->renderer_companion &&
		te4_renderer_legacy_shader_program_clone(p->renderer_companion,
			&np->renderer_companion) != TE4_RENDERER_OK)
		fprintf(stderr,
			"[RENDERER] legacy Shader clone companion allocation failed\n");

	lua_getmetatable(L, 1); // 3
	lua_newtable(L); // 4

	// Iterate old table and copy to new table
	lua_pushnil(L);
	while (lua_next(L, 3) != 0) {
		lua_pushvalue(L, -2);
		lua_pushvalue(L, -2);
		lua_rawset(L, 4);
		lua_pop(L, 1);
	}

	// Capture a reference to the parent so it is not GC'ed before us
	lua_pushstring(L, "_parent_clone");
	lua_pushvalue(L, 1);
	lua_rawset(L, 4);

	lua_setmetatable(L, 2);
	lua_pop(L, 1);

	printf("Cloned shader %d\n", p->shader);

	return 1;
}

static void renderer_shader_report_mirror_status(shader_type *program,
	const char *operation,
	te4_renderer_status status)
{
	if (status == TE4_RENDERER_OK) return;
	fprintf(stderr, "[RENDERER] %s companion failed (%s)\n",
		operation, te4_renderer_status_name(status));
	/* The native GL call has already happened. Prevent a later draw from
	 * consuming a stale partial logical snapshot. */
	if (renderer_has_native_gl() && program && gl_c_shader == program->shader)
		renderer_compat_legacy_program_changed(program->shader);
}

static void renderer_shader_mirror_float(shader_type *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type type,
	uint32_t element_count,
	const float *values,
	size_t value_count)
{
	te4_renderer_status status;

	if (!program || !program->renderer_companion || element_count == 0)
		return;
	status = te4_renderer_legacy_shader_program_set_float_range(
		program->renderer_companion, layer, name, type, 0,
		element_count, values, value_count);
	renderer_shader_report_mirror_status(program,
		"legacy Shader logical float update", status);
}

static te4_renderer_status renderer_shader_sampler_element_name(
	const char *name,
	const char **out_logical_name,
	char **out_owned_logical_name,
	uint32_t *out_element_index)
{
	const char *left;
	const char *cursor;
	uint32_t element_index = 0;
	size_t base_length;
	char *base_name;

	if (out_logical_name) *out_logical_name = NULL;
	if (out_owned_logical_name) *out_owned_logical_name = NULL;
	if (out_element_index) *out_element_index = 0;
	if (!name || !out_logical_name || !out_owned_logical_name ||
		!out_element_index)
		return TE4_RENDERER_INVALID_ARGUMENT;
	*out_logical_name = name;
	left = strrchr(name, '[');
	if (!left || left == name || left[1] == '\0') return TE4_RENDERER_OK;
	cursor = left + 1;
	while (*cursor >= '0' && *cursor <= '9') {
		uint32_t digit = (uint32_t)(*cursor - '0');
		if (element_index > (UINT32_MAX - digit) / 10u)
			return TE4_RENDERER_OK;
		element_index = element_index * 10u + digit;
		++cursor;
	}
	if (cursor == left + 1 || cursor[0] != ']' || cursor[1] != '\0')
		return TE4_RENDERER_OK;
	base_length = (size_t)(left - name);
	base_name = (char *)malloc(base_length + 1u);
	if (!base_name) return TE4_RENDERER_OUT_OF_MEMORY;
	memcpy(base_name, name, base_length);
	base_name[base_length] = '\0';
	*out_logical_name = base_name;
	*out_owned_logical_name = base_name;
	*out_element_index = element_index;
	return TE4_RENDERER_OK;
}

static void renderer_shader_mirror_texture(shader_type *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type type,
	GLint logical_unit)
{
	const char *logical_name;
	char *owned_logical_name;
	uint32_t element_index;
	uint32_t unit;
	te4_renderer_status status;

	if (!program || !program->renderer_companion) return;
	if (logical_unit < 0) {
		if (renderer_has_native_gl()) {
			renderer_compat_legacy_program_changed(program->shader);
		} else if (!renderer_active_draw_scope &&
			renderer_manual_program == program) {
			te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
			if (state)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
		}
		return;
	}
	status = renderer_shader_sampler_element_name(name, &logical_name,
		&owned_logical_name, &element_index);
	if (status != TE4_RENDERER_OK) {
		renderer_shader_report_mirror_status(program,
			"legacy Shader sampler element name", status);
		return;
	}
	{
		const te4_renderer_shader_program_artifact *artifact =
			te4_renderer_legacy_shader_program_artifact(
				program->renderer_companion);
		size_t symbol_index = 0;

		if (artifact && te4_renderer_shader_program_artifact_find_symbol(
				artifact, logical_name, &symbol_index)) {
			const te4_renderer_shader_symbol_info *symbol =
				te4_renderer_shader_program_artifact_symbol_at(
					artifact, symbol_index);
			if (symbol &&
				te4_renderer_shader_value_type_is_sampler(symbol->type))
				type = symbol->type;
		}
	}
	unit = (uint32_t)logical_unit;
	status = te4_renderer_legacy_shader_program_set_texture_unit_range(
		program->renderer_companion, layer, logical_name, type, element_index,
		1, &unit, 1);
	free(owned_logical_name);
	renderer_shader_report_mirror_status(program,
		"legacy Shader logical sampler update", status);
}

static int program_set_uniform_number(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	if (change) { tglUseProgramObject(p->shader); }

	// Uniform array
	if (lua_istable(L, 3)) {
		int nb = lua_objlen(L, 3);
		int i;
		GLfloat is[nb];
		for (i = 0; i < nb; i++) {
			lua_rawgeti(L, 3, i + 1); is[i] = lua_tonumber(L, -1); lua_pop(L, 1);
		}
		if (has_native_gl)
			glUniform1fvARB(glGetUniformLocationARB(p->shader, var), nb, is);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_FLOAT, (uint32_t)nb, is,
			(size_t)nb);
	} else {
		GLfloat i = luaL_checknumber(L, 3);
		if (has_native_gl)
			glUniform1fvARB(glGetUniformLocationARB(p->shader, var), 1, &i);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_FLOAT, 1, &i, 1);
	}

	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number2(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	if (change) { tglUseProgramObject(p->shader); }

	// Uniform array
	if (lua_istable(L, 3)) {
		int nb = lua_objlen(L, 3);
		int i;
		GLfloat is[2*nb];
		for (i = 0; i < nb; i++) {
			lua_rawgeti(L, 3, i + 1);
			lua_rawgeti(L, -1, 1); is[i*2+0] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 2); is[i*2+1] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_pop(L, 1);
		}
		if (has_native_gl)
			glUniform2fvARB(glGetUniformLocationARB(p->shader, var), nb, is);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC2, (uint32_t)nb, is,
			(size_t)nb * 2u);
	} else {
		GLfloat i[2];
		i[0] = luaL_checknumber(L, 3);
		i[1] = luaL_checknumber(L, 4);

		if (has_native_gl)
			glUniform2fvARB(glGetUniformLocationARB(p->shader, var), 1, i);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC2, 1, i, 2);
	}
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number3(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;
	if (change) { tglUseProgramObject(p->shader); }

	// Uniform array
	if (lua_istable(L, 3)) {
		int nb = lua_objlen(L, 3);
		int i;
		GLfloat is[3*nb];
		for (i = 0; i < nb; i++) {
			lua_rawgeti(L, 3, i + 1);
			lua_rawgeti(L, -1, 1); is[i*3+0] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 2); is[i*3+1] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 3); is[i*3+2] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_pop(L, 1);
		}
		if (has_native_gl)
			glUniform3fvARB(glGetUniformLocationARB(p->shader, var), nb, is);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC3, (uint32_t)nb, is,
			(size_t)nb * 3u);
	} else {
		GLfloat i[3];
		i[0] = luaL_checknumber(L, 3);
		i[1] = luaL_checknumber(L, 4);
		i[2] = luaL_checknumber(L, 5);

		if (has_native_gl)
			glUniform3fvARB(glGetUniformLocationARB(p->shader, var), 1, i);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC3, 1, i, 3);
	}

	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number4(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	if (change) { tglUseProgramObject(p->shader); }

	// Uniform array
	if (lua_istable(L, 3)) {
		int nb = lua_objlen(L, 3);
		int i;
		GLfloat is[4*nb];
		for (i = 0; i < nb; i++) {
			lua_rawgeti(L, 3, i + 1);
			lua_rawgeti(L, -1, 1); is[i*4+0] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 2); is[i*4+1] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 3); is[i*4+2] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_rawgeti(L, -1, 4); is[i*4+3] = lua_tonumber(L, -1); lua_pop(L, 1);
			lua_pop(L, 1);
		}
		if (has_native_gl)
			glUniform4fvARB(glGetUniformLocationARB(p->shader, var), nb, is);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC4, (uint32_t)nb, is,
			(size_t)nb * 4u);
	} else {
		GLfloat i[4];
		i[0] = luaL_checknumber(L, 3);
		i[1] = luaL_checknumber(L, 4);
		i[2] = luaL_checknumber(L, 5);
		i[3] = luaL_checknumber(L, 6);

		if (has_native_gl)
			glUniform4fvARB(glGetUniformLocationARB(p->shader, var), 1, i);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
			TE4_RENDERER_SHADER_VALUE_VEC4, 1, i, 4);
	}

	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_reset_uniform_number(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	
	shader_reset_uniform *ru = malloc(sizeof(shader_reset_uniform));
	if (!ru) return luaL_error(L, "out of memory recording Shader reset");
	ru->next = p->reset_uniforms;
	p->reset_uniforms = ru;
	ru->p = renderer_has_native_gl() ?
		glGetUniformLocationARB(p->shader, var) : -1;
	ru->kind = UNIFORM_NUMBER;
	ru->data.number = luaL_checknumber(L, 3);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, var,
		TE4_RENDERER_SHADER_VALUE_FLOAT, 1, &ru->data.number, 1);
	return 0;
}

static int program_reset_uniform_number2(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);

	shader_reset_uniform *ru = malloc(sizeof(shader_reset_uniform));
	if (!ru) return luaL_error(L, "out of memory recording Shader reset");
	ru->next = p->reset_uniforms;
	p->reset_uniforms = ru;
	ru->p = renderer_has_native_gl() ?
		glGetUniformLocationARB(p->shader, var) : -1;
	ru->kind = UNIFORM_VEC2;
	ru->data.vec2[0] = luaL_checknumber(L, 3);
	ru->data.vec2[1] = luaL_checknumber(L, 4);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, var,
		TE4_RENDERER_SHADER_VALUE_VEC2, 1, ru->data.vec2, 2);
	return 0;
}

static int program_reset_uniform_number3(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);

	shader_reset_uniform *ru = malloc(sizeof(shader_reset_uniform));
	if (!ru) return luaL_error(L, "out of memory recording Shader reset");
	ru->next = p->reset_uniforms;
	p->reset_uniforms = ru;
	ru->p = renderer_has_native_gl() ?
		glGetUniformLocationARB(p->shader, var) : -1;
	ru->kind = UNIFORM_VEC3;
	ru->data.vec3[0] = luaL_checknumber(L, 3);
	ru->data.vec3[1] = luaL_checknumber(L, 4);
	ru->data.vec3[2] = luaL_checknumber(L, 5);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, var,
		TE4_RENDERER_SHADER_VALUE_VEC3, 1, ru->data.vec3, 3);
	return 0;
}

static int program_reset_uniform_number4(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);

	shader_reset_uniform *ru = malloc(sizeof(shader_reset_uniform));
	if (!ru) return luaL_error(L, "out of memory recording Shader reset");
	ru->next = p->reset_uniforms;
	p->reset_uniforms = ru;
	ru->p = renderer_has_native_gl() ?
		glGetUniformLocationARB(p->shader, var) : -1;
	ru->kind = UNIFORM_VEC4;
	ru->data.vec4[0] = luaL_checknumber(L, 3);
	ru->data.vec4[1] = luaL_checknumber(L, 4);
	ru->data.vec4[2] = luaL_checknumber(L, 5);
	ru->data.vec4[3] = luaL_checknumber(L, 6);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, var,
		TE4_RENDERER_SHADER_VALUE_VEC4, 1, ru->data.vec4, 4);
	return 0;
}

static int program_reset_uniform_texture(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	shader_reset_uniform *ru = malloc(sizeof(shader_reset_uniform));
	te4_renderer_shader_value_type type = lua_toboolean(L, 4) ?
		TE4_RENDERER_SHADER_VALUE_SAMPLER_3D :
		TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;

	if (!ru) return luaL_error(L, "out of memory recording Shader reset");
	ru->next = p->reset_uniforms;
	p->reset_uniforms = ru;
	ru->p = renderer_has_native_gl() ?
		glGetUniformLocationARB(p->shader, var) : -1;
	ru->kind = UNIFORM_TEXTURE;
	ru->data.texture_unit = luaL_checknumber(L, 3);
	renderer_shader_mirror_texture(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, var, type,
		ru->data.texture_unit);
	return 0;
}

static int program_set_uniform_texture(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	const char *var = luaL_checkstring(L, 2);
	GLint i = luaL_checknumber(L, 3);
	te4_renderer_shader_value_type type = lua_toboolean(L, 4) ?
		TE4_RENDERER_SHADER_VALUE_SAMPLER_3D :
		TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl)
		te4_renderer_legacy_shader_driver_set_sampler_unit(
			glGetUniformLocationARB(p->shader, var), i);
	renderer_shader_mirror_texture(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var, type, i);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number_fast(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	GLfloat i = luaL_checknumber(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	GLint pos = lua_tonumber(L, lua_upvalueindex(1));
	const char *var = lua_tostring(L, lua_upvalueindex(2));

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl) glUniform1fvARB(pos, 1, &i);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
		TE4_RENDERER_SHADER_VALUE_FLOAT, 1, &i, 1);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number2_fast(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	GLfloat i[2];
	i[0] = luaL_checknumber(L, 2);
	i[1] = luaL_checknumber(L, 3);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	GLint pos = lua_tonumber(L, lua_upvalueindex(1));
	const char *var = lua_tostring(L, lua_upvalueindex(2));

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl) glUniform2fvARB(pos, 1, i);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
		TE4_RENDERER_SHADER_VALUE_VEC2, 1, i, 2);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number3_fast(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	GLfloat i[3];
	i[0] = luaL_checknumber(L, 2);
	i[1] = luaL_checknumber(L, 3);
	i[2] = luaL_checknumber(L, 4);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	GLint pos = lua_tonumber(L, lua_upvalueindex(1));
	const char *var = lua_tostring(L, lua_upvalueindex(2));

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl) glUniform3fvARB(pos, 1, i);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
		TE4_RENDERER_SHADER_VALUE_VEC3, 1, i, 3);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_number4_fast(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	GLfloat i[4];
	i[0] = luaL_checknumber(L, 2);
	i[1] = luaL_checknumber(L, 3);
	i[2] = luaL_checknumber(L, 4);
	i[3] = luaL_checknumber(L, 5);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	GLint pos = lua_tonumber(L, lua_upvalueindex(1));
	const char *var = lua_tostring(L, lua_upvalueindex(2));

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl) glUniform4fvARB(pos, 1, i);
	renderer_shader_mirror_float(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var,
		TE4_RENDERER_SHADER_VALUE_VEC4, 1, i, 4);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

static int program_set_uniform_texture_fast(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	GLint i = luaL_checknumber(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool change = has_native_gl && gl_c_shader != p->shader;

	GLint pos = lua_tonumber(L, lua_upvalueindex(1));
	const char *var = lua_tostring(L, lua_upvalueindex(2));
	te4_renderer_shader_value_type type =
		(te4_renderer_shader_value_type)lua_tonumber(L,
			lua_upvalueindex(3));

	if (change) { tglUseProgramObject(p->shader); }
	if (has_native_gl)
		te4_renderer_legacy_shader_driver_set_sampler_unit(pos, i);
	renderer_shader_mirror_texture(p,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, var, type, i);
	if (change) { tglUseProgramObject(0); }
	return 0;
}

typedef struct renderer_reflected_uniform {
	char *name;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	int location;
} renderer_reflected_uniform;

static void renderer_shader_normalize_uniform_name(char *name)
{
	size_t length;

	if (!name) return;
	length = strlen(name);
	if (length >= 3 && strcmp(name + length - 3u, "[0]") == 0)
		name[length - 3u] = '\0';
}

static int renderer_shader_compare_uniforms(const void *left,
	const void *right)
{
	const renderer_reflected_uniform *left_uniform =
		(const renderer_reflected_uniform *)left;
	const renderer_reflected_uniform *right_uniform =
		(const renderer_reflected_uniform *)right;

	return strcmp(left_uniform->name, right_uniform->name);
}

static void renderer_shader_free_uniforms(renderer_reflected_uniform *uniforms,
	size_t uniform_count)
{
	size_t index;

	if (!uniforms) return;
	for (index = 0; index < uniform_count; ++index)
		free(uniforms[index].name);
	free(uniforms);
}

static void renderer_shader_add_fast_uniform_method(lua_State *L,
	int index_table,
	const renderer_reflected_uniform *uniform)
{
	lua_CFunction setter = NULL;
	char *method;
	size_t name_length;
	int upvalue_count = 2;

	/* Source manifests deliberately publish optimized-out declarations too.
	 * OpenGL accepts location -1 as a no-op while the logical instance still
	 * receives the stable setter update. */
	if (!uniform || !uniform->name) return;
	switch (uniform->type) {
	case TE4_RENDERER_SHADER_VALUE_FLOAT:
		setter = program_set_uniform_number_fast;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC2:
		setter = program_set_uniform_number2_fast;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC3:
		setter = program_set_uniform_number3_fast;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC4:
		setter = program_set_uniform_number4_fast;
		break;
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_2D:
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_3D:
		setter = program_set_uniform_texture_fast;
		upvalue_count = 3;
		break;
	default:
		return;
	}
	name_length = strlen(uniform->name);
	if (name_length > SIZE_MAX - 4u) return;
	method = (char *)malloc(name_length + 4u);
	if (!method) return;
	memcpy(method, "uni", 3u);
	memcpy(method + 3u, uniform->name, name_length + 1u);
	method[3] = (char)toupper((unsigned char)method[3]);
	lua_pushstring(L, method);
	lua_pushnumber(L, uniform->location);
	lua_pushstring(L, uniform->name);
	if (upvalue_count == 3)
		lua_pushnumber(L, uniform->type);
	lua_pushcclosure(L, setter, upvalue_count);
	lua_rawset(L, index_table);
	free(method);
}

static te4_renderer_status renderer_shader_create_companion(
	shader_type *program,
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_error *error)
{
	const legacy_shader_attachment *attachment;
	const legacy_shader_attachment *vertex = NULL;
	const legacy_shader_attachment *fragment = NULL;
	te4_renderer_legacy_shader_program_desc desc;
	te4_renderer_legacy_shader_program *companion = NULL;
	te4_renderer_shader_normalized_program *normalized_program = NULL;
	te4_renderer_shader_normalizer_diagnostic normalizer_diagnostic;
	te4_renderer_legacy_shader_companion *context_companion =
		renderer_legacy_shader_companion();
	te4_renderer_handle ignored_handle;
	size_t vertex_count = 0;
	size_t fragment_count = 0;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!program || !manifest) return TE4_RENDERER_INVALID_ARGUMENT;
	for (attachment = program->renderer_attachments; attachment;
		attachment = attachment->next) {
		if (attachment->vertex) {
			vertex = attachment;
			++vertex_count;
		} else {
			fragment = attachment;
			++fragment_count;
		}
	}
	if (fragment_count != 1 || vertex_count > 1)
		return TE4_RENDERER_UNSUPPORTED;
	memset(&normalizer_diagnostic, 0, sizeof(normalizer_diagnostic));
	status = te4_renderer_shader_normalize_program(manifest,
		&normalized_program, &normalizer_diagnostic);
	if (status != TE4_RENDERER_OK) {
		if (error && normalizer_diagnostic.message[0])
			snprintf(error->message, sizeof(error->message), "%s at %s:%u:%u",
				normalizer_diagnostic.message,
				normalizer_diagnostic.source_name[0] ?
					normalizer_diagnostic.source_name : "shader-source",
				normalizer_diagnostic.location.line,
				normalizer_diagnostic.location.column);
		return status;
	}
	memset(&desc, 0, sizeof(desc));
	desc.debug_label = "lua-legacy-shader";
	if (vertex) {
		desc.vertex_source_name = "lua-inline.vert";
		desc.vertex_source = vertex->source;
		desc.vertex_source_size = vertex->source_size;
	}
	desc.fragment_source_name = "lua-inline.frag";
	desc.fragment_source = fragment->source;
	desc.fragment_source_size = fragment->source_size;
	desc.manifest = manifest;
	desc.normalized_program = normalized_program;
	status = te4_renderer_legacy_shader_program_create(&desc, &companion);
	te4_renderer_shader_normalized_program_release(normalized_program);
	if (status != TE4_RENDERER_OK) return status;
	te4_renderer_legacy_shader_program_release(program->renderer_companion);
	program->renderer_companion = companion;
	if (!context_companion) return TE4_RENDERER_OK;
	status = te4_renderer_legacy_shader_program_materialize(
		context_companion, companion, &ignored_handle, error);
	/* Unsupported profiles may still use the native program. */
	return status;
}

static te4_renderer_status renderer_shader_create_source_manifest(
	const shader_type *program,
	te4_renderer_shader_manifest **out_manifest,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	const legacy_shader_attachment *attachment;
	const legacy_shader_attachment *vertex = NULL;
	const legacy_shader_attachment *fragment = NULL;
	te4_renderer_shader_manifest_source_desc sources[2];
	te4_renderer_shader_manifest_desc desc;
	size_t source_count = 0;
	size_t vertex_count = 0;
	size_t fragment_count = 0;

	if (out_manifest) *out_manifest = NULL;
	if (diagnostic) memset(diagnostic, 0, sizeof(*diagnostic));
	if (!program || !out_manifest) return TE4_RENDERER_INVALID_ARGUMENT;
	for (attachment = program->renderer_attachments; attachment;
		attachment = attachment->next) {
		if (attachment->vertex) {
			vertex = attachment;
			++vertex_count;
		} else {
			fragment = attachment;
			++fragment_count;
		}
	}
	if (fragment_count != 1 || vertex_count > 1)
		return TE4_RENDERER_UNSUPPORTED;
	memset(sources, 0, sizeof(sources));
	if (vertex) {
		sources[source_count].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
		sources[source_count].source_name = "lua-inline.vert";
		sources[source_count].source = vertex->source;
		sources[source_count].source_size = vertex->source_size;
		++source_count;
	}
	sources[source_count].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[source_count].source_name = "lua-inline.frag";
	sources[source_count].source = fragment->source;
	sources[source_count].source_size = fragment->source_size;
	++source_count;
	memset(&desc, 0, sizeof(desc));
	desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	desc.sources = sources;
	desc.source_count = source_count;
	return te4_renderer_shader_manifest_create(&desc, out_manifest,
		diagnostic);
}

static te4_renderer_status renderer_shader_manifest_uniform_location(
	const shader_type *program,
	const te4_renderer_shader_manifest_uniform_info *uniform,
	int *out_location)
{
	char *array_name = NULL;
	size_t name_length;

	if (out_location) *out_location = -1;
	if (!program || !uniform || !uniform->name || !out_location)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!renderer_has_native_gl()) return TE4_RENDERER_OK;
	if (uniform->is_array) {
		name_length = strlen(uniform->name);
		if (name_length > SIZE_MAX - 4u)
			return TE4_RENDERER_OUT_OF_MEMORY;
		array_name = (char *)malloc(name_length + 4u);
		if (!array_name) return TE4_RENDERER_OUT_OF_MEMORY;
		memcpy(array_name, uniform->name, name_length);
		memcpy(array_name + name_length, "[0]", 4u);
		*out_location = te4_renderer_legacy_shader_driver_uniform_location(
			program->shader, array_name);
		free(array_name);
		if (*out_location >= 0) return TE4_RENDERER_OK;
	}
	*out_location = te4_renderer_legacy_shader_driver_uniform_location(
		program->shader, uniform->name);
	return TE4_RENDERER_OK;
}

static te4_renderer_status renderer_shader_uniforms_from_manifest(
	const shader_type *program,
	const te4_renderer_shader_manifest *manifest,
	renderer_reflected_uniform **out_uniforms,
	size_t *out_uniform_count)
{
	renderer_reflected_uniform *uniforms = NULL;
	size_t uniform_count;
	size_t index;
	te4_renderer_status status;

	if (out_uniforms) *out_uniforms = NULL;
	if (out_uniform_count) *out_uniform_count = 0;
	if (!program || !manifest || !out_uniforms || !out_uniform_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	uniform_count = te4_renderer_shader_manifest_uniform_count(manifest);
	if (uniform_count > SIZE_MAX / sizeof(*uniforms))
		return TE4_RENDERER_OUT_OF_MEMORY;
	if (uniform_count != 0) {
		uniforms = (renderer_reflected_uniform *)calloc(uniform_count,
			sizeof(*uniforms));
		if (!uniforms) return TE4_RENDERER_OUT_OF_MEMORY;
	}
	for (index = 0; index < uniform_count; ++index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(manifest, index);
		if (!uniform) {
			status = TE4_RENDERER_INVALID_STATE;
			goto failure;
		}
		uniforms[index].name = renderer_shader_copy_source(uniform->name,
			strlen(uniform->name));
		if (!uniforms[index].name) {
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto failure;
		}
		uniforms[index].type = uniform->type;
		uniforms[index].array_length = uniform->array_length;
		status = renderer_shader_manifest_uniform_location(program, uniform,
			&uniforms[index].location);
		if (status != TE4_RENDERER_OK) goto failure;
		printf("*p %i: Manifest uniform: %i: %s\n", program->shader,
			uniforms[index].location, uniforms[index].name);
	}
	*out_uniforms = uniforms;
	*out_uniform_count = uniform_count;
	return TE4_RENDERER_OK;

failure:
	renderer_shader_free_uniforms(uniforms, uniform_count);
	return status;
}

static te4_renderer_status renderer_shader_uniforms_from_driver(
	const shader_type *program,
	renderer_reflected_uniform **out_uniforms,
	size_t *out_uniform_count)
{
	renderer_reflected_uniform *uniforms = NULL;
	char *buffer = NULL;
	int count = 0;
	int maximum_length = 0;
	size_t reflected_count = 0;
	int index;

	if (out_uniforms) *out_uniforms = NULL;
	if (out_uniform_count) *out_uniform_count = 0;
	if (!program || !out_uniforms || !out_uniform_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!renderer_has_native_gl()) return TE4_RENDERER_UNSUPPORTED;
	glGetObjectParameterivARB(program->shader, GL_ACTIVE_UNIFORMS, &count);
	maximum_length =
		te4_renderer_legacy_shader_driver_active_uniform_name_capacity(
			program->shader);
	if (count < 0 || (count > 0 && maximum_length <= 0))
		return TE4_RENDERER_UNSUPPORTED;
	if (count > 0) {
		if ((size_t)count > SIZE_MAX / sizeof(*uniforms))
			return TE4_RENDERER_OUT_OF_MEMORY;
		uniforms = (renderer_reflected_uniform *)calloc((size_t)count,
			sizeof(*uniforms));
		buffer = (char *)malloc((size_t)maximum_length);
		if (!uniforms || !buffer) {
			free(uniforms);
			free(buffer);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
	}
	for (index = 0; index < count; ++index) {
		int length = 0;
		int array_length = 0;
		GLenum native_type = 0;
		GLint location;
		te4_renderer_shader_value_type value_type;
		char *logical_name;

		glGetActiveUniformARB(program->shader, index, maximum_length,
			&length, &array_length, &native_type, buffer);
		buffer[maximum_length - 1] = '\0';
		location = glGetUniformLocationARB(program->shader, buffer);
		if (location < 0 || array_length <= 0 ||
			!te4_renderer_legacy_shader_driver_value_type(native_type,
				&value_type))
			continue;
		logical_name = renderer_shader_copy_source(buffer, strlen(buffer));
		if (!logical_name) {
			renderer_shader_free_uniforms(uniforms, reflected_count);
			free(buffer);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		renderer_shader_normalize_uniform_name(logical_name);
		uniforms[reflected_count].name = logical_name;
		uniforms[reflected_count].type = value_type;
		uniforms[reflected_count].array_length = (uint32_t)array_length;
		uniforms[reflected_count].location = location;
		printf("*p %i: Uniform: %i: %X %s\n", program->shader,
			location, native_type, buffer);
		++reflected_count;
	}
	free(buffer);
	if (reflected_count > 1)
		qsort(uniforms, reflected_count, sizeof(*uniforms),
			renderer_shader_compare_uniforms);
	*out_uniforms = uniforms;
	*out_uniform_count = reflected_count;
	return TE4_RENDERER_OK;
}

static int program_compile(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	renderer_reflected_uniform *uniforms = NULL;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_manifest_diagnostic manifest_diagnostic;
	size_t uniform_count = 0;
	te4_renderer_error companion_error;
	te4_renderer_status companion_status;
	te4_renderer_status manifest_status;
	te4_renderer_status method_status;
	bool has_native_gl = renderer_has_native_gl();
	size_t i;

	if (has_native_gl) {
		glLinkProgramARB(p->shader);
		CHECKGLSLLINK(p->shader);
	}

	/* glValidateProgram checks the executable against the current OpenGL
	 * state.  In particular, every sampler uniform is still zero immediately
	 * after link because the legacy Lua API assigns texture units only after
	 * compile() returns.  Validating here therefore rejects otherwise linked
	 * programs that mix sampler types (for example sampler2D + sampler3D)
	 * solely because both temporarily name unit zero.  Link status is the
	 * compile-time gate; resolved draw submission validates the final logical
	 * sampler bindings and dimensions after paramTexture(). */

	// New metatable -- stack index 2
	lua_newtable(L);

	// Add GC method
	lua_pushstring(L, "__gc");
	lua_pushcfunction(L, program_free);
	lua_rawset(L, -3);
	
	// New Index -- stack index 4
	lua_pushstring(L, "__index");
	lua_newtable(L);

	// Grab current index table -- stack index 5
	lua_getmetatable(L, 1);
	lua_pushstring(L, "__index");
	lua_rawget(L, -2);
	lua_remove(L, -2);

	// Iterate old index table and copy to new table
	lua_pushnil(L);
	while (lua_next(L, 5) != 0) {
		lua_pushvalue(L, -2);
		lua_pushvalue(L, -2);
		lua_rawset(L, 4);
		lua_pop(L, 1);
	}

	// Pop the old index
	lua_pop(L, 1);

	companion_error.message[0] = '\0';
	manifest_status = renderer_shader_create_source_manifest(p, &manifest,
		&manifest_diagnostic);
	if (manifest_status == TE4_RENDERER_OK) {
		method_status = renderer_shader_uniforms_from_manifest(p, manifest,
			&uniforms, &uniform_count);
		if (method_status != TE4_RENDERER_OK) {
			te4_renderer_shader_manifest_destroy(manifest);
			manifest = NULL;
			manifest_status = method_status;
		}
	}
	if (!manifest) {
		method_status = renderer_shader_uniforms_from_driver(p, &uniforms,
			&uniform_count);
		if (method_status != TE4_RENDERER_OK) {
			renderer_shader_free_uniforms(uniforms, uniform_count);
			uniforms = NULL;
			uniform_count = 0;
		}
		if (manifest_diagnostic.message[0])
			snprintf(companion_error.message,
				sizeof(companion_error.message),
				"%s at %s:%u:%u", manifest_diagnostic.message,
				manifest_diagnostic.source_name[0] ?
					manifest_diagnostic.source_name :
					(manifest_diagnostic.location.stage ==
					 TE4_RENDERER_SHADER_STAGE_VERTEX ?
					 "vertex" : "fragment"),
				manifest_diagnostic.location.line,
				manifest_diagnostic.location.column);
	}
	for (i = 0; i < uniform_count; ++i)
		renderer_shader_add_fast_uniform_method(L, 4, &uniforms[i]);

	// Set the index in the metatable
	lua_rawset(L, 2);

	// Set it up (the metatable)
	lua_setmetatable(L, 1);

	if (has_native_gl) {
		p->p_tick = glGetUniformLocationARB(p->shader, "tick");
		p->p_color = glGetUniformLocationARB(p->shader, "displayColor");
		p->p_mapcoord = glGetUniformLocationARB(p->shader, "mapCoord");
		p->p_texsize = glGetUniformLocationARB(p->shader, "texSize");
		p->p_texcoord = glGetUniformLocationARB(p->shader, "texCoord");
	} else {
		p->p_tick = -1;
		p->p_color = -1;
		p->p_mapcoord = -1;
		p->p_texsize = -1;
		p->p_texcoord = -1;
	}

	{
		bool is_manual = renderer_manual_program == p;
		te4_renderer_legacy_shader_companion *companion =
			renderer_legacy_shader_companion();
		te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

		if (is_manual) {
			te4_renderer_legacy_shader_companion_clear_selection(companion);
			if (state && !renderer_active_draw_scope)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
		}
		te4_renderer_legacy_shader_program_release(p->renderer_companion);
		p->renderer_companion = NULL;
		p->non_gl_unsupported_logged = false;
		companion_status = manifest ?
			renderer_shader_create_companion(p, manifest, &companion_error) :
			manifest_status;
		te4_renderer_context_record_failure(renderer_current_context(), companion_status);
		if (te4_renderer_context_is_failed(renderer_current_context())) {
			fprintf(stderr, "[RENDERER] fatal Shader creation failure (%s): %s\n",
				te4_renderer_status_name(companion_status), companion_error.message);
			exit_engine = TRUE;
		} else if (companion_status != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] Lua Shader remains native-only (%s)%s%s\n",
				te4_renderer_status_name(companion_status),
				companion_error.message[0] ? ": " : "",
				companion_error.message);
		}
		renderer_shader_free_uniforms(uniforms, uniform_count);
		te4_renderer_shader_manifest_destroy(manifest);

		if (te4_renderer_context_is_failed(renderer_current_context())) return 0;
		if (is_manual && companion_status == TE4_RENDERER_OK &&
			companion && p->renderer_companion) {
			te4_renderer_handle selected_handle = te4_renderer_null_handle();
			te4_renderer_error select_error;
			te4_renderer_status select_status;
			select_error.message[0] = '\0';
			select_status = te4_renderer_legacy_shader_companion_select(
				companion, p->renderer_companion, &selected_handle,
				&select_error);
			if (te4_renderer_context_is_failed(renderer_current_context())) {
				exit_engine = TRUE;
				return 0;
			}
			if (select_status == TE4_RENDERER_OK) {
				if (state && !renderer_active_draw_scope &&
					te4_renderer_legacy_state_set_shader_program(state,
						selected_handle) != TE4_RENDERER_OK) {
					te4_renderer_legacy_shader_companion_clear_selection(
						companion);
					(void)te4_renderer_legacy_state_mark_shader_legacy_only(
						state);
				}
			} else {
				te4_renderer_legacy_shader_companion_clear_selection(companion);
				if (state && !renderer_active_draw_scope)
					(void)te4_renderer_legacy_state_mark_shader_legacy_only(
						state);
				if (select_status != TE4_RENDERER_UNSUPPORTED)
					fprintf(stderr,
						"[RENDERER] persistent Shader reselect failed (%s)%s%s\n",
						te4_renderer_status_name(select_status),
						select_error.message[0] ? ": " : "",
						select_error.message);
			}
		}
	}

	if (!has_native_gl && companion_status != TE4_RENDERER_OK) {
		te4_renderer_legacy_shader_program_release(p->renderer_companion);
		p->renderer_companion = NULL;
		p->non_gl_unsupported_logged = false;
		return 0;
	}

	lua_pushboolean(L, TRUE);
	return 1;
}

static int program_use(lua_State *L)
{
	shader_type *p = (shader_type*)lua_touserdata(L, 1);
	bool active = lua_toboolean(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	te4_renderer_legacy_shader_companion *companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_status state_status = TE4_RENDERER_OK;
	te4_renderer_status companion_status = TE4_RENDERER_UNSUPPORTED;
	te4_renderer_handle program_handle = te4_renderer_null_handle();
	te4_renderer_error companion_error;

	/* Resolve the compiled handle without changing manual shader selection. */
	if (lua_type(L, 2) == LUA_TSTRING && !strcmp(lua_tostring(L, 2), "prewarm")) {
		bool warmed = !has_native_gl && shaders_active && companion &&
			p && p->renderer_companion &&
			te4_renderer_legacy_shader_program_materialize(companion,
				p->renderer_companion, &program_handle, &companion_error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_prewarm_shader(
				renderer_legacy_texture_draw_bridge(), program_handle,
				&companion_error) == TE4_RENDERER_OK;
		lua_pushboolean(L, warmed);
		return 1;
	}

	if (active)
	{
		if (has_native_gl) { tglUseProgramObject(p->shader); }
		renderer_shader_set_manual_program(L, p);
		// GLfloat t = SDL_GetTicks();
		GLfloat t = cur_frame_tick;
		if (has_native_gl) glUniform1fvARB(p->p_tick, 1, &t);
		renderer_shader_mirror_float(p,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tick",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 1, &t, 1);
		companion_error.message[0] = '\0';
		if (companion && p->renderer_companion)
			companion_status =
				te4_renderer_legacy_shader_companion_select(companion,
					p->renderer_companion, &program_handle,
					&companion_error);
		if (te4_renderer_context_is_failed(renderer_current_context())) {
			exit_engine = TRUE;
			return 0;
		}
		if (companion_status != TE4_RENDERER_OK)
			te4_renderer_legacy_shader_companion_clear_selection(companion);
	}
	else
	{
		renderer_shader_set_manual_program(L, NULL);
		if (has_native_gl) { tglUseProgramObject(0); }
		te4_renderer_legacy_shader_companion_clear_selection(companion);
	}

	/*
	 * LegacyStateAdapter keeps only the resolved opaque program handle. The
	 * mutable instance stays in this compatibility frontend and is snapshotted
	 * at a supported draw boundary. Draw-local useShader() remains a separate
	 * explicit override and cannot masquerade as this persistent selection.
	 */
	if (state) {
		state_status = active && companion_status == TE4_RENDERER_OK ?
			te4_renderer_legacy_state_set_shader_program(state,
				program_handle) : active ?
			te4_renderer_legacy_state_mark_shader_legacy_only(state) :
			te4_renderer_legacy_state_set_shader_program(state,
				te4_renderer_null_handle());
		if (state_status != TE4_RENDERER_OK) {
			te4_renderer_legacy_shader_companion_clear_selection(companion);
			fprintf(stderr,
				"[RENDERER] legacy Shader state failed (%s)\n",
				te4_renderer_status_name(state_status));
		}
	}

	return 0;
}

static int shader_is_active(lua_State *L)
{
	/* The game module can be reloaded into a fresh Lua state. */
	static bool prewarm_claimed = false;
	if (lua_type(L, 1) == LUA_TSTRING && !strcmp(lua_tostring(L, 1), "claim_prewarm")) {
		bool claim = shaders_active && !renderer_has_native_gl() &&
			renderer_legacy_texture_draw_bridge() && !prewarm_claimed;
		if (claim) prewarm_claimed = true;
		lua_pushboolean(L, claim);
		return 1;
	}
	if (lua_isnumber(L, 1)) {
		if (lua_tonumber(L, 1) == 4) {
#ifdef __EMSCRIPTEN__
			/* The browser materializes the game's normalized shader library. */
			lua_pushboolean(L, shaders_active);
#else
			lua_pushboolean(L, shaders_active &&
				renderer_has_native_gl() && GLEW_EXT_gpu_shader4);
#endif
			return 1;
		}
	}
	lua_pushboolean(L, shaders_active);
	return 1;
}
static int shader_disable(lua_State *L)
{
	shaders_active = FALSE;
	return 0;
}

static const struct luaL_Reg shaderlib[] =
{
	{"newShader", shader_new},
	{"newProgram", program_new},
	{"active", shader_is_active},
	{"disable", shader_disable},
	{NULL, NULL},
};

static const struct luaL_Reg program_reg[] =
{
	{"__gc", program_free},
	{"clone", program_clone},
	{"compile", program_compile},
	{"attach", program_attach},
	{"detach", program_detach},
	{"paramNumber", program_set_uniform_number},
	{"paramNumber2", program_set_uniform_number2},
	{"paramNumber3", program_set_uniform_number3},
	{"paramNumber4", program_set_uniform_number4},
	{"paramTexture", program_set_uniform_texture},
	{"resetClean", program_remove_resets},
	{"resetParamNumber", program_reset_uniform_number},
	{"resetParamNumber2", program_reset_uniform_number2},
	{"resetParamNumber3", program_reset_uniform_number3},
	{"resetParamNumber4", program_reset_uniform_number4},
	{"resetParamTexture", program_reset_uniform_texture},
	{"use", program_use},
	{NULL, NULL},
};

static const struct luaL_Reg shader_reg[] =
{
	{"__gc", shader_free},
	{NULL, NULL},
};

int luaopen_shaders(lua_State *L)
{
	auxiliar_newclass(L, "gl{shader}", shader_reg);
	auxiliar_newclass(L, "gl{program}", program_reg);
	luaL_openlib(L, "core.shader", shaderlib, 0);

	lua_pop(L, 1);
	return 1;
}
