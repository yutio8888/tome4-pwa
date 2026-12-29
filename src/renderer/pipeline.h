#ifndef TE4_RENDERER_PIPELINE_H
#define TE4_RENDERER_PIPELINE_H

#include <stdint.h>

#include "renderer/renderer.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_builtin_program {
	TE4_RENDERER_BUILTIN_PROGRAM_NONE = 0,
	TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
	TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D
} te4_renderer_builtin_program;

typedef enum te4_renderer_vertex_layout {
	TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2 = 1
} te4_renderer_vertex_layout;

typedef enum te4_renderer_topology {
	TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST = 1
} te4_renderer_topology;

typedef enum te4_renderer_blend_mode {
	TE4_RENDERER_BLEND_NORMAL = 1,
	TE4_RENDERER_BLEND_SHINY,
	TE4_RENDERER_BLEND_ADDITIVE,
	TE4_RENDERER_BLEND_MIXED,
	TE4_RENDERER_BLEND_REPLACE
} te4_renderer_blend_mode;

typedef enum te4_renderer_compare_op {
	TE4_RENDERER_COMPARE_ALWAYS = 1,
	TE4_RENDERER_COMPARE_LESS_EQUAL
} te4_renderer_compare_op;

typedef enum te4_renderer_cull_mode {
	TE4_RENDERER_CULL_NONE = 1
} te4_renderer_cull_mode;

typedef enum te4_renderer_format {
	TE4_RENDERER_FORMAT_UNDEFINED = 0,
	TE4_RENDERER_FORMAT_RGBA8_UNORM,
	TE4_RENDERER_FORMAT_BGRA8_UNORM,
	TE4_RENDERER_FORMAT_DEPTH16_UNORM,
	TE4_RENDERER_FORMAT_DEPTH24_UNORM,
	TE4_RENDERER_FORMAT_DEPTH32_FLOAT
} te4_renderer_format;

typedef struct te4_renderer_target_signature {
	te4_renderer_format color_format;
	te4_renderer_bool has_depth;
	te4_renderer_format depth_format;
	uint32_t sample_count;
} te4_renderer_target_signature;

/*
 * Logical pipeline request. A context-owned materialized ShaderProgram handle
 * can replace the built-in program without exposing a native shader object.
 */
typedef struct te4_renderer_pipeline_desc {
	te4_renderer_handle shader_program;
	te4_renderer_builtin_program builtin_program;
	te4_renderer_vertex_layout vertex_layout;
	te4_renderer_topology topology;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_bool depth_test;
	te4_renderer_bool depth_write;
	te4_renderer_compare_op depth_compare;
	te4_renderer_cull_mode cull_mode;
	te4_renderer_target_signature target;
} te4_renderer_pipeline_desc;

/* Fully resolved, immutable backend cache key. */
typedef struct te4_renderer_pipeline_key {
	te4_renderer_handle shader_program;
	te4_renderer_builtin_program builtin_program;
	te4_renderer_vertex_layout vertex_layout;
	te4_renderer_topology topology;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_bool requested_depth_test;
	te4_renderer_bool requested_depth_write;
	te4_renderer_compare_op requested_depth_compare;
	te4_renderer_bool effective_depth_test;
	te4_renderer_bool effective_depth_write;
	te4_renderer_compare_op effective_depth_compare;
	te4_renderer_cull_mode cull_mode;
	te4_renderer_target_signature target;
} te4_renderer_pipeline_key;

te4_renderer_bool te4_renderer_format_is_depth(te4_renderer_format format);
te4_renderer_bool te4_renderer_target_signature_validate(
	const te4_renderer_target_signature *signature);
te4_renderer_status te4_renderer_context_window_target_signature(
	const te4_renderer_context *context,
	te4_renderer_target_signature *out_signature);
te4_renderer_status te4_renderer_pipeline_key_build(
	const te4_renderer_pipeline_desc *desc,
	te4_renderer_pipeline_key *out_key);
te4_renderer_bool te4_renderer_pipeline_key_equal(
	const te4_renderer_pipeline_key *left,
	const te4_renderer_pipeline_key *right);
uint64_t te4_renderer_pipeline_key_hash(
	const te4_renderer_pipeline_key *key);

#ifdef __cplusplus
}
#endif

#endif
