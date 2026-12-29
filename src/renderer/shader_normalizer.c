#include "renderer/shader_normalizer.h"

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef enum te4_renderer_shader_normal_token_kind {
	TE4_RENDERER_SHADER_NORMAL_TOKEN_IDENTIFIER = 1,
	TE4_RENDERER_SHADER_NORMAL_TOKEN_NUMBER,
	TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION
} te4_renderer_shader_normal_token_kind;

typedef struct te4_renderer_shader_normal_token {
	te4_renderer_shader_normal_token_kind kind;
	size_t start;
	size_t end;
	uint32_t line;
	uint32_t column;
	char punctuation;
	te4_renderer_bool active;
} te4_renderer_shader_normal_token;

typedef enum te4_renderer_shader_normal_edit_kind {
	TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE = 1,
	TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK
} te4_renderer_shader_normal_edit_kind;

typedef struct te4_renderer_shader_normal_edit {
	size_t start;
	size_t end;
	te4_renderer_shader_normal_edit_kind kind;
	const char *replacement;
	char *owned_replacement;
} te4_renderer_shader_normal_edit;

typedef struct te4_renderer_shader_identifier_compatibility {
	const char *legacy_name;
	const char *physical_name;
} te4_renderer_shader_identifier_compatibility;

/* These words were legal identifiers in the legacy desktop profile but are
 * keywords in the compiler-facing GLSL 4.50 target. A mapping is activated
 * only when the token is observed in a declaration-name position, so modern
 * syntax such as switch/case is not rewritten. */
static const te4_renderer_shader_identifier_compatibility
te4_renderer_shader_identifier_compatibility_table[] = {
	{ "atomic_uint", "_tome_legacy_atomic_uint" },
	{ "buffer", "_tome_legacy_buffer" },
	{ "case", "_tome_legacy_case" },
	{ "centroid", "_tome_legacy_centroid" },
	{ "coherent", "_tome_legacy_coherent" },
	{ "default", "_tome_legacy_default" },
	{ "flat", "_tome_legacy_flat" },
	{ "layout", "_tome_legacy_layout" },
	{ "noperspective", "_tome_legacy_noperspective" },
	{ "patch", "_tome_legacy_patch" },
	{ "precise", "_tome_legacy_precise" },
	{ "readonly", "_tome_legacy_readonly" },
	{ "restrict", "_tome_legacy_restrict" },
	{ "sample", "_tome_legacy_sample" },
	{ "shared", "_tome_legacy_shared" },
	{ "smooth", "_tome_legacy_smooth" },
	{ "subroutine", "_tome_legacy_subroutine" },
	{ "switch", "_tome_legacy_switch" },
	{ "uint", "_tome_legacy_uint" },
	{ "uvec2", "_tome_legacy_uvec2" },
	{ "uvec3", "_tome_legacy_uvec3" },
	{ "uvec4", "_tome_legacy_uvec4" },
	{ "writeonly", "_tome_legacy_writeonly" }
};

/* GLSL 4.50 treats .length as special syntax. Some legacy drivers accepted a
 * structure member literally named length, so lower only the member
 * declaration and non-call member accesses. Builtin length(...) and modern
 * array.length() calls must remain untouched. */
static const te4_renderer_shader_identifier_compatibility
te4_renderer_shader_member_compatibility_table[] = {
	{ "length", "_tome_legacy_member_length" }
};

typedef enum te4_renderer_shader_interface_kind {
	TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE = 1,
	TE4_RENDERER_SHADER_INTERFACE_VARYING
} te4_renderer_shader_interface_kind;

typedef struct te4_renderer_shader_interface_record {
	char *name;
	char *type_name;
	te4_renderer_shader_interface_kind kind;
	te4_renderer_shader_stage stage;
	uint32_t location;
	te4_renderer_shader_source_location source_location;
} te4_renderer_shader_interface_record;

typedef struct te4_renderer_shader_stage_analysis {
	te4_renderer_shader_stage stage;
	const char *source_name;
	const char *source;
	size_t source_size;
	te4_renderer_shader_normal_token *tokens;
	size_t token_count;
	size_t token_capacity;
	te4_renderer_shader_normal_edit *edits;
	size_t edit_count;
	size_t edit_capacity;
	te4_renderer_shader_interface_record *interfaces;
	size_t interface_count;
	size_t interface_capacity;
	te4_renderer_bool uses_texcoord;
	te4_renderer_bool uses_color;
	te4_renderer_bool uses_vertex;
	te4_renderer_bool uses_normal;
	te4_renderer_bool uses_mvp;
	te4_renderer_bool uses_frag_coord;
} te4_renderer_shader_stage_analysis;

typedef struct te4_renderer_shader_source_map_record {
	te4_renderer_shader_source_map_entry_info info;
	size_t original_offset;
} te4_renderer_shader_source_map_record;

typedef struct te4_renderer_shader_normalized_stage_record {
	te4_renderer_shader_normalized_stage_info info;
	te4_renderer_shader_source_map_record *source_map;
	size_t source_map_count;
	size_t source_map_capacity;
} te4_renderer_shader_normalized_stage_record;

struct te4_renderer_shader_normalized_program {
	uint32_t ref_count;
	uint32_t version;
	uint32_t binding_layout_version;
	uint32_t coordinate_version;
	uint64_t hash;
	te4_renderer_shader_manifest *manifest;
	te4_renderer_shader_normalized_stage_record stages[2];
	te4_renderer_shader_sampler_target_info *sampler_targets;
	size_t sampler_target_count;
	te4_renderer_shader_interface_target_info *interface_targets;
	size_t interface_target_count;
	size_t interface_target_capacity;
	te4_renderer_shader_builtin_target_info *builtin_targets;
	size_t builtin_target_count;
};

typedef struct te4_renderer_shader_output_builder {
	te4_renderer_shader_normalized_stage_record *stage;
	const char *original_source;
	size_t original_source_size;
	char *bytes;
	size_t size;
	size_t capacity;
} te4_renderer_shader_output_builder;

static size_t te4_renderer_shader_normalizer_stage_index(
	te4_renderer_shader_stage stage)
{
	return stage == TE4_RENDERER_SHADER_STAGE_VERTEX ? 0u : 1u;
}

static te4_renderer_shader_source_location
te4_renderer_shader_normalizer_source_location(
	te4_renderer_shader_stage stage,
	const char *source,
	size_t source_size,
	size_t offset)
{
	te4_renderer_shader_source_location location;
	size_t index = 0;

	memset(&location, 0, sizeof(location));
	location.stage = stage;
	location.line = 1;
	location.column = 1;
	if (!source) return location;
	if (offset > source_size) offset = source_size;
	while (index < offset) {
		if (source[index] == '\r') {
			if (index + 1u < offset && source[index + 1u] == '\n') ++index;
			++location.line;
			location.column = 1;
		} else if (source[index] == '\n') {
			++location.line;
			location.column = 1;
		} else {
			++location.column;
		}
		++index;
	}
	location.byte_offset = offset;
	return location;
}

static void te4_renderer_shader_normalizer_clear_diagnostic(
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	if (diagnostic) memset(diagnostic, 0, sizeof(*diagnostic));
}

static void te4_renderer_shader_normalizer_set_diagnostic(
	te4_renderer_shader_normalizer_diagnostic *diagnostic,
	te4_renderer_shader_normalizer_diagnostic_code code,
	te4_renderer_shader_stage stage,
	const char *source_name,
	const char *source,
	size_t source_size,
	size_t offset,
	const char *message)
{
	if (!diagnostic || diagnostic->code !=
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_NONE)
		return;
	diagnostic->code = code;
	diagnostic->location = te4_renderer_shader_normalizer_source_location(
		stage, source, source_size, offset);
	snprintf(diagnostic->source_name, sizeof(diagnostic->source_name), "%s",
		source_name && source_name[0] ? source_name : "shader-source");
	if (message)
		snprintf(diagnostic->message, sizeof(diagnostic->message), "%s",
			message);
}

static char *te4_renderer_shader_normalizer_copy_bytes(
	const char *bytes,
	size_t length)
{
	char *copy;

	if (!bytes || length == SIZE_MAX) return NULL;
	copy = (char *)malloc(length + 1u);
	if (!copy) return NULL;
	memcpy(copy, bytes, length);
	copy[length] = '\0';
	return copy;
}

