#ifndef TE4_RENDERER_SHADER_H
#define TE4_RENDERER_SHADER_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/renderer.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_shader_profile {
	TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1 = 1,
	TE4_RENDERER_SHADER_PROFILE_TOME_SHADER_V2
} te4_renderer_shader_profile;

typedef enum te4_renderer_shader_stage {
	TE4_RENDERER_SHADER_STAGE_VERTEX = 1,
	TE4_RENDERER_SHADER_STAGE_FRAGMENT
} te4_renderer_shader_stage;

typedef uint32_t te4_renderer_shader_stage_mask;

enum {
	TE4_RENDERER_SHADER_STAGE_MASK_VERTEX = 1u << 0,
	TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT = 1u << 1
};

typedef enum te4_renderer_shader_value_type {
	TE4_RENDERER_SHADER_VALUE_FLOAT = 1,
	TE4_RENDERER_SHADER_VALUE_VEC2,
	TE4_RENDERER_SHADER_VALUE_VEC3,
	TE4_RENDERER_SHADER_VALUE_VEC4,
	TE4_RENDERER_SHADER_VALUE_MAT3,
	TE4_RENDERER_SHADER_VALUE_MAT4,
	TE4_RENDERER_SHADER_VALUE_SAMPLER_2D,
	TE4_RENDERER_SHADER_VALUE_SAMPLER_3D
} te4_renderer_shader_value_type;

typedef enum te4_renderer_shader_value_layer {
	TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT = 1,
	TE4_RENDERER_SHADER_VALUE_LAYER_RESET
} te4_renderer_shader_value_layer;

typedef struct te4_renderer_shader_stage_artifact
	te4_renderer_shader_stage_artifact;
typedef struct te4_renderer_shader_program_artifact
	te4_renderer_shader_program_artifact;
typedef struct te4_renderer_shader_manifest te4_renderer_shader_manifest;
typedef struct te4_renderer_shader_normalized_program
	te4_renderer_shader_normalized_program;
typedef struct te4_renderer_shader_instance te4_renderer_shader_instance;
typedef struct te4_renderer_shader_draw_payload
	te4_renderer_shader_draw_payload;

typedef struct te4_renderer_shader_stage_desc {
	te4_renderer_shader_profile profile;
	te4_renderer_shader_stage stage;
	const char *source_name;
	const char *source;
	size_t source_size;
} te4_renderer_shader_stage_desc;

/* Manually supplied R11 logical declaration. Source-derived legacy programs
 * use the R12 manifest field in te4_renderer_shader_program_desc. R12b puts
 * per-stage slot-zero std140 targets on that manifest; R12c keeps sampler and
 * stage-interface targets in a separate normalized program artifact. Compiler
 * output and backend executable artifacts remain later revisions. */
typedef struct te4_renderer_shader_symbol_desc {
	const char *name;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	/* Distinguishes a scalar from an explicitly declared one-element array. */
	te4_renderer_bool is_array;
	te4_renderer_shader_stage_mask stages;
} te4_renderer_shader_symbol_desc;

typedef struct te4_renderer_shader_symbol_info {
	const char *name;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_bool is_array;
	te4_renderer_shader_stage_mask stages;
} te4_renderer_shader_symbol_info;

typedef struct te4_renderer_shader_program_desc {
	const char *debug_label;
	te4_renderer_shader_stage_artifact *vertex_stage;
	te4_renderer_shader_stage_artifact *fragment_stage;
	/* Exactly one of manifest or symbols may describe the logical ABI. The
	 * immutable manifest is retained by the resulting ProgramArtifact. A
	 * normalized program is optional for manual R11 fixtures, but when present
	 * it must have been derived from this exact manifest and is retained as the
	 * compiler-facing executable-source/resource artifact. */
	const te4_renderer_shader_manifest *manifest;
	const te4_renderer_shader_normalized_program *normalized_program;
	const te4_renderer_shader_symbol_desc *symbols;
	size_t symbol_count;
} te4_renderer_shader_program_desc;

