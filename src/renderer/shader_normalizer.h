#ifndef TE4_RENDERER_SHADER_NORMALIZER_H
#define TE4_RENDERER_SHADER_NORMALIZER_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/shader_manifest.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_RENDERER_SHADER_NORMALIZER_VERSION UINT32_C(5)
#define TE4_RENDERER_SHADER_BINDING_LAYOUT_VERSION UINT32_C(2)
#define TE4_RENDERER_SHADER_COORDINATE_SEMANTICS_VERSION UINT32_C(2)
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_OUTPUT_BYTES (2u * 1024u * 1024u)
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_TOKENS 262144u
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_EDITS 65536u
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACES 1024u
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_SAMPLER_TARGETS 4096u
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACE_TARGETS \
	(TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACES * 2u + 16u)
#define TE4_RENDERER_SHADER_NORMALIZER_MAX_SOURCE_MAP_ENTRIES \
	(TE4_RENDERER_SHADER_NORMALIZER_MAX_EDITS * 2u + 64u)

typedef struct te4_renderer_shader_normalized_program
	te4_renderer_shader_normalized_program;

typedef enum te4_renderer_shader_normalizer_diagnostic_code {
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_NONE = 0,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESERVED_IDENTIFIER,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_COORDINATE_GATE,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERFACE_MISMATCH,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_MISSING_MAIN,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
	TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERNAL_ABI_MISMATCH
} te4_renderer_shader_normalizer_diagnostic_code;

typedef struct te4_renderer_shader_normalizer_diagnostic {
	te4_renderer_shader_normalizer_diagnostic_code code;
	te4_renderer_shader_source_location location;
	char source_name[TE4_RENDERER_ERROR_CAPACITY];
	char message[TE4_RENDERER_ERROR_CAPACITY];
} te4_renderer_shader_normalizer_diagnostic;

typedef struct te4_renderer_shader_normalized_stage_info {
	te4_renderer_shader_stage stage;
	const char *source_name;
	const char *entrypoint;
	const char *source;
	size_t source_size;
	te4_renderer_bool synthesized;
	uint32_t uniform_slot;
	uint32_t uniform_block_size;
} te4_renderer_shader_normalized_stage_info;

typedef struct te4_renderer_shader_sampler_target_info {
	/* name is borrowed from the retained manifest; physical_name is owned by
	 * the normalized program. Both remain valid for the program lifetime. */
	const char *name;
	const char *physical_name;
	te4_renderer_shader_value_type type;
	te4_renderer_shader_stage stage;
	te4_renderer_bool is_array;
	uint32_t element_index;
	uint32_t array_length;
	uint32_t resource_index;
	uint32_t spirv_set;
	uint32_t spirv_binding;
} te4_renderer_shader_sampler_target_info;

typedef enum te4_renderer_shader_interface_direction {
	TE4_RENDERER_SHADER_INTERFACE_INPUT = 1,
	TE4_RENDERER_SHADER_INTERFACE_OUTPUT
} te4_renderer_shader_interface_direction;

typedef struct te4_renderer_shader_interface_target_info {
	/* Borrowed from the immutable normalized artifact. */
	const char *name;
	te4_renderer_shader_value_type type;
	te4_renderer_shader_stage stage;
	te4_renderer_shader_interface_direction direction;
	uint32_t location;
	te4_renderer_bool generated;
} te4_renderer_shader_interface_target_info;

typedef enum te4_renderer_shader_builtin_kind {
	TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION = 1,
	TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT
} te4_renderer_shader_builtin_kind;

typedef struct te4_renderer_shader_builtin_target_info {
	te4_renderer_shader_builtin_kind kind;
	te4_renderer_shader_stage stage;
	uint32_t uniform_slot;
	uint32_t offset;
	uint32_t size;
	uint32_t base_alignment;
	uint32_t matrix_stride;
} te4_renderer_shader_builtin_target_info;

