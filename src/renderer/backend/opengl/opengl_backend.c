#include "renderer/backend/opengl/opengl_backend.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

#include <limits.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tSDL.h"
#include "glew.h"
#include "tgl.h"

/* Bypass legacy pointer caches inside the backend's isolated draw scope. */
#undef glVertexPointer
#undef glColorPointer
#undef glTexCoordPointer

typedef struct te4_renderer_opengl_pipeline {
	te4_renderer_handle handle;
	te4_renderer_pipeline_key key;
} te4_renderer_opengl_pipeline;

typedef struct te4_renderer_opengl_texture {
	te4_renderer_handle handle;
	te4_renderer_texture_desc desc;
	GLenum target;
	GLuint name;
} te4_renderer_opengl_texture;

typedef struct te4_renderer_opengl_render_target {
	te4_renderer_handle handle;
	te4_renderer_render_target_info info;
	GLuint framebuffer;
} te4_renderer_opengl_render_target;

typedef struct te4_renderer_opengl_shader_uniform {
	GLint location;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_shader_stage_mask stages;
} te4_renderer_opengl_shader_uniform;

typedef struct te4_renderer_opengl_shader_program {
	te4_renderer_handle handle;
	GLhandleARB name;
	uint64_t artifact_identity;
	te4_renderer_opengl_shader_uniform *uniforms;
	size_t uniform_count;
	GLint legacy_fragcoord_extent_location;
	GLint legacy_fragcoord_offscreen_location;
} te4_renderer_opengl_shader_program;

typedef struct te4_renderer_opengl_state {
	SDL_Window *window;
	te4_renderer_bool present;
	te4_renderer_opengl_pipeline *pipelines;
	size_t pipeline_count;
	size_t pipeline_capacity;
	te4_renderer_opengl_texture *textures;
	size_t texture_count;
	size_t texture_capacity;
	te4_renderer_opengl_render_target *render_targets;
	size_t render_target_count;
	size_t render_target_capacity;
	te4_renderer_opengl_shader_program *shader_programs;
	size_t shader_program_count;
	size_t shader_program_capacity;
	te4_renderer_bool explicit_pass_active;
	te4_renderer_handle active_pass_target;
	te4_renderer_pass_desc active_pass;
	GLint previous_pass_framebuffer;
	GLint max_texture_units;
	GLint max_texture_size;
	GLint max_3d_texture_size;
	te4_renderer_target_signature window_target_signature;
	te4_renderer_extent_2d last_window_target_extent;
	uint64_t window_target_generation;
	uint64_t active_submission_serial;
	uint64_t completed_submission_serial;
} te4_renderer_opengl_state;

static te4_renderer_bool te4_renderer_opengl_target_signature_equal(
	const te4_renderer_target_signature *left,
	const te4_renderer_target_signature *right)
{
	return left && right &&
		left->color_format == right->color_format &&
		left->has_depth == right->has_depth &&
		left->depth_format == right->depth_format &&
		left->sample_count == right->sample_count;
}

static te4_renderer_opengl_texture *te4_renderer_opengl_find_texture(
	te4_renderer_opengl_state *state,
	te4_renderer_handle handle)
{
	size_t index;

	for (index = 0; index < state->texture_count; ++index) {
		if (te4_renderer_handle_equal(state->textures[index].handle,
			handle))
			return &state->textures[index];
	}
	return NULL;
}

static te4_renderer_opengl_pipeline *te4_renderer_opengl_find_pipeline(
	te4_renderer_opengl_state *state,
	te4_renderer_handle handle)
{
	size_t index;

	for (index = 0; index < state->pipeline_count; ++index) {
		if (te4_renderer_handle_equal(state->pipelines[index].handle,
			handle))
			return &state->pipelines[index];
	}
	return NULL;
}

static te4_renderer_opengl_render_target *
te4_renderer_opengl_find_render_target(
	te4_renderer_opengl_state *state,
	te4_renderer_handle handle)
{
	size_t index;

	for (index = 0; index < state->render_target_count; ++index) {
		if (te4_renderer_handle_equal(state->render_targets[index].handle,
			handle))
			return &state->render_targets[index];
	}
	return NULL;
}

static te4_renderer_opengl_shader_program *
te4_renderer_opengl_find_shader_program(
	te4_renderer_opengl_state *state,
	te4_renderer_handle handle)
{
	size_t index;

	for (index = 0; index < state->shader_program_count; ++index) {
		if (te4_renderer_handle_equal(
			state->shader_programs[index].handle, handle))
			return &state->shader_programs[index];
	}
	return NULL;
}

static void te4_renderer_opengl_delete_shader_program(
	te4_renderer_opengl_shader_program *program)
{
	if (!program) return;
	if (program->name) glDeleteObjectARB(program->name);
	free(program->uniforms);
	memset(program, 0, sizeof(*program));
}

static te4_renderer_status te4_renderer_opengl_reserve_pipelines(
	te4_renderer_opengl_state *state,
	size_t required)
{
	te4_renderer_opengl_pipeline *pipelines;
	size_t capacity;

	if (required <= state->pipeline_capacity) return TE4_RENDERER_OK;
	capacity = state->pipeline_capacity ? state->pipeline_capacity : 8;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > SIZE_MAX / sizeof(*pipelines))
		return TE4_RENDERER_OUT_OF_MEMORY;
	pipelines = (te4_renderer_opengl_pipeline *)realloc(state->pipelines,
		capacity * sizeof(*pipelines));
	if (!pipelines) return TE4_RENDERER_OUT_OF_MEMORY;
	state->pipelines = pipelines;
	state->pipeline_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_reserve_textures(
	te4_renderer_opengl_state *state,
	size_t required)
{
	te4_renderer_opengl_texture *textures;
	size_t capacity;

	if (required <= state->texture_capacity) return TE4_RENDERER_OK;
	capacity = state->texture_capacity ? state->texture_capacity : 8;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > SIZE_MAX / sizeof(*textures))
		return TE4_RENDERER_OUT_OF_MEMORY;
	textures = (te4_renderer_opengl_texture *)realloc(state->textures,
		capacity * sizeof(*textures));
	if (!textures) return TE4_RENDERER_OUT_OF_MEMORY;
	state->textures = textures;
	state->texture_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_reserve_render_targets(
	te4_renderer_opengl_state *state,
	size_t required)
{
	te4_renderer_opengl_render_target *targets;
	size_t capacity;

	if (required <= state->render_target_capacity) return TE4_RENDERER_OK;
	capacity = state->render_target_capacity ?
		state->render_target_capacity : 8;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > SIZE_MAX / sizeof(*targets))
		return TE4_RENDERER_OUT_OF_MEMORY;
	targets = (te4_renderer_opengl_render_target *)realloc(
		state->render_targets, capacity * sizeof(*targets));
	if (!targets) return TE4_RENDERER_OUT_OF_MEMORY;
	state->render_targets = targets;
	state->render_target_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_reserve_shader_programs(
	te4_renderer_opengl_state *state,
	size_t required)
{
	te4_renderer_opengl_shader_program *programs;
	size_t capacity;

	if (required <= state->shader_program_capacity)
		return TE4_RENDERER_OK;
	capacity = state->shader_program_capacity ?
		state->shader_program_capacity : 8;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > SIZE_MAX / sizeof(*programs))
		return TE4_RENDERER_OUT_OF_MEMORY;
	programs = (te4_renderer_opengl_shader_program *)realloc(
		state->shader_programs, capacity * sizeof(*programs));
	if (!programs) return TE4_RENDERER_OUT_OF_MEMORY;
	state->shader_programs = programs;
	state->shader_program_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_opengl_has_framebuffer_support(void)
{
	return (GLEW_EXT_framebuffer_object || GLEW_ARB_framebuffer_object) ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static void te4_renderer_opengl_get_framebuffer(GLint *out_framebuffer)
{
	if (GLEW_EXT_framebuffer_object)
		glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT, out_framebuffer);
	else
		glGetIntegerv(GL_FRAMEBUFFER_BINDING, out_framebuffer);
}

static void te4_renderer_opengl_bind_framebuffer(GLuint framebuffer)
{
	if (GLEW_EXT_framebuffer_object)
		glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, framebuffer);
	else
		glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
	gl_c_fbo = framebuffer;
}

static void te4_renderer_opengl_generate_framebuffer(GLuint *framebuffer)
{
	if (GLEW_EXT_framebuffer_object)
		glGenFramebuffersEXT(1, framebuffer);
	else
		glGenFramebuffers(1, framebuffer);
}

static void te4_renderer_opengl_delete_framebuffer(GLuint framebuffer)
{
	if (framebuffer == 0) return;
	if (GLEW_EXT_framebuffer_object)
		glDeleteFramebuffersEXT(1, &framebuffer);
	else
		glDeleteFramebuffers(1, &framebuffer);
}

static void te4_renderer_opengl_attach_color_texture(GLuint texture)
{
	if (GLEW_EXT_framebuffer_object)
		glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT,
			GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, texture, 0);
	else
		glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
			GL_TEXTURE_2D, texture, 0);
}

static void te4_renderer_opengl_attach_depth_texture(GLuint texture)
{
	if (GLEW_EXT_framebuffer_object)
		glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT,
			GL_DEPTH_ATTACHMENT_EXT, GL_TEXTURE_2D, texture, 0);
	else
		glFramebufferTexture2D(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT,
			GL_TEXTURE_2D, texture, 0);
}

static te4_renderer_bool te4_renderer_opengl_depth_format(
	te4_renderer_format format,
	GLint *out_internal_format,
	GLenum *out_type)
{
	switch (format) {
	case TE4_RENDERER_FORMAT_DEPTH16_UNORM:
		*out_internal_format = GL_DEPTH_COMPONENT16;
		*out_type = GL_UNSIGNED_SHORT;
		return TE4_RENDERER_TRUE;
	case TE4_RENDERER_FORMAT_DEPTH24_UNORM:
		*out_internal_format = GL_DEPTH_COMPONENT24;
		*out_type = GL_UNSIGNED_INT;
		return TE4_RENDERER_TRUE;
	case TE4_RENDERER_FORMAT_DEPTH32_FLOAT:
		if (!GLEW_ARB_depth_buffer_float && !GLEW_VERSION_3_0)
			return TE4_RENDERER_FALSE;
		*out_internal_format = GL_DEPTH_COMPONENT32F;
		*out_type = GL_FLOAT;
		return TE4_RENDERER_TRUE;
	default:
		return TE4_RENDERER_FALSE;
	}
}