static te4_renderer_bool te4_renderer_shader_normal_token_equals(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token,
	const char *word)
{
	size_t length;

	if (!analysis || !token || !word ||
		token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_IDENTIFIER)
		return TE4_RENDERER_FALSE;
	length = strlen(word);
	return token->end - token->start == length &&
		memcmp(analysis->source + token->start, word, length) == 0 ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_renderer_shader_normal_slice_equals(
	const char *bytes,
	size_t length,
	const char *word)
{
	size_t word_length = word ? strlen(word) : 0;
	return bytes && word && length == word_length &&
		memcmp(bytes, word, length) == 0 ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static const te4_renderer_shader_identifier_compatibility *
te4_renderer_shader_normalizer_identifier_compatibility(
	const char *bytes,
	size_t length)
{
	size_t index;

	if (!bytes || length == 0) return NULL;
	for (index = 0; index < sizeof(
		te4_renderer_shader_identifier_compatibility_table) / sizeof(
		te4_renderer_shader_identifier_compatibility_table[0]); ++index) {
		const te4_renderer_shader_identifier_compatibility *mapping =
			&te4_renderer_shader_identifier_compatibility_table[index];
		if (strlen(mapping->legacy_name) == length &&
			memcmp(bytes, mapping->legacy_name, length) == 0)
			return mapping;
	}
	return NULL;
}

static const char *te4_renderer_shader_normalizer_physical_identifier(
	const char *logical_name)
{
	const te4_renderer_shader_identifier_compatibility *mapping;

	if (!logical_name) return NULL;
	mapping = te4_renderer_shader_normalizer_identifier_compatibility(
		logical_name, strlen(logical_name));
	return mapping ? mapping->physical_name : logical_name;
}

static te4_renderer_bool
te4_renderer_shader_normalizer_sampler_array_identifier(
	const te4_renderer_shader_manifest *manifest,
	const char *bytes,
	size_t length);

static char *te4_renderer_shader_normalizer_sampler_physical_name(
	const char *logical_name,
	te4_renderer_bool is_array,
	uint32_t resource_index)
{
	char generated[64];
	const char *physical_name;
	int length;

	if (!logical_name) return NULL;
	if (!is_array) {
		physical_name = te4_renderer_shader_normalizer_physical_identifier(
			logical_name);
		return te4_renderer_shader_normalizer_copy_bytes(physical_name,
			strlen(physical_name));
	}
	/* The _tome_ namespace is rejected in addon source, so a compact slot-based
	 * name cannot collide with a logical identifier. Keeping the physical name
	 * independent of the logical spelling also bounds generated identifiers. */
	length = snprintf(generated, sizeof(generated), "_tome_sampler_%u",
		resource_index);
	if (length < 0 || (size_t)length >= sizeof(generated)) return NULL;
	return te4_renderer_shader_normalizer_copy_bytes(generated,
		(size_t)length);
}

static te4_renderer_bool
te4_renderer_shader_normalizer_text_has_reserved_identifier(
	const char *text)
{
	size_t offset = 0;
	size_t length;

	if (!text) return TE4_RENDERER_FALSE;
	length = strlen(text);
	while (offset < length) {
		size_t start;
		if (!isalpha((unsigned char)text[offset]) && text[offset] != '_') {
			++offset;
			continue;
		}
		start = offset++;
		while (offset < length &&
			(isalnum((unsigned char)text[offset]) || text[offset] == '_'))
			++offset;
		if (te4_renderer_shader_normalizer_identifier_compatibility(
			text + start, offset - start))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_bool
te4_renderer_shader_normalizer_text_has_sampler_array_identifier(
	const te4_renderer_shader_manifest *manifest,
	const char *text)
{
	size_t offset = 0;
	size_t length;

	if (!manifest || !text) return TE4_RENDERER_FALSE;
	length = strlen(text);
	while (offset < length) {
		size_t start;
		if (!isalpha((unsigned char)text[offset]) && text[offset] != '_') {
			++offset;
			continue;
		}
		start = offset++;
		while (offset < length &&
			(isalnum((unsigned char)text[offset]) || text[offset] == '_'))
			++offset;
		if (te4_renderer_shader_normalizer_sampler_array_identifier(manifest,
			text + start, offset - start))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_token(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normal_token token,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	if (analysis->token_count >= TE4_RENDERER_SHADER_NORMALIZER_MAX_TOKENS) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, token.start,
			"shader token count exceeds the normalizer limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (analysis->token_count == analysis->token_capacity) {
		size_t capacity = analysis->token_capacity ?
			analysis->token_capacity * 2u : 256u;
		te4_renderer_shader_normal_token *tokens;

		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_TOKENS)
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_TOKENS;
		tokens = (te4_renderer_shader_normal_token *)realloc(analysis->tokens,
			capacity * sizeof(*tokens));
		if (!tokens) return TE4_RENDERER_OUT_OF_MEMORY;
		analysis->tokens = tokens;
		analysis->token_capacity = capacity;
	}
	analysis->tokens[analysis->token_count++] = token;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_edit(
	te4_renderer_shader_stage_analysis *analysis,
	size_t start,
	size_t end,
	te4_renderer_shader_normal_edit_kind kind,
	const char *replacement,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_normal_edit *edit;

	if (!analysis || start >= end || end > analysis->source_size ||
		(kind == TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE && !replacement))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (analysis->edit_count >= TE4_RENDERER_SHADER_NORMALIZER_MAX_EDITS) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, start,
			"shader edit count exceeds the normalizer limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (analysis->edit_count == analysis->edit_capacity) {
		size_t capacity = analysis->edit_capacity ?
			analysis->edit_capacity * 2u : 64u;
		te4_renderer_shader_normal_edit *edits;

		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_EDITS)
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_EDITS;
		edits = (te4_renderer_shader_normal_edit *)realloc(analysis->edits,
			capacity * sizeof(*edits));
		if (!edits) return TE4_RENDERER_OUT_OF_MEMORY;
		analysis->edits = edits;
		analysis->edit_capacity = capacity;
	}
	edit = &analysis->edits[analysis->edit_count++];
	edit->start = start;
	edit->end = end;
	edit->kind = kind;
	edit->replacement = replacement;
	edit->owned_replacement = NULL;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_owned_edit(
	te4_renderer_shader_stage_analysis *analysis,
	size_t start,
	size_t end,
	char *replacement,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_status status;

	if (!replacement) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_shader_normalizer_add_edit(analysis, start, end,
		TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, replacement, diagnostic);
	if (status != TE4_RENDERER_OK) {
		free(replacement);
		return status;
	}
	analysis->edits[analysis->edit_count - 1u].owned_replacement = replacement;
	return TE4_RENDERER_OK;
}

static int te4_renderer_shader_normalizer_compare_edits(
	const void *left,
	const void *right)
{
	const te4_renderer_shader_normal_edit *left_edit =
		(const te4_renderer_shader_normal_edit *)left;
	const te4_renderer_shader_normal_edit *right_edit =
		(const te4_renderer_shader_normal_edit *)right;
	if (left_edit->start < right_edit->start) return -1;
	if (left_edit->start > right_edit->start) return 1;
	if (left_edit->end < right_edit->end) return -1;
	if (left_edit->end > right_edit->end) return 1;
	return 0;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_interface(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_interface_kind kind,
	const te4_renderer_shader_normal_token *type_token,
	const te4_renderer_shader_normal_token *name_token,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_interface_record *record;
	size_t index;

	if (analysis->interface_count >=
		TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACES) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, name_token->start,
			"shader interface count exceeds the normalizer limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	for (index = 0; index < analysis->interface_count; ++index) {
		const te4_renderer_shader_interface_record *existing =
			&analysis->interfaces[index];
		size_t length = name_token->end - name_token->start;
		if (strlen(existing->name) == length &&
			memcmp(existing->name, analysis->source + name_token->start,
				length) == 0) {
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
				analysis->stage, analysis->source_name, analysis->source,
				analysis->source_size, name_token->start,
				"shader interface name is declared more than once");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	if (analysis->interface_count == analysis->interface_capacity) {
		size_t capacity = analysis->interface_capacity ?
			analysis->interface_capacity * 2u : 16u;
		te4_renderer_shader_interface_record *records;

		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACES)
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACES;
		records = (te4_renderer_shader_interface_record *)realloc(
			analysis->interfaces, capacity * sizeof(*records));
		if (!records) return TE4_RENDERER_OUT_OF_MEMORY;
		analysis->interfaces = records;
		analysis->interface_capacity = capacity;
	}
	record = &analysis->interfaces[analysis->interface_count];
	memset(record, 0, sizeof(*record));
	record->name = te4_renderer_shader_normalizer_copy_bytes(
		analysis->source + name_token->start,
		name_token->end - name_token->start);
	record->type_name = te4_renderer_shader_normalizer_copy_bytes(
		analysis->source + type_token->start,
		type_token->end - type_token->start);
	if (!record->name || !record->type_name) {
		free(record->name);
		free(record->type_name);
		memset(record, 0, sizeof(*record));
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	record->kind = kind;
	record->stage = analysis->stage;
	record->source_location =
		te4_renderer_shader_normalizer_source_location(analysis->stage,
			analysis->source, analysis->source_size, name_token->start);
	++analysis->interface_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_shader_normalizer_interface_type(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token)
{
	return te4_renderer_shader_normal_token_equals(analysis, token, "float") ||
		te4_renderer_shader_normal_token_equals(analysis, token, "vec2") ||
		te4_renderer_shader_normal_token_equals(analysis, token, "vec3") ||
		te4_renderer_shader_normal_token_equals(analysis, token, "vec4");
}

static te4_renderer_bool te4_renderer_shader_normalizer_sensitive_directive_word(
	const char *bytes,
	size_t length)
{
	return te4_renderer_shader_normal_slice_equals(bytes, length, "texture2D") ||
		te4_renderer_shader_normal_slice_equals(bytes, length, "texture3D") ||
		(length >= 3u && memcmp(bytes, "gl_", 3u) == 0) ||
		(length >= 6u && memcmp(bytes, "_tome_", 6u) == 0);
}

static te4_renderer_bool
te4_renderer_shader_normalizer_sampler_array_identifier(
	const te4_renderer_shader_manifest *manifest,
	const char *bytes,
	size_t length)
{
	size_t index;

	if (!manifest || !bytes || length == 0) return TE4_RENDERER_FALSE;
	for (index = 0;
		index < te4_renderer_shader_manifest_uniform_count(manifest); ++index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(manifest, index);
		if (uniform && uniform->is_array &&
			te4_renderer_shader_value_type_is_sampler(uniform->type) &&
			strlen(uniform->name) == length &&
			memcmp(uniform->name, bytes, length) == 0)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_bool
te4_renderer_shader_normalizer_skip_extension_trivia(
	const char *source,
	size_t *offset,
	size_t end)
{
	if (!source || !offset || *offset > end) return TE4_RENDERER_FALSE;
	while (*offset < end) {
		if (source[*offset] == ' ' || source[*offset] == '\t' ||
			source[*offset] == '\v' || source[*offset] == '\f') {
			++*offset;
			continue;
		}
		if (*offset + 1u < end && source[*offset] == '/' &&
			source[*offset + 1u] == '/') {
			*offset = end;
			return TE4_RENDERER_TRUE;
		}
		if (*offset + 1u < end && source[*offset] == '/' &&
			source[*offset + 1u] == '*') {
			size_t cursor = *offset + 2u;
			while (cursor + 1u < end &&
				!(source[cursor] == '*' && source[cursor + 1u] == '/'))
				++cursor;
			if (cursor + 1u >= end) return TE4_RENDERER_FALSE;
			*offset = cursor + 2u;
			continue;
		}
		break;
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool
te4_renderer_shader_normalizer_extension_identifier(
	const char *source,
	size_t *offset,
	size_t end,
	size_t *out_start,
	size_t *out_end)
{
	size_t start;

	if (out_start) *out_start = 0;
	if (out_end) *out_end = 0;
	if (!te4_renderer_shader_normalizer_skip_extension_trivia(source, offset,
		end) || *offset >= end ||
		(!isalpha((unsigned char)source[*offset]) && source[*offset] != '_'))
		return TE4_RENDERER_FALSE;
	start = (*offset)++;
	while (*offset < end &&
		(isalnum((unsigned char)source[*offset]) || source[*offset] == '_'))
		++*offset;
	if (out_start) *out_start = start;
	if (out_end) *out_end = *offset;
	return TE4_RENDERER_TRUE;
}

/* GL_EXT_gpu_shader4 supplied integer and bitwise syntax to old desktop GLSL.
 * Those operations are core in the compiler-facing GLSL 4.50 profile. Consume
 * only the exact historical enable directive used by the tracked ToME shaders;
 * every other extension name or behavior remains a fail-closed profile gate. */
static te4_renderer_bool
te4_renderer_shader_normalizer_supported_extension(
	const char *source,
	size_t offset,
	size_t end)
{
	size_t name_start;
	size_t name_end;
	size_t behavior_start;
	size_t behavior_end;

	if (!te4_renderer_shader_normalizer_extension_identifier(source, &offset,
		end, &name_start, &name_end) ||
		!te4_renderer_shader_normal_slice_equals(source + name_start,
			name_end - name_start, "GL_EXT_gpu_shader4") ||
		!te4_renderer_shader_normalizer_skip_extension_trivia(source, &offset,
			end) || offset >= end || source[offset] != ':')
		return TE4_RENDERER_FALSE;
	++offset;
	if (!te4_renderer_shader_normalizer_extension_identifier(source, &offset,
		end, &behavior_start, &behavior_end) ||
		!te4_renderer_shader_normal_slice_equals(source + behavior_start,
			behavior_end - behavior_start, "enable") ||
		!te4_renderer_shader_normalizer_skip_extension_trivia(source, &offset,
			end))
		return TE4_RENDERER_FALSE;
	return offset == end ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_shader_normalizer_directive(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage_analysis *analysis,
	size_t start,
	size_t end,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	const char *source = analysis->source;
	size_t offset = start + 1u;
	size_t word_start;
	size_t word_end;
	te4_renderer_bool active =
		te4_renderer_shader_manifest_stage_byte_is_active(manifest,
			analysis->stage, start);

	while (offset < end && (source[offset] == ' ' || source[offset] == '\t'))
		++offset;
	word_start = offset;
	while (offset < end &&
		(isalnum((unsigned char)source[offset]) || source[offset] == '_'))
		++offset;
	word_end = offset;
	if (!active) return TE4_RENDERER_OK;
	if (te4_renderer_shader_normal_slice_equals(source + word_start,
		word_end - word_start, "version"))
		return te4_renderer_shader_normalizer_add_edit(analysis, start, end,
			TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK, NULL, diagnostic);
	if (te4_renderer_shader_normal_slice_equals(source + word_start,
		word_end - word_start, "extension")) {
		if (te4_renderer_shader_normalizer_supported_extension(source,
			word_end, end))
			return te4_renderer_shader_normalizer_add_edit(analysis, start, end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK, NULL, diagnostic);
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
			analysis->stage, analysis->source_name, source,
			analysis->source_size, start,
			"GLSL extension is outside the explicit legacy profile lowering");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_shader_normal_slice_equals(source + word_start,
		word_end - word_start, "line") ||
		te4_renderer_shader_normal_slice_equals(source + word_start,
			word_end - word_start, "pragma")) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
			analysis->stage, analysis->source_name, source,
			analysis->source_size, start,
			"source #line and #pragma directives are outside normalizer v5");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_shader_normal_slice_equals(source + word_start,
		word_end - word_start, "define")) {
		while (offset < end) {
			if (isalpha((unsigned char)source[offset]) || source[offset] == '_') {
				size_t identifier_start = offset++;
				const te4_renderer_shader_identifier_compatibility *mapping;
				while (offset < end &&
					(isalnum((unsigned char)source[offset]) ||
					 source[offset] == '_'))
					++offset;
				mapping =
					te4_renderer_shader_normalizer_identifier_compatibility(
						source + identifier_start, offset - identifier_start);
				if (mapping) {
					te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
						TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
						analysis->stage, analysis->source_name, source,
						analysis->source_size, identifier_start,
						"macros containing legacy names reserved by modern GLSL require an explicit lowering");
					return TE4_RENDERER_UNSUPPORTED;
				}
				if (te4_renderer_shader_normalizer_sensitive_directive_word(
					source + identifier_start, offset - identifier_start)) {
					te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
						TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
						analysis->stage, analysis->source_name, source,
						analysis->source_size, identifier_start,
						"macros that produce legacy builtin tokens require a later profile revision");
					return TE4_RENDERER_UNSUPPORTED;
				}
				if (te4_renderer_shader_normalizer_sampler_array_identifier(
					manifest, source + identifier_start,
					offset - identifier_start)) {
					te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
						TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
						analysis->stage, analysis->source_name, source,
						analysis->source_size, identifier_start,
						"macros that alias a sampler array cannot be assigned portable element slots");
					return TE4_RENDERER_UNSUPPORTED;
				}
				continue;
			}
			++offset;
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_tokenize(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	const char *source = analysis->source;
	size_t offset = 0;
	uint32_t line = 1;
	uint32_t column = 1;
	te4_renderer_bool line_prefix_is_whitespace = TE4_RENDERER_TRUE;

	while (offset < analysis->source_size) {
		char byte = source[offset];
		if (byte == '\r' || byte == '\n') {
			if (byte == '\r' && offset + 1u < analysis->source_size &&
				source[offset + 1u] == '\n')
				++offset;
			++offset;
			++line;
			column = 1;
			line_prefix_is_whitespace = TE4_RENDERER_TRUE;
			continue;
		}
		if (byte == ' ' || byte == '\t' || byte == '\v' || byte == '\f') {
			++offset;
			++column;
			continue;
		}
		if (byte == '/' && offset + 1u < analysis->source_size &&
			source[offset + 1u] == '/') {
			offset += 2u;
			column += 2u;
			while (offset < analysis->source_size && source[offset] != '\r' &&
				source[offset] != '\n') {
				++offset;
				++column;
			}
			continue;
		}
		if (byte == '/' && offset + 1u < analysis->source_size &&
			source[offset + 1u] == '*') {
			offset += 2u;
			column += 2u;
			while (offset + 1u < analysis->source_size &&
				!(source[offset] == '*' && source[offset + 1u] == '/')) {
				if (source[offset] == '\r' || source[offset] == '\n') {
					if (source[offset] == '\r' &&
						offset + 1u < analysis->source_size &&
						source[offset + 1u] == '\n')
						++offset;
					++offset;
					++line;
					column = 1;
					line_prefix_is_whitespace = TE4_RENDERER_TRUE;
				} else {
					++offset;
					++column;
				}
			}
			if (offset + 1u < analysis->source_size) {
				offset += 2u;
				column += 2u;
			}
			continue;
		}
		if (byte == '#' && line_prefix_is_whitespace) {
			size_t directive_start = offset;
			size_t directive_end;
			te4_renderer_status status;

			for (;;) {
				te4_renderer_bool continued;

				while (offset < analysis->source_size &&
					source[offset] != '\r' && source[offset] != '\n') {
					++offset;
					++column;
				}
				if (offset >= analysis->source_size) break;
				continued = offset > directive_start &&
					source[offset - 1u] == '\\';
				if (!continued) break;
				if (source[offset] == '\r' &&
					offset + 1u < analysis->source_size &&
					source[offset + 1u] == '\n')
					offset += 2u;
				else
					++offset;
				++line;
				column = 1;
			}
			directive_end = offset;
			status = te4_renderer_shader_normalizer_directive(manifest,
				analysis, directive_start, directive_end, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			line_prefix_is_whitespace = TE4_RENDERER_FALSE;
			continue;
		}
		if (byte == '"' || byte == '\'') {
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
				analysis->stage, analysis->source_name, source,
				analysis->source_size, offset,
				"string and character literals are outside legacy shader source v1");
			return TE4_RENDERER_UNSUPPORTED;
		}
		{
			te4_renderer_shader_normal_token token;
			te4_renderer_status status;

			memset(&token, 0, sizeof(token));
			token.start = offset;
			token.line = line;
			token.column = column;
			token.active =
				te4_renderer_shader_manifest_stage_byte_is_active(manifest,
					analysis->stage, offset);
			if (isalpha((unsigned char)byte) || byte == '_') {
				token.kind = TE4_RENDERER_SHADER_NORMAL_TOKEN_IDENTIFIER;
				++offset;
				++column;
				while (offset < analysis->source_size &&
					(isalnum((unsigned char)source[offset]) ||
					 source[offset] == '_')) {
					++offset;
					++column;
				}
			} else if (isdigit((unsigned char)byte) ||
				(byte == '.' && offset + 1u < analysis->source_size &&
				 isdigit((unsigned char)source[offset + 1u]))) {
				token.kind = TE4_RENDERER_SHADER_NORMAL_TOKEN_NUMBER;
				++offset;
				++column;
				while (offset < analysis->source_size &&
					(isalnum((unsigned char)source[offset]) ||
					 source[offset] == '_' || source[offset] == '.')) {
					++offset;
					++column;
				}
			} else {
				token.kind = TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION;
				token.punctuation = byte;
				++offset;
				++column;
			}
			token.end = offset;
			status = te4_renderer_shader_normalizer_add_token(analysis, token,
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
		line_prefix_is_whitespace = TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_OK;
}

static size_t te4_renderer_shader_normalizer_next_active_token(
	const te4_renderer_shader_stage_analysis *analysis,
	size_t index)
{
	while (index < analysis->token_count && !analysis->tokens[index].active)
		++index;
	return index;
}

static size_t te4_renderer_shader_normalizer_previous_active_token(
	const te4_renderer_shader_stage_analysis *analysis,
	size_t index)
{
	while (index > 0) {
		--index;
		if (analysis->tokens[index].active) return index;
	}
	return SIZE_MAX;
}

static te4_renderer_bool te4_renderer_shader_normalizer_declaration_type(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token)
{
	static const char *types[] = {
		"void", "float", "int", "bool",
		"vec2", "vec3", "vec4",
		"ivec2", "ivec3", "ivec4",
		"bvec2", "bvec3", "bvec4",
		"mat2", "mat3", "mat4",
		"sampler1D", "sampler2D", "sampler3D", "samplerCube",
		"sampler1DShadow", "sampler2DShadow"
	};
	size_t index;

	for (index = 0; index < sizeof(types) / sizeof(types[0]); ++index) {
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			types[index]))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_renderer_shader_normalizer_edit_covers_token(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token)
{
	size_t index;

	for (index = 0; index < analysis->edit_count; ++index) {
		if (analysis->edits[index].start <= token->start &&
			analysis->edits[index].end >= token->end)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_renderer_shader_normalizer_token_is_punctuation(
	const te4_renderer_shader_normal_token *token,
	char punctuation)
{
	return token &&
		token->kind == TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION &&
		token->punctuation == punctuation ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

/* Two tracked legacy vertex shaders add a vec3 translation directly to the
 * vec4 fixed-function clip position. Old desktop drivers accepted that width
 * mismatch. Preserve the narrow historical form by adding an explicit zero W
 * component; do not introduce general implicit vector-width conversions. */
static te4_renderer_status
te4_renderer_shader_normalizer_lower_clip_position_vec3_translation(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t token_index;

	if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX)
		return TE4_RENDERER_OK;
	for (token_index = 0; token_index < analysis->token_count; ++token_index) {
		const te4_renderer_shader_normal_token *constructor =
			&analysis->tokens[token_index];
		size_t plus;
		size_t vertex;
		size_t multiply;
		size_t matrix;
		size_t open;
		size_t cursor;
		size_t close = SIZE_MAX;
		unsigned int depth = 0;
		te4_renderer_status status;

		if (!constructor->active ||
			!te4_renderer_shader_normal_token_equals(analysis, constructor,
				"vec3"))
			continue;
		plus = te4_renderer_shader_normalizer_previous_active_token(analysis,
			token_index);
		vertex = plus == SIZE_MAX ? SIZE_MAX :
			te4_renderer_shader_normalizer_previous_active_token(analysis, plus);
		multiply = vertex == SIZE_MAX ? SIZE_MAX :
			te4_renderer_shader_normalizer_previous_active_token(analysis, vertex);
		matrix = multiply == SIZE_MAX ? SIZE_MAX :
			te4_renderer_shader_normalizer_previous_active_token(analysis,
				multiply);
		if (plus == SIZE_MAX || vertex == SIZE_MAX || multiply == SIZE_MAX ||
			matrix == SIZE_MAX ||
			!te4_renderer_shader_normalizer_token_is_punctuation(
				&analysis->tokens[plus], '+') ||
			!te4_renderer_shader_normal_token_equals(analysis,
				&analysis->tokens[vertex], "gl_Vertex") ||
			!te4_renderer_shader_normalizer_token_is_punctuation(
				&analysis->tokens[multiply], '*') ||
			!te4_renderer_shader_normal_token_equals(analysis,
				&analysis->tokens[matrix], "gl_ModelViewProjectionMatrix"))
			continue;
		open = te4_renderer_shader_normalizer_next_active_token(analysis,
			token_index + 1u);
		if (open >= analysis->token_count ||
			!te4_renderer_shader_normalizer_token_is_punctuation(
				&analysis->tokens[open], '('))
			continue;
		for (cursor = open; cursor < analysis->token_count; ++cursor) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[cursor];
			if (!token->active ||
				token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION)
				continue;
			if (token->punctuation == '(') {
				++depth;
			} else if (token->punctuation == ')') {
				if (depth == 0) break;
				--depth;
				if (depth == 0) {
					close = cursor;
					break;
				}
			}
		}
		if (close == SIZE_MAX) continue;
		status = te4_renderer_shader_normalizer_add_edit(analysis,
			constructor->start, constructor->end,
			TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, "vec4", diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		status = te4_renderer_shader_normalizer_add_edit(analysis,
			analysis->tokens[close].start, analysis->tokens[close].end,
			TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, ", 0.0)", diagnostic);
		if (status != TE4_RENDERER_OK) return status;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_bool
te4_renderer_shader_normalizer_struct_member_declaration(
	const te4_renderer_shader_stage_analysis *analysis,
	size_t token_index)
{
	size_t previous;
	size_t cursor = token_index;
	uint32_t nested_braces = 0;

	previous = te4_renderer_shader_normalizer_previous_active_token(analysis,
		token_index);
	if (previous == SIZE_MAX ||
		!te4_renderer_shader_normalizer_declaration_type(analysis,
			&analysis->tokens[previous]))
		return TE4_RENDERER_FALSE;
	while ((cursor = te4_renderer_shader_normalizer_previous_active_token(
		analysis, cursor)) != SIZE_MAX) {
		const te4_renderer_shader_normal_token *token = &analysis->tokens[cursor];
		if (token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION)
			continue;
		if (token->punctuation == '}') {
			++nested_braces;
			continue;
		}
		if (token->punctuation != '{') continue;
		if (nested_braces > 0) {
			--nested_braces;
			continue;
		}
		previous = te4_renderer_shader_normalizer_previous_active_token(
			analysis, cursor);
		if (previous == SIZE_MAX) return TE4_RENDERER_FALSE;
		if (te4_renderer_shader_normal_token_equals(analysis,
			&analysis->tokens[previous], "struct"))
			return TE4_RENDERER_TRUE;
		previous = te4_renderer_shader_normalizer_previous_active_token(
			analysis, previous);
		return previous != SIZE_MAX &&
			te4_renderer_shader_normal_token_equals(analysis,
				&analysis->tokens[previous], "struct");
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_status
te4_renderer_shader_normalizer_lower_member_identifiers(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t mapping_index;

	for (mapping_index = 0; mapping_index < sizeof(
		te4_renderer_shader_member_compatibility_table) / sizeof(
		te4_renderer_shader_member_compatibility_table[0]);
		++mapping_index) {
		const te4_renderer_shader_identifier_compatibility *mapping =
			&te4_renderer_shader_member_compatibility_table[mapping_index];
		te4_renderer_bool declared = TE4_RENDERER_FALSE;
		size_t token_index;

		for (token_index = 0; token_index < analysis->token_count;
			++token_index) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[token_index];
			if (token->active && te4_renderer_shader_normal_token_equals(
				analysis, token, mapping->legacy_name) &&
				te4_renderer_shader_normalizer_struct_member_declaration(
					analysis, token_index)) {
				declared = TE4_RENDERER_TRUE;
				break;
			}
		}
		if (!declared) continue;
		for (token_index = 0; token_index < analysis->token_count;
			++token_index) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[token_index];
			size_t previous;
			size_t next;
			te4_renderer_bool member_access = TE4_RENDERER_FALSE;
			te4_renderer_status status;

			if (!token->active || !te4_renderer_shader_normal_token_equals(
				analysis, token, mapping->legacy_name) ||
				te4_renderer_shader_normalizer_edit_covers_token(analysis, token))
				continue;
			previous = te4_renderer_shader_normalizer_previous_active_token(
				analysis, token_index);
			next = te4_renderer_shader_normalizer_next_active_token(analysis,
				token_index + 1u);
			if (previous != SIZE_MAX &&
				analysis->tokens[previous].kind ==
					TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION &&
				analysis->tokens[previous].punctuation == '.' &&
				(next >= analysis->token_count ||
				 analysis->tokens[next].kind !=
					TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION ||
				 analysis->tokens[next].punctuation != '('))
				member_access = TE4_RENDERER_TRUE;
			if (!member_access &&
				!te4_renderer_shader_normalizer_struct_member_declaration(
					analysis, token_index))
				continue;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				mapping->physical_name, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status
te4_renderer_shader_normalizer_lower_reserved_identifiers(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t mapping_index;

	for (mapping_index = 0; mapping_index < sizeof(
		te4_renderer_shader_identifier_compatibility_table) / sizeof(
		te4_renderer_shader_identifier_compatibility_table[0]);
		++mapping_index) {
		const te4_renderer_shader_identifier_compatibility *mapping =
			&te4_renderer_shader_identifier_compatibility_table[mapping_index];
		te4_renderer_bool declared = TE4_RENDERER_FALSE;
		size_t token_index;

		for (token_index = 0; token_index < analysis->token_count;
			++token_index) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[token_index];
			size_t previous;
			if (!token->active || !te4_renderer_shader_normal_token_equals(
				analysis, token, mapping->legacy_name))
				continue;
			previous = te4_renderer_shader_normalizer_previous_active_token(
				analysis, token_index);
			if (previous != SIZE_MAX &&
				te4_renderer_shader_normalizer_declaration_type(analysis,
					&analysis->tokens[previous])) {
				declared = TE4_RENDERER_TRUE;
				break;
			}
		}
		if (!declared) continue;
		for (token_index = 0; token_index < analysis->token_count;
			++token_index) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[token_index];
			te4_renderer_status status;
			if (!token->active || !te4_renderer_shader_normal_token_equals(
				analysis, token, mapping->legacy_name) ||
				te4_renderer_shader_normalizer_edit_covers_token(analysis, token))
				continue;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				mapping->physical_name, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	return TE4_RENDERER_OK;
}

/* Return the first token in a declaration prefix. Legacy sources occasionally
 * put layout(...) in front of uniform/varying declarations. The manifest
 * intentionally ignores that backend-facing qualifier, so normalization must
 * blank it together with the declaration; leaving a dangling layout(...)
 * before the generated block would produce invalid modern GLSL. */
static size_t te4_renderer_shader_normalizer_declaration_start(
	const te4_renderer_shader_stage_analysis *analysis,
	size_t keyword_index)
{
	size_t start_index = keyword_index;
	size_t cursor = te4_renderer_shader_normalizer_previous_active_token(
		analysis, keyword_index);

	while (cursor != SIZE_MAX &&
		analysis->tokens[cursor].kind ==
			TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION &&
		analysis->tokens[cursor].punctuation == ')') {
		size_t scan = cursor;
		uint32_t depth = 0;
		size_t layout_index;

		for (;;) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[scan];
			if (token->kind ==
				TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION) {
				if (token->punctuation == ')') ++depth;
				else if (token->punctuation == '(') {
					if (depth == 0) return start_index;
					--depth;
					if (depth == 0) break;
				}
			}
			scan = te4_renderer_shader_normalizer_previous_active_token(
				analysis, scan);
			if (scan == SIZE_MAX) return start_index;
		}
		layout_index = te4_renderer_shader_normalizer_previous_active_token(
			analysis, scan);
		if (layout_index == SIZE_MAX ||
			!te4_renderer_shader_normal_token_equals(analysis,
				&analysis->tokens[layout_index], "layout"))
			break;
		start_index = layout_index;
		cursor = te4_renderer_shader_normalizer_previous_active_token(
			analysis, layout_index);
	}
	return start_index;
}

static te4_renderer_bool te4_renderer_shader_normalizer_number_is_zero(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token)
{
	return token && token->kind == TE4_RENDERER_SHADER_NORMAL_TOKEN_NUMBER &&
		token->end - token->start == 1u &&
		analysis->source[token->start] == '0' ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_shader_normalizer_skip_declaration(
	te4_renderer_shader_stage_analysis *analysis,
	size_t keyword_index,
	size_t *out_last_index,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t index = keyword_index + 1u;
	uint32_t bracket_depth = 0;
	uint32_t paren_depth = 0;
	size_t declaration_start =
		te4_renderer_shader_normalizer_declaration_start(analysis,
			keyword_index);

	if (out_last_index) *out_last_index = keyword_index;
	while ((index = te4_renderer_shader_normalizer_next_active_token(
		analysis, index)) < analysis->token_count) {
		const te4_renderer_shader_normal_token *token = &analysis->tokens[index];
		if (token->kind == TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION) {
			if (token->punctuation == '[') ++bracket_depth;
			else if (token->punctuation == ']') {
				if (bracket_depth == 0) break;
				--bracket_depth;
			} else if (token->punctuation == '(') ++paren_depth;
			else if (token->punctuation == ')') {
				if (paren_depth == 0) break;
				--paren_depth;
			} else if (token->punctuation == ';' && bracket_depth == 0 &&
				paren_depth == 0) {
				te4_renderer_status status =
					te4_renderer_shader_normalizer_add_edit(analysis,
						analysis->tokens[declaration_start].start, token->end,
						TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK, NULL,
						diagnostic);
				if (status != TE4_RENDERER_OK) return status;
				if (out_last_index) *out_last_index = index;
				return TE4_RENDERER_OK;
			}
		}
		++index;
	}
	te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERNAL_ABI_MISMATCH,
		analysis->stage, analysis->source_name, analysis->source,
		analysis->source_size, analysis->tokens[keyword_index].start,
		"manifest uniform declaration has no normalizable terminator");
	return TE4_RENDERER_UNSUPPORTED;
}

static te4_renderer_status te4_renderer_shader_normalizer_parse_interface(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage_analysis *analysis,
	size_t keyword_index,
	te4_renderer_shader_interface_kind kind,
	size_t *out_last_index,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t type_index = te4_renderer_shader_normalizer_next_active_token(
		analysis, keyword_index + 1u);
	size_t name_index;
	size_t end_index;
	const te4_renderer_shader_normal_token *type_token;
	const te4_renderer_shader_normal_token *name_token;
	te4_renderer_status status;

	if (out_last_index) *out_last_index = keyword_index;
	if (type_index < analysis->token_count &&
		(te4_renderer_shader_normal_token_equals(analysis,
			&analysis->tokens[type_index], "lowp") ||
		 te4_renderer_shader_normal_token_equals(analysis,
			&analysis->tokens[type_index], "mediump") ||
		 te4_renderer_shader_normal_token_equals(analysis,
			&analysis->tokens[type_index], "highp")))
		type_index = te4_renderer_shader_normalizer_next_active_token(analysis,
			type_index + 1u);
	name_index = te4_renderer_shader_normalizer_next_active_token(analysis,
		type_index + 1u);
	end_index = te4_renderer_shader_normalizer_next_active_token(analysis,
		name_index + 1u);
	if (type_index >= analysis->token_count ||
		name_index >= analysis->token_count ||
		end_index >= analysis->token_count) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, analysis->tokens[keyword_index].start,
			"incomplete legacy shader interface declaration");
		return TE4_RENDERER_UNSUPPORTED;
	}
	type_token = &analysis->tokens[type_index];
	name_token = &analysis->tokens[name_index];
	if (!te4_renderer_shader_normalizer_interface_type(analysis, type_token) ||
		name_token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_IDENTIFIER ||
		analysis->tokens[end_index].kind !=
			TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION ||
		analysis->tokens[end_index].punctuation != ';') {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, analysis->tokens[keyword_index].start,
			"normalizer v5 supports one scalar/vector name per legacy interface declaration");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if ((name_token->end - name_token->start >= 3u &&
		 memcmp(analysis->source + name_token->start, "gl_", 3u) == 0) ||
		(name_token->end - name_token->start >= 6u &&
		 memcmp(analysis->source + name_token->start, "_tome_", 6u) == 0)) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESERVED_IDENTIFIER,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, name_token->start,
			"legacy interface uses a reserved implementation namespace");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (kind == TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE &&
		analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, analysis->tokens[keyword_index].start,
			"legacy attribute declarations are valid only in vertex shaders");
		return TE4_RENDERER_UNSUPPORTED;
	}
	{
		char *name = te4_renderer_shader_normalizer_copy_bytes(
			analysis->source + name_token->start,
			name_token->end - name_token->start);
		size_t uniform_index;
		if (!name) return TE4_RENDERER_OUT_OF_MEMORY;
		if (te4_renderer_shader_manifest_find_uniform(manifest, name,
			&uniform_index)) {
			free(name);
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
				analysis->stage, analysis->source_name, analysis->source,
				analysis->source_size, name_token->start,
				"interface name collides with a logical uniform");
			return TE4_RENDERER_UNSUPPORTED;
		}
		free(name);
	}
	status = te4_renderer_shader_normalizer_add_interface(analysis, kind,
		type_token, name_token, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_shader_normalizer_add_edit(analysis,
		analysis->tokens[te4_renderer_shader_normalizer_declaration_start(
			analysis, keyword_index)].start,
		analysis->tokens[end_index].end,
		TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK, NULL, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	if (out_last_index) *out_last_index = end_index;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_rewrite_texcoord(
	te4_renderer_shader_stage_analysis *analysis,
	size_t token_index,
	size_t *out_last_index,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t left_index = te4_renderer_shader_normalizer_next_active_token(
		analysis, token_index + 1u);
	size_t value_index = te4_renderer_shader_normalizer_next_active_token(
		analysis, left_index + 1u);
	size_t right_index = te4_renderer_shader_normalizer_next_active_token(
		analysis, value_index + 1u);

	if (out_last_index) *out_last_index = token_index;
	if (left_index >= analysis->token_count ||
		value_index >= analysis->token_count ||
		right_index >= analysis->token_count ||
		analysis->tokens[left_index].kind !=
			TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION ||
		analysis->tokens[left_index].punctuation != '[' ||
		!te4_renderer_shader_normalizer_number_is_zero(analysis,
			&analysis->tokens[value_index]) ||
		analysis->tokens[right_index].kind !=
			TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION ||
		analysis->tokens[right_index].punctuation != ']') {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, analysis->tokens[token_index].start,
			"legacy-glsl-v1 supports only gl_TexCoord[0]");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (out_last_index) *out_last_index = right_index;
	analysis->uses_texcoord = TE4_RENDERER_TRUE;
	return te4_renderer_shader_normalizer_add_edit(analysis,
		analysis->tokens[token_index].start,
		analysis->tokens[right_index].end,
		TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, "_tome_texCoord0",
		diagnostic);
}

static te4_renderer_bool te4_renderer_shader_normalizer_sampler_index(
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_normal_token *token,
	uint32_t *out_index)
{
	const char *bytes;
	size_t length;
	size_t offset = 0;
	uint32_t base = 10;
	uint32_t value = 0;

	if (out_index) *out_index = 0;
	if (!analysis || !token || !out_index ||
		token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_NUMBER)
		return TE4_RENDERER_FALSE;
	bytes = analysis->source + token->start;
	length = token->end - token->start;
	if (length == 0) return TE4_RENDERER_FALSE;
	if (bytes[length - 1u] == 'u' || bytes[length - 1u] == 'U') {
		--length;
		if (length == 0) return TE4_RENDERER_FALSE;
	}
	if (length > 2u && bytes[0] == '0' &&
		(bytes[1] == 'x' || bytes[1] == 'X')) {
		base = 16;
		offset = 2u;
	} else if (length > 1u && bytes[0] == '0') {
		base = 8;
		offset = 1u;
	}
	if (offset >= length) return TE4_RENDERER_FALSE;
	for (; offset < length; ++offset) {
		unsigned char byte = (unsigned char)bytes[offset];
		uint32_t digit;

		if (byte >= '0' && byte <= '9') digit = (uint32_t)(byte - '0');
		else if (byte >= 'a' && byte <= 'f')
			digit = (uint32_t)(byte - 'a') + 10u;
		else if (byte >= 'A' && byte <= 'F')
			digit = (uint32_t)(byte - 'A') + 10u;
		else return TE4_RENDERER_FALSE;
		if (digit >= base || value > (UINT32_MAX - digit) / base)
			return TE4_RENDERER_FALSE;
		value = value * base + digit;
	}
	*out_index = value;
	return TE4_RENDERER_TRUE;
}

/* The portable compiler ABI uses dense texture/sampler slots and cannot rely
 * on native descriptor-array semantics. Flatten each statically selected
 * legacy array element to a standalone compiler resource. This preserves the
 * old logical uniform and payload array while giving every physical element a
 * deterministic backend-neutral slot. */
static te4_renderer_status te4_renderer_shader_normalizer_lower_sampler_arrays(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_stage_mask mask;
	uint32_t resource_index = 0;
	size_t uniform_index;

	if (!manifest || !analysis) return TE4_RENDERER_INVALID_ARGUMENT;
	mask = te4_renderer_shader_stage_mask_for(analysis->stage);
	for (uniform_index = 0;
		uniform_index < te4_renderer_shader_manifest_uniform_count(manifest);
		++uniform_index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(manifest, uniform_index);
		size_t token_index;

		if (!uniform || (uniform->stages & mask) == 0 ||
			!te4_renderer_shader_value_type_is_sampler(uniform->type))
			continue;
		if (!uniform->is_array) {
			++resource_index;
			continue;
		}
		for (token_index = 0; token_index < analysis->token_count;
			++token_index) {
			const te4_renderer_shader_normal_token *token =
				&analysis->tokens[token_index];
			size_t previous;
			size_t left;
			size_t element;
			size_t right;
			uint32_t element_index;
			char *physical_name;
			te4_renderer_status status;

			if (!token->active ||
				!te4_renderer_shader_normal_token_equals(analysis, token,
					uniform->name) ||
				te4_renderer_shader_normalizer_edit_covers_token(analysis, token))
				continue;
			previous = te4_renderer_shader_normalizer_previous_active_token(
				analysis, token_index);
			if (previous != SIZE_MAX &&
				te4_renderer_shader_normalizer_token_is_punctuation(
					&analysis->tokens[previous], '.'))
				continue;
			left = te4_renderer_shader_normalizer_next_active_token(analysis,
				token_index + 1u);
			element = te4_renderer_shader_normalizer_next_active_token(analysis,
				left + 1u);
			right = te4_renderer_shader_normalizer_next_active_token(analysis,
				element + 1u);
			if (left >= analysis->token_count ||
				element >= analysis->token_count ||
				right >= analysis->token_count ||
				!te4_renderer_shader_normalizer_token_is_punctuation(
					&analysis->tokens[left], '[') ||
				!te4_renderer_shader_normalizer_sampler_index(analysis,
					&analysis->tokens[element], &element_index) ||
				!te4_renderer_shader_normalizer_token_is_punctuation(
					&analysis->tokens[right], ']') ||
				element_index >= uniform->array_length) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
					analysis->stage, analysis->source_name, analysis->source,
					analysis->source_size, token->start,
					"sampler arrays require a direct in-range integer-literal element index");
				return TE4_RENDERER_UNSUPPORTED;
			}
			physical_name =
				te4_renderer_shader_normalizer_sampler_physical_name(
					uniform->name, TE4_RENDERER_TRUE,
					resource_index + element_index);
			status = te4_renderer_shader_normalizer_add_owned_edit(analysis,
				token->start, analysis->tokens[right].end, physical_name,
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
		resource_index += uniform->array_length;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_analyze_stage(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	uint32_t brace_depth = 0;
	size_t main_count = 0;
	size_t index;
	te4_renderer_status status;

	status = te4_renderer_shader_normalizer_tokenize(manifest, analysis,
		diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	for (index = 0; index < analysis->token_count; ++index) {
		const te4_renderer_shader_normal_token *token = &analysis->tokens[index];
		if (!token->active) continue;
		if (token->kind == TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION) {
			if (token->punctuation == '{') ++brace_depth;
			else if (token->punctuation == '}' && brace_depth != 0) --brace_depth;
			continue;
		}
		if (token->kind != TE4_RENDERER_SHADER_NORMAL_TOKEN_IDENTIFIER)
			continue;
		if (token->end - token->start >= 6u &&
			memcmp(analysis->source + token->start, "_tome_", 6u) == 0) {
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESERVED_IDENTIFIER,
				analysis->stage, analysis->source_name, analysis->source,
				analysis->source_size, token->start,
				"legacy source uses the reserved _tome_ namespace");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (brace_depth == 0 && te4_renderer_shader_normal_token_equals(
			analysis, token, "uniform")) {
			status = te4_renderer_shader_normalizer_skip_declaration(analysis,
				index, &index, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (brace_depth == 0 &&
			(te4_renderer_shader_normal_token_equals(analysis, token,
				"varying") ||
			 te4_renderer_shader_normal_token_equals(analysis, token,
				"attribute"))) {
			te4_renderer_shader_interface_kind kind =
				te4_renderer_shader_normal_token_equals(analysis, token,
					"attribute") ?
				TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE :
				TE4_RENDERER_SHADER_INTERFACE_VARYING;
			status = te4_renderer_shader_normalizer_parse_interface(manifest,
				analysis, index, kind, &index, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (brace_depth == 0 && te4_renderer_shader_normal_token_equals(
			analysis, token, "main")) {
			size_t previous =
				te4_renderer_shader_normalizer_previous_active_token(analysis,
					index);
			size_t next = te4_renderer_shader_normalizer_next_active_token(
				analysis, index + 1u);
			if (previous != SIZE_MAX && next < analysis->token_count &&
				te4_renderer_shader_normal_token_equals(analysis,
					&analysis->tokens[previous], "void") &&
				analysis->tokens[next].kind ==
					TE4_RENDERER_SHADER_NORMAL_TOKEN_PUNCTUATION &&
				analysis->tokens[next].punctuation == '(') {
				++main_count;
				status = te4_renderer_shader_normalizer_add_edit(analysis,
					token->start, token->end,
					TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
					"_tome_legacy_main", diagnostic);
				if (status != TE4_RENDERER_OK) return status;
				continue;
			}
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"texture2D") ||
			te4_renderer_shader_normal_token_equals(analysis, token,
				"texture3D")) {
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, "texture",
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_TexCoord")) {
			status = te4_renderer_shader_normalizer_rewrite_texcoord(analysis,
				index, &index, diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_FragCoord")) {
			size_t previous =
				te4_renderer_shader_normalizer_previous_active_token(analysis,
					index);
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_FRAGMENT) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
					analysis->stage, analysis->source_name, analysis->source,
					analysis->source_size, token->start,
					"gl_FragCoord is valid only in fragment source");
				return TE4_RENDERER_UNSUPPORTED;
			}
			if (previous != SIZE_MAX &&
				te4_renderer_shader_normal_token_equals(analysis,
					&analysis->tokens[previous], "vec4")) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_COORDINATE_GATE,
					analysis->stage, analysis->source_name, analysis->source,
					analysis->source_size, token->start,
					"gl_FragCoord origin or pixel-center redeclarations are outside legacy-glsl-v1 coordinate semantics");
				return TE4_RENDERER_UNSUPPORTED;
			}
			analysis->uses_frag_coord = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				"_tome_LegacyFragCoord", diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_FragColor")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_FRAGMENT) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
					analysis->stage, analysis->source_name, analysis->source,
					analysis->source_size, token->start,
					"gl_FragColor is valid only in fragment source");
				return TE4_RENDERER_UNSUPPORTED;
			}
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, "_tome_fragColor",
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_Color")) {
			analysis->uses_color = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				analysis->stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
					"_tome_vertexColor" : "_tome_color",
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_FrontColor")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
					analysis->stage, analysis->source_name, analysis->source,
					analysis->source_size, token->start,
					"gl_FrontColor lowering is defined only for vertex output");
				return TE4_RENDERER_UNSUPPORTED;
			}
			analysis->uses_color = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE, "_tome_color",
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_Vertex")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX)
				goto unsupported_builtin;
			analysis->uses_vertex = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				"_tome_vertexPosition", diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_MultiTexCoord0")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX)
				goto unsupported_builtin;
			analysis->uses_texcoord = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				"_tome_vertexTexCoord0", diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_ModelViewProjectionMatrix")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX)
				goto unsupported_builtin;
			analysis->uses_mvp = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				"_tome_ModelViewProjectionMatrix", diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_Normal")) {
			if (analysis->stage != TE4_RENDERER_SHADER_STAGE_VERTEX)
				goto unsupported_builtin;
			analysis->uses_normal = TE4_RENDERER_TRUE;
			status = te4_renderer_shader_normalizer_add_edit(analysis,
				token->start, token->end,
				TE4_RENDERER_SHADER_NORMAL_EDIT_REPLACE,
				"_tome_vertexNormal", diagnostic);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (te4_renderer_shader_normal_token_equals(analysis, token,
			"gl_Position")) {
			if (analysis->stage == TE4_RENDERER_SHADER_STAGE_VERTEX) continue;
			goto unsupported_builtin;
		}
		if (token->end - token->start >= 3u &&
			memcmp(analysis->source + token->start, "gl_", 3u) == 0) {
unsupported_builtin:
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
				analysis->stage, analysis->source_name, analysis->source,
				analysis->source_size, token->start,
				"legacy GLSL builtin is outside normalizer v5");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	if (main_count != 1u) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_MISSING_MAIN,
			analysis->stage, analysis->source_name, analysis->source,
			analysis->source_size, 0,
			main_count == 0 ? "shader stage has no global void main" :
			"shader stage declares more than one global void main");
		return TE4_RENDERER_UNSUPPORTED;
	}
	status =
		te4_renderer_shader_normalizer_lower_clip_position_vec3_translation(
			analysis, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_shader_normalizer_lower_sampler_arrays(manifest,
		analysis, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_shader_normalizer_lower_reserved_identifiers(analysis,
		diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_shader_normalizer_lower_member_identifiers(analysis,
		diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	if (analysis->edit_count > 1u)
		qsort(analysis->edits, analysis->edit_count,
			sizeof(*analysis->edits),
			te4_renderer_shader_normalizer_compare_edits);
	for (index = 1; index < analysis->edit_count; ++index) {
		if (analysis->edits[index].start < analysis->edits[index - 1u].end) {
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERNAL_ABI_MISMATCH,
				analysis->stage, analysis->source_name, analysis->source,
				analysis->source_size, analysis->edits[index].start,
				"normalizer produced overlapping source edits");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	return TE4_RENDERER_OK;
}

static void te4_renderer_shader_normalizer_free_analysis(
	te4_renderer_shader_stage_analysis *analysis)
{
	size_t index;

	if (!analysis) return;
	for (index = 0; index < analysis->edit_count; ++index)
		free(analysis->edits[index].owned_replacement);
	for (index = 0; index < analysis->interface_count; ++index) {
		free(analysis->interfaces[index].name);
		free(analysis->interfaces[index].type_name);
	}
	free(analysis->interfaces);
	free(analysis->tokens);
	free(analysis->edits);
	memset(analysis, 0, sizeof(*analysis));
}

static int te4_renderer_shader_normalizer_compare_interfaces(
	const void *left,
	const void *right)
{
	const te4_renderer_shader_interface_record *left_record =
		(const te4_renderer_shader_interface_record *)left;
	const te4_renderer_shader_interface_record *right_record =
		(const te4_renderer_shader_interface_record *)right;
	if (left_record->kind < right_record->kind) return -1;
	if (left_record->kind > right_record->kind) return 1;
	return strcmp(left_record->name, right_record->name);
}

static te4_renderer_shader_interface_record *
te4_renderer_shader_normalizer_find_interface(
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_interface_kind kind,
	const char *name)
{
	size_t index;

	if (!analysis || !name) return NULL;
	for (index = 0; index < analysis->interface_count; ++index) {
		te4_renderer_shader_interface_record *record =
			&analysis->interfaces[index];
		if (record->kind == kind && strcmp(record->name, name) == 0)
			return record;
	}
	return NULL;
}

static te4_renderer_status te4_renderer_shader_normalizer_bind_interfaces(
	te4_renderer_shader_stage_analysis *vertex,
	te4_renderer_shader_stage_analysis *fragment,
	te4_renderer_bool has_vertex,
	te4_renderer_bool has_fragment,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	uint32_t attribute_location = 4;
	uint32_t varying_location = 2;
	size_t index;

	if (has_vertex && vertex->interface_count > 1u)
		qsort(vertex->interfaces, vertex->interface_count,
			sizeof(*vertex->interfaces),
			te4_renderer_shader_normalizer_compare_interfaces);
	if (has_fragment && fragment->interface_count > 1u)
		qsort(fragment->interfaces, fragment->interface_count,
			sizeof(*fragment->interfaces),
			te4_renderer_shader_normalizer_compare_interfaces);
	if (has_vertex) {
		for (index = 0; index < vertex->interface_count; ++index) {
			te4_renderer_shader_interface_record *record =
				&vertex->interfaces[index];
			if (record->kind == TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE)
				record->location = attribute_location++;
			else
				record->location = varying_location++;
		}
	}
	if (has_fragment) {
		for (index = 0; index < fragment->interface_count; ++index) {
			te4_renderer_shader_interface_record *record =
				&fragment->interfaces[index];
			te4_renderer_shader_interface_record *vertex_record;

			if (record->kind != TE4_RENDERER_SHADER_INTERFACE_VARYING) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
					record->stage, fragment->source_name, fragment->source,
					fragment->source_size,
					record->source_location.byte_offset,
					"fragment source contains a non-varying legacy interface");
				return TE4_RENDERER_UNSUPPORTED;
			}
			vertex_record = has_vertex ?
				te4_renderer_shader_normalizer_find_interface(vertex,
					TE4_RENDERER_SHADER_INTERFACE_VARYING, record->name) : NULL;
			if (!vertex_record ||
				strcmp(vertex_record->type_name, record->type_name) != 0) {
				te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERFACE_MISMATCH,
					record->stage, fragment->source_name, fragment->source,
					fragment->source_size,
					record->source_location.byte_offset,
					has_vertex ?
						"fragment varying has no type-matched vertex output" :
						"fragment-only legacy programs cannot synthesize custom varyings");
				return TE4_RENDERER_UNSUPPORTED;
			}
			record->location = vertex_record->location;
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_output_reserve(
	te4_renderer_shader_output_builder *builder,
	size_t additional)
{
	size_t required;
	size_t capacity;
	char *bytes;

	if (!builder || additional >
		TE4_RENDERER_SHADER_NORMALIZER_MAX_OUTPUT_BYTES - builder->size)
		return TE4_RENDERER_UNSUPPORTED;
	required = builder->size + additional;
	if (required <= builder->capacity) return TE4_RENDERER_OK;
	capacity = builder->capacity ? builder->capacity : 4096u;
	while (capacity < required) {
		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_OUTPUT_BYTES / 2u) {
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_OUTPUT_BYTES;
			break;
		}
		capacity *= 2u;
	}
	bytes = (char *)realloc(builder->bytes, capacity + 1u);
	if (!bytes) return TE4_RENDERER_OUT_OF_MEMORY;
	builder->bytes = bytes;
	builder->capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_output_add_map(
	te4_renderer_shader_output_builder *builder,
	size_t normalized_offset,
	size_t normalized_length,
	te4_renderer_bool generated,
	size_t original_offset,
	size_t original_length)
{
	te4_renderer_shader_normalized_stage_record *stage;
	te4_renderer_shader_source_map_record *record;

	if (!builder || normalized_length == 0) return TE4_RENDERER_OK;
	stage = builder->stage;
	if (stage->source_map_count != 0) {
		te4_renderer_shader_source_map_record *previous =
			&stage->source_map[stage->source_map_count - 1u];
		if (previous->info.generated == generated &&
			previous->info.normalized_offset +
				previous->info.normalized_length == normalized_offset &&
			(generated ||
			 (previous->info.normalized_length == previous->info.original_length &&
			  normalized_length == original_length &&
			  previous->original_offset + previous->info.original_length ==
				original_offset))) {
			previous->info.normalized_length += normalized_length;
			if (!generated) previous->info.original_length += original_length;
			return TE4_RENDERER_OK;
		}
	}
	if (stage->source_map_count == stage->source_map_capacity) {
		if (stage->source_map_count >=
			TE4_RENDERER_SHADER_NORMALIZER_MAX_SOURCE_MAP_ENTRIES)
			return TE4_RENDERER_UNSUPPORTED;
		size_t capacity = stage->source_map_capacity ?
			stage->source_map_capacity * 2u : 64u;
		te4_renderer_shader_source_map_record *records;
		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_SOURCE_MAP_ENTRIES)
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_SOURCE_MAP_ENTRIES;
		records =
			(te4_renderer_shader_source_map_record *)realloc(stage->source_map,
				capacity * sizeof(*records));
		if (!records) return TE4_RENDERER_OUT_OF_MEMORY;
		stage->source_map = records;
		stage->source_map_capacity = capacity;
	}
	record = &stage->source_map[stage->source_map_count++];
	memset(record, 0, sizeof(*record));
	record->info.stage = stage->info.stage;
	record->info.normalized_offset = normalized_offset;
	record->info.normalized_length = normalized_length;
	record->info.generated = generated;
	record->original_offset = original_offset;
	if (!generated) {
		record->info.original_location =
			te4_renderer_shader_normalizer_source_location(stage->info.stage,
				builder->original_source, builder->original_source_size,
				original_offset);
		record->info.original_length = original_length;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_output_append(
	te4_renderer_shader_output_builder *builder,
	const char *bytes,
	size_t length,
	te4_renderer_bool generated,
	size_t original_offset,
	size_t original_length)
{
	te4_renderer_status status;
	size_t normalized_offset;

	if (!builder || (!bytes && length != 0)) return TE4_RENDERER_INVALID_ARGUMENT;
	if (length == 0) return TE4_RENDERER_OK;
	status = te4_renderer_shader_output_reserve(builder, length);
	if (status != TE4_RENDERER_OK) return status;
	normalized_offset = builder->size;
	memcpy(builder->bytes + builder->size, bytes, length);
	builder->size += length;
	builder->bytes[builder->size] = '\0';
	return te4_renderer_shader_output_add_map(builder, normalized_offset,
		length, generated, original_offset, original_length);
}

static te4_renderer_status te4_renderer_shader_output_generated(
	te4_renderer_shader_output_builder *builder,
	const char *bytes)
{
	return te4_renderer_shader_output_append(builder, bytes, strlen(bytes),
		TE4_RENDERER_TRUE, 0, 0);
}

static te4_renderer_status te4_renderer_shader_output_format(
	te4_renderer_shader_output_builder *builder,
	const char *format,
	...)
{
	va_list arguments;
	va_list copy;
	int length;
	char *bytes;
	te4_renderer_status status;

	if (!builder || !format) return TE4_RENDERER_INVALID_ARGUMENT;
	va_start(arguments, format);
	va_copy(copy, arguments);
	length = vsnprintf(NULL, 0, format, copy);
	va_end(copy);
	if (length < 0) {
		va_end(arguments);
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	bytes = (char *)malloc((size_t)length + 1u);
	if (!bytes) {
		va_end(arguments);
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	(void)vsnprintf(bytes, (size_t)length + 1u, format, arguments);
	va_end(arguments);
	status = te4_renderer_shader_output_append(builder, bytes, (size_t)length,
		TE4_RENDERER_TRUE, 0, 0);
	free(bytes);
	return status;
}

static te4_renderer_status te4_renderer_shader_output_original(
	te4_renderer_shader_output_builder *builder,
	size_t start,
	size_t end)
{
	if (!builder || start > end || end > builder->original_source_size)
		return TE4_RENDERER_INVALID_ARGUMENT;
	return te4_renderer_shader_output_append(builder,
		builder->original_source + start, end - start, TE4_RENDERER_FALSE,
		start, end - start);
}

static te4_renderer_status te4_renderer_shader_output_blanked(
	te4_renderer_shader_output_builder *builder,
	size_t start,
	size_t end)
{
	char *bytes;
	size_t length;
	size_t index;
	te4_renderer_status status;

	if (!builder || start >= end || end > builder->original_source_size)
		return TE4_RENDERER_INVALID_ARGUMENT;
	length = end - start;
	bytes = (char *)malloc(length);
	if (!bytes) return TE4_RENDERER_OUT_OF_MEMORY;
	for (index = 0; index < length; ++index) {
		char value = builder->original_source[start + index];
		bytes[index] = value == '\r' || value == '\n' ? value : ' ';
	}
	status = te4_renderer_shader_output_append(builder, bytes, length,
		TE4_RENDERER_FALSE, start, length);
	free(bytes);
	return status;
}

static te4_renderer_status te4_renderer_shader_output_transformed_source(
	te4_renderer_shader_output_builder *builder,
	const te4_renderer_shader_stage_analysis *analysis)
{
	size_t offset = 0;
	size_t index;

	for (index = 0; index < analysis->edit_count; ++index) {
		const te4_renderer_shader_normal_edit *edit = &analysis->edits[index];
		te4_renderer_status status;

		if (edit->start < offset) return TE4_RENDERER_INVALID_ARGUMENT;
		status = te4_renderer_shader_output_original(builder, offset,
			edit->start);
		if (status != TE4_RENDERER_OK) return status;
		if (edit->kind == TE4_RENDERER_SHADER_NORMAL_EDIT_BLANK)
			status = te4_renderer_shader_output_blanked(builder, edit->start,
				edit->end);
		else
			status = te4_renderer_shader_output_append(builder,
				edit->replacement, strlen(edit->replacement),
				TE4_RENDERER_FALSE, edit->start, edit->end - edit->start);
		if (status != TE4_RENDERER_OK) return status;
		offset = edit->end;
	}
	return te4_renderer_shader_output_original(builder, offset,
		analysis->source_size);
}

static uint32_t te4_renderer_shader_normalizer_align_up(
	uint32_t value,
	uint32_t alignment)
{
	uint32_t remainder = value % alignment;
	return remainder == 0 ? value : value + (alignment - remainder);
}

static const char *te4_renderer_shader_normalizer_value_type_name(
	te4_renderer_shader_value_type type)
{
	switch (type) {
	case TE4_RENDERER_SHADER_VALUE_FLOAT: return "float";
	case TE4_RENDERER_SHADER_VALUE_VEC2: return "vec2";
	case TE4_RENDERER_SHADER_VALUE_VEC3: return "vec3";
	case TE4_RENDERER_SHADER_VALUE_VEC4: return "vec4";
	case TE4_RENDERER_SHADER_VALUE_MAT3: return "mat3";
	case TE4_RENDERER_SHADER_VALUE_MAT4: return "mat4";
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_2D: return "sampler2D";
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_3D: return "sampler3D";
	default: return NULL;
	}
}

static te4_renderer_bool te4_renderer_shader_normalizer_value_type_from_name(
	const char *name,
	te4_renderer_shader_value_type *out_type)
{
	if (out_type) *out_type = 0;
	if (!name || !out_type) return TE4_RENDERER_FALSE;
	if (strcmp(name, "float") == 0)
		*out_type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	else if (strcmp(name, "vec2") == 0)
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC2;
	else if (strcmp(name, "vec3") == 0)
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC3;
	else if (strcmp(name, "vec4") == 0)
		*out_type = TE4_RENDERER_SHADER_VALUE_VEC4;
	else
		return TE4_RENDERER_FALSE;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_interface_target(
	te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_value_type type,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_interface_direction direction,
	uint32_t location,
	te4_renderer_bool generated,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_interface_target_info *target;
	char *name_copy;

	if (!program || !name || !name[0] ||
		!te4_renderer_shader_stage_is_valid(stage) ||
		(direction != TE4_RENDERER_SHADER_INTERFACE_INPUT &&
		 direction != TE4_RENDERER_SHADER_INTERFACE_OUTPUT))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (program->interface_target_count >=
		TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACE_TARGETS) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
			stage, NULL, NULL, 0, 0,
			"normalized stage interface count exceeds the configured limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (program->interface_target_count ==
		program->interface_target_capacity) {
		size_t capacity = program->interface_target_capacity ?
			program->interface_target_capacity * 2u : 16u;
		te4_renderer_shader_interface_target_info *targets;

		if (capacity > TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACE_TARGETS)
			capacity = TE4_RENDERER_SHADER_NORMALIZER_MAX_INTERFACE_TARGETS;
		targets = (te4_renderer_shader_interface_target_info *)realloc(
			program->interface_targets, capacity * sizeof(*targets));
		if (!targets) return TE4_RENDERER_OUT_OF_MEMORY;
		program->interface_targets = targets;
		program->interface_target_capacity = capacity;
	}
	name_copy = te4_renderer_shader_normalizer_copy_bytes(name, strlen(name));
	if (!name_copy) return TE4_RENDERER_OUT_OF_MEMORY;
	target = &program->interface_targets[program->interface_target_count++];
	memset(target, 0, sizeof(*target));
	target->name = name_copy;
	target->type = type;
	target->stage = stage;
	target->direction = direction;
	target->location = location;
	target->generated = generated;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_add_analysis_target(
	te4_renderer_shader_normalized_program *program,
	const te4_renderer_shader_stage_analysis *analysis,
	const te4_renderer_shader_interface_record *record,
	te4_renderer_shader_interface_direction direction,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_value_type type;

	if (!analysis || !record ||
		!te4_renderer_shader_normalizer_value_type_from_name(record->type_name,
			&type)) {
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE,
			analysis ? analysis->stage : TE4_RENDERER_SHADER_STAGE_VERTEX,
			analysis ? analysis->source_name : NULL,
			analysis ? analysis->source : NULL,
			analysis ? analysis->source_size : 0,
			record ? record->source_location.byte_offset : 0,
			"legacy interface type has no backend-neutral value mapping");
		return TE4_RENDERER_UNSUPPORTED;
	}
	return te4_renderer_shader_normalizer_add_interface_target(program,
		te4_renderer_shader_normalizer_physical_identifier(record->name), type,
		record->stage, direction, record->location,
		TE4_RENDERER_FALSE, diagnostic);
}

static te4_renderer_status te4_renderer_shader_normalizer_prepare_interfaces(
	te4_renderer_shader_normalized_program *program,
	const te4_renderer_shader_stage_analysis analyses[2],
	const te4_renderer_bool present[2],
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_status status;
	size_t index;

#define TE4_ADD_GENERATED_INTERFACE(name_value, type_value, stage_value, direction_value, location_value) \
	do { \
		status = te4_renderer_shader_normalizer_add_interface_target(program, \
			(name_value), (type_value), (stage_value), (direction_value), \
			(location_value), TE4_RENDERER_TRUE, diagnostic); \
		if (status != TE4_RENDERER_OK) return status; \
	} while (0)

	TE4_ADD_GENERATED_INTERFACE("_tome_vertexPosition",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_VERTEX,
		TE4_RENDERER_SHADER_INTERFACE_INPUT, 0u);
	TE4_ADD_GENERATED_INTERFACE("_tome_vertexTexCoord0",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_VERTEX,
		TE4_RENDERER_SHADER_INTERFACE_INPUT, 1u);
	TE4_ADD_GENERATED_INTERFACE("_tome_vertexColor",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_VERTEX,
		TE4_RENDERER_SHADER_INTERFACE_INPUT, 2u);
	if (present[0] && analyses[0].uses_normal) {
		TE4_ADD_GENERATED_INTERFACE("_tome_vertexNormal",
			TE4_RENDERER_SHADER_VALUE_VEC3, TE4_RENDERER_SHADER_STAGE_VERTEX,
			TE4_RENDERER_SHADER_INTERFACE_INPUT, 3u);
	}
	if (present[0]) {
		for (index = 0; index < analyses[0].interface_count; ++index) {
			const te4_renderer_shader_interface_record *record =
				&analyses[0].interfaces[index];
			if (record->kind != TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE)
				continue;
			status = te4_renderer_shader_normalizer_add_analysis_target(program,
				&analyses[0], record, TE4_RENDERER_SHADER_INTERFACE_INPUT,
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	TE4_ADD_GENERATED_INTERFACE("_tome_texCoord0",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_VERTEX,
		TE4_RENDERER_SHADER_INTERFACE_OUTPUT, 0u);
	TE4_ADD_GENERATED_INTERFACE("_tome_color",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_VERTEX,
		TE4_RENDERER_SHADER_INTERFACE_OUTPUT, 1u);
	if (present[0]) {
		for (index = 0; index < analyses[0].interface_count; ++index) {
			const te4_renderer_shader_interface_record *record =
				&analyses[0].interfaces[index];
			if (record->kind != TE4_RENDERER_SHADER_INTERFACE_VARYING)
				continue;
			status = te4_renderer_shader_normalizer_add_analysis_target(program,
				&analyses[0], record, TE4_RENDERER_SHADER_INTERFACE_OUTPUT,
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	TE4_ADD_GENERATED_INTERFACE("_tome_texCoord0",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_FRAGMENT,
		TE4_RENDERER_SHADER_INTERFACE_INPUT, 0u);
	TE4_ADD_GENERATED_INTERFACE("_tome_color",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_FRAGMENT,
		TE4_RENDERER_SHADER_INTERFACE_INPUT, 1u);
	if (present[1]) {
		for (index = 0; index < analyses[1].interface_count; ++index) {
			const te4_renderer_shader_interface_record *record =
				&analyses[1].interfaces[index];
			status = te4_renderer_shader_normalizer_add_analysis_target(program,
				&analyses[1], record, TE4_RENDERER_SHADER_INTERFACE_INPUT,
				diagnostic);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	TE4_ADD_GENERATED_INTERFACE("_tome_fragColor",
		TE4_RENDERER_SHADER_VALUE_VEC4, TE4_RENDERER_SHADER_STAGE_FRAGMENT,
		TE4_RENDERER_SHADER_INTERFACE_OUTPUT, 0u);

#undef TE4_ADD_GENERATED_INTERFACE
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_prepare_targets(
	te4_renderer_shader_normalized_program *program,
	te4_renderer_bool uses_frag_coord,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t sampler_count = 0;
	size_t uniform_index;
	size_t stage_index;
	te4_renderer_shader_stage sampler_limit_stage =
		TE4_RENDERER_SHADER_STAGE_VERTEX;
	te4_renderer_shader_manifest_uniform_block_info block;
	uint32_t vertex_value_size = 0;
	uint32_t fragment_value_size = 0;
	size_t builtin_count = uses_frag_coord ? 2u : 1u;

	for (uniform_index = 0;
		uniform_index < te4_renderer_shader_manifest_uniform_count(
			program->manifest); ++uniform_index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(program->manifest,
				uniform_index);
		if (!uniform || !te4_renderer_shader_value_type_is_sampler(
			uniform->type))
			continue;
		if ((uniform->stages & TE4_RENDERER_SHADER_STAGE_MASK_VERTEX) != 0) {
			if ((size_t)uniform->array_length >
				TE4_RENDERER_SHADER_NORMALIZER_MAX_SAMPLER_TARGETS -
					sampler_count) {
				sampler_limit_stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
				goto sampler_limit;
			}
			sampler_count += uniform->array_length;
		}
		if ((uniform->stages & TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT) != 0) {
			if ((size_t)uniform->array_length >
				TE4_RENDERER_SHADER_NORMALIZER_MAX_SAMPLER_TARGETS -
					sampler_count) {
				sampler_limit_stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
				goto sampler_limit;
			}
			sampler_count += uniform->array_length;
		}
	}
	if (sampler_count != 0) {
		program->sampler_targets =
			(te4_renderer_shader_sampler_target_info *)calloc(sampler_count,
				sizeof(*program->sampler_targets));
		if (!program->sampler_targets) return TE4_RENDERER_OUT_OF_MEMORY;
	}
	for (stage_index = 0; stage_index < 2; ++stage_index) {
		te4_renderer_shader_stage stage = stage_index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		te4_renderer_shader_stage_mask mask =
			te4_renderer_shader_stage_mask_for(stage);
		uint32_t resource_index = 0;

		for (uniform_index = 0;
			uniform_index < te4_renderer_shader_manifest_uniform_count(
				program->manifest); ++uniform_index) {
			const te4_renderer_shader_manifest_uniform_info *uniform =
				te4_renderer_shader_manifest_uniform_at(program->manifest,
					uniform_index);
			uint32_t element_index;

			if (!uniform || (uniform->stages & mask) == 0 ||
				!te4_renderer_shader_value_type_is_sampler(uniform->type))
				continue;
			for (element_index = 0; element_index < uniform->array_length;
				++element_index) {
				te4_renderer_shader_sampler_target_info *target;

				if (!program->sampler_targets ||
					program->sampler_target_count >= sampler_count) {
					te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
						TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERNAL_ABI_MISMATCH,
						stage,
						te4_renderer_shader_manifest_stage_source_name(
							program->manifest, stage),
						te4_renderer_shader_manifest_stage_source(
							program->manifest, stage),
						te4_renderer_shader_manifest_stage_source_size(
							program->manifest, stage),
						0,
						"sampler target allocation disagrees with the manifest");
					return TE4_RENDERER_UNSUPPORTED;
				}
				target = &program->sampler_targets[
					program->sampler_target_count];
				target->name = uniform->name;
				target->physical_name =
					te4_renderer_shader_normalizer_sampler_physical_name(
						uniform->name, uniform->is_array, resource_index);
				if (!target->physical_name)
					return TE4_RENDERER_OUT_OF_MEMORY;
				target->type = uniform->type;
				target->stage = stage;
				target->is_array = uniform->is_array;
				target->element_index = element_index;
				target->array_length = uniform->array_length;
				target->resource_index = resource_index;
				target->spirv_set =
					stage == TE4_RENDERER_SHADER_STAGE_VERTEX ? 0u : 2u;
				target->spirv_binding = resource_index;
				++program->sampler_target_count;
				++resource_index;
			}
		}
	}
	program->builtin_targets =
		(te4_renderer_shader_builtin_target_info *)calloc(builtin_count,
			sizeof(*program->builtin_targets));
	if (!program->builtin_targets) return TE4_RENDERER_OUT_OF_MEMORY;
	program->builtin_target_count = builtin_count;
	if (te4_renderer_shader_manifest_uniform_block(program->manifest,
		TE4_RENDERER_SHADER_STAGE_VERTEX, &block))
		vertex_value_size = block.size;
	vertex_value_size = te4_renderer_shader_normalizer_align_up(
		vertex_value_size, 16u);
	if (vertex_value_size >
		TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES - 64u) {
		const char *source_name =
			te4_renderer_shader_manifest_stage_source_name(program->manifest,
				TE4_RENDERER_SHADER_STAGE_VERTEX);
		const char *source = te4_renderer_shader_manifest_stage_source(
			program->manifest, TE4_RENDERER_SHADER_STAGE_VERTEX);
		size_t source_size = te4_renderer_shader_manifest_stage_source_size(
			program->manifest, TE4_RENDERER_SHADER_STAGE_VERTEX);
		te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
			TE4_RENDERER_SHADER_STAGE_VERTEX, source_name, source,
			source_size, 0,
			"generated vertex builtins exceed the slot-zero uniform block limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	program->builtin_targets[0].kind =
		TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION;
	program->builtin_targets[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	program->builtin_targets[0].uniform_slot =
		TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
	program->builtin_targets[0].offset =
		vertex_value_size;
	program->builtin_targets[0].size = 64u;
	program->builtin_targets[0].base_alignment = 16u;
	program->builtin_targets[0].matrix_stride = 16u;
	program->stages[0].info.uniform_slot =
		TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
	program->stages[0].info.uniform_block_size =
		program->builtin_targets[0].offset + 64u;
	program->stages[1].info.uniform_slot =
		TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
	if (te4_renderer_shader_manifest_uniform_block(program->manifest,
		TE4_RENDERER_SHADER_STAGE_FRAGMENT, &block))
		fragment_value_size = block.size;
	program->stages[1].info.uniform_block_size = fragment_value_size;
	if (uses_frag_coord) {
		te4_renderer_shader_builtin_target_info *target =
			&program->builtin_targets[1];
		uint32_t target_offset = te4_renderer_shader_normalizer_align_up(
			fragment_value_size, 8u);
		uint32_t target_block_size;

		if (target_offset >
			TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES - 8u) {
			const char *source_name =
				te4_renderer_shader_manifest_stage_source_name(program->manifest,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT);
			const char *source = te4_renderer_shader_manifest_stage_source(
				program->manifest, TE4_RENDERER_SHADER_STAGE_FRAGMENT);
			size_t source_size =
				te4_renderer_shader_manifest_stage_source_size(program->manifest,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT);
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, source_name, source,
				source_size, 0,
				"generated fragment coordinate builtins exceed the slot-zero uniform block limit");
			return TE4_RENDERER_UNSUPPORTED;
		}
		target_block_size = te4_renderer_shader_normalizer_align_up(
			target_offset + 8u, 16u);
		if (target_block_size >
			TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES) {
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT,
				te4_renderer_shader_manifest_stage_source_name(program->manifest,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT),
				te4_renderer_shader_manifest_stage_source(program->manifest,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT),
				te4_renderer_shader_manifest_stage_source_size(program->manifest,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT), 0,
				"generated fragment coordinate block alignment exceeds the slot-zero limit");
			return TE4_RENDERER_UNSUPPORTED;
		}
		target->kind =
			TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT;
		target->stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		target->uniform_slot = TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
		target->offset = target_offset;
		target->size = 8u;
		target->base_alignment = 8u;
		target->matrix_stride = 0u;
		program->stages[1].info.uniform_block_size = target_block_size;
	}
	return TE4_RENDERER_OK;

sampler_limit:
	te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
		sampler_limit_stage,
		te4_renderer_shader_manifest_stage_source_name(program->manifest,
			sampler_limit_stage),
		te4_renderer_shader_manifest_stage_source(program->manifest,
			sampler_limit_stage),
		te4_renderer_shader_manifest_stage_source_size(program->manifest,
			sampler_limit_stage),
		0, "sampler target count exceeds the portable resource limit");
	return TE4_RENDERER_UNSUPPORTED;
}

static te4_renderer_status te4_renderer_shader_normalizer_emit_defines(
	te4_renderer_shader_output_builder *builder,
	const te4_renderer_shader_manifest *manifest)
{
	size_t index;

	for (index = 0;
		index < te4_renderer_shader_manifest_define_count(manifest); ++index) {
		const te4_renderer_shader_manifest_define_info *define =
			te4_renderer_shader_manifest_define_at(manifest, index);
		te4_renderer_status status;
		if (!define) return TE4_RENDERER_INVALID_ARGUMENT;
		status = te4_renderer_shader_output_format(builder,
			define->replacement[0] ? "#define %s %s\n" : "#define %s\n",
			define->name, define->replacement);
		if (status != TE4_RENDERER_OK) return status;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_emit_interfaces(
	te4_renderer_shader_output_builder *builder,
	const te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_stage stage,
	te4_renderer_bool synthesized)
{
	size_t index;
	te4_renderer_status status;

	if (stage == TE4_RENDERER_SHADER_STAGE_VERTEX) {
		status = te4_renderer_shader_output_generated(builder,
			"layout(location = 0) in vec4 _tome_vertexPosition;\n"
			"layout(location = 1) in vec4 _tome_vertexTexCoord0;\n"
			"layout(location = 2) in vec4 _tome_vertexColor;\n");
		if (status != TE4_RENDERER_OK) return status;
		if (!synthesized && analysis && analysis->uses_normal) {
			status = te4_renderer_shader_output_generated(builder,
				"layout(location = 3) in vec3 _tome_vertexNormal;\n");
			if (status != TE4_RENDERER_OK) return status;
		}
		status = te4_renderer_shader_output_generated(builder,
			"layout(location = 0) out vec4 _tome_texCoord0;\n"
			"layout(location = 1) out vec4 _tome_color;\n");
		if (status != TE4_RENDERER_OK) return status;
	} else {
		status = te4_renderer_shader_output_generated(builder,
			"layout(location = 0) in vec4 _tome_texCoord0;\n"
			"layout(location = 1) in vec4 _tome_color;\n"
			"layout(location = 0) out vec4 _tome_fragColor;\n");
		if (status != TE4_RENDERER_OK) return status;
	}
	if (synthesized || !analysis) return TE4_RENDERER_OK;
	for (index = 0; index < analysis->interface_count; ++index) {
		const te4_renderer_shader_interface_record *record =
			&analysis->interfaces[index];
		const char *direction;

		if (stage == TE4_RENDERER_SHADER_STAGE_VERTEX)
			direction = record->kind ==
				TE4_RENDERER_SHADER_INTERFACE_ATTRIBUTE ? "in" : "out";
		else
			direction = "in";
		status = te4_renderer_shader_output_format(builder,
			"layout(location = %u) %s %s %s;\n", record->location,
			direction, record->type_name,
			te4_renderer_shader_normalizer_physical_identifier(record->name));
		if (status != TE4_RENDERER_OK) return status;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_emit_uniform_block(
	te4_renderer_shader_output_builder *builder,
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage)
{
	size_t stage_index = te4_renderer_shader_normalizer_stage_index(stage);
	te4_renderer_shader_stage_mask mask =
		te4_renderer_shader_stage_mask_for(stage);
	uint32_t set = stage == TE4_RENDERER_SHADER_STAGE_VERTEX ? 1u : 3u;
	size_t index;
	te4_renderer_status status;

	if (program->stages[stage_index].info.uniform_block_size == 0)
		return TE4_RENDERER_OK;
	status = te4_renderer_shader_output_format(builder,
		"layout(std140, set = %u, binding = 0) uniform %s {\n", set,
		stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			"_tome_VertexUniforms" : "_tome_FragmentUniforms");
	if (status != TE4_RENDERER_OK) return status;
	for (index = 0;
		index < te4_renderer_shader_manifest_uniform_count(program->manifest);
		++index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(program->manifest, index);
		te4_renderer_shader_manifest_uniform_target_info target;
		const char *type_name;

		if (!uniform || (uniform->stages & mask) == 0 ||
			te4_renderer_shader_value_type_is_sampler(uniform->type))
			continue;
		if (!te4_renderer_shader_manifest_uniform_target(program->manifest,
			index, stage, &target))
			return TE4_RENDERER_INVALID_ARGUMENT;
		type_name = te4_renderer_shader_normalizer_value_type_name(uniform->type);
		if (!type_name) return TE4_RENDERER_INVALID_ARGUMENT;
		status = uniform->is_array ?
			te4_renderer_shader_output_format(builder,
				"    layout(offset = %u) %s %s[%u];\n", target.offset,
				type_name,
				te4_renderer_shader_normalizer_physical_identifier(uniform->name),
				uniform->array_length) :
			te4_renderer_shader_output_format(builder,
				"    layout(offset = %u) %s %s;\n", target.offset,
				type_name,
				te4_renderer_shader_normalizer_physical_identifier(uniform->name));
		if (status != TE4_RENDERER_OK) return status;
	}
	for (index = 0; index < program->builtin_target_count; ++index) {
		const te4_renderer_shader_builtin_target_info *builtin =
			&program->builtin_targets[index];
		if (builtin->stage != stage) continue;
		if (builtin->kind ==
			TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION) {
			status = te4_renderer_shader_output_format(builder,
				"    layout(offset = %u) mat4 _tome_ModelViewProjectionMatrix;\n",
				builtin->offset);
		} else if (builtin->kind ==
			TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT) {
			status = te4_renderer_shader_output_format(builder,
				"    layout(offset = %u) vec2 _tome_RenderTargetPixelExtent;\n",
				builtin->offset);
		} else {
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (status != TE4_RENDERER_OK) return status;
	}
	return te4_renderer_shader_output_generated(builder, "};\n");
}

static te4_renderer_status te4_renderer_shader_normalizer_emit_samplers(
	te4_renderer_shader_output_builder *builder,
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage)
{
	size_t index;

	for (index = 0; index < program->sampler_target_count; ++index) {
		const te4_renderer_shader_sampler_target_info *target =
			&program->sampler_targets[index];
		const char *type_name;
		te4_renderer_status status;
		if (target->stage != stage) continue;
		type_name = te4_renderer_shader_normalizer_value_type_name(target->type);
		if (!type_name) return TE4_RENDERER_INVALID_ARGUMENT;
		status = te4_renderer_shader_output_format(builder,
			"layout(set = %u, binding = %u) uniform %s %s;\n",
			target->spirv_set, target->spirv_binding, type_name,
			target->physical_name);
		if (status != TE4_RENDERER_OK) return status;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_normalizer_generate_stage(
	te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage_analysis *analysis,
	te4_renderer_shader_stage stage,
	te4_renderer_bool synthesized,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	size_t stage_index = te4_renderer_shader_normalizer_stage_index(stage);
	te4_renderer_shader_normalized_stage_record *record =
		&program->stages[stage_index];
	te4_renderer_shader_output_builder builder;
	const char *source_name = synthesized ?
		(stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			"_tome_default_legacy.vert" : "_tome_default_legacy.frag") :
		analysis->source_name;
	te4_renderer_status status;

	memset(&builder, 0, sizeof(builder));
	record->info.stage = stage;
	record->info.entrypoint = "main";
	record->info.synthesized = synthesized;
	record->info.source_name =
		te4_renderer_shader_normalizer_copy_bytes(source_name,
			strlen(source_name));
	if (!record->info.source_name) return TE4_RENDERER_OUT_OF_MEMORY;
	builder.stage = record;
	builder.original_source = synthesized ? NULL : analysis->source;
	builder.original_source_size = synthesized ? 0 : analysis->source_size;
	status = te4_renderer_shader_output_format(&builder,
		"#version 450\n"
		"// generated by T-Engine legacy-glsl-v1 normalizer v%u\n"
		"#line 1 1\n",
		TE4_RENDERER_SHADER_NORMALIZER_VERSION);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_normalizer_emit_defines(&builder,
			program->manifest);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_normalizer_emit_interfaces(&builder,
			analysis, stage, synthesized);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_normalizer_emit_uniform_block(&builder,
			program, stage);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_normalizer_emit_samplers(&builder,
			program, stage);
	if (status == TE4_RENDERER_OK &&
		stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT && !synthesized &&
		analysis && analysis->uses_frag_coord)
		status = te4_renderer_shader_output_generated(&builder,
			"vec4 _tome_LegacyFragCoord;\n");
	if (status == TE4_RENDERER_OK && !synthesized) {
		status = te4_renderer_shader_output_generated(&builder, "#line 1 0\n");
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_shader_output_transformed_source(&builder,
				analysis);
		if (status == TE4_RENDERER_OK && builder.size != 0 &&
			builder.bytes[builder.size - 1u] != '\n')
			status = te4_renderer_shader_output_generated(&builder, "\n");
	} else if (status == TE4_RENDERER_OK) {
		status = stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			te4_renderer_shader_output_generated(&builder,
				"void _tome_legacy_main(void) { }\n") :
			te4_renderer_shader_output_generated(&builder,
				"void _tome_legacy_main(void) { _tome_fragColor = _tome_color; }\n");
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_output_generated(&builder, "#line 1 1\n");
	if (status == TE4_RENDERER_OK && stage == TE4_RENDERER_SHADER_STAGE_VERTEX)
		status = te4_renderer_shader_output_generated(&builder,
			"void main(void) {\n"
			"    _tome_texCoord0 = _tome_vertexTexCoord0;\n"
			"    _tome_color = _tome_vertexColor;\n"
			"    gl_Position = _tome_ModelViewProjectionMatrix * _tome_vertexPosition;\n"
			"    _tome_legacy_main();\n"
			"}\n");
	else if (status == TE4_RENDERER_OK && analysis &&
		analysis->uses_frag_coord)
		status = te4_renderer_shader_output_generated(&builder,
			"void main(void) {\n"
			"    _tome_fragColor = vec4(0.0, 0.0, 0.0, 1.0);\n"
			"    _tome_LegacyFragCoord = vec4(gl_FragCoord.x, "
				"_tome_RenderTargetPixelExtent.y - gl_FragCoord.y, "
				"gl_FragCoord.z, gl_FragCoord.w);\n"
			"    _tome_legacy_main();\n"
			"}\n");
	else if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_output_generated(&builder,
			"void main(void) {\n"
			"    _tome_fragColor = vec4(0.0, 0.0, 0.0, 1.0);\n"
			"    _tome_legacy_main();\n"
			"}\n");
	if (status != TE4_RENDERER_OK) {
		if (status == TE4_RENDERER_UNSUPPORTED)
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
				stage, source_name, synthesized ? NULL : analysis->source,
				synthesized ? 0 : analysis->source_size, 0,
				"normalized shader output exceeds the configured limit");
		free(builder.bytes);
		return status;
	}
	record->info.source = builder.bytes;
	record->info.source_size = builder.size;
	return TE4_RENDERER_OK;
}

static uint64_t te4_renderer_shader_normalizer_hash_bytes(
	uint64_t hash,
	const void *bytes,
	size_t byte_count)
{
	const uint8_t *data = (const uint8_t *)bytes;
	size_t index;

	for (index = 0; index < byte_count; ++index) {
		hash ^= data[index];
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static uint64_t te4_renderer_shader_normalizer_hash_u64(
	uint64_t hash,
	uint64_t value)
{
	uint32_t shift;
	for (shift = 0; shift < 64; shift += 8) {
		uint8_t byte = (uint8_t)((value >> shift) & UINT64_C(0xff));
		hash = te4_renderer_shader_normalizer_hash_bytes(hash, &byte, 1u);
	}
	return hash;
}

static uint64_t te4_renderer_shader_normalizer_compute_hash(
	const te4_renderer_shader_normalized_program *program)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	hash = te4_renderer_shader_normalizer_hash_u64(hash, program->version);
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		program->binding_layout_version);
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		program->coordinate_version);
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		te4_renderer_shader_manifest_abi_hash(program->manifest));
	for (index = 0; index < 2; ++index) {
		const te4_renderer_shader_normalized_stage_info *stage =
			&program->stages[index].info;
		const te4_renderer_shader_normalized_stage_record *stage_record =
			&program->stages[index];
		size_t entrypoint_length = strlen(stage->entrypoint);
		size_t map_index;
		hash = te4_renderer_shader_normalizer_hash_u64(hash, stage->stage);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			entrypoint_length);
		hash = te4_renderer_shader_normalizer_hash_bytes(hash,
			stage->entrypoint, entrypoint_length);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			stage->synthesized);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			stage->uniform_slot);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			stage->uniform_block_size);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			stage->source_size);
		hash = te4_renderer_shader_normalizer_hash_bytes(hash, stage->source,
			stage->source_size);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			stage_record->source_map_count);
		for (map_index = 0; map_index < stage_record->source_map_count;
			++map_index) {
			const te4_renderer_shader_source_map_entry_info *map =
				&stage_record->source_map[map_index].info;
			hash = te4_renderer_shader_normalizer_hash_u64(hash, map->stage);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->normalized_offset);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->normalized_length);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->generated);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->original_location.stage);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->original_location.line);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->original_location.column);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->original_location.byte_offset);
			hash = te4_renderer_shader_normalizer_hash_u64(hash,
				map->original_length);
		}
	}
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		program->sampler_target_count);
	for (index = 0; index < program->sampler_target_count; ++index) {
		const te4_renderer_shader_sampler_target_info *target =
			&program->sampler_targets[index];
		size_t name_length = strlen(target->name);
		size_t physical_name_length = strlen(target->physical_name);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, name_length);
		hash = te4_renderer_shader_normalizer_hash_bytes(hash, target->name,
			name_length);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			physical_name_length);
		hash = te4_renderer_shader_normalizer_hash_bytes(hash,
			target->physical_name, physical_name_length);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->type);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->stage);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->is_array);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->element_index);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->array_length);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->resource_index);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->spirv_set);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->spirv_binding);
	}
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		program->interface_target_count);
	for (index = 0; index < program->interface_target_count; ++index) {
		const te4_renderer_shader_interface_target_info *target =
			&program->interface_targets[index];
		size_t name_length = strlen(target->name);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, name_length);
		hash = te4_renderer_shader_normalizer_hash_bytes(hash, target->name,
			name_length);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->type);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->stage);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->direction);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->location);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->generated);
	}
	hash = te4_renderer_shader_normalizer_hash_u64(hash,
		program->builtin_target_count);
	for (index = 0; index < program->builtin_target_count; ++index) {
		const te4_renderer_shader_builtin_target_info *target =
			&program->builtin_targets[index];
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->kind);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->stage);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->uniform_slot);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->offset);
		hash = te4_renderer_shader_normalizer_hash_u64(hash, target->size);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->base_alignment);
		hash = te4_renderer_shader_normalizer_hash_u64(hash,
			target->matrix_stride);
	}
	return hash ? hash : UINT64_C(1);
}

