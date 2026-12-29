#include "renderer/compat/legacy_surface_mirror.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct te4_renderer_legacy_surface_record {
	const void *owner_identity;
	te4_renderer_legacy_surface_view texture;
} te4_renderer_legacy_surface_record;

typedef struct te4_renderer_legacy_surface_hash_entry {
	const void *key;
	size_t index; /* SIZE_MAX marks an empty slot. */
} te4_renderer_legacy_surface_hash_entry;

struct te4_renderer_legacy_surface_mirror {
	te4_renderer_context *context;
	te4_renderer_legacy_surface_record *records;
	size_t count;
	size_t capacity;
	te4_renderer_legacy_surface_hash_entry *index_entries;
	size_t index_capacity;
};

static te4_renderer_status te4_renderer_legacy_surface_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy Surface mirror failure");
	return status;
}

static te4_renderer_bool te4_renderer_legacy_surface_size_multiply(
	size_t left,
	size_t right,
	size_t *out_value)
{
	if (!out_value || (left != 0 && right > SIZE_MAX / left))
		return TE4_RENDERER_FALSE;
	*out_value = left * right;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_surface_source_is_valid(
	const te4_renderer_legacy_surface_pixels *source,
	size_t *out_required_bytes)
{
	size_t tight_row;
	size_t preceding_rows;
	size_t slice_pitch;
	size_t required_bytes;

	if (out_required_bytes) *out_required_bytes = 0;
	if (!source || !out_required_bytes || source->width == 0 ||
		source->height == 0 || !source->pixels ||
		(source->format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
			source->format != TE4_RENDERER_PIXEL_BGRA8_UNORM) ||
		!te4_renderer_legacy_surface_size_multiply(source->width, 4u,
			&tight_row) || source->row_pitch < tight_row ||
		!te4_renderer_legacy_surface_size_multiply(source->row_pitch,
			source->height - 1u, &preceding_rows) ||
		!te4_renderer_legacy_surface_size_multiply(source->row_pitch,
			source->height, &slice_pitch) ||
		preceding_rows > SIZE_MAX - tight_row)
		return TE4_RENDERER_FALSE;
	(void)slice_pitch;
	required_bytes = preceding_rows + tight_row;
	if (source->byte_count < required_bytes)
		return TE4_RENDERER_FALSE;
	*out_required_bytes = required_bytes;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_rgb8_volume_source_is_valid(
	const te4_renderer_legacy_rgb8_volume_pixels *source,
	size_t *out_required_bytes)
{
	size_t tight_row;
	size_t minimum_slice;
	size_t last_slice_offset;
	size_t last_row_offset;
	size_t required_bytes;

	if (out_required_bytes) *out_required_bytes = 0;
	if (!source || !out_required_bytes || source->width == 0 ||
		source->height == 0 || source->depth == 0 || !source->pixels ||
		!te4_renderer_legacy_surface_size_multiply(source->width, 3u,
			&tight_row) || source->row_pitch < tight_row ||
		!te4_renderer_legacy_surface_size_multiply(source->row_pitch,
			source->height, &minimum_slice) ||
		source->slice_pitch < minimum_slice ||
		!te4_renderer_legacy_surface_size_multiply(source->slice_pitch,
			source->depth - 1u, &last_slice_offset) ||
		!te4_renderer_legacy_surface_size_multiply(source->row_pitch,
			source->height - 1u, &last_row_offset) ||
		last_slice_offset > SIZE_MAX - last_row_offset ||
		last_slice_offset + last_row_offset > SIZE_MAX - tight_row)
		return TE4_RENDERER_FALSE;
	required_bytes = last_slice_offset + last_row_offset + tight_row;
	if (source->byte_count < required_bytes)
		return TE4_RENDERER_FALSE;
	*out_required_bytes = required_bytes;
	return TE4_RENDERER_TRUE;
}

static size_t te4_renderer_legacy_surface_hash_ptr(const void *key)
{
	uint64_t x = (uint64_t)(uintptr_t)key;

	x ^= x >> 30;
	x *= UINT64_C(0xbf58476d1ce4e5b9);
	x ^= x >> 27;
	x *= UINT64_C(0x94d049bb133111eb);
	x ^= x >> 31;
	return (size_t)x;
}

static void te4_renderer_legacy_surface_index_set_raw(
	te4_renderer_legacy_surface_hash_entry *entries,
	size_t capacity,
	const void *key,
	size_t record_index)
{
	size_t mask = capacity - 1u;
	size_t pos = te4_renderer_legacy_surface_hash_ptr(key) & mask;

	while (entries[pos].index != SIZE_MAX && entries[pos].key != key)
		pos = (pos + 1u) & mask;
	entries[pos].key = key;
	entries[pos].index = record_index;
}

static te4_renderer_status te4_renderer_legacy_surface_index_reserve(
	te4_renderer_legacy_surface_mirror *mirror,
	size_t min_count)
{
	te4_renderer_legacy_surface_hash_entry *entries;
	size_t needed;
	size_t new_cap;
	size_t i;

	if (min_count > SIZE_MAX / 2u) return TE4_RENDERER_OUT_OF_MEMORY;
	needed = min_count * 2u;
	if (mirror->index_capacity >= needed && mirror->index_capacity > 0u)
		return TE4_RENDERER_OK;
	new_cap = mirror->index_capacity == 0u ? 32u : mirror->index_capacity;
	while (new_cap < needed) {
		if (new_cap > SIZE_MAX / 2u) return TE4_RENDERER_OUT_OF_MEMORY;
		new_cap *= 2u;
	}
	if (new_cap > SIZE_MAX / sizeof(*entries))
		return TE4_RENDERER_OUT_OF_MEMORY;
	entries = (te4_renderer_legacy_surface_hash_entry *)malloc(
		new_cap * sizeof(*entries));
	if (!entries) return TE4_RENDERER_OUT_OF_MEMORY;
	for (i = 0u; i < new_cap; ++i) {
		entries[i].key = NULL;
		entries[i].index = SIZE_MAX;
	}
	for (i = 0u; i < mirror->index_capacity; ++i) {
		if (mirror->index_entries[i].index != SIZE_MAX) {
			te4_renderer_legacy_surface_index_set_raw(entries, new_cap,
				mirror->index_entries[i].key,
				mirror->index_entries[i].index);
		}
	}
	free(mirror->index_entries);
	mirror->index_entries = entries;
	mirror->index_capacity = new_cap;
	return TE4_RENDERER_OK;
}

static void te4_renderer_legacy_surface_index_erase(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *key)
{
	size_t mask;
	size_t pos;
	size_t hole;
	size_t cur;

	if (!mirror || !mirror->index_entries || mirror->index_capacity == 0u)
		return;
	mask = mirror->index_capacity - 1u;
	pos = te4_renderer_legacy_surface_hash_ptr(key) & mask;
	while (mirror->index_entries[pos].index != SIZE_MAX) {
		if (mirror->index_entries[pos].key == key) break;
		pos = (pos + 1u) & mask;
	}
	if (mirror->index_entries[pos].index == SIZE_MAX) return;
	hole = pos;
	cur = (hole + 1u) & mask;
	while (mirror->index_entries[cur].index != SIZE_MAX) {
		size_t home = te4_renderer_legacy_surface_hash_ptr(
			mirror->index_entries[cur].key) & mask;
		if (((hole - home) & mask) < ((cur - home) & mask)) {
			mirror->index_entries[hole] = mirror->index_entries[cur];
			hole = cur;
		}
		cur = (cur + 1u) & mask;
	}
	mirror->index_entries[hole].key = NULL;
	mirror->index_entries[hole].index = SIZE_MAX;
}

static ptrdiff_t te4_renderer_legacy_surface_find(
	const te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity)
{
	size_t mask;
	size_t pos;

	if (!mirror || !owner_identity || !mirror->index_entries ||
		mirror->index_capacity == 0u)
		return -1;
	mask = mirror->index_capacity - 1u;
	pos = te4_renderer_legacy_surface_hash_ptr(owner_identity) & mask;
	while (mirror->index_entries[pos].index != SIZE_MAX) {
		if (mirror->index_entries[pos].key == owner_identity)
			return (ptrdiff_t)mirror->index_entries[pos].index;
		pos = (pos + 1u) & mask;
	}
	return -1;
}

static te4_renderer_status te4_renderer_legacy_surface_reserve(
	te4_renderer_legacy_surface_mirror *mirror)
{
	te4_renderer_legacy_surface_record *records;
	size_t capacity;
	te4_renderer_status status;

	if (mirror->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	if (mirror->count >= mirror->capacity) {
		capacity = mirror->capacity == 0 ? 16u : mirror->capacity * 2u;
		if (capacity < mirror->capacity ||
			capacity > SIZE_MAX / sizeof(*records))
			return TE4_RENDERER_OUT_OF_MEMORY;
		records = (te4_renderer_legacy_surface_record *)realloc(
			mirror->records, capacity * sizeof(*records));
		if (!records) return TE4_RENDERER_OUT_OF_MEMORY;
		mirror->records = records;
		mirror->capacity = capacity;
	}
	status = te4_renderer_legacy_surface_index_reserve(mirror,
		mirror->count + 1u);
	return status;
}

static te4_renderer_bool te4_renderer_legacy_surface_sampler_is_valid(
	const te4_renderer_sampler_key *sampler)
{
	te4_renderer_texture_binding binding;

	if (!sampler) return TE4_RENDERER_FALSE;
	memset(&binding, 0, sizeof(binding));
	binding.view.texture.opaque = 1;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler = *sampler;
	return te4_renderer_texture_binding_validate(&binding);
}

static te4_renderer_status te4_renderer_legacy_surface_initial_upload(
	te4_renderer_legacy_surface_mirror *mirror,
	te4_renderer_handle texture,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *source,
	te4_renderer_error *error)
{
	te4_renderer_texture_upload_desc upload;
	uint8_t *staging;
	size_t allocation_row_pitch;
	size_t allocation_byte_count;
	size_t source_tight_row;
	uint32_t row;
	te4_renderer_status status;

	if (!te4_renderer_legacy_surface_size_multiply(allocation_width, 4u,
			&allocation_row_pitch) ||
		!te4_renderer_legacy_surface_size_multiply(allocation_row_pitch,
			allocation_height, &allocation_byte_count))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy Surface POT allocation overflows host memory");
	staging = (uint8_t *)calloc(1, allocation_byte_count);
	if (!staging)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy Surface upload snapshot");
	source_tight_row = (size_t)source->width * 4u;
	for (row = 0; row < source->height; ++row) {
		memcpy(staging + (size_t)row * allocation_row_pitch,
			(const uint8_t *)source->pixels +
				(size_t)row * source->row_pitch,
			source_tight_row);
	}
	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = allocation_width;
	upload.region.height = allocation_height;
	upload.region.depth = 1;
	upload.source_format = source->format;
	upload.row_pitch = allocation_row_pitch;
	upload.slice_pitch = allocation_byte_count;
	upload.pixels = staging;
	upload.byte_count = allocation_byte_count;
	status = te4_renderer_context_upload_texture(mirror->context, &upload,
		error);
	free(staging);
	return status;
}

te4_renderer_status te4_renderer_legacy_surface_mirror_create(
	te4_renderer_context *context,
	te4_renderer_legacy_surface_mirror **out_mirror,
	te4_renderer_error *error)
{
	te4_renderer_legacy_surface_mirror *mirror;

	if (error) error->message[0] = '\0';
	if (!context || !out_mirror)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"RendererContext and mirror output are required");
	*out_mirror = NULL;
	mirror = (te4_renderer_legacy_surface_mirror *)calloc(1,
		sizeof(*mirror));
	if (!mirror)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate a legacy Surface mirror");
	mirror->context = context;
	*out_mirror = mirror;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_surface_mirror_destroy(
	te4_renderer_legacy_surface_mirror *mirror)
{
	te4_renderer_error ignored_error;
	size_t index;

	if (!mirror) return;
	for (index = 0; index < mirror->count; ++index) {
		(void)te4_renderer_context_destroy_texture(mirror->context,
			mirror->records[index].texture.view.texture, &ignored_error);
	}
	free(mirror->index_entries);
	free(mirror->records);
	free(mirror);
}

te4_renderer_status te4_renderer_legacy_surface_mirror_create_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *source,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc desc;
	te4_renderer_legacy_surface_record record;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_status status;
	size_t required_bytes;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity ||
		!te4_renderer_legacy_surface_source_is_valid(source,
			&required_bytes) ||
		!te4_renderer_legacy_surface_sampler_is_valid(sampler) ||
		allocation_width < source->width ||
		allocation_height < source->height)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Surface Texture creation descriptor is invalid");
	(void)required_bytes;
	if (te4_renderer_legacy_surface_find(mirror, owner_identity) >= 0)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy texture userdata already has a companion Texture");
	status = te4_renderer_legacy_surface_reserve(mirror);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_surface_error(error, status,
			"unable to grow the legacy Surface mirror");

	memset(&desc, 0, sizeof(desc));
	desc.dimension = TE4_RENDERER_TEXTURE_2D;
	desc.width = allocation_width;
	desc.height = allocation_height;
	desc.depth = 1;
	desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(mirror->context, &desc,
		"legacy-sdl-surface", &texture, error);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_renderer_legacy_surface_initial_upload(mirror, texture,
		allocation_width, allocation_height, source, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error ignored_error;
		(void)te4_renderer_context_destroy_texture(mirror->context,
			texture, &ignored_error);
		return status;
	}

	memset(&record, 0, sizeof(record));
	record.owner_identity = owner_identity;
	record.texture.view.texture = texture;
	record.texture.view.uv_scale[0] =
		(float)source->width / (float)allocation_width;
	record.texture.view.uv_scale[1] =
		(float)source->height / (float)allocation_height;
	record.texture.sampler = *sampler;
	record.texture.dimension = TE4_RENDERER_TEXTURE_2D;
	record.texture.content_width = source->width;
	record.texture.content_height = source->height;
	record.texture.content_depth = 1;
	record.texture.allocation_width = allocation_width;
	record.texture.allocation_height = allocation_height;
	record.texture.allocation_depth = 1;
	te4_renderer_legacy_surface_index_set_raw(mirror->index_entries,
		mirror->index_capacity, record.owner_identity, mirror->count);
	mirror->records[mirror->count++] = record;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_surface_mirror_create_rgb8_volume(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	const te4_renderer_legacy_rgb8_volume_pixels *source,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_legacy_surface_record record;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_status status;
	uint8_t *staging = NULL;
	size_t source_required_bytes;
	size_t row_pitch;
	size_t slice_pitch;
	size_t byte_count;
	uint32_t slice;
	uint32_t row;
	uint32_t column;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity ||
		!te4_renderer_legacy_rgb8_volume_source_is_valid(source,
			&source_required_bytes) ||
		!te4_renderer_legacy_surface_sampler_is_valid(sampler))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy RGB8 volume creation descriptor is invalid");
	(void)source_required_bytes;
	if (te4_renderer_legacy_surface_find(mirror, owner_identity) >= 0)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy texture userdata already has a companion Texture");
	if (!te4_renderer_legacy_surface_size_multiply(source->width, 4u,
			&row_pitch) ||
		!te4_renderer_legacy_surface_size_multiply(row_pitch,
			source->height, &slice_pitch) ||
		!te4_renderer_legacy_surface_size_multiply(slice_pitch,
			source->depth, &byte_count))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy RGB8 volume conversion size overflows host memory");
	staging = (uint8_t *)malloc(byte_count);
	if (!staging)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy RGB8 volume conversion staging");
	for (slice = 0; slice < source->depth; ++slice) {
		for (row = 0; row < source->height; ++row) {
			const uint8_t *source_row = (const uint8_t *)source->pixels +
				(size_t)slice * source->slice_pitch +
				(size_t)row * source->row_pitch;
			uint8_t *destination_row = staging +
				(size_t)slice * slice_pitch + (size_t)row * row_pitch;
			for (column = 0; column < source->width; ++column) {
				destination_row[column * 4u + 0u] =
					source_row[column * 3u + 0u];
				destination_row[column * 4u + 1u] =
					source_row[column * 3u + 1u];
				destination_row[column * 4u + 2u] =
					source_row[column * 3u + 2u];
				destination_row[column * 4u + 3u] = 255;
			}
		}
	}
	status = te4_renderer_legacy_surface_reserve(mirror);
	if (status != TE4_RENDERER_OK) {
		free(staging);
		return te4_renderer_legacy_surface_error(error, status,
			"unable to grow the legacy Texture mirror");
	}
	memset(&desc, 0, sizeof(desc));
	desc.dimension = TE4_RENDERER_TEXTURE_3D;
	desc.width = source->width;
	desc.height = source->height;
	desc.depth = source->depth;
	desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(mirror->context, &desc,
		"legacy-rgb8-volume", &texture, error);
	if (status == TE4_RENDERER_OK) {
		memset(&upload, 0, sizeof(upload));
		upload.texture = texture;
		upload.region.width = source->width;
		upload.region.height = source->height;
		upload.region.depth = source->depth;
		upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		upload.row_pitch = row_pitch;
		upload.slice_pitch = slice_pitch;
		upload.pixels = staging;
		upload.byte_count = byte_count;
		status = te4_renderer_context_upload_texture(mirror->context,
			&upload, error);
	}
	free(staging);
	if (status != TE4_RENDERER_OK) {
		if (!te4_renderer_handle_is_null(texture)) {
			te4_renderer_error ignored_error;
			(void)te4_renderer_context_destroy_texture(mirror->context,
				texture, &ignored_error);
		}
		return status;
	}
	memset(&record, 0, sizeof(record));
	record.owner_identity = owner_identity;
	record.texture.view.texture = texture;
	record.texture.view.uv_scale[0] = 1.0f;
	record.texture.view.uv_scale[1] = 1.0f;
	record.texture.sampler = *sampler;
	record.texture.dimension = TE4_RENDERER_TEXTURE_3D;
	record.texture.content_width = source->width;
	record.texture.content_height = source->height;
	record.texture.content_depth = source->depth;
	record.texture.allocation_width = source->width;
	record.texture.allocation_height = source->height;
	record.texture.allocation_depth = source->depth;
	te4_renderer_legacy_surface_index_set_raw(mirror->index_entries,
		mirror->index_capacity, record.owner_identity, mirror->count);
	mirror->records[mirror->count++] = record;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_surface_mirror_adopt_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_handle texture,
	uint32_t content_width,
	uint32_t content_height,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc desc;
	te4_renderer_legacy_surface_record record;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity || te4_renderer_handle_is_null(texture) ||
		content_width == 0 || content_height == 0 ||
		!te4_renderer_legacy_surface_sampler_is_valid(sampler))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Texture adoption descriptor is invalid");
	if (te4_renderer_legacy_surface_find(mirror, owner_identity) >= 0)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy texture userdata already has a companion Texture");
	status = te4_renderer_context_get_texture_desc(mirror->context, texture,
		&desc, error);
	if (status != TE4_RENDERER_OK) return status;
	if (desc.dimension != TE4_RENDERER_TEXTURE_2D || desc.depth != 1 ||
		desc.format != TE4_RENDERER_FORMAT_RGBA8_UNORM ||
		content_width > desc.width || content_height > desc.height ||
		(desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0 ||
		(desc.usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC) == 0 ||
		(desc.usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST) == 0)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"adopted legacy Texture is outside the sampled RGBA8 profile");
	status = te4_renderer_legacy_surface_reserve(mirror);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_surface_error(error, status,
			"unable to grow the legacy Surface mirror");

	memset(&record, 0, sizeof(record));
	record.owner_identity = owner_identity;
	record.texture.view.texture = texture;
	record.texture.view.uv_scale[0] =
		(float)content_width / (float)desc.width;
	record.texture.view.uv_scale[1] =
		(float)content_height / (float)desc.height;
	record.texture.sampler = *sampler;
	record.texture.dimension = TE4_RENDERER_TEXTURE_2D;
	record.texture.content_width = content_width;
	record.texture.content_height = content_height;
	record.texture.content_depth = 1;
	record.texture.allocation_width = desc.width;
	record.texture.allocation_height = desc.height;
	record.texture.allocation_depth = 1;
	te4_renderer_legacy_surface_index_set_raw(mirror->index_entries,
		mirror->index_capacity, record.owner_identity, mirror->count);
	mirror->records[mirror->count++] = record;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_surface_mirror_update_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	const te4_renderer_legacy_surface_pixels *source,
	te4_renderer_error *error)
{
	te4_renderer_texture_upload_desc upload;
	te4_renderer_legacy_surface_record *record;
	ptrdiff_t index;
	size_t required_bytes;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity ||
		!te4_renderer_legacy_surface_source_is_valid(source,
			&required_bytes))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Surface update requires valid userdata and pixels");
	index = te4_renderer_legacy_surface_find(mirror, owner_identity);
	/* Non-Surface legacy texture producers are intentionally not mirrored. */
	if (index < 0) return TE4_RENDERER_OK;
	record = &mirror->records[index];
	if (record->texture.dimension != TE4_RENDERER_TEXTURE_2D)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Surface update cannot target a volume Texture");
	if (source->width > record->texture.allocation_width ||
		source->height > record->texture.allocation_height)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Surface update exceeds its original POT allocation");
	memset(&upload, 0, sizeof(upload));
	upload.texture = record->texture.view.texture;
	upload.region.width = source->width;
	upload.region.height = source->height;
	upload.region.depth = 1;
	upload.source_format = source->format;
	upload.row_pitch = source->row_pitch;
	upload.slice_pitch = source->row_pitch * (size_t)source->height;
	upload.pixels = source->pixels;
	upload.byte_count = source->byte_count;
	status = te4_renderer_context_upload_texture(mirror->context, &upload,
		error);
	if (status != TE4_RENDERER_OK) return status;
	(void)required_bytes;
	record->texture.content_width = source->width;
	record->texture.content_height = source->height;
	record->texture.view.uv_scale[0] = (float)source->width /
		(float)record->texture.allocation_width;
	record->texture.view.uv_scale[1] = (float)source->height /
		(float)record->texture.allocation_height;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_surface_mirror_readback_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_pixel_format destination_format,
	size_t row_pitch,
	void *pixels,
	size_t byte_count,
	te4_renderer_error *error)
{
	te4_renderer_texture_readback_desc readback;
	te4_renderer_legacy_surface_record *record;
	ptrdiff_t index;
	size_t slice_pitch;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity || !pixels || row_pitch == 0 ||
		(destination_format != TE4_RENDERER_PIXEL_RGBA8_UNORM &&
			destination_format != TE4_RENDERER_PIXEL_BGRA8_UNORM))
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Texture readback descriptor is invalid");
	index = te4_renderer_legacy_surface_find(mirror, owner_identity);
	if (index < 0)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy Texture has no backend-neutral companion");
	record = &mirror->records[index];
	if (record->texture.dimension != TE4_RENDERER_TEXTURE_2D)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy Surface readback does not reinterpret a volume Texture");
	if (!te4_renderer_legacy_surface_size_multiply(row_pitch,
			record->texture.allocation_height, &slice_pitch) ||
		byte_count < slice_pitch)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Texture readback storage is too small");

	memset(&readback, 0, sizeof(readback));
	readback.texture = record->texture.view.texture;
	readback.region.width = record->texture.allocation_width;
	readback.region.height = record->texture.allocation_height;
	readback.region.depth = 1;
	readback.destination_format = destination_format;
	readback.row_pitch = row_pitch;
	readback.slice_pitch = slice_pitch;
	readback.pixels = pixels;
	readback.byte_count = byte_count;
	return te4_renderer_context_readback_texture(mirror->context, &readback,
		error);
}