/* Borrowed pointers remain valid until the owning instance is mutated. */
typedef struct te4_renderer_shader_value_view {
	te4_renderer_bool present;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	const uint8_t *element_present;
	size_t element_present_count;
	const float *float_values;
	size_t float_value_count;
	const uint32_t *logical_texture_units;
	size_t logical_texture_unit_count;
} te4_renderer_shader_value_view;

/*
 * Highest-priority, draw-local value range. Overrides are applied in list
 * order after the instance current layer and optional reset layer. Exactly
 * one data family must match the declared symbol type.
 */
typedef struct te4_renderer_shader_draw_override {
	size_t symbol_index;
	uint32_t first_element;
	uint32_t element_count;
	const float *float_values;
	size_t float_value_count;
	const uint32_t *logical_texture_units;
	size_t logical_texture_unit_count;
} te4_renderer_shader_draw_override;

typedef struct te4_renderer_shader_draw_payload_desc {
	const te4_renderer_shader_instance *instance;
	te4_renderer_bool apply_reset_layer;
	const te4_renderer_shader_draw_override *overrides;
	size_t override_count;
} te4_renderer_shader_draw_payload_desc;

/* Fully resolved immutable logical value; no presence mask remains. */
typedef struct te4_renderer_shader_draw_value_view {
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_shader_stage_mask stages;
	const float *float_values;
	size_t float_value_count;
	const uint32_t *logical_texture_units;
	size_t logical_texture_unit_count;
} te4_renderer_shader_draw_value_view;

te4_renderer_bool te4_renderer_shader_profile_is_valid(
	te4_renderer_shader_profile profile);
te4_renderer_bool te4_renderer_shader_stage_is_valid(
	te4_renderer_shader_stage stage);
te4_renderer_shader_stage_mask te4_renderer_shader_stage_mask_for(
	te4_renderer_shader_stage stage);
te4_renderer_bool te4_renderer_shader_value_type_is_sampler(
	te4_renderer_shader_value_type type);
size_t te4_renderer_shader_value_component_count(
	te4_renderer_shader_value_type type);

te4_renderer_status te4_renderer_shader_stage_artifact_create(
	const te4_renderer_shader_stage_desc *desc,
	te4_renderer_shader_stage_artifact **out_artifact);
te4_renderer_status te4_renderer_shader_stage_artifact_retain(
	te4_renderer_shader_stage_artifact *artifact);
void te4_renderer_shader_stage_artifact_release(
	te4_renderer_shader_stage_artifact *artifact);
uint32_t te4_renderer_shader_stage_artifact_ref_count(
	const te4_renderer_shader_stage_artifact *artifact);
te4_renderer_shader_profile te4_renderer_shader_stage_artifact_profile(
	const te4_renderer_shader_stage_artifact *artifact);
te4_renderer_shader_stage te4_renderer_shader_stage_artifact_stage(
	const te4_renderer_shader_stage_artifact *artifact);
const char *te4_renderer_shader_stage_artifact_source_name(
	const te4_renderer_shader_stage_artifact *artifact);
const char *te4_renderer_shader_stage_artifact_source(
	const te4_renderer_shader_stage_artifact *artifact);
size_t te4_renderer_shader_stage_artifact_source_size(
	const te4_renderer_shader_stage_artifact *artifact);

te4_renderer_status te4_renderer_shader_program_artifact_create(
	const te4_renderer_shader_program_desc *desc,
	te4_renderer_shader_program_artifact **out_artifact);
te4_renderer_status te4_renderer_shader_program_artifact_retain(
	te4_renderer_shader_program_artifact *artifact);
void te4_renderer_shader_program_artifact_release(
	te4_renderer_shader_program_artifact *artifact);
uint32_t te4_renderer_shader_program_artifact_ref_count(
	const te4_renderer_shader_program_artifact *artifact);
const char *te4_renderer_shader_program_artifact_debug_label(
	const te4_renderer_shader_program_artifact *artifact);
te4_renderer_shader_profile te4_renderer_shader_program_artifact_profile(
	const te4_renderer_shader_program_artifact *artifact);
const te4_renderer_shader_stage_artifact *
te4_renderer_shader_program_artifact_vertex_stage(
	const te4_renderer_shader_program_artifact *artifact);
