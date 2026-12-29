#include "renderer/shader.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>

typedef struct te4_renderer_shader_value_storage {
	uint8_t *element_present;
	union {
		float *floats;
		uint32_t *logical_texture_units;
	} data;
} te4_renderer_shader_value_storage;

struct te4_renderer_shader_stage_artifact {
	uint32_t ref_count;
	te4_renderer_shader_profile profile;
	te4_renderer_shader_stage stage;
	char *source_name;
	char *source;
	size_t source_size;
};

struct te4_renderer_shader_program_artifact {
	uint32_t ref_count;
	uint64_t identity;
	char *debug_label;
	te4_renderer_shader_profile profile;
	te4_renderer_shader_stage_artifact *vertex_stage;
	te4_renderer_shader_stage_artifact *fragment_stage;
	te4_renderer_shader_manifest *manifest;
	te4_renderer_shader_normalized_program *normalized_program;
	te4_renderer_shader_symbol_info *symbols;
	size_t symbol_count;
};

struct te4_renderer_shader_instance {
	te4_renderer_shader_program_artifact *program;
	te4_renderer_shader_value_storage *current_values;
	te4_renderer_shader_value_storage *reset_values;
};

typedef struct te4_renderer_shader_draw_value_storage {
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_shader_stage_mask stages;
	union {
		float *floats;
		uint32_t *logical_texture_units;
	} data;
} te4_renderer_shader_draw_value_storage;

struct te4_renderer_shader_draw_payload {
	uint32_t ref_count;
	uint64_t program_identity;
	uint64_t content_hash;
	te4_renderer_shader_draw_value_storage *values;
	size_t value_count;
};

static uint64_t te4_renderer_shader_hash_bytes(uint64_t hash,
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

static uint64_t te4_renderer_shader_hash_u64(uint64_t hash, uint64_t value)
{
	uint32_t shift;

	for (shift = 0; shift < 64; shift += 8) {
		uint8_t byte = (uint8_t)((value >> shift) & UINT64_C(0xff));
		hash = te4_renderer_shader_hash_bytes(hash, &byte, 1);
	}
	return hash;
}

static uint64_t te4_renderer_shader_program_compute_identity(
	const te4_renderer_shader_program_artifact *artifact)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	const te4_renderer_shader_stage_artifact *stages[2];
	size_t stage_index;
	size_t symbol_index;

	stages[0] = artifact->vertex_stage;
	stages[1] = artifact->fragment_stage;
	hash = te4_renderer_shader_hash_u64(hash, artifact->profile);
	for (stage_index = 0; stage_index < 2; ++stage_index) {
		const te4_renderer_shader_stage_artifact *stage = stages[stage_index];
		hash = te4_renderer_shader_hash_u64(hash, stage->stage);
		hash = te4_renderer_shader_hash_u64(hash, stage->source_size);
		hash = te4_renderer_shader_hash_bytes(hash, stage->source,
			stage->source_size);
	}
	hash = te4_renderer_shader_hash_u64(hash, artifact->symbol_count);
	for (symbol_index = 0; symbol_index < artifact->symbol_count;
		++symbol_index) {
		const te4_renderer_shader_symbol_info *symbol =
			&artifact->symbols[symbol_index];
		size_t name_length = strlen(symbol->name);
		hash = te4_renderer_shader_hash_u64(hash, name_length);
		hash = te4_renderer_shader_hash_bytes(hash, symbol->name,
			name_length);
		hash = te4_renderer_shader_hash_u64(hash, symbol->type);
		hash = te4_renderer_shader_hash_u64(hash, symbol->array_length);
		hash = te4_renderer_shader_hash_u64(hash, symbol->is_array);
		hash = te4_renderer_shader_hash_u64(hash, symbol->stages);
	}
	if (artifact->manifest) {
		hash = te4_renderer_shader_hash_u64(hash,
			te4_renderer_shader_manifest_version(artifact->manifest));
		hash = te4_renderer_shader_hash_u64(hash,
			te4_renderer_shader_manifest_abi_hash(artifact->manifest));
	}
	if (artifact->normalized_program) {
		hash = te4_renderer_shader_hash_u64(hash,
			te4_renderer_shader_normalized_program_version(
				artifact->normalized_program));
		hash = te4_renderer_shader_hash_u64(hash,
			te4_renderer_shader_normalized_program_hash(
				artifact->normalized_program));
	}
	return hash ? hash : UINT64_C(1);
}

static char *te4_renderer_shader_copy_string(const char *source,
	const char *fallback)
{
	const char *value = source && source[0] ? source : fallback;
	size_t length = strlen(value);
	char *copy;

	if (length == SIZE_MAX) return NULL;
	copy = (char *)malloc(length + 1u);
	if (!copy) return NULL;
	memcpy(copy, value, length + 1u);
	return copy;
}

te4_renderer_bool te4_renderer_shader_profile_is_valid(
	te4_renderer_shader_profile profile)
{
	return profile == TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1 ||
		profile == TE4_RENDERER_SHADER_PROFILE_TOME_SHADER_V2;
}

te4_renderer_bool te4_renderer_shader_stage_is_valid(
	te4_renderer_shader_stage stage)
{
	return stage == TE4_RENDERER_SHADER_STAGE_VERTEX ||
		stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT;
}

te4_renderer_shader_stage_mask te4_renderer_shader_stage_mask_for(
	te4_renderer_shader_stage stage)
{
	switch (stage) {
	case TE4_RENDERER_SHADER_STAGE_VERTEX:
		return TE4_RENDERER_SHADER_STAGE_MASK_VERTEX;
	case TE4_RENDERER_SHADER_STAGE_FRAGMENT:
		return TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	default:
		return 0;
	}
}

te4_renderer_bool te4_renderer_shader_value_type_is_sampler(
	te4_renderer_shader_value_type type)
{
	return type == TE4_RENDERER_SHADER_VALUE_SAMPLER_2D ||
		type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
}