te4_renderer_status te4_renderer_legacy_surface_mirror_remove(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_error *error)
{
	ptrdiff_t found;
	size_t index;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!mirror || !owner_identity)
		return te4_renderer_legacy_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy texture release requires userdata identity");
	found = te4_renderer_legacy_surface_find(mirror, owner_identity);
	/* Idempotent and valid for GL-only texture producers not migrated yet. */
	if (found < 0) return TE4_RENDERER_OK;
	index = (size_t)found;
	status = te4_renderer_context_destroy_texture(mirror->context,
		mirror->records[index].texture.view.texture, error);
	if (status != TE4_RENDERER_OK) return status;
	te4_renderer_legacy_surface_index_erase(mirror, owner_identity);
	--mirror->count;
	if (index != mirror->count) {
		mirror->records[index] = mirror->records[mirror->count];
		te4_renderer_legacy_surface_index_set_raw(mirror->index_entries,
			mirror->index_capacity, mirror->records[index].owner_identity,
			index);
	}
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_legacy_surface_mirror_lookup(
	const te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_legacy_surface_view *out_view)
{
	ptrdiff_t index;

	if (!out_view) return TE4_RENDERER_FALSE;
	index = te4_renderer_legacy_surface_find(mirror, owner_identity);
	if (index < 0) return TE4_RENDERER_FALSE;
	*out_view = mirror->records[index].texture;
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool
te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
	const te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	uint32_t logical_unit,
	te4_renderer_texture_dimension expected_dimension,
	te4_renderer_texture_binding *out_binding)
{
	te4_renderer_texture_binding binding;
	ptrdiff_t index;

	if (out_binding) memset(out_binding, 0, sizeof(*out_binding));
	if (!out_binding || logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		(expected_dimension != TE4_RENDERER_TEXTURE_2D &&
		 expected_dimension != TE4_RENDERER_TEXTURE_3D))
		return TE4_RENDERER_FALSE;
	index = te4_renderer_legacy_surface_find(mirror, owner_identity);
	if (index < 0 ||
		mirror->records[index].texture.dimension != expected_dimension)
		return TE4_RENDERER_FALSE;

	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = logical_unit;
	binding.view = mirror->records[index].texture.view;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.view.uv_bias[0] = 0.0f;
	binding.view.uv_bias[1] = 0.0f;
	binding.sampler = mirror->records[index].texture.sampler;
	if (!te4_renderer_texture_binding_validate(&binding))
		return TE4_RENDERER_FALSE;
	*out_binding = binding;
	return TE4_RENDERER_TRUE;
}

size_t te4_renderer_legacy_surface_mirror_count(
	const te4_renderer_legacy_surface_mirror *mirror)
{
	return mirror ? mirror->count : 0;
}