static te4_renderer_bool te4_renderer_opengl_framebuffer_is_complete(void)
{
	GLenum status;

	if (GLEW_EXT_framebuffer_object)
		status = glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT);
	else
		status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
	return status == (GLEW_EXT_framebuffer_object ?
		GL_FRAMEBUFFER_COMPLETE_EXT : GL_FRAMEBUFFER_COMPLETE);
}

static te4_renderer_status te4_renderer_opengl_create(
	const te4_renderer_context_desc *desc,
	void *user_data,
	void **out_backend_state,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state;
	GLint red_bits = 0;
	GLint green_bits = 0;
	GLint blue_bits = 0;
	GLint depth_bits = 0;
	GLint samples = 0;
	(void)desc;

	if (!user_data || !out_backend_state) {
		te4_renderer_error_set(error,
			"OpenGL backend requires an existing SDL window");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	*out_backend_state = NULL;
	state = (te4_renderer_opengl_state *)calloc(1, sizeof(*state));
	if (!state) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL backend state");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	state->window = (SDL_Window *)user_data;
	glGetIntegerv(GL_MAX_TEXTURE_UNITS, &state->max_texture_units);
	if (state->max_texture_units < 1) state->max_texture_units = 1;
	glGetIntegerv(GL_MAX_TEXTURE_SIZE, &state->max_texture_size);
	glGetIntegerv(GL_MAX_3D_TEXTURE_SIZE, &state->max_3d_texture_size);
	glGetIntegerv(GL_RED_BITS, &red_bits);
	glGetIntegerv(GL_GREEN_BITS, &green_bits);
	glGetIntegerv(GL_BLUE_BITS, &blue_bits);
	glGetIntegerv(GL_DEPTH_BITS, &depth_bits);
	glGetIntegerv(GL_SAMPLES, &samples);
	if (red_bits < 8 || green_bits < 8 || blue_bits < 8) {
		te4_renderer_error_set(error,
			"OpenGL window target requires at least 8-bit RGB channels");
		free(state);
		return TE4_RENDERER_UNSUPPORTED;
	}
	state->window_target_signature.color_format =
		TE4_RENDERER_FORMAT_RGBA8_UNORM;
	state->window_target_signature.has_depth = depth_bits > 0 ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
	if (depth_bits > 0) {
		state->window_target_signature.depth_format = depth_bits <= 16 ?
			TE4_RENDERER_FORMAT_DEPTH16_UNORM :
			(depth_bits <= 24 ? TE4_RENDERER_FORMAT_DEPTH24_UNORM :
				TE4_RENDERER_FORMAT_DEPTH32_FLOAT);
	}
	state->window_target_signature.sample_count = samples > 1 ?
		(uint32_t)samples : 1u;
	*out_backend_state = state;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_window_target_extent(
	void *backend_state,
	uint32_t *out_width,
	uint32_t *out_height,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	int width = 0;
	int height = 0;

	if (out_width) *out_width = 0;
	if (out_height) *out_height = 0;
	if (!state || !state->window || !out_width || !out_height) {
		te4_renderer_error_set(error,
			"OpenGL window target extent outputs are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	SDL_GetWindowSizeInPixels(state->window, &width, &height);
	if (width <= 0 || height <= 0) {
		te4_renderer_error_set(error,
			"OpenGL window drawable has an empty extent");
		return TE4_RENDERER_INVALID_STATE;
	}
	*out_width = (uint32_t)width;
	*out_height = (uint32_t)height;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_window_target_snapshot(
	void *backend_state,
	te4_renderer_window_target_snapshot *out_snapshot,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_extent_2d extent;
	te4_renderer_status status;

	if (out_snapshot) memset(out_snapshot, 0, sizeof(*out_snapshot));
	if (!state || !out_snapshot) {
		te4_renderer_error_set(error,
			"OpenGL window target snapshot output is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	status = te4_renderer_opengl_window_target_extent(state,
		&extent.width, &extent.height, error);
	if (status != TE4_RENDERER_OK) return status;
	if (state->window_target_generation == 0u ||
		extent.width != state->last_window_target_extent.width ||
		extent.height != state->last_window_target_extent.height) {
		if (state->window_target_generation == UINT64_MAX) {
			te4_renderer_error_set(error,
				"OpenGL window target generation space is exhausted");
			return TE4_RENDERER_UNSUPPORTED;
		}
		++state->window_target_generation;
		state->last_window_target_extent = extent;
	}
	out_snapshot->extent = extent;
	out_snapshot->signature = state->window_target_signature;
	out_snapshot->generation = state->window_target_generation;
	return TE4_RENDERER_OK;
}

static void te4_renderer_opengl_copy_info(char *destination,
	const char *source)
{
	size_t length;

	if (!destination) return;
	if (!source || source[0] == '\0') source = "unknown";
	length = strlen(source);
	if (length >= TE4_RENDERER_BACKEND_INFO_CAPACITY)
		length = TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u;
	memcpy(destination, source, length);
	destination[length] = '\0';
}

static te4_renderer_status te4_renderer_opengl_query_info(
	void *backend_state,
	te4_renderer_backend_info *out_info,
	te4_renderer_error *error)
{
	const char *version;

	if (!backend_state || !out_info) {
		te4_renderer_error_set(error,
			"OpenGL backend info output is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	memset(out_info, 0, sizeof(*out_info));
	version = (const char *)glGetString(GL_VERSION);
	te4_renderer_opengl_copy_info(out_info->api, "OpenGL");
	te4_renderer_opengl_copy_info(out_info->api_version, version);
	te4_renderer_opengl_copy_info(out_info->vendor,
		(const char *)glGetString(GL_VENDOR));
	te4_renderer_opengl_copy_info(out_info->device,
		(const char *)glGetString(GL_RENDERER));
	te4_renderer_opengl_copy_info(out_info->driver, version);
	return TE4_RENDERER_OK;
}

static void te4_renderer_opengl_destroy(void *backend_state)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	if (!state) return;
	if (state->explicit_pass_active) {
		if (te4_renderer_opengl_has_framebuffer_support())
			te4_renderer_opengl_bind_framebuffer(
				(GLuint)state->previous_pass_framebuffer);
		glPopAttrib();
		state->explicit_pass_active = TE4_RENDERER_FALSE;
	}
	while (state->render_target_count != 0) {
		--state->render_target_count;
		te4_renderer_opengl_delete_framebuffer(
			state->render_targets[state->render_target_count].framebuffer);
	}
	while (state->texture_count != 0) {
		--state->texture_count;
		glDeleteTextures(1, &state->textures[state->texture_count].name);
	}
	while (state->shader_program_count != 0) {
		--state->shader_program_count;
		te4_renderer_opengl_delete_shader_program(
			&state->shader_programs[state->shader_program_count]);
	}
	free(state->render_targets);
	free(state->textures);
	free(state->pipelines);
	free(state->shader_programs);
	free(state);
}

static te4_renderer_status te4_renderer_opengl_begin_frame(
	void *backend_state,
	const te4_renderer_backend_frame_desc *frame,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_window_target_snapshot current;
	te4_renderer_status status;

	if (!state || !frame) {
		te4_renderer_error_set(error,
			"OpenGL begin_frame requires backend state and a descriptor");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL cannot begin a frame with an active render pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_opengl_window_target_snapshot(state, &current,
		error);
	if (status != TE4_RENDERER_OK) return status;
	if (current.generation != frame->window_target.generation ||
		current.extent.width != frame->window_target.extent.width ||
		current.extent.height != frame->window_target.extent.height ||
		!te4_renderer_opengl_target_signature_equal(&current.signature,
			&frame->window_target.signature)) {
		te4_renderer_error_set(error,
			"OpenGL window target changed before frame begin");
		return TE4_RENDERER_TARGET_CHANGED;
	}
	state->present = frame->present;
	state->active_submission_serial = frame->submission_serial;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_abort_frame(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;

	if (!state) {
		te4_renderer_error_set(error,
			"OpenGL abort_frame requires backend state");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL cannot abort a frame with an active render pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	state->present = TE4_RENDERER_FALSE;
	state->active_submission_serial = 0u;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_clear(
	void *backend_state,
	const te4_renderer_clear_desc *clear,
	te4_renderer_error *error)
{
	GLbitfield mask = 0;
	(void)backend_state;
	(void)error;

	if (clear->clear_color) {
		glClearColor(clear->color.r, clear->color.g,
			clear->color.b, clear->color.a);
		/* Keep the transitional tgl compatibility cache coherent. */
		gl_c_cr = clear->color.r;
		gl_c_cg = clear->color.g;
		gl_c_cb = clear->color.b;
		gl_c_ca = clear->color.a;
		mask |= GL_COLOR_BUFFER_BIT;
	}
	if (clear->clear_depth) {
		glClearDepth(clear->depth);
		mask |= GL_DEPTH_BUFFER_BIT;
	}
	if (mask) glClear(mask);
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_create_texture(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_texture_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_texture *texture;
	te4_renderer_status status;
	GLint previous_active_texture;
	GLenum target;
	GLint dimension_limit;
	GLint internal_format = GL_RGBA8;
	GLenum pixel_type = GL_UNSIGNED_BYTE;
	te4_renderer_bool is_depth;
	GLuint name = 0;

	if (!desc || te4_renderer_handle_is_null(handle) ||
		te4_renderer_texture_desc_validate(desc) != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"OpenGL texture requires a supported descriptor and handle");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	is_depth = te4_renderer_format_is_depth(desc->format);
	if (is_depth && !te4_renderer_opengl_depth_format(desc->format,
		&internal_format, &pixel_type)) {
		te4_renderer_error_set(error,
			"OpenGL depth texture format is unsupported by this context");
		return TE4_RENDERER_UNSUPPORTED;
	}
	target = desc->dimension == TE4_RENDERER_TEXTURE_3D ?
		GL_TEXTURE_3D : GL_TEXTURE_2D;
	dimension_limit = desc->dimension == TE4_RENDERER_TEXTURE_3D ?
		state->max_3d_texture_size : state->max_texture_size;
	if (desc->width > INT_MAX || desc->height > INT_MAX ||
		desc->depth > INT_MAX || dimension_limit < 1 ||
		desc->width > (uint32_t)dimension_limit ||
		desc->height > (uint32_t)dimension_limit ||
		(desc->dimension == TE4_RENDERER_TEXTURE_3D &&
			desc->depth > (uint32_t)dimension_limit)) {
		te4_renderer_error_set(error,
			"OpenGL texture dimensions exceed GL integer limits");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_opengl_find_texture(state, handle)) {
		te4_renderer_error_set(error,
			"OpenGL texture handle is already registered");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_opengl_reserve_textures(state,
		state->texture_count + 1);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL texture record");
		return status;
	}

	glGenTextures(1, &name);
	if (name == 0) {
		te4_renderer_error_set(error,
			"OpenGL failed to allocate a texture name");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	glGetIntegerv(GL_ACTIVE_TEXTURE, &previous_active_texture);
	glPushAttrib(GL_ENABLE_BIT | GL_TEXTURE_BIT);
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(target, name);
	if (is_depth) {
		glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
		glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
		glTexParameteri(target, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
		glTexParameteri(target, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
		glTexImage2D(target, 0, internal_format, (GLsizei)desc->width,
			(GLsizei)desc->height, 0, GL_DEPTH_COMPONENT, pixel_type, NULL);
	} else {
		glTexParameteri(target, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		glTexParameteri(target, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
		glTexParameteri(target, GL_TEXTURE_WRAP_S, GL_REPEAT);
		glTexParameteri(target, GL_TEXTURE_WRAP_T, GL_REPEAT);
		if (target == GL_TEXTURE_3D) {
			glTexParameteri(target, GL_TEXTURE_WRAP_R, GL_REPEAT);
			glTexImage3D(target, 0, GL_RGBA8, (GLsizei)desc->width,
				(GLsizei)desc->height, (GLsizei)desc->depth, 0, GL_RGBA,
				GL_UNSIGNED_BYTE, NULL);
		} else {
			glTexImage2D(target, 0, GL_RGBA8, (GLsizei)desc->width,
				(GLsizei)desc->height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
		}
	}
	glPopAttrib();
	glActiveTexture((GLenum)previous_active_texture);

	texture = &state->textures[state->texture_count++];
	texture->handle = handle;
	texture->desc = *desc;
	texture->target = target;
	texture->name = name;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_opengl_size_overflows(
	size_t count, size_t element_size)
{
	return element_size != 0 && count > SIZE_MAX / element_size;
}

static te4_renderer_status te4_renderer_opengl_upload_texture(
	void *backend_state,
	const te4_renderer_texture_upload_desc *upload,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_texture *texture;
	const uint8_t *source;
	uint8_t *converted = NULL;
	size_t tight_row;
	size_t tight_slice;
	size_t tight_size;
	uint32_t slice;
	uint32_t row;
	uint32_t column;
	GLint previous_active_texture;

	if (!upload || !upload->pixels || upload->region.width == 0 ||
		upload->region.height == 0 || upload->region.depth == 0 ||
		(upload->source_format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
		upload->source_format != TE4_RENDERER_PIXEL_BGRA8_UNORM)) {
		te4_renderer_error_set(error,
			"OpenGL texture upload descriptor is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	texture = te4_renderer_opengl_find_texture(state, upload->texture);
	if (!texture) {
		te4_renderer_error_set(error,
			"OpenGL upload references an unknown texture");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (te4_renderer_format_is_depth(texture->desc.format)) {
		te4_renderer_error_set(error,
			"OpenGL upload does not support depth-target textures");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (upload->region.width > INT_MAX ||
		upload->region.height > INT_MAX || upload->region.depth > INT_MAX ||
		upload->region.x > INT_MAX || upload->region.y > INT_MAX ||
		upload->region.z > INT_MAX) {
		te4_renderer_error_set(error,
			"OpenGL texture upload region exceeds GL integer limits");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_opengl_size_overflows(upload->region.width, 4u)) {
		te4_renderer_error_set(error,
			"OpenGL upload staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	tight_row = (size_t)upload->region.width * 4u;
	if ((size_t)upload->region.height > SIZE_MAX / tight_row) {
		te4_renderer_error_set(error,
			"OpenGL upload staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	tight_slice = tight_row * (size_t)upload->region.height;
	if ((size_t)upload->region.depth > SIZE_MAX / tight_slice) {
		te4_renderer_error_set(error,
			"OpenGL upload staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	tight_size = tight_slice * (size_t)upload->region.depth;
	source = (const uint8_t *)upload->pixels;
	if (upload->source_format == TE4_RENDERER_PIXEL_BGRA8_UNORM ||
		upload->row_pitch != tight_row ||
		(upload->region.depth > 1 && upload->slice_pitch != tight_slice)) {
		converted = (uint8_t *)malloc(tight_size);
		if (!converted) {
			te4_renderer_error_set(error,
				"unable to allocate OpenGL upload conversion staging");
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		for (slice = 0; slice < upload->region.depth; ++slice) {
			for (row = 0; row < upload->region.height; ++row) {
				const uint8_t *source_row = source +
					(size_t)slice * upload->slice_pitch +
					(size_t)row * upload->row_pitch;
				uint8_t *destination_row = converted +
					(size_t)slice * tight_slice +
					(size_t)row * tight_row;
				if (upload->source_format ==
					TE4_RENDERER_PIXEL_RGBA8_UNORM) {
					memcpy(destination_row, source_row, tight_row);
					continue;
				}
				for (column = 0; column < upload->region.width; ++column) {
					destination_row[column * 4u + 0u] =
						source_row[column * 4u + 2u];
					destination_row[column * 4u + 1u] =
						source_row[column * 4u + 1u];
					destination_row[column * 4u + 2u] =
						source_row[column * 4u + 0u];
					destination_row[column * 4u + 3u] =
						source_row[column * 4u + 3u];
				}
			}
		}
		source = converted;
	}

	glGetIntegerv(GL_ACTIVE_TEXTURE, &previous_active_texture);
	glPushAttrib(GL_ENABLE_BIT | GL_TEXTURE_BIT);
	glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(texture->target, texture->name);
	glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
	glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
	if (texture->target == GL_TEXTURE_3D) {
		glTexSubImage3D(texture->target, 0, (GLint)upload->region.x,
			(GLint)upload->region.y, (GLint)upload->region.z,
			(GLsizei)upload->region.width, (GLsizei)upload->region.height,
			(GLsizei)upload->region.depth, GL_RGBA, GL_UNSIGNED_BYTE,
			source);
	} else {
		glTexSubImage2D(texture->target, 0, (GLint)upload->region.x,
			(GLint)upload->region.y, (GLsizei)upload->region.width,
			(GLsizei)upload->region.height, GL_RGBA, GL_UNSIGNED_BYTE,
			source);
	}
	glPopClientAttrib();
	glPopAttrib();
	glActiveTexture((GLenum)previous_active_texture);
	free(converted);
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_readback_texture(
	void *backend_state,
	const te4_renderer_texture_readback_desc *readback,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_texture *texture;
	uint8_t *full_pixels;
	uint8_t *destination = readback ? (uint8_t *)readback->pixels : NULL;
	size_t required_bytes;
	size_t full_row_pitch;
	size_t full_slice_pitch;
	size_t full_byte_count;
	uint32_t slice;
	uint32_t row;
	uint32_t column;
	GLint previous_active_texture;

	if (!readback) {
		te4_renderer_error_set(error,
			"OpenGL texture readback descriptor is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	texture = te4_renderer_opengl_find_texture(state, readback->texture);
	if (!texture) {
		te4_renderer_error_set(error,
			"OpenGL readback references an unknown texture");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (te4_renderer_texture_readback_validate(&texture->desc, readback,
			&required_bytes) != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"OpenGL texture readback descriptor is invalid");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_opengl_size_overflows(texture->desc.width, 4u)) {
		te4_renderer_error_set(error,
			"OpenGL texture readback staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	full_row_pitch = (size_t)texture->desc.width * 4u;
	if ((size_t)texture->desc.height > SIZE_MAX / full_row_pitch) {
		te4_renderer_error_set(error,
			"OpenGL texture readback staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	full_slice_pitch = full_row_pitch * (size_t)texture->desc.height;
	if ((size_t)texture->desc.depth > SIZE_MAX / full_slice_pitch) {
		te4_renderer_error_set(error,
			"OpenGL texture readback staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	full_byte_count = full_slice_pitch * (size_t)texture->desc.depth;
	full_pixels = (uint8_t *)malloc(full_byte_count);
	if (!full_pixels) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL texture readback staging");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}

	glGetIntegerv(GL_ACTIVE_TEXTURE, &previous_active_texture);
	glPushAttrib(GL_ENABLE_BIT | GL_TEXTURE_BIT);
	glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
	glActiveTexture(GL_TEXTURE0);
	glBindTexture(texture->target, texture->name);
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glPixelStorei(GL_PACK_ROW_LENGTH, 0);
	glGetTexImage(texture->target, 0, GL_RGBA, GL_UNSIGNED_BYTE,
		full_pixels);
	glPopClientAttrib();
	glPopAttrib();
	glActiveTexture((GLenum)previous_active_texture);

	for (slice = 0; slice < readback->region.depth; ++slice) {
		for (row = 0; row < readback->region.height; ++row) {
			const uint8_t *source_row = full_pixels +
				(size_t)(readback->region.z + slice) * full_slice_pitch +
				(size_t)(readback->region.y + row) * full_row_pitch +
				(size_t)readback->region.x * 4u;
			uint8_t *destination_row = destination +
				(size_t)slice * readback->slice_pitch +
				(size_t)row * readback->row_pitch;
			if (readback->destination_format ==
				TE4_RENDERER_PIXEL_RGBA8_UNORM) {
				memcpy(destination_row, source_row,
					(size_t)readback->region.width * 4u);
				continue;
			}
			for (column = 0; column < readback->region.width; ++column) {
				destination_row[column * 4u + 0u] =
					source_row[column * 4u + 2u];
				destination_row[column * 4u + 1u] =
					source_row[column * 4u + 1u];
				destination_row[column * 4u + 2u] =
					source_row[column * 4u + 0u];
				destination_row[column * 4u + 3u] =
					source_row[column * 4u + 3u];
			}
		}
	}
	(void)required_bytes;
	free(full_pixels);
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_readback_window(
	void *backend_state,
	const te4_renderer_window_readback_desc *readback,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	uint8_t *temporary;
	uint8_t *destination;
	size_t required_bytes;
	size_t tight_row;
	size_t tight_size;
	uint32_t current_width;
	uint32_t current_height;
	uint32_t row;
	uint32_t column;
	GLint previous_framebuffer = 0;
	GLint previous_read_buffer = 0;
	GLenum requested_read_buffer;
	te4_renderer_status status;

	if (!state || !readback) {
		te4_renderer_error_set(error,
			"OpenGL window readback descriptor is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL window readback cannot execute inside a render pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_opengl_window_target_extent(state,
		&current_width, &current_height, error);
	if (status != TE4_RENDERER_OK) return status;
	if (current_width != readback->target_width ||
		current_height != readback->target_height) {
		te4_renderer_error_set(error,
			"OpenGL window drawable resized before readback execution");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_window_readback_validate(readback,
			&required_bytes) != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"OpenGL window readback descriptor is invalid");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	tight_row = (size_t)readback->region.width * 4u;
	if ((size_t)readback->region.height > SIZE_MAX / tight_row) {
		te4_renderer_error_set(error,
			"OpenGL window readback staging size overflows host memory");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	tight_size = tight_row * readback->region.height;
	temporary = (uint8_t *)malloc(tight_size);
	if (!temporary) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL window readback staging");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}

	te4_renderer_opengl_get_framebuffer(&previous_framebuffer);
	te4_renderer_opengl_bind_framebuffer(0);
	glGetIntegerv(GL_READ_BUFFER, &previous_read_buffer);
	requested_read_buffer = readback->source ==
		TE4_RENDERER_WINDOW_READBACK_PRESENTED ? GL_FRONT : GL_BACK;
	glReadBuffer(requested_read_buffer);
	glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glPixelStorei(GL_PACK_ROW_LENGTH, 0);
	glReadPixels((GLint)readback->region.x,
		(GLint)(readback->target_height -
			(readback->region.y + readback->region.height)),
		(GLsizei)readback->region.width,
		(GLsizei)readback->region.height,
		GL_RGBA, GL_UNSIGNED_BYTE, temporary);
	glPopClientAttrib();
	/* GL_READ_BUFFER values are framebuffer-domain specific. Restore the
	 * default framebuffer's selector while it is still bound, then restore the
	 * caller's framebuffer without touching its own read selector. */
	glReadBuffer((GLenum)previous_read_buffer);
	te4_renderer_opengl_bind_framebuffer((GLuint)previous_framebuffer);

	destination = (uint8_t *)readback->pixels;
	for (row = 0; row < readback->region.height; ++row) {
		const uint8_t *source_row = temporary +
			(size_t)(readback->region.height - 1u - row) * tight_row;
		uint8_t *destination_row = destination +
			(size_t)row * readback->row_pitch;
		if (readback->destination_format ==
			TE4_RENDERER_PIXEL_RGBA8_UNORM) {
			memcpy(destination_row, source_row, tight_row);
			continue;
		}
		for (column = 0; column < readback->region.width; ++column) {
			destination_row[column * 4u + 0u] =
				source_row[column * 4u + 2u];
			destination_row[column * 4u + 1u] =
				source_row[column * 4u + 1u];
			destination_row[column * 4u + 2u] =
				source_row[column * 4u + 0u];
			destination_row[column * 4u + 3u] =
				source_row[column * 4u + 3u];
		}
	}
	(void)required_bytes;
	free(temporary);
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_create_render_target(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_render_target_info *info,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_texture *color_texture;
	te4_renderer_opengl_texture *depth_texture = NULL;
	te4_renderer_opengl_render_target *target;
	te4_renderer_bool has_depth;
	te4_renderer_status status;
	GLint previous_framebuffer = 0;
	GLuint framebuffer = 0;

	if (!state || !info || te4_renderer_handle_is_null(handle) ||
		te4_renderer_handle_is_null(info->attachments.color_texture) ||
		info->extent.width == 0 || info->extent.height == 0 ||
		!te4_renderer_target_signature_validate(&info->signature) ||
		info->signature.sample_count != 1) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget requires a valid single-sample descriptor");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	has_depth = !te4_renderer_handle_is_null(info->attachments.depth_texture);
	if ((info->signature.has_depth != TE4_RENDERER_FALSE) !=
		(has_depth != TE4_RENDERER_FALSE)) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget depth attachment does not match its signature");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (has_depth && te4_renderer_handle_equal(info->attachments.color_texture,
		info->attachments.depth_texture)) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget color and depth attachments must be distinct");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (!te4_renderer_opengl_has_framebuffer_support()) {
		te4_renderer_error_set(error,
			"OpenGL framebuffer objects are unavailable");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_opengl_find_render_target(state, handle)) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget handle is already registered");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	color_texture = te4_renderer_opengl_find_texture(state,
		info->attachments.color_texture);
	if (!color_texture || color_texture->target != GL_TEXTURE_2D ||
		(color_texture->desc.usage &
			TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET) == 0 ||
		color_texture->desc.width != info->extent.width ||
		color_texture->desc.height != info->extent.height ||
		color_texture->desc.format != info->signature.color_format) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget color attachment is unknown or incompatible");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (has_depth) {
		depth_texture = te4_renderer_opengl_find_texture(state,
			info->attachments.depth_texture);
		if (!depth_texture || depth_texture->target != GL_TEXTURE_2D ||
			depth_texture->desc.usage !=
				TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET ||
			depth_texture->desc.width != info->extent.width ||
			depth_texture->desc.height != info->extent.height ||
			depth_texture->desc.format != info->signature.depth_format) {
			te4_renderer_error_set(error,
				"OpenGL RenderTarget depth attachment is unknown or incompatible");
			return TE4_RENDERER_INVALID_HANDLE;
		}
	}
	status = te4_renderer_opengl_reserve_render_targets(state,
		state->render_target_count + 1);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL RenderTarget record");
		return status;
	}

	te4_renderer_opengl_get_framebuffer(&previous_framebuffer);
	te4_renderer_opengl_generate_framebuffer(&framebuffer);
	if (framebuffer == 0) {
		te4_renderer_error_set(error,
			"OpenGL failed to allocate a framebuffer object");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	te4_renderer_opengl_bind_framebuffer(framebuffer);
	te4_renderer_opengl_attach_color_texture(color_texture->name);
	if (depth_texture)
		te4_renderer_opengl_attach_depth_texture(depth_texture->name);
	status = te4_renderer_opengl_framebuffer_is_complete() ?
		TE4_RENDERER_OK : TE4_RENDERER_UNSUPPORTED;
	te4_renderer_opengl_bind_framebuffer((GLuint)previous_framebuffer);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_opengl_delete_framebuffer(framebuffer);
		te4_renderer_error_set(error,
			"OpenGL framebuffer is incomplete for the RenderTarget");
		return TE4_RENDERER_UNSUPPORTED;
	}

	target = &state->render_targets[state->render_target_count++];
	target->handle = handle;
	target->info = *info;
	target->framebuffer = framebuffer;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_create_pipeline(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_pipeline_key *key,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_status status;
	te4_renderer_bool custom_program;

	if (!key || te4_renderer_handle_is_null(handle)) {
		te4_renderer_error_set(error,
			"OpenGL pipeline requires a key and opaque handle");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	custom_program = !te4_renderer_handle_is_null(key->shader_program);
	if ((custom_program &&
		 (key->builtin_program != TE4_RENDERER_BUILTIN_PROGRAM_NONE ||
		  !te4_renderer_opengl_find_shader_program(state,
			key->shader_program))) ||
		(!custom_program &&
		 key->builtin_program !=
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		key->builtin_program !=
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) ||
		key->vertex_layout !=
			TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2 ||
		key->topology != TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST ||
		key->cull_mode != TE4_RENDERER_CULL_NONE) {
		te4_renderer_error_set(error,
			"OpenGL backend does not support this pipeline key yet");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_opengl_find_pipeline(state, handle)) {
		te4_renderer_error_set(error,
			"OpenGL pipeline handle is already registered");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_opengl_reserve_pipelines(state,
		state->pipeline_count + 1);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate OpenGL pipeline record");
		return status;
	}
	state->pipelines[state->pipeline_count].handle = handle;
	state->pipelines[state->pipeline_count].key = *key;
	++state->pipeline_count;
	return TE4_RENDERER_OK;
}

/* A compiler diagnostic alone is recoverable. If the driver also raised
 * an API error, the cause is ambiguous and must terminate the context. */
static te4_renderer_status te4_renderer_opengl_shader_failure(
	unsigned int (GLAPIENTRY *read_error)(void), te4_renderer_error *error)
{
	unsigned int code = read_error();
	if (!code) return TE4_RENDERER_UNSUPPORTED;
	if (error)
		snprintf(error->message, sizeof(error->message),
			"OpenGL API error 0x%x during shader materialization", code);
	return TE4_RENDERER_BACKEND_FAILURE;
}

static void te4_renderer_opengl_set_shader_object_error(
	te4_renderer_error *error,
	const char *operation,
	const char *source_name,
	GLhandleARB object)
{
	char info_log[144];
	GLsizei written = 0;

	memset(info_log, 0, sizeof(info_log));
	glGetInfoLogARB(object, (GLsizei)(sizeof(info_log) - 1u), &written,
		info_log);
	if (written < 0) written = 0;
	if ((size_t)written >= sizeof(info_log))
		written = (GLsizei)sizeof(info_log) - 1;
	info_log[written] = '\0';
	if (!source_name || source_name[0] == '\0') source_name = "shader";
	if (error) {
		if (info_log[0] != '\0')
			snprintf(error->message, sizeof(error->message),
				"OpenGL %s failed for %s: %s", operation,
				source_name, info_log);
		else
			snprintf(error->message, sizeof(error->message),
				"OpenGL %s failed for %s", operation, source_name);
	}
}

/*
 * Renderer offscreen targets are stored with the backend-neutral top-left
 * orientation, so this legacy OpenGL executor flips their geometry before
 * rasterization. Raw GLSL would consequently observe H-y rather than the
 * historical FBO gl_FragCoord value. Programs whose normalized artifact
 * declares the R13b render-target-extent builtin receive this private raw-GL
 * shim until the OpenGL backend consumes normalized executable source. Window
 * draws select the identity branch; offscreen draws select H-y.
 */
static const char te4_renderer_opengl_legacy_fragcoord_prefix[] =
	"uniform vec2 _tome_OpenGLRenderTargetPixelExtent;\n"
	"uniform float _tome_OpenGLOffscreenFragCoord;\n"
	"vec4 _tome_OpenGLLegacyFragCoord(void) {\n"
	"  float _tome_y = mix(gl_FragCoord.y, "
		"_tome_OpenGLRenderTargetPixelExtent.y - gl_FragCoord.y, "
		"_tome_OpenGLOffscreenFragCoord);\n"
	"  return vec4(gl_FragCoord.x, _tome_y, gl_FragCoord.z, "
		"gl_FragCoord.w);\n"
	"}\n"
	"#define gl_FragCoord _tome_OpenGLLegacyFragCoord()\n";

static te4_renderer_bool
te4_renderer_opengl_program_requires_legacy_fragcoord(
	const te4_renderer_shader_program_artifact *artifact)
{
	const te4_renderer_shader_normalized_program *normalized;
	size_t count;
	size_t index;

	if (!artifact) return TE4_RENDERER_FALSE;
	normalized = te4_renderer_shader_program_artifact_normalized_program(
		artifact);
	if (!normalized) return TE4_RENDERER_FALSE;
	count = te4_renderer_shader_normalized_program_builtin_target_count(
		normalized);
	for (index = 0; index < count; ++index) {
		const te4_renderer_shader_builtin_target_info *builtin =
			te4_renderer_shader_normalized_program_builtin_target_at(
				normalized, index);

		if (builtin && builtin->kind ==
				TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT &&
			builtin->stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static size_t te4_renderer_opengl_shader_prefix_offset(
	const te4_renderer_shader_stage_artifact *artifact,
	const te4_renderer_shader_manifest *manifest)
{
	const char *source;
	size_t source_size;
	size_t index;
	size_t insertion_offset = 0;

	if (!artifact || !manifest) return 0;
	source = te4_renderer_shader_stage_artifact_source(artifact);
	source_size = te4_renderer_shader_stage_artifact_source_size(artifact);
	for (index = 0; index < source_size; ++index) {
		size_t cursor;
		size_t word_length = 0;

		if (source[index] != '#' ||
			!te4_renderer_shader_manifest_stage_byte_is_active(manifest,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, index))
			continue;
		cursor = index + 1u;
		while (cursor < source_size &&
			(source[cursor] == ' ' || source[cursor] == '\t'))
			++cursor;
		if (cursor + 7u <= source_size &&
			memcmp(source + cursor, "version", 7u) == 0)
			word_length = 7u;
		else if (cursor + 9u <= source_size &&
			memcmp(source + cursor, "extension", 9u) == 0)
			word_length = 9u;
		if (word_length == 0 ||
			(cursor + word_length < source_size &&
			 (source[cursor + word_length] == '_' ||
			  (source[cursor + word_length] >= '0' &&
			   source[cursor + word_length] <= '9') ||
			  (source[cursor + word_length] >= 'A' &&
			   source[cursor + word_length] <= 'Z') ||
			  (source[cursor + word_length] >= 'a' &&
			   source[cursor + word_length] <= 'z'))))
			continue;
		while (cursor < source_size && source[cursor] != '\n' &&
			source[cursor] != '\r')
			++cursor;
		if (cursor < source_size && source[cursor] == '\r') ++cursor;
		if (cursor < source_size && source[cursor] == '\n') ++cursor;
		if (cursor > insertion_offset) insertion_offset = cursor;
	}
	return insertion_offset;
}

static te4_renderer_status te4_renderer_opengl_compile_shader_stage(
	const te4_renderer_shader_stage_artifact *artifact,
	const char *prefix,
	size_t prefix_size,
	size_t prefix_offset,
	GLhandleARB *out_shader,
	te4_renderer_error *error)
{
	const GLcharARB *sources[3];
	GLint source_lengths[3];
	GLsizei source_count = 0;
	const char *source;
	size_t source_size;
	GLint compiled = GL_FALSE;
	GLenum native_stage;
	GLhandleARB shader;

	if (out_shader) *out_shader = 0;
	if (!artifact || !out_shader ||
		te4_renderer_shader_stage_artifact_source_size(artifact) == 0 ||
		te4_renderer_shader_stage_artifact_source_size(artifact) > INT_MAX ||
		prefix_size > INT_MAX ||
		(prefix_size != 0 && (!prefix || prefix_offset >
			te4_renderer_shader_stage_artifact_source_size(artifact)))) {
		te4_renderer_error_set(error,
			"OpenGL ShaderStageArtifact source is missing or too large");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_shader_stage_artifact_stage(artifact) ==
		TE4_RENDERER_SHADER_STAGE_VERTEX)
		native_stage = GL_VERTEX_SHADER;
	else if (te4_renderer_shader_stage_artifact_stage(artifact) ==
		TE4_RENDERER_SHADER_STAGE_FRAGMENT)
		native_stage = GL_FRAGMENT_SHADER;
	else {
		te4_renderer_error_set(error,
			"OpenGL received an unsupported ShaderStageArtifact stage");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	shader = glCreateShaderObjectARB(native_stage);
	if (shader == 0) {
		te4_renderer_error_set(error,
			"OpenGL failed to allocate a shader object");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	source = te4_renderer_shader_stage_artifact_source(artifact);
	source_size = te4_renderer_shader_stage_artifact_source_size(artifact);
	if (prefix_size == 0) {
		sources[source_count] = (const GLcharARB *)source;
		source_lengths[source_count++] = (GLint)source_size;
	} else {
		if (prefix_offset != 0) {
			sources[source_count] = (const GLcharARB *)source;
			source_lengths[source_count++] = (GLint)prefix_offset;
		}
		sources[source_count] = (const GLcharARB *)prefix;
		source_lengths[source_count++] = (GLint)prefix_size;
		if (prefix_offset != source_size) {
			sources[source_count] = (const GLcharARB *)(source + prefix_offset);
			source_lengths[source_count++] = (GLint)(source_size - prefix_offset);
		}
	}
	glShaderSourceARB(shader, source_count, sources, source_lengths);
	glCompileShaderARB(shader);
	glGetObjectParameterivARB(shader, GL_COMPILE_STATUS, &compiled);
	if (!compiled) {
		te4_renderer_opengl_set_shader_object_error(error,
			"shader compile",
			te4_renderer_shader_stage_artifact_source_name(artifact),
			shader);
		glDeleteObjectARB(shader);
		return te4_renderer_opengl_shader_failure(glGetError, error);
	}
	*out_shader = shader;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_create_shader_program(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_shader_program_artifact *artifact,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	const te4_renderer_shader_stage_artifact *vertex;
	const te4_renderer_shader_stage_artifact *fragment;
	const te4_renderer_shader_manifest *manifest;
	te4_renderer_status status;
	GLhandleARB vertex_shader = 0;
	GLhandleARB fragment_shader = 0;
	GLhandleARB program = 0;
	GLint linked = GL_FALSE;
	GLint legacy_fragcoord_extent_location = -1;
	GLint legacy_fragcoord_offscreen_location = -1;
	te4_renderer_opengl_shader_uniform *uniforms = NULL;
	te4_renderer_bool requires_legacy_fragcoord;
	size_t fragment_prefix_offset = 0;
	size_t uniform_count;
	size_t uniform_index;

	if (!state || !artifact || te4_renderer_handle_is_null(handle)) {
		te4_renderer_error_set(error,
			"OpenGL ShaderProgram requires state, artifact, and handle");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (!GLEW_ARB_shader_objects || !GLEW_ARB_vertex_shader ||
		!GLEW_ARB_fragment_shader) {
		te4_renderer_error_set(error,
			"OpenGL shader objects are unavailable on this context");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_opengl_find_shader_program(state, handle)) {
		te4_renderer_error_set(error,
			"OpenGL ShaderProgram handle is already registered");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	manifest = te4_renderer_shader_program_artifact_manifest(artifact);
	/* External defines are target/compiler inputs, not text already present in
	 * a legacy StageArtifact. This transitional OpenGL materializer still
	 * intentionally compiles raw source, so accepting them would silently
	 * disagree with the already-generated normalized manifest branches. */
	if (manifest && te4_renderer_shader_manifest_define_count(manifest) != 0) {
		te4_renderer_error_set(error,
			"OpenGL raw-source materialization cannot consume external Shader defines until it uses normalized source");
		return TE4_RENDERER_UNSUPPORTED;
	}
	vertex = te4_renderer_shader_program_artifact_vertex_stage(artifact);
	fragment = te4_renderer_shader_program_artifact_fragment_stage(artifact);
	if (!vertex || !fragment) {
		te4_renderer_error_set(error,
			"OpenGL ShaderProgramArtifact is missing a required stage");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	requires_legacy_fragcoord =
		te4_renderer_opengl_program_requires_legacy_fragcoord(artifact);
	if (requires_legacy_fragcoord)
		fragment_prefix_offset = te4_renderer_opengl_shader_prefix_offset(
			fragment, manifest);
	status = te4_renderer_opengl_reserve_shader_programs(state,
		state->shader_program_count + 1u);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate an OpenGL ShaderProgram record");
		return status;
	}
	status = te4_renderer_opengl_compile_shader_stage(vertex, NULL, 0, 0,
		&vertex_shader, error);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_opengl_compile_shader_stage(fragment,
		requires_legacy_fragcoord ?
			te4_renderer_opengl_legacy_fragcoord_prefix : NULL,
		requires_legacy_fragcoord ?
			sizeof(te4_renderer_opengl_legacy_fragcoord_prefix) - 1u : 0u,
		fragment_prefix_offset,
		&fragment_shader, error);
	if (status != TE4_RENDERER_OK) {
		glDeleteObjectARB(vertex_shader);
		return status;
	}
	program = glCreateProgramObjectARB();
	if (program == 0) {
		glDeleteObjectARB(fragment_shader);
		glDeleteObjectARB(vertex_shader);
		te4_renderer_error_set(error,
			"OpenGL failed to allocate a program object");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	glAttachObjectARB(program, vertex_shader);
	glAttachObjectARB(program, fragment_shader);
	glLinkProgramARB(program);
	glGetObjectParameterivARB(program, GL_LINK_STATUS, &linked);
	if (!linked)
		te4_renderer_opengl_set_shader_object_error(error, "program link",
			te4_renderer_shader_program_artifact_debug_label(artifact),
			program);
	glDetachObjectARB(program, fragment_shader);
	glDetachObjectARB(program, vertex_shader);
	glDeleteObjectARB(fragment_shader);
	glDeleteObjectARB(vertex_shader);
	if (!linked) {
		glDeleteObjectARB(program);
		return te4_renderer_opengl_shader_failure(glGetError, error);
	}
	if (requires_legacy_fragcoord) {
		legacy_fragcoord_extent_location = glGetUniformLocationARB(program,
			(const GLcharARB *)
				"_tome_OpenGLRenderTargetPixelExtent");
		legacy_fragcoord_offscreen_location = glGetUniformLocationARB(program,
			(const GLcharARB *)"_tome_OpenGLOffscreenFragCoord");
		if (legacy_fragcoord_extent_location < 0 ||
			legacy_fragcoord_offscreen_location < 0) {
			glDeleteObjectARB(program);
			te4_renderer_error_set(error,
				"OpenGL legacy gl_FragCoord compatibility uniforms were optimized out");
			return te4_renderer_opengl_shader_failure(glGetError, error);
		}
	}
	uniform_count =
		te4_renderer_shader_program_artifact_symbol_count(artifact);
	if (uniform_count != 0) {
		if (uniform_count > SIZE_MAX / sizeof(*uniforms)) {
			glDeleteObjectARB(program);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		uniforms = (te4_renderer_opengl_shader_uniform *)calloc(
			uniform_count, sizeof(*uniforms));
		if (!uniforms) {
			glDeleteObjectARB(program);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
	}
	for (uniform_index = 0; uniform_index < uniform_count;
		++uniform_index) {
		const te4_renderer_shader_symbol_info *symbol =
			te4_renderer_shader_program_artifact_symbol_at(artifact,
				uniform_index);
		GLint location;

		if (!symbol) {
			free(uniforms);
			glDeleteObjectARB(program);
			te4_renderer_error_set(error,
				"OpenGL ShaderProgramArtifact symbol table changed during materialization");
			return TE4_RENDERER_INVALID_STATE;
		}
		location = glGetUniformLocationARB(program,
			(const GLcharARB *)symbol->name);
		if (location < 0 && symbol->is_array) {
			size_t name_length = strlen(symbol->name);
			char *array_name;
			if (name_length <= SIZE_MAX - 4u) {
				array_name = (char *)malloc(name_length + 4u);
				if (!array_name) {
					free(uniforms);
					glDeleteObjectARB(program);
					return TE4_RENDERER_OUT_OF_MEMORY;
				}
				memcpy(array_name, symbol->name, name_length);
				memcpy(array_name + name_length, "[0]", 4u);
				location = glGetUniformLocationARB(program,
					(const GLcharARB *)array_name);
				free(array_name);
			}
		}
		uniforms[uniform_index].location = location;
		uniforms[uniform_index].type = symbol->type;
		uniforms[uniform_index].array_length = symbol->array_length;
		uniforms[uniform_index].stages = symbol->stages;
	}
	memset(&state->shader_programs[state->shader_program_count], 0,
		sizeof(state->shader_programs[state->shader_program_count]));
	state->shader_programs[state->shader_program_count].handle = handle;
	state->shader_programs[state->shader_program_count].name = program;
	state->shader_programs[state->shader_program_count].artifact_identity =
		te4_renderer_shader_program_artifact_identity(artifact);
	state->shader_programs[state->shader_program_count].uniforms = uniforms;
	state->shader_programs[state->shader_program_count].uniform_count =
		uniform_count;
	state->shader_programs[state->shader_program_count].
		legacy_fragcoord_extent_location = legacy_fragcoord_extent_location;
	state->shader_programs[state->shader_program_count].
		legacy_fragcoord_offscreen_location =
			legacy_fragcoord_offscreen_location;
	++state->shader_program_count;
	return TE4_RENDERER_OK;
}

static void te4_renderer_opengl_destroy_resource(
	void *backend_state,
	te4_renderer_handle handle,
	te4_renderer_resource_kind kind)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	size_t index;

	if (!state) return;
	if (kind == TE4_RENDERER_RESOURCE_TEXTURE) {
		for (index = 0; index < state->texture_count; ++index) {
			if (!te4_renderer_handle_equal(state->textures[index].handle,
				handle))
				continue;
			glDeleteTextures(1, &state->textures[index].name);
			--state->texture_count;
			if (index != state->texture_count)
				state->textures[index] =
					state->textures[state->texture_count];
			return;
		}
		return;
	}
	if (kind == TE4_RENDERER_RESOURCE_RENDER_TARGET) {
		for (index = 0; index < state->render_target_count; ++index) {
			if (!te4_renderer_handle_equal(
				state->render_targets[index].handle, handle))
				continue;
			te4_renderer_opengl_delete_framebuffer(
				state->render_targets[index].framebuffer);
			--state->render_target_count;
			if (index != state->render_target_count)
				state->render_targets[index] =
					state->render_targets[state->render_target_count];
			return;
		}
		return;
	}
	if (kind == TE4_RENDERER_RESOURCE_SHADER_PROGRAM) {
		for (index = 0; index < state->shader_program_count; ++index) {
			if (!te4_renderer_handle_equal(
				state->shader_programs[index].handle, handle))
				continue;
			te4_renderer_opengl_delete_shader_program(
				&state->shader_programs[index]);
			--state->shader_program_count;
			if (index != state->shader_program_count)
				state->shader_programs[index] =
					state->shader_programs[state->shader_program_count];
			return;
		}
		return;
	}
	if (kind != TE4_RENDERER_RESOURCE_PIPELINE) return;
	for (index = 0; index < state->pipeline_count; ++index) {
		if (!te4_renderer_handle_equal(state->pipelines[index].handle,
			handle))
			continue;
		--state->pipeline_count;
		if (index != state->pipeline_count)
			state->pipelines[index] =
				state->pipelines[state->pipeline_count];
		return;
	}
}

static void te4_renderer_opengl_apply_blend(
	te4_renderer_blend_mode blend_mode)
{
	if (blend_mode == TE4_RENDERER_BLEND_REPLACE) {
		glDisable(GL_BLEND);
		return;
	}
	glEnable(GL_BLEND);
	switch (blend_mode) {
	case TE4_RENDERER_BLEND_NORMAL:
		glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
		break;
	case TE4_RENDERER_BLEND_SHINY:
		glBlendFunc(GL_SRC_ALPHA, GL_ONE);
		break;
	case TE4_RENDERER_BLEND_ADDITIVE:
		glBlendFunc(GL_ONE, GL_ONE);
		break;
	case TE4_RENDERER_BLEND_MIXED:
		glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
		break;
	default:
		break;
	}
}

static GLint te4_renderer_opengl_filter(te4_renderer_filter filter)
{
	return filter == TE4_RENDERER_FILTER_NEAREST ? GL_NEAREST : GL_LINEAR;
}

static GLint te4_renderer_opengl_address(te4_renderer_address_mode address)
{
	return address == TE4_RENDERER_ADDRESS_REPEAT ?
		GL_REPEAT : GL_CLAMP_TO_EDGE;
}

static te4_renderer_status te4_renderer_opengl_begin_pass(
	void *backend_state,
	const te4_renderer_pass_desc *pass,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_render_target *target = NULL;
	const te4_renderer_target_signature *signature;
	GLuint framebuffer = 0;
	GLbitfield clear_mask = 0;

	if (!state || !pass || pass->extent.width == 0 ||
		pass->extent.height == 0 || pass->extent.width > INT_MAX ||
		pass->extent.height > INT_MAX) {
		te4_renderer_error_set(error,
			"OpenGL begin_pass requires a GL-sized pass descriptor");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL render passes cannot be nested");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (!te4_renderer_handle_is_null(pass->target) &&
		!te4_renderer_opengl_has_framebuffer_support()) {
		te4_renderer_error_set(error,
			"OpenGL framebuffer objects are unavailable");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_handle_is_null(pass->target)) {
		signature = &state->window_target_signature;
	} else {
		target = te4_renderer_opengl_find_render_target(state, pass->target);
		if (!target) {
			te4_renderer_error_set(error,
				"OpenGL begin_pass references an unknown RenderTarget");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		if (pass->extent.width != target->info.extent.width ||
			pass->extent.height != target->info.extent.height) {
			te4_renderer_error_set(error,
				"OpenGL pass extent does not match its RenderTarget");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		signature = &target->info.signature;
		framebuffer = target->framebuffer;
	}
	if (!signature->has_depth &&
		(pass->depth_load != TE4_RENDERER_DONT_CARE ||
			pass->depth_store != TE4_RENDERER_DISCARD)) {
		te4_renderer_error_set(error,
			"OpenGL depthless pass received depth attachment actions");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	if (te4_renderer_opengl_has_framebuffer_support())
		te4_renderer_opengl_get_framebuffer(
			&state->previous_pass_framebuffer);
	glPushAttrib(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_ENABLE_BIT |
		GL_SCISSOR_BIT | GL_VIEWPORT_BIT);
	if (te4_renderer_opengl_has_framebuffer_support())
		te4_renderer_opengl_bind_framebuffer(framebuffer);
	glViewport(0, 0, (GLsizei)pass->extent.width,
		(GLsizei)pass->extent.height);
	glDisable(GL_SCISSOR_TEST);
	glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
	if (pass->color_load == TE4_RENDERER_CLEAR) {
		glClearColor(pass->clear_color.r, pass->clear_color.g,
			pass->clear_color.b, pass->clear_color.a);
		clear_mask |= GL_COLOR_BUFFER_BIT;
	}
	if (signature->has_depth) {
		glDepthMask(GL_TRUE);
		if (pass->depth_load == TE4_RENDERER_CLEAR) {
			glClearDepth(pass->clear_depth);
			clear_mask |= GL_DEPTH_BUFFER_BIT;
		}
	}
	if (clear_mask) glClear(clear_mask);

	state->active_pass = *pass;
	state->active_pass_target = pass->target;
	state->explicit_pass_active = TE4_RENDERER_TRUE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_end_pass(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;

	if (!state) {
		te4_renderer_error_set(error,
			"OpenGL end_pass requires backend state");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (!state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL end_pass has no active render pass");
		return TE4_RENDERER_INVALID_STATE;
	}

	/* The first profile treats DISCARD as an optimization hint. */
	if (te4_renderer_opengl_has_framebuffer_support())
		te4_renderer_opengl_bind_framebuffer(
			(GLuint)state->previous_pass_framebuffer);
	glPopAttrib();
	state->explicit_pass_active = TE4_RENDERER_FALSE;
	state->active_pass_target = te4_renderer_null_handle();
	memset(&state->active_pass, 0, sizeof(state->active_pass));
	state->previous_pass_framebuffer = 0;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_upload_shader_payload(
	const te4_renderer_opengl_shader_program *program,
	const te4_renderer_shader_draw_payload *payload,
	te4_renderer_error *error)
{
	size_t index;

	if (!program || !payload ||
		program->artifact_identity !=
			te4_renderer_shader_draw_payload_program_identity(payload) ||
		program->uniform_count !=
			te4_renderer_shader_draw_payload_value_count(payload)) {
		te4_renderer_error_set(error,
			"OpenGL ShaderDrawPayload does not match its materialized program");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (index = 0; index < program->uniform_count; ++index) {
		const te4_renderer_opengl_shader_uniform *uniform =
			&program->uniforms[index];
		te4_renderer_shader_draw_value_view value;
		GLsizei count;

		if (te4_renderer_shader_draw_payload_value_at(payload, index,
			&value) != TE4_RENDERER_OK || value.type != uniform->type ||
			value.array_length != uniform->array_length ||
			value.stages != uniform->stages ||
			value.array_length > INT_MAX) {
			te4_renderer_error_set(error,
				"OpenGL ShaderDrawPayload value layout is invalid");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (uniform->location < 0) continue;
		count = (GLsizei)value.array_length;
		switch (value.type) {
		case TE4_RENDERER_SHADER_VALUE_FLOAT:
			glUniform1fvARB(uniform->location, count, value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_VEC2:
			glUniform2fvARB(uniform->location, count, value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_VEC3:
			glUniform3fvARB(uniform->location, count, value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_VEC4:
			glUniform4fvARB(uniform->location, count, value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_MAT3:
			glUniformMatrix3fvARB(uniform->location, count, GL_FALSE,
				value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_MAT4:
			glUniformMatrix4fvARB(uniform->location, count, GL_FALSE,
				value.float_values);
			break;
		case TE4_RENDERER_SHADER_VALUE_SAMPLER_2D:
		case TE4_RENDERER_SHADER_VALUE_SAMPLER_3D: {
			GLint *units;
			uint32_t element;

			if (te4_renderer_opengl_size_overflows(value.array_length, sizeof(*units)))
				return TE4_RENDERER_OUT_OF_MEMORY;
			units = (GLint *)malloc(
				(size_t)value.array_length * sizeof(*units));
			if (!units) {
				te4_renderer_error_set(error,
					"unable to allocate OpenGL sampler upload storage");
				return TE4_RENDERER_OUT_OF_MEMORY;
			}
			for (element = 0; element < value.array_length; ++element) {
				if (value.logical_texture_units[element] > INT_MAX) {
					free(units);
					te4_renderer_error_set(error,
						"OpenGL logical texture unit exceeds GLint");
					return TE4_RENDERER_INVALID_ARGUMENT;
				}
				units[element] = (GLint)
					value.logical_texture_units[element];
			}
			glUniform1ivARB(uniform->location, count, units);
			free(units);
			break;
		}
		default:
			te4_renderer_error_set(error,
				"OpenGL ShaderDrawPayload contains an unsupported value type");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_opengl_draw_indexed(
	void *backend_state,
	const te4_renderer_draw_desc *draw,
	te4_renderer_error *error)
{
	static const GLfloat canonical_to_opengl[16] = {
		1.0f, 0.0f, 0.0f, 0.0f,
		0.0f, 1.0f, 0.0f, 0.0f,
		0.0f, 0.0f, 2.0f, 0.0f,
		0.0f, 0.0f, -1.0f, 1.0f,
	};
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	te4_renderer_opengl_pipeline *pipeline;
	te4_renderer_opengl_shader_program *custom_program = NULL;
	te4_renderer_opengl_texture *texture = NULL;
	const te4_renderer_texture_binding *texture_binding = NULL;
	te4_renderer_opengl_texture *custom_textures[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS] = { NULL };
	const te4_renderer_texture_binding *custom_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS] = { NULL };
	GLint previous_matrix_mode;
	GLint previous_program;
	GLint previous_active_texture;
	GLint previous_client_active_texture;
	GLint texture_unit;
	GLint viewport_y;
	GLint scissor_y;
	GLfloat backend_mvp[16];
	const GLfloat *mvp = draw ? draw->state.mvp.elements : NULL;
	te4_renderer_bool offscreen;
	const te4_renderer_target_signature *target_signature;
	te4_renderer_opengl_render_target *target = NULL;
	uint32_t matrix_column;
	uint32_t binding_index;
	te4_renderer_status status = TE4_RENDERER_OK;

	if (!draw) {
		te4_renderer_error_set(error,
			"OpenGL draw descriptor is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		if (!te4_renderer_handle_equal(draw->target,
			state->active_pass_target)) {
			te4_renderer_error_set(error,
				"OpenGL draw target does not match its active pass");
			return TE4_RENDERER_INVALID_STATE;
		}
	} else if (!te4_renderer_handle_is_null(draw->target)) {
		te4_renderer_error_set(error,
			"OpenGL RenderTarget draw requires an active render pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	offscreen = !te4_renderer_handle_is_null(draw->target);
	if (offscreen) {
		target = te4_renderer_opengl_find_render_target(state, draw->target);
		if (!target) {
			te4_renderer_error_set(error,
				"OpenGL draw references an unknown RenderTarget");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		target_signature = &target->info.signature;
	} else {
		target_signature = &state->window_target_signature;
	}
	pipeline = te4_renderer_opengl_find_pipeline(state, draw->pipeline);
	if (!pipeline) {
		te4_renderer_error_set(error,
			"OpenGL draw references an unknown pipeline");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (!te4_renderer_handle_is_null(pipeline->key.shader_program)) {
		custom_program = te4_renderer_opengl_find_shader_program(state,
			pipeline->key.shader_program);
		if (!custom_program || !draw->shader_payload) {
			te4_renderer_error_set(error,
				"OpenGL custom draw references a missing program or payload");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		if (custom_program->artifact_identity !=
			te4_renderer_shader_draw_payload_program_identity(
				draw->shader_payload) ||
			custom_program->uniform_count !=
			te4_renderer_shader_draw_payload_value_count(
				draw->shader_payload)) {
			te4_renderer_error_set(error,
				"OpenGL custom draw payload identity does not match its program");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	if (!te4_renderer_opengl_target_signature_equal(&pipeline->key.target,
		target_signature)) {
		te4_renderer_error_set(error,
			"OpenGL pipeline target signature does not match the draw target");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (custom_program) {
		for (binding_index = 0;
			binding_index < draw->texture_binding_count; ++binding_index) {
			texture_binding = &draw->texture_bindings[binding_index];
			if (texture_binding->logical_unit >=
				TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
				texture_binding->logical_unit >=
					(uint32_t)state->max_texture_units) {
				te4_renderer_error_set(error,
					"OpenGL custom draw logical texture unit exceeds backend capacity");
				return TE4_RENDERER_UNSUPPORTED;
			}
			texture = te4_renderer_opengl_find_texture(state,
				texture_binding->view.texture);
			if (!texture) {
				te4_renderer_error_set(error,
					"OpenGL custom draw references an unknown texture");
				return TE4_RENDERER_INVALID_HANDLE;
			}
			custom_textures[texture_binding->logical_unit] = texture;
			custom_bindings[texture_binding->logical_unit] = texture_binding;
		}
		texture = NULL;
		texture_binding = NULL;
	} else if (pipeline->key.builtin_program ==
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) {
		if (draw->texture_binding_count != 1 ||
			draw->texture_bindings[0].logical_unit != 0) {
			te4_renderer_error_set(error,
				"OpenGL textured pipeline requires logical unit zero");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		texture_binding = &draw->texture_bindings[0];
		texture = te4_renderer_opengl_find_texture(state,
			texture_binding->view.texture);
		if (!texture) {
			te4_renderer_error_set(error,
				"OpenGL draw references an unknown texture");
			return TE4_RENDERER_INVALID_HANDLE;
		}
	} else if (draw->texture_binding_count != 0) {
		te4_renderer_error_set(error,
			"OpenGL vertex-color pipeline does not accept textures");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (draw->vertex_count > INT_MAX || draw->index_count > INT_MAX ||
		draw->state.target_extent.width > INT_MAX ||
		draw->state.target_extent.height > INT_MAX ||
		draw->state.viewport.x > INT_MAX ||
		draw->state.viewport.y > INT_MAX ||
		draw->state.viewport.width > INT_MAX ||
		draw->state.viewport.height > INT_MAX ||
		draw->state.scissor.x > INT_MAX ||
		draw->state.scissor.y > INT_MAX ||
		draw->state.scissor.width > INT_MAX ||
		draw->state.scissor.height > INT_MAX) {
		te4_renderer_error_set(error,
			"OpenGL draw dimensions exceed GL integer limits");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	glGetIntegerv(GL_MATRIX_MODE, &previous_matrix_mode);
	glGetIntegerv(GL_CURRENT_PROGRAM, &previous_program);
	glGetIntegerv(GL_ACTIVE_TEXTURE, &previous_active_texture);
	glGetIntegerv(GL_CLIENT_ACTIVE_TEXTURE, &previous_client_active_texture);
	glPushAttrib(GL_COLOR_BUFFER_BIT | GL_CURRENT_BIT | GL_DEPTH_BUFFER_BIT |
		GL_ENABLE_BIT | GL_POLYGON_BIT | GL_SCISSOR_BIT | GL_TEXTURE_BIT |
		GL_VIEWPORT_BIT);
	glPushClientAttrib(GL_CLIENT_VERTEX_ARRAY_BIT);
	glMatrixMode(GL_PROJECTION);
	glPushMatrix();
	glMatrixMode(GL_MODELVIEW);
	glPushMatrix();

	glUseProgramObjectARB(custom_program ? custom_program->name : 0);
	for (texture_unit = 0; texture_unit < state->max_texture_units;
		++texture_unit) {
		glActiveTexture((GLenum)(GL_TEXTURE0 + texture_unit));
		glDisable(GL_TEXTURE_2D);
		glDisable(GL_TEXTURE_3D);
	}
	if (texture) {
		glActiveTexture(GL_TEXTURE0);
		glBindTexture(texture->target, texture->name);
		glEnable(texture->target);
		glTexParameteri(texture->target, GL_TEXTURE_MIN_FILTER,
			te4_renderer_opengl_filter(
				texture_binding->sampler.min_filter));
		glTexParameteri(texture->target, GL_TEXTURE_MAG_FILTER,
			te4_renderer_opengl_filter(
				texture_binding->sampler.mag_filter));
		glTexParameteri(texture->target, GL_TEXTURE_WRAP_S,
			te4_renderer_opengl_address(
				texture_binding->sampler.address_u));
		glTexParameteri(texture->target, GL_TEXTURE_WRAP_T,
			te4_renderer_opengl_address(
				texture_binding->sampler.address_v));
		if (texture->target == GL_TEXTURE_3D)
			glTexParameteri(texture->target, GL_TEXTURE_WRAP_R,
				te4_renderer_opengl_address(
					texture_binding->sampler.address_w));
		glTexEnvi(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_MODULATE);
		glMatrixMode(GL_TEXTURE);
		glPushMatrix();
		glLoadIdentity();
		glTranslatef(texture_binding->view.uv_bias[0],
			texture_binding->view.uv_bias[1], 0.0f);
		glScalef(texture_binding->view.uv_scale[0],
			texture_binding->view.uv_scale[1], 1.0f);
	}
	if (custom_program) {
		for (binding_index = 0;
			binding_index < TE4_RENDERER_MAX_TEXTURE_BINDINGS;
			++binding_index) {
			const te4_renderer_texture_binding *binding =
				custom_bindings[binding_index];
			te4_renderer_opengl_texture *bound_texture =
				custom_textures[binding_index];
			if (!binding || !bound_texture) continue;
			glActiveTexture((GLenum)(GL_TEXTURE0 + binding_index));
			glBindTexture(bound_texture->target, bound_texture->name);
			glEnable(bound_texture->target);
			glTexParameteri(bound_texture->target, GL_TEXTURE_MIN_FILTER,
				te4_renderer_opengl_filter(binding->sampler.min_filter));
			glTexParameteri(bound_texture->target, GL_TEXTURE_MAG_FILTER,
				te4_renderer_opengl_filter(binding->sampler.mag_filter));
			glTexParameteri(bound_texture->target, GL_TEXTURE_WRAP_S,
				te4_renderer_opengl_address(binding->sampler.address_u));
			glTexParameteri(bound_texture->target, GL_TEXTURE_WRAP_T,
				te4_renderer_opengl_address(binding->sampler.address_v));
			if (bound_texture->target == GL_TEXTURE_3D)
				glTexParameteri(bound_texture->target, GL_TEXTURE_WRAP_R,
					te4_renderer_opengl_address(
						binding->sampler.address_w));
		}
	}
	if (custom_program) {
		status = te4_renderer_opengl_upload_shader_payload(custom_program,
			draw->shader_payload, error);
		if (status != TE4_RENDERER_OK) goto restore_draw_state;
		if (custom_program->legacy_fragcoord_extent_location >= 0) {
			GLfloat extent[2] = {
				(GLfloat)draw->state.target_extent.width,
				(GLfloat)draw->state.target_extent.height,
			};
			GLfloat offscreen_value = offscreen ? 1.0f : 0.0f;

			glUniform2fvARB(
				custom_program->legacy_fragcoord_extent_location, 1, extent);
			glUniform1fvARB(
				custom_program->legacy_fragcoord_offscreen_location, 1,
				&offscreen_value);
		}
	}
	glDisable(GL_ALPHA_TEST);
	glDisable(GL_CULL_FACE);
	glDisable(GL_DITHER);
	glDisable(GL_FOG);
	glDisable(GL_LIGHTING);
	glDisable(GL_MULTISAMPLE);
	glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
	te4_renderer_opengl_apply_blend(pipeline->key.blend_mode);
	if (pipeline->key.effective_depth_test) {
		glEnable(GL_DEPTH_TEST);
		glDepthFunc(GL_LEQUAL);
		glDepthMask(pipeline->key.effective_depth_write ?
			GL_TRUE : GL_FALSE);
	} else {
		glDisable(GL_DEPTH_TEST);
		glDepthMask(GL_FALSE);
	}

	viewport_y = offscreen ? (GLint)draw->state.viewport.y :
		(GLint)(draw->state.target_extent.height -
			draw->state.viewport.y - draw->state.viewport.height);
	glViewport((GLint)draw->state.viewport.x, viewport_y,
		(GLsizei)draw->state.viewport.width,
		(GLsizei)draw->state.viewport.height);
	glDepthRange(draw->state.min_depth, draw->state.max_depth);
	if (draw->state.scissor_enabled) {
		scissor_y = offscreen ? (GLint)draw->state.scissor.y :
			(GLint)(draw->state.target_extent.height -
				draw->state.scissor.y - draw->state.scissor.height);
		glEnable(GL_SCISSOR_TEST);
		glScissor((GLint)draw->state.scissor.x, scissor_y,
			(GLsizei)draw->state.scissor.width,
			(GLsizei)draw->state.scissor.height);
	} else {
		glDisable(GL_SCISSOR_TEST);
	}

	glMatrixMode(GL_PROJECTION);
	glLoadMatrixf(canonical_to_opengl);
	if (offscreen) {
		memcpy(backend_mvp, draw->state.mvp.elements,
			sizeof(backend_mvp));
		for (matrix_column = 0; matrix_column < 4; ++matrix_column)
			backend_mvp[matrix_column * 4u + 1u] =
				-backend_mvp[matrix_column * 4u + 1u];
		mvp = backend_mvp;
	}
	glMultMatrixf(mvp);
	glMatrixMode(GL_MODELVIEW);
	glLoadIdentity();
	glEnableClientState(GL_VERTEX_ARRAY);
	glEnableClientState(GL_COLOR_ARRAY);
	glClientActiveTexture(GL_TEXTURE0);
	if (texture || custom_program)
		glEnableClientState(GL_TEXTURE_COORD_ARRAY);
	else
		glDisableClientState(GL_TEXTURE_COORD_ARRAY);
	glDisableClientState(GL_NORMAL_ARRAY);
	glVertexPointer(3, GL_FLOAT, (GLsizei)sizeof(*draw->vertices),
		(const void *)((const unsigned char *)draw->vertices +
			offsetof(te4_renderer_vertex_2d, position)));
	glColorPointer(4, GL_FLOAT, (GLsizei)sizeof(*draw->vertices),
		(const void *)((const unsigned char *)draw->vertices +
			offsetof(te4_renderer_vertex_2d, color)));
	if (texture || custom_program)
		glTexCoordPointer(2, GL_FLOAT, (GLsizei)sizeof(*draw->vertices),
			(const void *)((const unsigned char *)draw->vertices +
				offsetof(te4_renderer_vertex_2d, uv)));
	glDrawElements(GL_TRIANGLES, (GLsizei)draw->index_count,
		GL_UNSIGNED_SHORT, draw->indices);
	++nb_draws;


restore_draw_state:
	glMatrixMode(GL_MODELVIEW);
	glPopMatrix();
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	if (texture) {
		glActiveTexture(GL_TEXTURE0);
		glMatrixMode(GL_TEXTURE);
		glPopMatrix();
	}
	glUseProgramObjectARB((GLhandleARB)previous_program);
	glPopClientAttrib();
	glPopAttrib();
	glClientActiveTexture((GLenum)previous_client_active_texture);
	glActiveTexture((GLenum)previous_active_texture);
	glMatrixMode((GLenum)previous_matrix_mode);
	return status;
}

static te4_renderer_status te4_renderer_opengl_end_frame(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	if (!state) {
		te4_renderer_error_set(error,
			"OpenGL end_frame requires backend state");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (state->explicit_pass_active) {
		te4_renderer_error_set(error,
			"OpenGL end_frame requires the active render pass to end");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (state->present) SDL_GL_SwapWindow(state->window);
	state->present = TE4_RENDERER_FALSE;
	state->completed_submission_serial =
		state->active_submission_serial;
	return TE4_RENDERER_OK;
}

static uint64_t te4_renderer_opengl_completed_serial(void *backend_state)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	return state ? state->completed_submission_serial : 0;
}

static uint32_t te4_renderer_opengl_max_texture_size(void *backend_state)
{
	te4_renderer_opengl_state *state =
		(te4_renderer_opengl_state *)backend_state;
	return (state && state->max_texture_size > 0) ?
		(uint32_t)state->max_texture_size : 0u;
}

static const te4_renderer_backend_vtable te4_renderer_opengl_vtable = {
	.abi_version = TE4_RENDERER_BACKEND_ABI_VERSION,
	.name = "opengl-legacy",
	.create = te4_renderer_opengl_create,
	.destroy = te4_renderer_opengl_destroy,
	.window_target_snapshot = te4_renderer_opengl_window_target_snapshot,
	.query_info = te4_renderer_opengl_query_info,
	.begin_frame = te4_renderer_opengl_begin_frame,
	.abort_frame = te4_renderer_opengl_abort_frame,
	.clear = te4_renderer_opengl_clear,
	.create_texture = te4_renderer_opengl_create_texture,
	.upload_texture = te4_renderer_opengl_upload_texture,
	.readback_texture = te4_renderer_opengl_readback_texture,
	.readback_window = te4_renderer_opengl_readback_window,
	.create_render_target = te4_renderer_opengl_create_render_target,
	.create_shader_program = te4_renderer_opengl_create_shader_program,
	.create_pipeline = te4_renderer_opengl_create_pipeline,
	.destroy_resource = te4_renderer_opengl_destroy_resource,
	.draw_indexed = te4_renderer_opengl_draw_indexed,
	.begin_pass = te4_renderer_opengl_begin_pass,
	.end_pass = te4_renderer_opengl_end_pass,
	.end_frame = te4_renderer_opengl_end_frame,
	.completed_serial = te4_renderer_opengl_completed_serial,
	.get_max_texture_size = te4_renderer_opengl_max_texture_size,
};

te4_renderer_backend_desc te4_renderer_opengl_backend_desc(
	void *native_window)
{
	te4_renderer_backend_desc backend = {
		&te4_renderer_opengl_vtable,
		native_window,
	};
	return backend;
}