static void te4_renderer_shader_normalizer_free_program(
	te4_renderer_shader_normalized_program *program)
{
	size_t index;

	if (!program) return;
	for (index = 0; index < 2; ++index) {
		free((char *)program->stages[index].info.source_name);
		free((char *)program->stages[index].info.source);
		free(program->stages[index].source_map);
	}
	for (index = 0; index < program->sampler_target_count; ++index)
		free((char *)program->sampler_targets[index].physical_name);
	free(program->sampler_targets);
	for (index = 0; index < program->interface_target_count; ++index)
		free((char *)program->interface_targets[index].name);
	free(program->interface_targets);
	free(program->builtin_targets);
	te4_renderer_shader_manifest_release(program->manifest);
	free(program);
}

te4_renderer_status te4_renderer_shader_normalize_program(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_normalized_program **out_program,
	te4_renderer_shader_normalizer_diagnostic *diagnostic)
{
	te4_renderer_shader_normalized_program *program;
	te4_renderer_shader_stage_analysis analyses[2];
	te4_renderer_bool present[2];
	size_t index;
	te4_renderer_status status;

	if (out_program) *out_program = NULL;
	te4_renderer_shader_normalizer_clear_diagnostic(diagnostic);
	if (!manifest || !out_program ||
		te4_renderer_shader_manifest_profile(manifest) !=
			TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1 ||
		te4_renderer_shader_manifest_version(manifest) < 2u)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(analyses, 0, sizeof(analyses));
	present[0] = te4_renderer_shader_manifest_contains_stage(manifest,
		TE4_RENDERER_SHADER_STAGE_VERTEX);
	present[1] = te4_renderer_shader_manifest_contains_stage(manifest,
		TE4_RENDERER_SHADER_STAGE_FRAGMENT);
	if (!present[0] && !present[1]) return TE4_RENDERER_INVALID_ARGUMENT;
	for (index = 0; index <
		te4_renderer_shader_manifest_define_count(manifest); ++index) {
		const te4_renderer_shader_manifest_define_info *define =
			te4_renderer_shader_manifest_define_at(manifest, index);
		if (define &&
			(te4_renderer_shader_normalizer_text_has_reserved_identifier(
				define->name) ||
			 te4_renderer_shader_normalizer_text_has_reserved_identifier(
				define->replacement))) {
			te4_renderer_shader_stage stage = present[0] ?
				TE4_RENDERER_SHADER_STAGE_VERTEX :
				TE4_RENDERER_SHADER_STAGE_FRAGMENT;
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
				stage,
				te4_renderer_shader_manifest_stage_source_name(manifest, stage),
				te4_renderer_shader_manifest_stage_source(manifest, stage),
				te4_renderer_shader_manifest_stage_source_size(manifest, stage),
				0,
				"external macros containing legacy names reserved by modern GLSL require an explicit lowering");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (define &&
			(te4_renderer_shader_normalizer_text_has_sampler_array_identifier(
				manifest, define->name) ||
			 te4_renderer_shader_normalizer_text_has_sampler_array_identifier(
				manifest, define->replacement))) {
			te4_renderer_shader_stage stage = present[0] ?
				TE4_RENDERER_SHADER_STAGE_VERTEX :
				TE4_RENDERER_SHADER_STAGE_FRAGMENT;
			te4_renderer_shader_normalizer_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
				stage,
				te4_renderer_shader_manifest_stage_source_name(manifest, stage),
				te4_renderer_shader_manifest_stage_source(manifest, stage),
				te4_renderer_shader_manifest_stage_source_size(manifest, stage),
				0,
				"external macros that alias a sampler array cannot be assigned portable element slots");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	program = (te4_renderer_shader_normalized_program *)calloc(1,
		sizeof(*program));
	if (!program) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_shader_manifest_retain(
		(te4_renderer_shader_manifest *)manifest);
	if (status != TE4_RENDERER_OK) {
		free(program);
		return status;
	}
	program->manifest = (te4_renderer_shader_manifest *)manifest;
	program->version = TE4_RENDERER_SHADER_NORMALIZER_VERSION;
	program->binding_layout_version =
		TE4_RENDERER_SHADER_BINDING_LAYOUT_VERSION;
	program->coordinate_version =
		TE4_RENDERER_SHADER_COORDINATE_SEMANTICS_VERSION;
	program->stages[0].info.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	program->stages[1].info.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	for (index = 0; index < 2; ++index) {
		te4_renderer_shader_stage stage = index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		if (!present[index]) continue;
		analyses[index].stage = stage;
		analyses[index].source_name =
			te4_renderer_shader_manifest_stage_source_name(manifest, stage);
		analyses[index].source =
			te4_renderer_shader_manifest_stage_source(manifest, stage);
		analyses[index].source_size =
			te4_renderer_shader_manifest_stage_source_size(manifest, stage);
		if (!analyses[index].source_name || !analyses[index].source ||
			analyses[index].source_size == 0) {
			status = TE4_RENDERER_INVALID_ARGUMENT;
			goto fail;
		}
		status = te4_renderer_shader_normalizer_analyze_stage(manifest,
			&analyses[index], diagnostic);
		if (status != TE4_RENDERER_OK) goto fail;
	}
	status = te4_renderer_shader_normalizer_bind_interfaces(&analyses[0],
		&analyses[1], present[0], present[1], diagnostic);
	if (status != TE4_RENDERER_OK) goto fail;
	status = te4_renderer_shader_normalizer_prepare_interfaces(program,
		analyses, present, diagnostic);
	if (status != TE4_RENDERER_OK) goto fail;
	status = te4_renderer_shader_normalizer_prepare_targets(program,
		analyses[1].uses_frag_coord, diagnostic);
	if (status != TE4_RENDERER_OK) goto fail;
	for (index = 0; index < 2; ++index) {
		te4_renderer_shader_stage stage = index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		status = te4_renderer_shader_normalizer_generate_stage(program,
			present[index] ? &analyses[index] : NULL, stage, !present[index],
			diagnostic);
		if (status != TE4_RENDERER_OK) goto fail;
	}
	program->hash = te4_renderer_shader_normalizer_compute_hash(program);
	program->ref_count = 1;
	for (index = 0; index < 2; ++index)
		te4_renderer_shader_normalizer_free_analysis(&analyses[index]);
	*out_program = program;
	te4_renderer_shader_normalizer_clear_diagnostic(diagnostic);
	return TE4_RENDERER_OK;

fail:
	for (index = 0; index < 2; ++index)
		te4_renderer_shader_normalizer_free_analysis(&analyses[index]);
	te4_renderer_shader_normalizer_free_program(program);
	return status;
}

te4_renderer_status te4_renderer_shader_normalized_program_retain(
	te4_renderer_shader_normalized_program *program)
{
	if (!program) return TE4_RENDERER_INVALID_ARGUMENT;
	if (program->ref_count == UINT32_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	++program->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_normalized_program_release(
	te4_renderer_shader_normalized_program *program)
{
	if (!program) return;
	if (--program->ref_count != 0) return;
	te4_renderer_shader_normalizer_free_program(program);
}

void te4_renderer_shader_normalized_program_destroy(
	te4_renderer_shader_normalized_program *program)
{
	te4_renderer_shader_normalized_program_release(program);
}

uint32_t te4_renderer_shader_normalized_program_ref_count(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->ref_count : 0;
}

uint32_t te4_renderer_shader_normalized_program_version(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->version : 0;
}

uint32_t te4_renderer_shader_normalized_program_binding_layout_version(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->binding_layout_version : 0;
}

uint32_t te4_renderer_shader_normalized_program_coordinate_version(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->coordinate_version : 0;
}

uint64_t te4_renderer_shader_normalized_program_hash(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->hash : 0;
}

const te4_renderer_shader_manifest *
te4_renderer_shader_normalized_program_manifest(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->manifest : NULL;
}

te4_renderer_bool te4_renderer_shader_normalized_program_stage(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_normalized_stage_info *out_stage)
{
	if (out_stage) memset(out_stage, 0, sizeof(*out_stage));
	if (!program || !te4_renderer_shader_stage_is_valid(stage) || !out_stage)
		return TE4_RENDERER_FALSE;
	*out_stage = program->stages[
		te4_renderer_shader_normalizer_stage_index(stage)].info;
	return TE4_RENDERER_TRUE;
}

size_t te4_renderer_shader_normalized_program_sampler_target_count(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->sampler_target_count : 0;
}

const te4_renderer_shader_sampler_target_info *
te4_renderer_shader_normalized_program_sampler_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index)
{
	return program && index < program->sampler_target_count ?
		&program->sampler_targets[index] : NULL;
}

te4_renderer_bool te4_renderer_shader_normalized_program_find_sampler_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_sampler_target_info *out_target)
{
	return te4_renderer_shader_normalized_program_find_sampler_element_target(
		program, name, stage, 0u, out_target);
}

te4_renderer_bool
te4_renderer_shader_normalized_program_find_sampler_element_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	uint32_t element_index,
	te4_renderer_shader_sampler_target_info *out_target)
{
	size_t index;

	if (out_target) memset(out_target, 0, sizeof(*out_target));
	if (!program || !name || !te4_renderer_shader_stage_is_valid(stage) ||
		!out_target)
		return TE4_RENDERER_FALSE;
	for (index = 0; index < program->sampler_target_count; ++index) {
		const te4_renderer_shader_sampler_target_info *target =
			&program->sampler_targets[index];
		if (target->stage == stage && target->element_index == element_index &&
			strcmp(target->name, name) == 0) {
			*out_target = *target;
			return TE4_RENDERER_TRUE;
		}
	}
	return TE4_RENDERER_FALSE;
}