const te4_renderer_shader_stage_artifact *
te4_renderer_shader_program_artifact_fragment_stage(
	const te4_renderer_shader_program_artifact *artifact);
size_t te4_renderer_shader_program_artifact_symbol_count(
	const te4_renderer_shader_program_artifact *artifact);
uint64_t te4_renderer_shader_program_artifact_identity(
	const te4_renderer_shader_program_artifact *artifact);
const te4_renderer_shader_symbol_info *
te4_renderer_shader_program_artifact_symbol_at(
	const te4_renderer_shader_program_artifact *artifact,
	size_t index);
te4_renderer_bool te4_renderer_shader_program_artifact_find_symbol(
	const te4_renderer_shader_program_artifact *artifact,
	const char *name,
	size_t *out_index);
const te4_renderer_shader_manifest *
te4_renderer_shader_program_artifact_manifest(
	const te4_renderer_shader_program_artifact *artifact);
const te4_renderer_shader_normalized_program *
te4_renderer_shader_program_artifact_normalized_program(
	const te4_renderer_shader_program_artifact *artifact);

te4_renderer_status te4_renderer_shader_instance_create(
	te4_renderer_shader_program_artifact *program,
	te4_renderer_shader_instance **out_instance);
te4_renderer_status te4_renderer_shader_instance_clone(
	const te4_renderer_shader_instance *source,
	te4_renderer_shader_instance **out_instance);
void te4_renderer_shader_instance_destroy(
	te4_renderer_shader_instance *instance);
const te4_renderer_shader_program_artifact *
te4_renderer_shader_instance_program(
	const te4_renderer_shader_instance *instance);

te4_renderer_status te4_renderer_shader_instance_set_float_range(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	uint32_t first_element,
	uint32_t element_count,
	const float *values,
	size_t value_count);
te4_renderer_status te4_renderer_shader_instance_set_texture_unit_range(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	uint32_t first_element,
	uint32_t element_count,
	const uint32_t *logical_texture_units,
	size_t logical_texture_unit_count);
te4_renderer_status te4_renderer_shader_instance_clear_value(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index);
te4_renderer_status te4_renderer_shader_instance_clear_layer(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer);
te4_renderer_status te4_renderer_shader_instance_value(
	const te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	te4_renderer_shader_value_view *out_value);

/*
 * Produces backend-neutral, command-safe typed bytes. The payload owns no
 * ShaderInstance/artifact pointer and remains valid after both are destroyed.
 */
te4_renderer_status te4_renderer_shader_draw_payload_create(
	const te4_renderer_shader_draw_payload_desc *desc,
	te4_renderer_shader_draw_payload **out_payload);
te4_renderer_status te4_renderer_shader_draw_payload_retain(
	te4_renderer_shader_draw_payload *payload);
void te4_renderer_shader_draw_payload_release(
	te4_renderer_shader_draw_payload *payload);
uint32_t te4_renderer_shader_draw_payload_ref_count(
	const te4_renderer_shader_draw_payload *payload);
uint64_t te4_renderer_shader_draw_payload_program_identity(
	const te4_renderer_shader_draw_payload *payload);
size_t te4_renderer_shader_draw_payload_value_count(
	const te4_renderer_shader_draw_payload *payload);
te4_renderer_status te4_renderer_shader_draw_payload_value_at(
	const te4_renderer_shader_draw_payload *payload,
	size_t index,
	te4_renderer_shader_draw_value_view *out_value);
uint64_t te4_renderer_shader_draw_payload_hash(
	const te4_renderer_shader_draw_payload *payload);

/*
 * Materializes one immutable artifact for a RendererContext. The returned
 * generation handle owns only a backend-private program; the backend borrows
 * artifact during this synchronous call and must not retain its pointer.
 * Drawability additionally requires an immutable ShaderDrawPayload whose
 * program identity matches this materialized artifact.
 */
te4_renderer_status te4_renderer_context_create_shader_program(
	te4_renderer_context *context,
	const te4_renderer_shader_program_artifact *artifact,
	const char *debug_label,
	te4_renderer_handle *out_program,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_destroy_shader_program(
	te4_renderer_context *context,
	te4_renderer_handle program,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
