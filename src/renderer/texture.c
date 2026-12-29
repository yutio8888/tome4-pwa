#include "renderer/texture.h"

#include <math.h>

static te4_renderer_bool te4_renderer_texture_usage_is_valid(uint32_t usage)
{
	const uint32_t known = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	return usage != 0 && (usage & ~known) == 0;
}

te4_renderer_status te4_renderer_texture_desc_validate(
	const te4_renderer_texture_desc *desc)
{
	if (!desc || desc->width == 0 || desc->height == 0 ||
		desc->depth == 0 ||
		!te4_renderer_texture_usage_is_valid(desc->usage))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (desc->dimension != TE4_RENDERER_TEXTURE_2D &&
		desc->dimension != TE4_RENDERER_TEXTURE_3D)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_renderer_format_is_depth(desc->format)) {
		if (desc->dimension != TE4_RENDERER_TEXTURE_2D || desc->depth != 1 ||
			desc->usage != TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET)
			return TE4_RENDERER_UNSUPPORTED;
		return TE4_RENDERER_OK;
	}
	if (desc->format != TE4_RENDERER_FORMAT_RGBA8_UNORM ||
		(desc->usage & TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET) != 0)
		return TE4_RENDERER_UNSUPPORTED;
	if (desc->dimension == TE4_RENDERER_TEXTURE_2D && desc->depth != 1)
		return TE4_RENDERER_UNSUPPORTED;
	/* RenderTarget attachments remain two-dimensional. A sampled volume is a
	 * first-class Texture, not a stack of color-target slices. */
	if (desc->dimension == TE4_RENDERER_TEXTURE_3D &&
		(desc->usage & TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET) != 0)
		return TE4_RENDERER_UNSUPPORTED;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_region_fits(
	const te4_renderer_texture_desc *texture,
	const te4_renderer_texture_region *region)
{
	return region->width > 0 && region->height > 0 && region->depth > 0 &&
		region->x <= texture->width && region->y <= texture->height &&
		region->z <= texture->depth &&
		region->width <= texture->width - region->x &&
		region->height <= texture->height - region->y &&
		region->depth <= texture->depth - region->z;
}

