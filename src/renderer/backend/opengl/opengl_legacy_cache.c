/*
 * Transitional storage for the existing tgl.h compatibility cache.
 * Keeping these OpenGL objects inside the OpenGL backend prevents new
 * Renderer Core code from acquiring native GL types while legacy producers
 * are migrated one vertical slice at a time.
 */
#ifndef TE4_RENDERER_HAS_NATIVE_GL
#ifdef __ANDROID__
#define TE4_RENDERER_HAS_NATIVE_GL 0
#else
#define TE4_RENDERER_HAS_NATIVE_GL 1
#endif
#endif

#if TE4_RENDERER_HAS_NATIVE_GL
#include "glew.h"
#else
#include "renderer/backend/opengl/gl_noop_stub.h"
#endif
#include "tgl.h"
#include "renderer/compat/legacy_shader_driver.h"

float gl_c_r = 1.0f;
float gl_c_g = 1.0f;
float gl_c_b = 1.0f;
float gl_c_a = 1.0f;
float gl_c_cr = 0.0f;
float gl_c_cg = 0.0f;
float gl_c_cb = 0.0f;
float gl_c_ca = 1.0f;
GLuint gl_c_texture = 0;
GLenum gl_c_texture_unit = GL_TEXTURE0;
GLuint gl_c_fbo = 0;
GLuint gl_c_shader = 0;
int nb_draws = 0;
int gl_c_vertices_nb = 0;
int gl_c_texcoords_nb = 0;
int gl_c_colors_nb = 0;
GLfloat *gl_c_vertices_ptr = NULL;
GLfloat *gl_c_texcoords_ptr = NULL;
GLfloat *gl_c_colors_ptr = NULL;

void te4_renderer_opengl_legacy_cache_reset(void)
{
	gl_c_texture = 0;
	gl_c_texture_unit = GL_TEXTURE0;
	gl_c_fbo = 0;
	gl_c_shader = 0;
	gl_c_vertices_nb = 0;
	gl_c_texcoords_nb = 0;
	gl_c_colors_nb = 0;
	gl_c_vertices_ptr = NULL;
	gl_c_texcoords_ptr = NULL;
	gl_c_colors_ptr = NULL;
}

te4_renderer_bool te4_renderer_legacy_shader_driver_value_type(
	uint32_t native_type_token,
	te4_renderer_shader_value_type *out_type)
{
	if (!out_type) return TE4_RENDERER_FALSE;
	switch ((GLenum)native_type_token) {
	case GL_FLOAT:
		*out_type = TE4_RENDERER_SHADER_VALUE_FLOAT;
		return TE4_RENDERER_TRUE;
	case GL_FLOAT_VEC2:
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC2;
		return TE4_RENDERER_TRUE;
	case GL_FLOAT_VEC3:
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC3;
		return TE4_RENDERER_TRUE;
	case GL_FLOAT_VEC4:
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC4;
		return TE4_RENDERER_TRUE;
	case GL_FLOAT_MAT3:
		*out_type = TE4_RENDERER_SHADER_VALUE_MAT3;
		return TE4_RENDERER_TRUE;
	case GL_FLOAT_MAT4:
		*out_type = TE4_RENDERER_SHADER_VALUE_MAT4;
		return TE4_RENDERER_TRUE;
	case GL_SAMPLER_2D:
		*out_type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
		return TE4_RENDERER_TRUE;
	case GL_SAMPLER_3D:
		*out_type = TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
		return TE4_RENDERER_TRUE;
	default:
		return TE4_RENDERER_FALSE;
	}
}

int te4_renderer_legacy_shader_driver_active_uniform_name_capacity(
	uint32_t native_program_token)
{
	GLint capacity = 0;

	glGetObjectParameterivARB((GLhandleARB)native_program_token,
		GL_OBJECT_ACTIVE_UNIFORM_MAX_LENGTH_ARB, &capacity);
	return capacity;
}

int te4_renderer_legacy_shader_driver_uniform_location(
	uint32_t native_program_token,
	const char *logical_name)
{
	if (!logical_name) return -1;
	return glGetUniformLocationARB((GLhandleARB)native_program_token,
		logical_name);
}

void te4_renderer_legacy_shader_driver_set_sampler_unit(
	int native_location_token,
	int logical_texture_unit)
{
	GLint unit = (GLint)logical_texture_unit;

	glUniform1ivARB((GLint)native_location_token, 1, &unit);
}
