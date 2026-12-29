#ifndef TE4_RENDERER_SHADER_MANIFEST_H
#define TE4_RENDERER_SHADER_MANIFEST_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/shader.h"

#ifdef __cplusplus
extern "C" {
#endif

/* R12b adds deterministic preprocessing inputs and the value-uniform target
 * ABI. R12c consumes this immutable declaration view to build a separate
 * normalized program artifact; sampler indices and executable source do not
 * become mutable fields of the manifest itself. */
#define TE4_RENDERER_SHADER_ABI_MANIFEST_VERSION UINT32_C(2)
#define TE4_RENDERER_SHADER_TARGET_ABI_VERSION UINT32_C(1)
#define TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT UINT32_C(0)
#define TE4_RENDERER_SHADER_MANIFEST_MAX_SOURCE_BYTES (1024u * 1024u)
#define TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORMS 1024u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_ELEMENTS 262144u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_IDENTIFIER_BYTES 255u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_DEFINES 256u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_MACROS 512u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_PARAMETERS 64u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_CONDITIONAL_DEPTH 64u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_DEPTH 128u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_STEPS 65536u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_REPLACEMENT_BYTES 4096u
#define TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES (1024u * 1024u)

typedef enum te4_renderer_shader_manifest_diagnostic_code {
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_NONE = 0,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_SOURCE_LIMIT,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNTERMINATED_COMMENT,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_CONDITIONAL,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_TYPE,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_TYPE,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_NAME,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_IDENTIFIER_LIMIT,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_INITIALIZER,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_SEPARATOR,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_DUPLICATE_UNIFORM,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_CROSS_STAGE_MISMATCH,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNBALANCED_SCOPE,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
	TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_TARGET_LAYOUT
} te4_renderer_shader_manifest_diagnostic_code;

typedef struct te4_renderer_shader_source_location {
	te4_renderer_shader_stage stage;
	uint32_t line;
	uint32_t column;
	size_t byte_offset;
} te4_renderer_shader_source_location;

typedef struct te4_renderer_shader_manifest_source_desc {
	te4_renderer_shader_stage stage;
	const char *source_name;
	const char *source;
	size_t source_size;
} te4_renderer_shader_manifest_source_desc;

/* External object-like defines are immutable preprocessing inputs shared by
 * both stages. An empty replacement is a defined marker suitable for
 * #ifdef; checked signed-64 constant expressions are required when a value is
 * consumed by #if or an array length. Host-dependent/unsigned cases return
 * TE4_RENDERER_UNSUPPORTED for later normalized preprocessing. */
typedef struct te4_renderer_shader_manifest_define_desc {
	const char *name;
	const char *replacement;
} te4_renderer_shader_manifest_define_desc;

typedef struct te4_renderer_shader_manifest_desc {
	te4_renderer_shader_profile profile;
	const te4_renderer_shader_manifest_source_desc *sources;
	size_t source_count;
	const te4_renderer_shader_manifest_define_desc *defines;
	size_t define_count;
} te4_renderer_shader_manifest_desc;

typedef struct te4_renderer_shader_manifest_define_info {
	const char *name;
	const char *replacement;
} te4_renderer_shader_manifest_define_info;

typedef struct te4_renderer_shader_manifest_uniform_info {
	const char *name;
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_bool is_array;
	te4_renderer_shader_stage_mask stages;
} te4_renderer_shader_manifest_uniform_info;

/* One std140 value target. size is the complete byte span reserved by the
 * member, including matrix/array stride padding. Samplers do not have a value
 * target; R12c allocates their compiler-facing indices in the independent
 * normalized program artifact. */
typedef struct te4_renderer_shader_manifest_uniform_target_info {
	te4_renderer_shader_stage stage;
	uint32_t uniform_slot;
	uint32_t offset;
	uint32_t size;
	uint32_t base_alignment;
	uint32_t array_stride;
	uint32_t matrix_stride;
} te4_renderer_shader_manifest_uniform_target_info;

typedef struct te4_renderer_shader_manifest_uniform_block_info {
	te4_renderer_shader_stage stage;
	uint32_t uniform_slot;
	uint32_t size;
	uint32_t base_alignment;
} te4_renderer_shader_manifest_uniform_block_info;

typedef struct te4_renderer_shader_manifest_diagnostic {
	te4_renderer_shader_manifest_diagnostic_code code;
	te4_renderer_shader_source_location location;
	char source_name[TE4_RENDERER_ERROR_CAPACITY];
	char message[TE4_RENDERER_ERROR_CAPACITY];
} te4_renderer_shader_manifest_diagnostic;

/* Parses the declaration ABI without invoking a graphics driver. Unsupported
 * legacy constructs return TE4_RENDERER_UNSUPPORTED and no partial manifest,
 * allowing the compatibility frontend to keep that program native-only. */
te4_renderer_status te4_renderer_shader_manifest_create(
	const te4_renderer_shader_manifest_desc *desc,
	te4_renderer_shader_manifest **out_manifest,
	te4_renderer_shader_manifest_diagnostic *diagnostic);
te4_renderer_status te4_renderer_shader_manifest_retain(
	te4_renderer_shader_manifest *manifest);
void te4_renderer_shader_manifest_release(
	te4_renderer_shader_manifest *manifest);
void te4_renderer_shader_manifest_destroy(
	te4_renderer_shader_manifest *manifest);
uint32_t te4_renderer_shader_manifest_ref_count(
	const te4_renderer_shader_manifest *manifest);
uint32_t te4_renderer_shader_manifest_version(
	const te4_renderer_shader_manifest *manifest);
te4_renderer_shader_profile te4_renderer_shader_manifest_profile(
	const te4_renderer_shader_manifest *manifest);
uint64_t te4_renderer_shader_manifest_abi_hash(
	const te4_renderer_shader_manifest *manifest);
uint64_t te4_renderer_shader_manifest_preprocessor_hash(
	const te4_renderer_shader_manifest *manifest);
uint32_t te4_renderer_shader_manifest_target_abi_version(
	const te4_renderer_shader_manifest *manifest);
size_t te4_renderer_shader_manifest_define_count(
	const te4_renderer_shader_manifest *manifest);
const te4_renderer_shader_manifest_define_info *
te4_renderer_shader_manifest_define_at(
	const te4_renderer_shader_manifest *manifest,
	size_t index);
size_t te4_renderer_shader_manifest_uniform_count(
	const te4_renderer_shader_manifest *manifest);
const te4_renderer_shader_manifest_uniform_info *
te4_renderer_shader_manifest_uniform_at(
	const te4_renderer_shader_manifest *manifest,
	size_t index);
te4_renderer_bool te4_renderer_shader_manifest_find_uniform(
	const te4_renderer_shader_manifest *manifest,
	const char *name,
	size_t *out_index);
te4_renderer_bool te4_renderer_shader_manifest_uniform_location(
	const te4_renderer_shader_manifest *manifest,
	size_t uniform_index,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_source_location *out_location);
te4_renderer_bool te4_renderer_shader_manifest_uniform_target(
	const te4_renderer_shader_manifest *manifest,
	size_t uniform_index,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_manifest_uniform_target_info *out_target);
te4_renderer_bool te4_renderer_shader_manifest_uniform_block(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_manifest_uniform_block_info *out_block);
te4_renderer_bool te4_renderer_shader_manifest_contains_stage(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage);
const char *te4_renderer_shader_manifest_stage_source_name(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage);
const char *te4_renderer_shader_manifest_stage_source(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage);
size_t te4_renderer_shader_manifest_stage_source_size(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage);
/* Derived from the exact v2 preprocessing decision used to build the
 * declaration ABI. It lets the R12c normalizer ignore tokens in inactive
 * branches without implementing a second, potentially divergent evaluator. */
te4_renderer_bool te4_renderer_shader_manifest_stage_byte_is_active(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage,
	size_t byte_offset);
te4_renderer_bool te4_renderer_shader_manifest_matches_stage_artifact(
	const te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_stage_artifact *artifact);

#ifdef __cplusplus
}
#endif

#endif