size_t te4_renderer_shader_value_component_count(
	te4_renderer_shader_value_type type)
{
	switch (type) {
	case TE4_RENDERER_SHADER_VALUE_FLOAT: return 1;
	case TE4_RENDERER_SHADER_VALUE_VEC2: return 2;
	case TE4_RENDERER_SHADER_VALUE_VEC3: return 3;
	case TE4_RENDERER_SHADER_VALUE_VEC4: return 4;
	case TE4_RENDERER_SHADER_VALUE_MAT3: return 9;
	case TE4_RENDERER_SHADER_VALUE_MAT4: return 16;
	default: return 0;
	}
}

te4_renderer_status te4_renderer_shader_stage_artifact_create(
	const te4_renderer_shader_stage_desc *desc,
	te4_renderer_shader_stage_artifact **out_artifact)
{
	te4_renderer_shader_stage_artifact *artifact;

	if (out_artifact) *out_artifact = NULL;
	if (!desc || !out_artifact ||
		!te4_renderer_shader_profile_is_valid(desc->profile) ||
		!te4_renderer_shader_stage_is_valid(desc->stage) ||
		!desc->source || desc->source_size == 0 ||
		desc->source_size == SIZE_MAX ||
		memchr(desc->source, '\0', desc->source_size) != NULL)
		return TE4_RENDERER_INVALID_ARGUMENT;

	artifact = (te4_renderer_shader_stage_artifact *)calloc(1,
		sizeof(*artifact));
	if (!artifact) return TE4_RENDERER_OUT_OF_MEMORY;
	artifact->source_name = te4_renderer_shader_copy_string(
		desc->source_name, "shader-stage");
	artifact->source = (char *)malloc(desc->source_size + 1u);
	if (!artifact->source_name || !artifact->source) {
		free(artifact->source_name);
		free(artifact->source);
		free(artifact);
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	memcpy(artifact->source, desc->source, desc->source_size);
	artifact->source[desc->source_size] = '\0';
	artifact->source_size = desc->source_size;
	artifact->profile = desc->profile;
	artifact->stage = desc->stage;
	artifact->ref_count = 1;
	*out_artifact = artifact;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_stage_artifact_retain(
	te4_renderer_shader_stage_artifact *artifact)
{
	if (!artifact) return TE4_RENDERER_INVALID_ARGUMENT;
	if (artifact->ref_count == UINT32_MAX)
		return TE4_RENDERER_OUT_OF_MEMORY;
	++artifact->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_stage_artifact_release(
	te4_renderer_shader_stage_artifact *artifact)
{
	if (!artifact || --artifact->ref_count != 0) return;
	free(artifact->source_name);
	free(artifact->source);
	free(artifact);
}

uint32_t te4_renderer_shader_stage_artifact_ref_count(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->ref_count : 0;
}

te4_renderer_shader_profile te4_renderer_shader_stage_artifact_profile(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->profile : 0;
}

te4_renderer_shader_stage te4_renderer_shader_stage_artifact_stage(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->stage : 0;
}

const char *te4_renderer_shader_stage_artifact_source_name(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->source_name : NULL;
}

const char *te4_renderer_shader_stage_artifact_source(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->source : NULL;
}

size_t te4_renderer_shader_stage_artifact_source_size(
	const te4_renderer_shader_stage_artifact *artifact)
{
	return artifact ? artifact->source_size : 0;
}

static te4_renderer_bool te4_renderer_shader_symbol_type_is_valid(
	te4_renderer_shader_value_type type)
{
	return te4_renderer_shader_value_component_count(type) != 0 ||
		te4_renderer_shader_value_type_is_sampler(type);
}

static te4_renderer_bool te4_renderer_shader_symbol_desc_is_valid(
	const te4_renderer_shader_symbol_desc *symbol)
{
	static const te4_renderer_shader_stage_mask allowed_stages =
		TE4_RENDERER_SHADER_STAGE_MASK_VERTEX |
		TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	size_t components;

	if (!symbol || !symbol->name || symbol->name[0] == '\0' ||
		!te4_renderer_shader_symbol_type_is_valid(symbol->type) ||
		symbol->array_length == 0 || symbol->stages == 0 ||
		(symbol->stages & ~allowed_stages) != 0)
		return TE4_RENDERER_FALSE;
	components = te4_renderer_shader_value_component_count(symbol->type);
	if (components != 0 &&
		(size_t)symbol->array_length > SIZE_MAX / components)
		return TE4_RENDERER_FALSE;
	return TE4_RENDERER_TRUE;
}

static void te4_renderer_shader_program_free_symbols(
	te4_renderer_shader_program_artifact *artifact)
{
	size_t index;

	if (!artifact) return;
	for (index = 0; index < artifact->symbol_count; ++index)
		free((char *)artifact->symbols[index].name);
	free(artifact->symbols);
	artifact->symbols = NULL;
	artifact->symbol_count = 0;
}

static size_t te4_renderer_shader_program_desc_symbol_count(
	const te4_renderer_shader_program_desc *desc)
{
	return desc && desc->manifest ?
		te4_renderer_shader_manifest_uniform_count(desc->manifest) :
		(desc ? desc->symbol_count : 0);
}

static te4_renderer_bool te4_renderer_shader_program_desc_symbol(
	const te4_renderer_shader_program_desc *desc,
	size_t index,
	te4_renderer_shader_symbol_desc *out_symbol)
{
	if (out_symbol) memset(out_symbol, 0, sizeof(*out_symbol));
	if (!desc || !out_symbol) return TE4_RENDERER_FALSE;
	if (desc->manifest) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			te4_renderer_shader_manifest_uniform_at(desc->manifest, index);
		if (!uniform) return TE4_RENDERER_FALSE;
		out_symbol->name = uniform->name;
		out_symbol->type = uniform->type;
		out_symbol->array_length = uniform->array_length;
		out_symbol->is_array = uniform->is_array;
		out_symbol->stages = uniform->stages;
		return TE4_RENDERER_TRUE;
	}
	if (index >= desc->symbol_count) return TE4_RENDERER_FALSE;
	*out_symbol = desc->symbols[index];
	/* R11 declarations predate the explicit shape bit; all multi-element
	 * declarations are arrays even when an older caller leaves it zero. */
	if (out_symbol->array_length > 1)
		out_symbol->is_array = TE4_RENDERER_TRUE;
	return TE4_RENDERER_TRUE;
}

te4_renderer_status te4_renderer_shader_program_artifact_create(
	const te4_renderer_shader_program_desc *desc,
	te4_renderer_shader_program_artifact **out_artifact)
{
	te4_renderer_shader_program_artifact *artifact;
	size_t symbol_count;
	size_t index;
	size_t compare;
	te4_renderer_status status;
	te4_renderer_bool vertex_retained = TE4_RENDERER_FALSE;
	te4_renderer_bool fragment_retained = TE4_RENDERER_FALSE;
	te4_renderer_bool manifest_retained = TE4_RENDERER_FALSE;
	te4_renderer_bool normalized_retained = TE4_RENDERER_FALSE;

	if (out_artifact) *out_artifact = NULL;
	if (!desc || !out_artifact || !desc->vertex_stage ||
		!desc->fragment_stage ||
		te4_renderer_shader_stage_artifact_stage(desc->vertex_stage) !=
			TE4_RENDERER_SHADER_STAGE_VERTEX ||
		te4_renderer_shader_stage_artifact_stage(desc->fragment_stage) !=
			TE4_RENDERER_SHADER_STAGE_FRAGMENT ||
		te4_renderer_shader_stage_artifact_profile(desc->vertex_stage) !=
		te4_renderer_shader_stage_artifact_profile(desc->fragment_stage) ||
		(desc->manifest && (desc->symbols || desc->symbol_count != 0)) ||
		(desc->normalized_program && !desc->manifest) ||
		(!desc->manifest && desc->symbol_count != 0 && !desc->symbols))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (desc->normalized_program &&
		te4_renderer_shader_normalized_program_manifest(
			desc->normalized_program) != desc->manifest)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (desc->manifest &&
		(te4_renderer_shader_manifest_profile(desc->manifest) !=
			te4_renderer_shader_stage_artifact_profile(desc->vertex_stage) ||
		 !te4_renderer_shader_manifest_contains_stage(desc->manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT) ||
		 !te4_renderer_shader_manifest_matches_stage_artifact(desc->manifest,
			desc->fragment_stage) ||
		 (te4_renderer_shader_manifest_contains_stage(desc->manifest,
			TE4_RENDERER_SHADER_STAGE_VERTEX) &&
		  !te4_renderer_shader_manifest_matches_stage_artifact(desc->manifest,
			desc->vertex_stage))))
		return TE4_RENDERER_INVALID_ARGUMENT;
	symbol_count = te4_renderer_shader_program_desc_symbol_count(desc);
	if (symbol_count > SIZE_MAX / sizeof(*artifact->symbols))
		return TE4_RENDERER_INVALID_ARGUMENT;
	for (index = 0; index < symbol_count; ++index) {
		te4_renderer_shader_symbol_desc symbol;
		if (!te4_renderer_shader_program_desc_symbol(desc, index, &symbol) ||
			!te4_renderer_shader_symbol_desc_is_valid(&symbol))
			return TE4_RENDERER_INVALID_ARGUMENT;
		for (compare = 0; compare < index; ++compare) {
			te4_renderer_shader_symbol_desc previous;
			if (!te4_renderer_shader_program_desc_symbol(desc, compare,
					&previous) || strcmp(symbol.name, previous.name) == 0)
				return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}

	artifact = (te4_renderer_shader_program_artifact *)calloc(1,
		sizeof(*artifact));
	if (!artifact) return TE4_RENDERER_OUT_OF_MEMORY;
	artifact->debug_label = te4_renderer_shader_copy_string(
		desc->debug_label, "shader-program");
	if (!artifact->debug_label) {
		free(artifact);
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	if (symbol_count != 0) {
		artifact->symbols = (te4_renderer_shader_symbol_info *)calloc(
			symbol_count, sizeof(*artifact->symbols));
		if (!artifact->symbols) {
			free(artifact->debug_label);
			free(artifact);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
	}
	artifact->symbol_count = symbol_count;
	for (index = 0; index < symbol_count; ++index) {
		te4_renderer_shader_symbol_desc symbol;
		(void)te4_renderer_shader_program_desc_symbol(desc, index, &symbol);
		artifact->symbols[index].name = te4_renderer_shader_copy_string(
			symbol.name, "shader-symbol");
		if (!artifact->symbols[index].name) {
			te4_renderer_shader_program_free_symbols(artifact);
			free(artifact->debug_label);
			free(artifact);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		artifact->symbols[index].type = symbol.type;
		artifact->symbols[index].array_length =
			symbol.array_length;
		artifact->symbols[index].is_array = symbol.is_array;
		artifact->symbols[index].stages = symbol.stages;
	}

	status = te4_renderer_shader_stage_artifact_retain(
		desc->vertex_stage);
	if (status == TE4_RENDERER_OK) {
		vertex_retained = TE4_RENDERER_TRUE;
		status = te4_renderer_shader_stage_artifact_retain(
			desc->fragment_stage);
		if (status == TE4_RENDERER_OK)
			fragment_retained = TE4_RENDERER_TRUE;
	}
	if (status == TE4_RENDERER_OK && desc->manifest) {
		status = te4_renderer_shader_manifest_retain(
			(te4_renderer_shader_manifest *)desc->manifest);
		if (status == TE4_RENDERER_OK)
			manifest_retained = TE4_RENDERER_TRUE;
	}
	if (status == TE4_RENDERER_OK && desc->normalized_program) {
		status = te4_renderer_shader_normalized_program_retain(
			(te4_renderer_shader_normalized_program *)
				desc->normalized_program);
		if (status == TE4_RENDERER_OK)
			normalized_retained = TE4_RENDERER_TRUE;
	}
	if (status != TE4_RENDERER_OK) {
		if (normalized_retained)
			te4_renderer_shader_normalized_program_release(
				(te4_renderer_shader_normalized_program *)
					desc->normalized_program);
		if (manifest_retained)
			te4_renderer_shader_manifest_release(
				(te4_renderer_shader_manifest *)desc->manifest);
		if (fragment_retained)
			te4_renderer_shader_stage_artifact_release(
				desc->fragment_stage);
		if (vertex_retained)
			te4_renderer_shader_stage_artifact_release(
				desc->vertex_stage);
		te4_renderer_shader_program_free_symbols(artifact);
		free(artifact->debug_label);
		free(artifact);
		return status;
	}
	artifact->vertex_stage = desc->vertex_stage;
	artifact->fragment_stage = desc->fragment_stage;
	artifact->manifest = (te4_renderer_shader_manifest *)desc->manifest;
	artifact->normalized_program =
		(te4_renderer_shader_normalized_program *)desc->normalized_program;
	artifact->profile = te4_renderer_shader_stage_artifact_profile(
		desc->vertex_stage);
	artifact->identity = te4_renderer_shader_program_compute_identity(
		artifact);
	artifact->ref_count = 1;
	*out_artifact = artifact;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_program_artifact_retain(
	te4_renderer_shader_program_artifact *artifact)
{
	if (!artifact) return TE4_RENDERER_INVALID_ARGUMENT;
	if (artifact->ref_count == UINT32_MAX)
		return TE4_RENDERER_OUT_OF_MEMORY;
	++artifact->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_program_artifact_release(
	te4_renderer_shader_program_artifact *artifact)
{
	if (!artifact || --artifact->ref_count != 0) return;
	te4_renderer_shader_stage_artifact_release(artifact->vertex_stage);
	te4_renderer_shader_stage_artifact_release(artifact->fragment_stage);
	te4_renderer_shader_manifest_release(artifact->manifest);
	te4_renderer_shader_normalized_program_release(
		artifact->normalized_program);
	te4_renderer_shader_program_free_symbols(artifact);
	free(artifact->debug_label);
	free(artifact);
}

uint32_t te4_renderer_shader_program_artifact_ref_count(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->ref_count : 0;
}

const char *te4_renderer_shader_program_artifact_debug_label(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->debug_label : NULL;
}

te4_renderer_shader_profile te4_renderer_shader_program_artifact_profile(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->profile : 0;
}

const te4_renderer_shader_stage_artifact *
te4_renderer_shader_program_artifact_vertex_stage(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->vertex_stage : NULL;
}

const te4_renderer_shader_stage_artifact *
te4_renderer_shader_program_artifact_fragment_stage(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->fragment_stage : NULL;
}

size_t te4_renderer_shader_program_artifact_symbol_count(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->symbol_count : 0;
}

uint64_t te4_renderer_shader_program_artifact_identity(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->identity : 0;
}

const te4_renderer_shader_symbol_info *
te4_renderer_shader_program_artifact_symbol_at(
	const te4_renderer_shader_program_artifact *artifact,
	size_t index)
{
	if (!artifact || index >= artifact->symbol_count) return NULL;
	return &artifact->symbols[index];
}

te4_renderer_bool te4_renderer_shader_program_artifact_find_symbol(
	const te4_renderer_shader_program_artifact *artifact,
	const char *name,
	size_t *out_index)
{
	size_t index;

	if (out_index) *out_index = SIZE_MAX;
	if (!artifact || !name || name[0] == '\0')
		return TE4_RENDERER_FALSE;
	for (index = 0; index < artifact->symbol_count; ++index) {
		if (strcmp(artifact->symbols[index].name, name) != 0) continue;
		if (out_index) *out_index = index;
		return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

const te4_renderer_shader_manifest *
te4_renderer_shader_program_artifact_manifest(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->manifest : NULL;
}

const te4_renderer_shader_normalized_program *
te4_renderer_shader_program_artifact_normalized_program(
	const te4_renderer_shader_program_artifact *artifact)
{
	return artifact ? artifact->normalized_program : NULL;
}

static te4_renderer_shader_value_storage *
te4_renderer_shader_instance_values_for_layer(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer)
{
	if (!instance) return NULL;
	if (layer == TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT)
		return instance->current_values;
	if (layer == TE4_RENDERER_SHADER_VALUE_LAYER_RESET)
		return instance->reset_values;
	return NULL;
}

static const te4_renderer_shader_value_storage *
te4_renderer_shader_instance_const_values_for_layer(
	const te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer)
{
	if (!instance) return NULL;
	if (layer == TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT)
		return instance->current_values;
	if (layer == TE4_RENDERER_SHADER_VALUE_LAYER_RESET)
		return instance->reset_values;
	return NULL;
}

static void te4_renderer_shader_instance_value_clear(
	te4_renderer_shader_value_storage *value,
	te4_renderer_shader_value_type type)
{
	if (!value) return;
	free(value->element_present);
	if (te4_renderer_shader_value_type_is_sampler(type))
		free(value->data.logical_texture_units);
	else
		free(value->data.floats);
	memset(value, 0, sizeof(*value));
}

static void te4_renderer_shader_instance_free_values(
	te4_renderer_shader_instance *instance)
{
	size_t index;

	if (!instance || !instance->program) return;
	for (index = 0; index < instance->program->symbol_count; ++index) {
		te4_renderer_shader_value_type type =
			instance->program->symbols[index].type;
		te4_renderer_shader_instance_value_clear(
			&instance->current_values[index], type);
		te4_renderer_shader_instance_value_clear(
			&instance->reset_values[index], type);
	}
	free(instance->current_values);
	free(instance->reset_values);
	instance->current_values = NULL;
	instance->reset_values = NULL;
}

te4_renderer_status te4_renderer_shader_instance_create(
	te4_renderer_shader_program_artifact *program,
	te4_renderer_shader_instance **out_instance)
{
	te4_renderer_shader_instance *instance;
	te4_renderer_status status;

	if (out_instance) *out_instance = NULL;
	if (!program || !out_instance) return TE4_RENDERER_INVALID_ARGUMENT;
	instance = (te4_renderer_shader_instance *)calloc(1,
		sizeof(*instance));
	if (!instance) return TE4_RENDERER_OUT_OF_MEMORY;
	if (program->symbol_count != 0) {
		if (program->symbol_count >
			SIZE_MAX / sizeof(*instance->current_values)) {
			free(instance);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		instance->current_values =
			(te4_renderer_shader_value_storage *)calloc(
				program->symbol_count,
				sizeof(*instance->current_values));
		instance->reset_values =
			(te4_renderer_shader_value_storage *)calloc(
				program->symbol_count,
				sizeof(*instance->reset_values));
		if (!instance->current_values || !instance->reset_values) {
			free(instance->current_values);
			free(instance->reset_values);
			free(instance);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
	}
	status = te4_renderer_shader_program_artifact_retain(program);
	if (status != TE4_RENDERER_OK) {
		free(instance->current_values);
		free(instance->reset_values);
		free(instance);
		return status;
	}
	instance->program = program;
	*out_instance = instance;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_instance_value_copy(
	const te4_renderer_shader_symbol_info *symbol,
	const te4_renderer_shader_value_storage *source,
	te4_renderer_shader_value_storage *destination)
{
	size_t component_count;
	size_t value_count;

	if (!source->element_present) return TE4_RENDERER_OK;
	destination->element_present = (uint8_t *)malloc(symbol->array_length);
	if (!destination->element_present)
		return TE4_RENDERER_OUT_OF_MEMORY;
	memcpy(destination->element_present, source->element_present,
		symbol->array_length);
	if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
		const size_t array_length = symbol->array_length;

		if (array_length >
			SIZE_MAX / sizeof(*destination->data.logical_texture_units))
			return TE4_RENDERER_OUT_OF_MEMORY;
		destination->data.logical_texture_units = (uint32_t *)malloc(
			(size_t)symbol->array_length *
			sizeof(*destination->data.logical_texture_units));
		if (!destination->data.logical_texture_units)
			return TE4_RENDERER_OUT_OF_MEMORY;
		memcpy(destination->data.logical_texture_units,
			source->data.logical_texture_units,
			(size_t)symbol->array_length *
			sizeof(*destination->data.logical_texture_units));
		return TE4_RENDERER_OK;
	}
	component_count = te4_renderer_shader_value_component_count(
		symbol->type);
	value_count = component_count * (size_t)symbol->array_length;
	if (value_count > SIZE_MAX / sizeof(*destination->data.floats))
		return TE4_RENDERER_OUT_OF_MEMORY;
	destination->data.floats = (float *)malloc(
		value_count * sizeof(*destination->data.floats));
	if (!destination->data.floats) return TE4_RENDERER_OUT_OF_MEMORY;
	memcpy(destination->data.floats, source->data.floats,
		value_count * sizeof(*destination->data.floats));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_clone(
	const te4_renderer_shader_instance *source,
	te4_renderer_shader_instance **out_instance)
{
	te4_renderer_shader_instance *clone;
	te4_renderer_status status;
	size_t index;

	if (out_instance) *out_instance = NULL;
	if (!source || !source->program || !out_instance)
		return TE4_RENDERER_INVALID_ARGUMENT;
	status = te4_renderer_shader_instance_create(source->program, &clone);
	if (status != TE4_RENDERER_OK) return status;
	for (index = 0; index < source->program->symbol_count; ++index) {
		const te4_renderer_shader_symbol_info *symbol =
			&source->program->symbols[index];
		status = te4_renderer_shader_instance_value_copy(symbol,
			&source->current_values[index], &clone->current_values[index]);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_shader_instance_value_copy(symbol,
				&source->reset_values[index],
				&clone->reset_values[index]);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_instance_destroy(clone);
			return status;
		}
	}
	*out_instance = clone;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_instance_destroy(
	te4_renderer_shader_instance *instance)
{
	if (!instance) return;
	te4_renderer_shader_instance_free_values(instance);
	te4_renderer_shader_program_artifact_release(instance->program);
	free(instance);
}

const te4_renderer_shader_program_artifact *
te4_renderer_shader_instance_program(
	const te4_renderer_shader_instance *instance)
{
	return instance ? instance->program : NULL;
}

static te4_renderer_status te4_renderer_shader_instance_ensure_value(
	const te4_renderer_shader_symbol_info *symbol,
	te4_renderer_shader_value_storage *value)
{
	uint8_t *element_present;
	size_t component_count;
	size_t value_count;

	if (value->element_present) return TE4_RENDERER_OK;
	element_present = (uint8_t *)calloc(symbol->array_length, 1);
	if (!element_present) return TE4_RENDERER_OUT_OF_MEMORY;
	if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
		const size_t array_length = symbol->array_length;
		uint32_t *units;

		if (array_length > SIZE_MAX / sizeof(*units)) {
			free(element_present);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		units = (uint32_t *)calloc(symbol->array_length, sizeof(*units));
		if (!units) {
			free(element_present);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		value->data.logical_texture_units = units;
	} else {
		float *floats;

		component_count = te4_renderer_shader_value_component_count(
			symbol->type);
		value_count = component_count * (size_t)symbol->array_length;
		if (value_count > SIZE_MAX / sizeof(*floats)) {
			free(element_present);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		floats = (float *)calloc(value_count, sizeof(*floats));
		if (!floats) {
			free(element_present);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		value->data.floats = floats;
	}
	value->element_present = element_present;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_instance_validate_range(
	const te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	uint32_t first_element,
	uint32_t element_count,
	const te4_renderer_shader_symbol_info **out_symbol)
{
	const te4_renderer_shader_symbol_info *symbol;

	if (out_symbol) *out_symbol = NULL;
	if (!instance || !instance->program || !out_symbol ||
		(layer != TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT &&
		layer != TE4_RENDERER_SHADER_VALUE_LAYER_RESET) ||
		symbol_index >= instance->program->symbol_count ||
		element_count == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	symbol = &instance->program->symbols[symbol_index];
	if (first_element >= symbol->array_length ||
		element_count > symbol->array_length - first_element)
		return TE4_RENDERER_INVALID_ARGUMENT;
	*out_symbol = symbol;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_set_float_range(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	uint32_t first_element,
	uint32_t element_count,
	const float *values,
	size_t value_count)
{
	const te4_renderer_shader_symbol_info *symbol;
	te4_renderer_shader_value_storage *slots;
	te4_renderer_shader_value_storage *value;
	te4_renderer_status status;
	size_t components;
	size_t expected;
	uint32_t index;

	status = te4_renderer_shader_instance_validate_range(instance, layer,
		symbol_index, first_element, element_count, &symbol);
	if (status != TE4_RENDERER_OK) return status;
	components = te4_renderer_shader_value_component_count(symbol->type);
	if (components == 0 || !values ||
		(size_t)element_count > SIZE_MAX / components)
		return TE4_RENDERER_INVALID_ARGUMENT;
	expected = components * (size_t)element_count;
	if (value_count != expected) return TE4_RENDERER_INVALID_ARGUMENT;
	slots = te4_renderer_shader_instance_values_for_layer(instance, layer);
	value = &slots[symbol_index];
	status = te4_renderer_shader_instance_ensure_value(symbol, value);
	if (status != TE4_RENDERER_OK) return status;
	memcpy(&value->data.floats[(size_t)first_element * components], values,
		expected * sizeof(*values));
	for (index = 0; index < element_count; ++index)
		value->element_present[first_element + index] = 1;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_set_texture_unit_range(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	uint32_t first_element,
	uint32_t element_count,
	const uint32_t *logical_texture_units,
	size_t logical_texture_unit_count)
{
	const te4_renderer_shader_symbol_info *symbol;
	te4_renderer_shader_value_storage *slots;
	te4_renderer_shader_value_storage *value;
	te4_renderer_status status;
	uint32_t index;

	status = te4_renderer_shader_instance_validate_range(instance, layer,
		symbol_index, first_element, element_count, &symbol);
	if (status != TE4_RENDERER_OK) return status;
	if (!te4_renderer_shader_value_type_is_sampler(symbol->type) ||
		!logical_texture_units ||
		logical_texture_unit_count != element_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	slots = te4_renderer_shader_instance_values_for_layer(instance, layer);
	value = &slots[symbol_index];
	status = te4_renderer_shader_instance_ensure_value(symbol, value);
	if (status != TE4_RENDERER_OK) return status;
	memcpy(&value->data.logical_texture_units[first_element],
		logical_texture_units,
		(size_t)element_count * sizeof(*logical_texture_units));
	for (index = 0; index < element_count; ++index)
		value->element_present[first_element + index] = 1;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_clear_value(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index)
{
	te4_renderer_shader_value_storage *values =
		te4_renderer_shader_instance_values_for_layer(instance, layer);

	if (!instance || !instance->program || !values ||
		symbol_index >= instance->program->symbol_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	te4_renderer_shader_instance_value_clear(&values[symbol_index],
		instance->program->symbols[symbol_index].type);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_clear_layer(
	te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer)
{
	te4_renderer_shader_value_storage *values =
		te4_renderer_shader_instance_values_for_layer(instance, layer);
	size_t index;

	if (!instance || !instance->program || !values)
		return TE4_RENDERER_INVALID_ARGUMENT;
	for (index = 0; index < instance->program->symbol_count; ++index)
		te4_renderer_shader_instance_value_clear(&values[index],
			instance->program->symbols[index].type);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_instance_value(
	const te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer,
	size_t symbol_index,
	te4_renderer_shader_value_view *out_value)
{
	const te4_renderer_shader_value_storage *values =
		te4_renderer_shader_instance_const_values_for_layer(instance, layer);
	const te4_renderer_shader_value_storage *value;
	const te4_renderer_shader_symbol_info *symbol;
	size_t components;

	if (out_value) memset(out_value, 0, sizeof(*out_value));
	if (!instance || !instance->program || !values || !out_value ||
		symbol_index >= instance->program->symbol_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	symbol = &instance->program->symbols[symbol_index];
	value = &values[symbol_index];
	out_value->type = symbol->type;
	out_value->array_length = symbol->array_length;
	if (!value->element_present) return TE4_RENDERER_OK;
	out_value->present = TE4_RENDERER_TRUE;
	out_value->element_present = value->element_present;
	out_value->element_present_count = symbol->array_length;
	if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
		out_value->logical_texture_units =
			value->data.logical_texture_units;
		out_value->logical_texture_unit_count = symbol->array_length;
	} else {
		components = te4_renderer_shader_value_component_count(symbol->type);
		out_value->float_values = value->data.floats;
		out_value->float_value_count =
			components * (size_t)symbol->array_length;
	}
	return TE4_RENDERER_OK;
}

static void te4_renderer_shader_draw_payload_free(
	te4_renderer_shader_draw_payload *payload)
{
	/* payload, values[], and all per-symbol float/sampler arrays share one
	 * contiguous allocation created by te4_renderer_shader_draw_payload_alloc. */
	free(payload);
}

static size_t te4_renderer_shader_align_up(size_t value, size_t align)
{
	size_t mask;

	if (align <= 1u) return value;
	mask = align - 1u;
	if (value > SIZE_MAX - mask) return SIZE_MAX;
	return (value + mask) & ~mask;
}

static te4_renderer_status te4_renderer_shader_draw_payload_alloc(
	const te4_renderer_shader_program_artifact *program,
	te4_renderer_shader_draw_payload **out_payload)
{
	const size_t val_align = _Alignof(te4_renderer_shader_draw_value_storage);
	size_t values_offset;
	size_t values_bytes;
	size_t data_offset;
	size_t data_bytes = 0u;
	size_t total_bytes;
	size_t index;
	uint8_t *block;
	uint8_t *cursor;
	te4_renderer_shader_draw_payload *payload;

	*out_payload = NULL;
	if (program->symbol_count == 0u) {
		payload = (te4_renderer_shader_draw_payload *)calloc(1u,
			sizeof(*payload));
		if (!payload) return TE4_RENDERER_OUT_OF_MEMORY;
		*out_payload = payload;
		return TE4_RENDERER_OK;
	}
	if (program->symbol_count > SIZE_MAX / sizeof(*payload->values))
		return TE4_RENDERER_OUT_OF_MEMORY;
	values_offset = te4_renderer_shader_align_up(sizeof(*payload), val_align);
	values_bytes = program->symbol_count * sizeof(*payload->values);
	if (values_offset == SIZE_MAX || values_bytes > SIZE_MAX - values_offset)
		return TE4_RENDERER_OUT_OF_MEMORY;
	data_offset = te4_renderer_shader_align_up(values_offset + values_bytes,
		8u);
	if (data_offset == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	for (index = 0u; index < program->symbol_count; ++index) {
		const te4_renderer_shader_symbol_info *symbol =
			&program->symbols[index];
		const size_t array_length = symbol->array_length;
		size_t entry_bytes;

		if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
			if (array_length > SIZE_MAX / sizeof(uint32_t))
				return TE4_RENDERER_OUT_OF_MEMORY;
			entry_bytes = array_length * sizeof(uint32_t);
		} else {
			size_t components = te4_renderer_shader_value_component_count(
				symbol->type);
			size_t count;
			if (components != 0u && array_length > SIZE_MAX / components)
				return TE4_RENDERER_OUT_OF_MEMORY;
			count = components * array_length;
			if (count > SIZE_MAX / sizeof(float))
				return TE4_RENDERER_OUT_OF_MEMORY;
			entry_bytes = count * sizeof(float);
		}
		if (entry_bytes > SIZE_MAX - data_bytes)
			return TE4_RENDERER_OUT_OF_MEMORY;
		data_bytes += entry_bytes;
	}
	if (data_bytes > SIZE_MAX - data_offset)
		return TE4_RENDERER_OUT_OF_MEMORY;
	total_bytes = data_offset + data_bytes;
	block = (uint8_t *)calloc(1u, total_bytes);
	if (!block) return TE4_RENDERER_OUT_OF_MEMORY;
	payload = (te4_renderer_shader_draw_payload *)block;
	payload->values = (te4_renderer_shader_draw_value_storage *)(block +
		values_offset);
	payload->value_count = program->symbol_count;
	cursor = block + data_offset;
	for (index = 0u; index < program->symbol_count; ++index) {
		const te4_renderer_shader_symbol_info *symbol =
			&program->symbols[index];
		te4_renderer_shader_draw_value_storage *value =
			&payload->values[index];

		value->type = symbol->type;
		value->array_length = symbol->array_length;
		value->stages = symbol->stages;
		if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
			size_t entry_bytes = (size_t)symbol->array_length *
				sizeof(uint32_t);
			value->data.logical_texture_units = entry_bytes > 0u ?
				(uint32_t *)cursor : NULL;
			cursor += entry_bytes;
		} else {
			size_t components = te4_renderer_shader_value_component_count(
				symbol->type);
			size_t entry_bytes = components * (size_t)symbol->array_length *
				sizeof(float);
			value->data.floats = entry_bytes > 0u ? (float *)cursor : NULL;
			cursor += entry_bytes;
		}
	}
	*out_payload = payload;
	return TE4_RENDERER_OK;
}

static void te4_renderer_shader_draw_payload_overlay_layer(
	te4_renderer_shader_draw_payload *payload,
	const te4_renderer_shader_instance *instance,
	te4_renderer_shader_value_layer layer)
{
	const te4_renderer_shader_value_storage *values =
		te4_renderer_shader_instance_const_values_for_layer(instance, layer);
	size_t symbol_index;

	for (symbol_index = 0; symbol_index < payload->value_count;
		++symbol_index) {
		const te4_renderer_shader_symbol_info *symbol =
			&instance->program->symbols[symbol_index];
		const te4_renderer_shader_value_storage *source =
			&values[symbol_index];
		te4_renderer_shader_draw_value_storage *destination =
			&payload->values[symbol_index];
		uint32_t element;
		size_t components = te4_renderer_shader_value_component_count(
			symbol->type);

		if (!source->element_present) continue;
		for (element = 0; element < symbol->array_length; ++element) {
			if (!source->element_present[element]) continue;
			if (te4_renderer_shader_value_type_is_sampler(symbol->type)) {
				destination->data.logical_texture_units[element] =
					source->data.logical_texture_units[element];
			} else {
				memcpy(&destination->data.floats[
						(size_t)element * components],
					&source->data.floats[
						(size_t)element * components],
					components * sizeof(*destination->data.floats));
			}
		}
	}
}

static te4_renderer_status te4_renderer_shader_draw_payload_apply_override(
	te4_renderer_shader_draw_payload *payload,
	const te4_renderer_shader_draw_override *override)
{
	te4_renderer_shader_draw_value_storage *value;
	size_t components;
	size_t expected;

	if (!override || override->symbol_index >= payload->value_count ||
		override->element_count == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	value = &payload->values[override->symbol_index];
	if (override->first_element >= value->array_length ||
		override->element_count >
			value->array_length - override->first_element)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_renderer_shader_value_type_is_sampler(value->type)) {
		if (!override->logical_texture_units ||
			override->logical_texture_unit_count != override->element_count ||
			override->float_values || override->float_value_count != 0)
			return TE4_RENDERER_INVALID_ARGUMENT;
		memcpy(&value->data.logical_texture_units[override->first_element],
			override->logical_texture_units,
			(size_t)override->element_count *
				sizeof(*override->logical_texture_units));
		return TE4_RENDERER_OK;
	}
	components = te4_renderer_shader_value_component_count(value->type);
	if (components == 0 ||
		(size_t)override->element_count > SIZE_MAX / components)
		return TE4_RENDERER_INVALID_ARGUMENT;
	expected = (size_t)override->element_count * components;
	if (!override->float_values || override->float_value_count != expected ||
		override->logical_texture_units ||
		override->logical_texture_unit_count != 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memcpy(&value->data.floats[
			(size_t)override->first_element * components],
		override->float_values,
		expected * sizeof(*override->float_values));
	return TE4_RENDERER_OK;
}

static uint64_t te4_renderer_shader_draw_payload_compute_hash(
	const te4_renderer_shader_draw_payload *payload)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t value_index;

	hash = te4_renderer_shader_hash_u64(hash, payload->program_identity);
	hash = te4_renderer_shader_hash_u64(hash, payload->value_count);
	for (value_index = 0; value_index < payload->value_count;
		++value_index) {
		const te4_renderer_shader_draw_value_storage *value =
			&payload->values[value_index];
		size_t element;
		size_t components = te4_renderer_shader_value_component_count(
			value->type);
		size_t value_count = components * (size_t)value->array_length;

		hash = te4_renderer_shader_hash_u64(hash, value->type);
		hash = te4_renderer_shader_hash_u64(hash, value->array_length);
		hash = te4_renderer_shader_hash_u64(hash, value->stages);
		if (te4_renderer_shader_value_type_is_sampler(value->type)) {
			for (element = 0; element < value->array_length; ++element)
				hash = te4_renderer_shader_hash_u64(hash,
					value->data.logical_texture_units[element]);
		} else {
			for (element = 0; element < value_count; ++element) {
				uint32_t bits;
				memcpy(&bits, &value->data.floats[element], sizeof(bits));
				hash = te4_renderer_shader_hash_u64(hash, bits);
			}
		}
	}
	return hash ? hash : UINT64_C(1);
}

te4_renderer_status te4_renderer_shader_draw_payload_create(
	const te4_renderer_shader_draw_payload_desc *desc,
	te4_renderer_shader_draw_payload **out_payload)
{
	te4_renderer_shader_draw_payload *payload;
	const te4_renderer_shader_program_artifact *program;
	te4_renderer_status status;
	size_t override_index;

	if (out_payload) *out_payload = NULL;
	if (!desc || !desc->instance || !desc->instance->program ||
		!out_payload ||
		(desc->apply_reset_layer != TE4_RENDERER_FALSE &&
		desc->apply_reset_layer != TE4_RENDERER_TRUE) ||
		(desc->override_count != 0 && !desc->overrides))
		return TE4_RENDERER_INVALID_ARGUMENT;
	program = desc->instance->program;
	status = te4_renderer_shader_draw_payload_alloc(program, &payload);
	if (status != TE4_RENDERER_OK) return status;
	payload->program_identity = program->identity;
	te4_renderer_shader_draw_payload_overlay_layer(payload, desc->instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT);
	if (desc->apply_reset_layer)
		te4_renderer_shader_draw_payload_overlay_layer(payload,
			desc->instance, TE4_RENDERER_SHADER_VALUE_LAYER_RESET);
	for (override_index = 0; override_index < desc->override_count;
		++override_index) {
		status = te4_renderer_shader_draw_payload_apply_override(payload,
			&desc->overrides[override_index]);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_free(payload);
			return status;
		}
	}
	payload->content_hash =
		te4_renderer_shader_draw_payload_compute_hash(payload);
	payload->ref_count = 1;
	*out_payload = payload;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_draw_payload_retain(
	te4_renderer_shader_draw_payload *payload)
{
	if (!payload) return TE4_RENDERER_INVALID_ARGUMENT;
	if (payload->ref_count == UINT32_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	++payload->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_draw_payload_release(
	te4_renderer_shader_draw_payload *payload)
{
	if (!payload || --payload->ref_count != 0) return;
	te4_renderer_shader_draw_payload_free(payload);
}

uint32_t te4_renderer_shader_draw_payload_ref_count(
	const te4_renderer_shader_draw_payload *payload)
{
	return payload ? payload->ref_count : 0;
}

uint64_t te4_renderer_shader_draw_payload_program_identity(
	const te4_renderer_shader_draw_payload *payload)
{
	return payload ? payload->program_identity : 0;
}

size_t te4_renderer_shader_draw_payload_value_count(
	const te4_renderer_shader_draw_payload *payload)
{
	return payload ? payload->value_count : 0;
}

te4_renderer_status te4_renderer_shader_draw_payload_value_at(
	const te4_renderer_shader_draw_payload *payload,
	size_t index,
	te4_renderer_shader_draw_value_view *out_value)
{
	const te4_renderer_shader_draw_value_storage *value;
	size_t components;

	if (out_value) memset(out_value, 0, sizeof(*out_value));
	if (!payload || !out_value || index >= payload->value_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	value = &payload->values[index];
	out_value->type = value->type;
	out_value->array_length = value->array_length;
	out_value->stages = value->stages;
	if (te4_renderer_shader_value_type_is_sampler(value->type)) {
		out_value->logical_texture_units =
			value->data.logical_texture_units;
		out_value->logical_texture_unit_count = value->array_length;
	} else {
		components = te4_renderer_shader_value_component_count(value->type);
		out_value->float_values = value->data.floats;
		out_value->float_value_count =
			components * (size_t)value->array_length;
	}
	return TE4_RENDERER_OK;
}

uint64_t te4_renderer_shader_draw_payload_hash(
	const te4_renderer_shader_draw_payload *payload)
{
	return payload ? payload->content_hash : 0;
}