typedef struct te4_renderer_shader_source_map_entry_info {
	te4_renderer_shader_stage stage;
	size_t normalized_offset;
	size_t normalized_length;
	te4_renderer_bool generated;
	te4_renderer_shader_source_location original_location;
	size_t original_length;
} te4_renderer_shader_source_map_entry_info;

typedef struct te4_renderer_shader_mapped_location {
	te4_renderer_bool generated;
	const char *source_name;
	te4_renderer_shader_source_location original_location;
} te4_renderer_shader_mapped_location;

/* Produces compiler-facing modern GLSL without touching a graphics driver.
 * The result always contains vertex and fragment stages; a missing legacy
 * stage is synthesized from the versioned compatibility profile. */
te4_renderer_status te4_renderer_shader_normalize_program(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_normalized_program **out_program,
	te4_renderer_shader_normalizer_diagnostic *diagnostic);
te4_renderer_status te4_renderer_shader_normalized_program_retain(
	te4_renderer_shader_normalized_program *program);
void te4_renderer_shader_normalized_program_release(
	te4_renderer_shader_normalized_program *program);
void te4_renderer_shader_normalized_program_destroy(
	te4_renderer_shader_normalized_program *program);
uint32_t te4_renderer_shader_normalized_program_ref_count(
	const te4_renderer_shader_normalized_program *program);
uint32_t te4_renderer_shader_normalized_program_version(
	const te4_renderer_shader_normalized_program *program);
uint32_t te4_renderer_shader_normalized_program_binding_layout_version(
	const te4_renderer_shader_normalized_program *program);
uint32_t te4_renderer_shader_normalized_program_coordinate_version(
	const te4_renderer_shader_normalized_program *program);
uint64_t te4_renderer_shader_normalized_program_hash(
	const te4_renderer_shader_normalized_program *program);
const te4_renderer_shader_manifest *
te4_renderer_shader_normalized_program_manifest(
	const te4_renderer_shader_normalized_program *program);
te4_renderer_bool te4_renderer_shader_normalized_program_stage(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_normalized_stage_info *out_stage);

size_t te4_renderer_shader_normalized_program_sampler_target_count(
	const te4_renderer_shader_normalized_program *program);
const te4_renderer_shader_sampler_target_info *
te4_renderer_shader_normalized_program_sampler_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index);
te4_renderer_bool te4_renderer_shader_normalized_program_find_sampler_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_sampler_target_info *out_target);
te4_renderer_bool
te4_renderer_shader_normalized_program_find_sampler_element_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	uint32_t element_index,
	te4_renderer_shader_sampler_target_info *out_target);

size_t te4_renderer_shader_normalized_program_interface_target_count(
	const te4_renderer_shader_normalized_program *program);
/* Deterministic order: vertex inputs, vertex outputs, fragment inputs, then
 * fragment outputs; generated compatibility fields are included explicitly. */
const te4_renderer_shader_interface_target_info *
te4_renderer_shader_normalized_program_interface_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index);
te4_renderer_bool te4_renderer_shader_normalized_program_find_interface_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_interface_direction direction,
	te4_renderer_shader_interface_target_info *out_target);

size_t te4_renderer_shader_normalized_program_builtin_target_count(
	const te4_renderer_shader_normalized_program *program);
const te4_renderer_shader_builtin_target_info *
te4_renderer_shader_normalized_program_builtin_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index);

size_t te4_renderer_shader_normalized_program_source_map_count(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage);
te4_renderer_bool te4_renderer_shader_normalized_program_source_map_at(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	size_t index,
	te4_renderer_shader_source_map_entry_info *out_entry);
te4_renderer_bool te4_renderer_shader_normalized_program_map_location(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	uint32_t normalized_line,
	uint32_t normalized_column,
	te4_renderer_shader_mapped_location *out_location);

#ifdef __cplusplus
}
#endif

#endif