size_t te4_renderer_shader_normalized_program_interface_target_count(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->interface_target_count : 0;
}

const te4_renderer_shader_interface_target_info *
te4_renderer_shader_normalized_program_interface_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index)
{
	return program && index < program->interface_target_count ?
		&program->interface_targets[index] : NULL;
}

te4_renderer_bool te4_renderer_shader_normalized_program_find_interface_target(
	const te4_renderer_shader_normalized_program *program,
	const char *name,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_interface_direction direction,
	te4_renderer_shader_interface_target_info *out_target)
{
	size_t index;

	if (out_target) memset(out_target, 0, sizeof(*out_target));
	if (!program || !name || !te4_renderer_shader_stage_is_valid(stage) ||
		(direction != TE4_RENDERER_SHADER_INTERFACE_INPUT &&
		 direction != TE4_RENDERER_SHADER_INTERFACE_OUTPUT) || !out_target)
		return TE4_RENDERER_FALSE;
	for (index = 0; index < program->interface_target_count; ++index) {
		const te4_renderer_shader_interface_target_info *target =
			&program->interface_targets[index];
		if (target->stage == stage && target->direction == direction &&
			strcmp(target->name, name) == 0) {
			*out_target = *target;
			return TE4_RENDERER_TRUE;
		}
	}
	return TE4_RENDERER_FALSE;
}