static te4_renderer_bool te4_renderer_size_multiply(size_t left,
	size_t right,
	size_t *out_value)
{
	if (left != 0 && right > SIZE_MAX / left) return TE4_RENDERER_FALSE;
	*out_value = left * right;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_size_add(size_t left,
	size_t right,
	size_t *out_value)
{
	if (right > SIZE_MAX - left) return TE4_RENDERER_FALSE;
	*out_value = left + right;
	return TE4_RENDERER_TRUE;
}

te4_renderer_status te4_renderer_texture_upload_validate(
	const te4_renderer_texture_desc *texture,
	const te4_renderer_texture_upload_desc *upload,
	size_t *out_required_bytes)
{
	size_t tight_row;
	size_t last_slice_offset;
	size_t last_row_offset;
	size_t required;

	if (out_required_bytes) *out_required_bytes = 0;
	if (te4_renderer_texture_desc_validate(texture) != TE4_RENDERER_OK ||
		!upload || !upload->pixels || !out_required_bytes ||
		(upload->source_format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
			upload->source_format != TE4_RENDERER_PIXEL_BGRA8_UNORM) ||
		!te4_renderer_region_fits(texture, &upload->region) ||
		(texture->usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST) == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!te4_renderer_size_multiply(upload->region.width, 4, &tight_row) ||
		upload->row_pitch < tight_row ||
		!te4_renderer_size_multiply(upload->row_pitch,
			upload->region.height, &last_row_offset) ||
		upload->slice_pitch < last_row_offset ||
		!te4_renderer_size_multiply(upload->slice_pitch,
			upload->region.depth - 1u, &last_slice_offset) ||
		!te4_renderer_size_multiply(upload->row_pitch,
			upload->region.height - 1u, &last_row_offset) ||
		!te4_renderer_size_add(last_slice_offset, last_row_offset,
			&required) ||
		!te4_renderer_size_add(required, tight_row, &required) ||
		upload->byte_count < required)
		return TE4_RENDERER_INVALID_ARGUMENT;
	*out_required_bytes = required;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_texture_readback_validate(
	const te4_renderer_texture_desc *texture,
	const te4_renderer_texture_readback_desc *readback,
	size_t *out_required_bytes)
{
	size_t tight_row;
	size_t last_slice_offset;
	size_t last_row_offset;
	size_t required;

	if (out_required_bytes) *out_required_bytes = 0;
	if (te4_renderer_texture_desc_validate(texture) != TE4_RENDERER_OK ||
		!readback || !readback->pixels || !out_required_bytes ||
		(readback->destination_format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
			readback->destination_format !=
				TE4_RENDERER_PIXEL_BGRA8_UNORM) ||
		!te4_renderer_region_fits(texture, &readback->region) ||
		(texture->usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC) == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!te4_renderer_size_multiply(readback->region.width, 4,
			&tight_row) ||
		readback->row_pitch < tight_row ||
		!te4_renderer_size_multiply(readback->row_pitch,
			readback->region.height, &last_row_offset) ||
		readback->slice_pitch < last_row_offset ||
		!te4_renderer_size_multiply(readback->slice_pitch,
			readback->region.depth - 1u, &last_slice_offset) ||
		!te4_renderer_size_multiply(readback->row_pitch,
			readback->region.height - 1u, &last_row_offset) ||
		!te4_renderer_size_add(last_slice_offset, last_row_offset,
			&required) ||
		!te4_renderer_size_add(required, tight_row, &required) ||
		readback->byte_count < required)
		return TE4_RENDERER_INVALID_ARGUMENT;
	*out_required_bytes = required;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_window_readback_validate(
	const te4_renderer_window_readback_desc *readback,
	size_t *out_required_bytes)
{
	size_t tight_row;
	size_t last_row_offset;
	size_t required;

	if (out_required_bytes) *out_required_bytes = 0;
	if (!readback || !readback->pixels || !out_required_bytes ||
		readback->source < TE4_RENDERER_WINDOW_READBACK_CURRENT ||
		readback->source > TE4_RENDERER_WINDOW_READBACK_PRESENTED ||
		readback->target_width == 0 || readback->target_height == 0 ||
		(readback->destination_format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
			readback->destination_format !=
				TE4_RENDERER_PIXEL_BGRA8_UNORM) ||
		readback->region.z != 0 || readback->region.depth != 1 ||
		readback->region.width == 0 || readback->region.height == 0 ||
		readback->region.x > readback->target_width ||
		readback->region.y > readback->target_height ||
		readback->region.width >
			readback->target_width - readback->region.x ||
		readback->region.height >
			readback->target_height - readback->region.y)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!te4_renderer_size_multiply(readback->region.width, 4,
			&tight_row) ||
		readback->row_pitch < tight_row ||
		!te4_renderer_size_multiply(readback->row_pitch,
			readback->region.height - 1u, &last_row_offset) ||
		!te4_renderer_size_add(last_row_offset, tight_row, &required) ||
		readback->byte_count < required)
		return TE4_RENDERER_INVALID_ARGUMENT;
	*out_required_bytes = required;
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_texture_binding_validate(
	const te4_renderer_texture_binding *binding)
{
	uint32_t component;

	if (!binding ||
		binding->logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		te4_renderer_handle_is_null(binding->view.texture) ||
		binding->sampler.min_filter < TE4_RENDERER_FILTER_NEAREST ||
		binding->sampler.min_filter > TE4_RENDERER_FILTER_LINEAR ||
		binding->sampler.mag_filter < TE4_RENDERER_FILTER_NEAREST ||
		binding->sampler.mag_filter > TE4_RENDERER_FILTER_LINEAR ||
		binding->sampler.address_u < TE4_RENDERER_ADDRESS_REPEAT ||
		binding->sampler.address_u > TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE ||
		binding->sampler.address_v < TE4_RENDERER_ADDRESS_REPEAT ||
		binding->sampler.address_v > TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE ||
		binding->sampler.address_w < TE4_RENDERER_ADDRESS_REPEAT ||
		binding->sampler.address_w > TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE)
		return TE4_RENDERER_FALSE;
	for (component = 0; component < 2; ++component) {
		if (!isfinite(binding->view.uv_scale[component]) ||
			!isfinite(binding->view.uv_bias[component]))
			return TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_TRUE;
}
