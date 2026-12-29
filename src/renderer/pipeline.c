#include "renderer/pipeline.h"

#include <string.h>

static te4_renderer_bool te4_renderer_format_is_color(
	te4_renderer_format format)
{
	return format == TE4_RENDERER_FORMAT_RGBA8_UNORM ||
		format == TE4_RENDERER_FORMAT_BGRA8_UNORM;
}

te4_renderer_bool te4_renderer_format_is_depth(
	te4_renderer_format format)
{
	return format == TE4_RENDERER_FORMAT_DEPTH16_UNORM ||
		format == TE4_RENDERER_FORMAT_DEPTH24_UNORM ||
		format == TE4_RENDERER_FORMAT_DEPTH32_FLOAT;
}

te4_renderer_bool te4_renderer_target_signature_validate(
	const te4_renderer_target_signature *signature)
{
	if (!signature ||
		!te4_renderer_format_is_color(signature->color_format) ||
		signature->sample_count == 0)
		return TE4_RENDERER_FALSE;
	if (signature->has_depth)
		return te4_renderer_format_is_depth(signature->depth_format);
	return signature->depth_format == TE4_RENDERER_FORMAT_UNDEFINED;
}

te4_renderer_status te4_renderer_pipeline_key_build(
	const te4_renderer_pipeline_desc *desc,
	te4_renderer_pipeline_key *out_key)
{
	te4_renderer_pipeline_key key;
	te4_renderer_bool custom_program;

	if (out_key) memset(out_key, 0, sizeof(*out_key));
	if (!desc || !out_key) return TE4_RENDERER_INVALID_ARGUMENT;
	custom_program = !te4_renderer_handle_is_null(desc->shader_program);
	if ((custom_program && desc->builtin_program !=
			TE4_RENDERER_BUILTIN_PROGRAM_NONE) ||
		(!custom_program &&
		 desc->builtin_program !=
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		 desc->builtin_program !=
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) ||
		desc->vertex_layout !=
			TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2 ||
		desc->topology != TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST ||
		desc->blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		desc->blend_mode > TE4_RENDERER_BLEND_REPLACE ||
		desc->cull_mode != TE4_RENDERER_CULL_NONE ||
		!te4_renderer_target_signature_validate(&desc->target))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (desc->target.sample_count != 1)
		return TE4_RENDERER_UNSUPPORTED;
	if (desc->depth_test) {
		if (desc->depth_compare != TE4_RENDERER_COMPARE_LESS_EQUAL)
			return TE4_RENDERER_INVALID_ARGUMENT;
	} else if (desc->depth_compare != TE4_RENDERER_COMPARE_ALWAYS ||
		desc->depth_write) {
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	memset(&key, 0, sizeof(key));
	key.shader_program = desc->shader_program;
	key.builtin_program = desc->builtin_program;
	key.vertex_layout = desc->vertex_layout;
	key.topology = desc->topology;
	key.blend_mode = desc->blend_mode;
	key.requested_depth_test = desc->depth_test;
	key.requested_depth_write = desc->depth_write;
	key.requested_depth_compare = desc->depth_compare;
	key.effective_depth_test = desc->depth_test && desc->target.has_depth;
	key.effective_depth_write = desc->depth_write && desc->target.has_depth;
	key.effective_depth_compare = key.effective_depth_test
		? desc->depth_compare : TE4_RENDERER_COMPARE_ALWAYS;
	key.cull_mode = desc->cull_mode;
	key.target = desc->target;
	*out_key = key;
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_pipeline_key_equal(
	const te4_renderer_pipeline_key *left,
	const te4_renderer_pipeline_key *right)
{
	if (!left || !right) return TE4_RENDERER_FALSE;
	return left->shader_program.opaque == right->shader_program.opaque &&
		left->builtin_program == right->builtin_program &&
		left->vertex_layout == right->vertex_layout &&
		left->topology == right->topology &&
		left->blend_mode == right->blend_mode &&
		left->requested_depth_test == right->requested_depth_test &&
		left->requested_depth_write == right->requested_depth_write &&
		left->requested_depth_compare == right->requested_depth_compare &&
		left->effective_depth_test == right->effective_depth_test &&
		left->effective_depth_write == right->effective_depth_write &&
		left->effective_depth_compare == right->effective_depth_compare &&
		left->cull_mode == right->cull_mode &&
		left->target.color_format == right->target.color_format &&
		left->target.has_depth == right->target.has_depth &&
		left->target.depth_format == right->target.depth_format &&
		left->target.sample_count == right->target.sample_count;
}

static uint64_t te4_renderer_pipeline_hash_u64(uint64_t hash,
	uint64_t value)
{
	uint32_t shift;
	for (shift = 0; shift < 64; shift += 8) {
		hash ^= (uint8_t)((value >> shift) & UINT64_C(0xff));
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

uint64_t te4_renderer_pipeline_key_hash(
	const te4_renderer_pipeline_key *key)
{
	uint64_t hash = UINT64_C(14695981039346656037);

	if (!key) return 0;
	hash = te4_renderer_pipeline_hash_u64(hash, key->shader_program.opaque);
	hash = te4_renderer_pipeline_hash_u64(hash, key->builtin_program);
	hash = te4_renderer_pipeline_hash_u64(hash, key->vertex_layout);
	hash = te4_renderer_pipeline_hash_u64(hash, key->topology);
	hash = te4_renderer_pipeline_hash_u64(hash, key->blend_mode);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->requested_depth_test);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->requested_depth_write);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->requested_depth_compare);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->effective_depth_test);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->effective_depth_write);
	hash = te4_renderer_pipeline_hash_u64(hash,
		key->effective_depth_compare);
	hash = te4_renderer_pipeline_hash_u64(hash, key->cull_mode);
	hash = te4_renderer_pipeline_hash_u64(hash, key->target.color_format);
	hash = te4_renderer_pipeline_hash_u64(hash, key->target.has_depth);
	hash = te4_renderer_pipeline_hash_u64(hash, key->target.depth_format);
	hash = te4_renderer_pipeline_hash_u64(hash, key->target.sample_count);
	return hash;
}