size_t te4_renderer_shader_normalized_program_builtin_target_count(
	const te4_renderer_shader_normalized_program *program)
{
	return program ? program->builtin_target_count : 0;
}

const te4_renderer_shader_builtin_target_info *
te4_renderer_shader_normalized_program_builtin_target_at(
	const te4_renderer_shader_normalized_program *program,
	size_t index)
{
	return program && index < program->builtin_target_count ?
		&program->builtin_targets[index] : NULL;
}

size_t te4_renderer_shader_normalized_program_source_map_count(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage)
{
	if (!program || !te4_renderer_shader_stage_is_valid(stage)) return 0;
	return program->stages[
		te4_renderer_shader_normalizer_stage_index(stage)].source_map_count;
}

te4_renderer_bool te4_renderer_shader_normalized_program_source_map_at(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	size_t index,
	te4_renderer_shader_source_map_entry_info *out_entry)
{
	const te4_renderer_shader_normalized_stage_record *record;

	if (out_entry) memset(out_entry, 0, sizeof(*out_entry));
	if (!program || !te4_renderer_shader_stage_is_valid(stage) || !out_entry)
		return TE4_RENDERER_FALSE;
	record = &program->stages[
		te4_renderer_shader_normalizer_stage_index(stage)];
	if (index >= record->source_map_count) return TE4_RENDERER_FALSE;
	*out_entry = record->source_map[index].info;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_shader_normalizer_line_column_offset(
	const char *source,
	size_t source_size,
	uint32_t line,
	uint32_t column,
	size_t *out_offset)
{
	size_t offset = 0;
	uint32_t current_line = 1;
	uint32_t current_column = 1;

	if (out_offset) *out_offset = 0;
	if (!source || !out_offset || line == 0 || column == 0)
		return TE4_RENDERER_FALSE;
	while (offset < source_size && current_line < line) {
		if (source[offset] == '\r') {
			if (offset + 1u < source_size && source[offset + 1u] == '\n')
				++offset;
			++current_line;
			current_column = 1;
		} else if (source[offset] == '\n') {
			++current_line;
			current_column = 1;
		}
		++offset;
	}
	if (current_line != line) return TE4_RENDERER_FALSE;
	while (offset < source_size && current_column < column &&
		source[offset] != '\r' && source[offset] != '\n') {
		++offset;
		++current_column;
	}
	if (current_column != column) return TE4_RENDERER_FALSE;
	*out_offset = offset;
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool te4_renderer_shader_normalized_program_map_location(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	uint32_t normalized_line,
	uint32_t normalized_column,
	te4_renderer_shader_mapped_location *out_location)
{
	const te4_renderer_shader_normalized_stage_record *record;
	size_t normalized_offset;
	size_t index;

	if (out_location) memset(out_location, 0, sizeof(*out_location));
	if (!program || !te4_renderer_shader_stage_is_valid(stage) ||
		!out_location)
		return TE4_RENDERER_FALSE;
	record = &program->stages[
		te4_renderer_shader_normalizer_stage_index(stage)];
	if (!te4_renderer_shader_normalizer_line_column_offset(record->info.source,
		record->info.source_size, normalized_line, normalized_column,
		&normalized_offset))
		return TE4_RENDERER_FALSE;
	for (index = 0; index < record->source_map_count; ++index) {
		const te4_renderer_shader_source_map_record *map =
			&record->source_map[index];
		size_t original_offset;
		const char *original_source;
		size_t original_source_size;
		if (normalized_offset < map->info.normalized_offset ||
			normalized_offset >= map->info.normalized_offset +
				map->info.normalized_length)
			continue;
		out_location->generated = map->info.generated;
		if (map->info.generated) {
			out_location->source_name = "<tome-generated>";
			out_location->original_location.stage = stage;
			return TE4_RENDERER_TRUE;
		}
		out_location->source_name =
			te4_renderer_shader_manifest_stage_source_name(program->manifest,
				stage);
		original_source = te4_renderer_shader_manifest_stage_source(
			program->manifest, stage);
		original_source_size =
			te4_renderer_shader_manifest_stage_source_size(program->manifest,
				stage);
		original_offset = map->original_offset;
		if (map->info.normalized_length == map->info.original_length)
			original_offset += normalized_offset - map->info.normalized_offset;
		out_location->original_location =
			te4_renderer_shader_normalizer_source_location(stage,
				original_source, original_source_size, original_offset);
		return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}
