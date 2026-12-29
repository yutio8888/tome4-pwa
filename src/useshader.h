#ifndef __USESHADER_H__
#define __USESHADER_H__

#include <stdbool.h>
#include <stdint.h>
#include "renderer/renderer.h"

struct s_shader_reset_uniform {
	enum{UNIFORM_NUMBER, UNIFORM_VEC2, UNIFORM_VEC3, UNIFORM_VEC4,
		UNIFORM_TEXTURE} kind;
	GLint p;
	union {
		GLfloat number;
		GLfloat vec2[2];
		GLfloat vec3[3];
		GLfloat vec4[4];
		int texture_unit;
	} data;
	struct s_shader_reset_uniform *next;
};
typedef struct s_shader_reset_uniform shader_reset_uniform;

struct s_legacy_shader_attachment;
struct te4_renderer_legacy_shader_program;
struct te4_renderer_legacy_shader_draw_scope;

typedef struct {
	bool clone;
	GLuint shader;
	GLint p_tick, p_color, p_mapcoord, p_texsize, p_texcoord;
	struct s_shader_reset_uniform *reset_uniforms;
	struct s_legacy_shader_attachment *renderer_attachments;
	struct te4_renderer_legacy_shader_program *renderer_companion;
	bool non_gl_unsupported_logged;
} shader_type;

/* Compatibility-frontend scope token. Native program identity never crosses
 * into Renderer Core; it is kept here only to restore the existing OpenGL
 * fallback while the logical state restores an opaque ShaderProgram handle. */
typedef struct s_shader_draw_scope {
	te4_renderer_status status;
	unsigned int previous_native_program;
	unsigned int previous_shader_mode;
	uint64_t previous_shader_program;
	struct te4_renderer_legacy_shader_draw_scope *renderer_scope;
	struct s_shader_draw_scope *previous_scope;
	bool active;
} shader_draw_scope;

/* Producer-level save/restore token.  Unlike shader_draw_scope it never
 * becomes the active draw-local payload and therefore may safely surround
 * Lua callbacks after each inner draw scope has been closed. */
typedef struct s_shader_selection_scope {
	unsigned int previous_native_program;
	unsigned int previous_shader_mode;
	uint64_t previous_shader_program;
	shader_type *previous_manual_program;
	int previous_manual_registry_ref;
	struct s_shader_draw_scope *previous_draw_scope;
	struct s_shader_selection_scope *previous_scope;
	bool active;
} shader_selection_scope;

extern bool shaders_active;
extern void useShader(shader_type *p, int x, int y, int w, int h, float tx, float ty, float tw, float th, float r, float g, float b, float a);
extern void useShaderDrawLocal(shader_draw_scope *scope, shader_type *p,
	int x, int y, int w, int h, float tx, float ty, float tw, float th,
	float r, float g, float b, float a);
extern void useShaderDrawLocalCurrentOnly(shader_draw_scope *scope,
	shader_type *p);
extern void endShaderDrawLocal(shader_draw_scope *scope);
extern void beginShaderSelectionScope(struct lua_State *L,
	shader_selection_scope *scope);
extern void endShaderSelectionScope(struct lua_State *L,
	shader_selection_scope *scope);

#endif
