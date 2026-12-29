#include "renderer/backend/sdl_gpu/sdl_gpu_backend.h"

#include <SDL3/SDL.h>
#include <SDL3/SDL_gpu.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/backend/sdl_gpu/sdl_gpu_builtin_shaders.h"
#include "renderer/backend/sdl_gpu/sdl_gpu_spirv.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

#define TE4_SDL_GPU_MAX_UNIFORM_BLOCK_BYTES 4096u
#define TE4_SDL_GPU_MAX_STAGE_SAMPLERS 16u
#define TE4_SDL_GPU_UPLOAD_CHUNK_BYTES (2u * 1024u * 1024u)
#define TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES (2u * 1024u * 1024u)
#define TE4_SDL_GPU_BUFFER_UPLOAD_ALIGN 16u
#define TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN 512u

typedef struct te4_sdl_gpu_texture {
	te4_renderer_handle handle;
	te4_renderer_texture_desc desc;
	SDL_GPUTexture *gpu_texture;
	SDL_GPUTextureFormat gpu_format;
} te4_sdl_gpu_texture;

typedef struct te4_sdl_gpu_render_target {
	te4_renderer_handle handle;
	te4_renderer_render_target_info info;
} te4_sdl_gpu_render_target;

typedef struct te4_sdl_gpu_pipeline {
	te4_renderer_handle handle;
	te4_renderer_pipeline_key key;
	SDL_GPUTextureFormat depth_format;
	SDL_GPUGraphicsPipeline *gpu_pipeline;
} te4_sdl_gpu_pipeline;

typedef struct te4_sdl_gpu_sampler_entry {
	te4_renderer_sampler_key key;
	SDL_GPUSampler *gpu_sampler;
} te4_sdl_gpu_sampler_entry;

typedef struct te4_sdl_gpu_shader_uniform {
	te4_renderer_shader_value_type type;
	uint32_t array_length;
	te4_renderer_shader_stage_mask stages;
	te4_renderer_bool has_vert_target;
	te4_renderer_shader_manifest_uniform_target_info vert_target;
	te4_renderer_bool has_frag_target;
	te4_renderer_shader_manifest_uniform_target_info frag_target;
} te4_sdl_gpu_shader_uniform;

typedef struct te4_sdl_gpu_shader_sampler_target {
	te4_renderer_shader_stage stage;
	te4_renderer_shader_value_type type;
	size_t symbol_index;
	uint32_t element_index;
	uint32_t resource_index;
} te4_sdl_gpu_shader_sampler_target;

typedef struct te4_sdl_gpu_shader_program {
	te4_renderer_handle handle;
	uint64_t artifact_identity;
	SDL_GPUShader *vert_shader;
	SDL_GPUShader *frag_shader;
	te4_sdl_gpu_shader_uniform *uniforms;
	size_t uniform_count;
	te4_sdl_gpu_shader_sampler_target *samplers;
	size_t sampler_count;
	uint32_t vert_num_samplers;
	uint32_t frag_num_samplers;
	uint32_t vert_ubo_size;
	uint32_t vert_ubo_push_size;
	uint32_t frag_ubo_size;
	uint32_t frag_ubo_push_size;
	te4_renderer_bool has_vert_mvp;
	uint32_t vert_mvp_offset;
	te4_renderer_bool has_frag_extent;
	uint32_t frag_extent_offset;
	te4_renderer_bool has_unsupported_vertex_inputs;
} te4_sdl_gpu_shader_program;

typedef struct te4_sdl_gpu_recorded_draw {
	te4_renderer_handle pipeline;
	te4_renderer_shader_draw_payload *shader_payload;
	te4_renderer_draw_state state;
	uint32_t first_vertex;
	uint32_t first_index;
	uint32_t index_count;
	uint32_t texture_binding_count;
	te4_renderer_texture_binding
		texture_bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
} te4_sdl_gpu_recorded_draw;

typedef struct te4_sdl_gpu_draw_uniforms {
	float mvp[16];
	float uv_xform[4]; /* xy = uv_scale, zw = uv_bias */
} te4_sdl_gpu_draw_uniforms;

typedef struct te4_sdl_gpu_state {
	SDL_Window *window;
	SDL_GPUDevice *device;
	te4_sdl_gpu_spirv_compiler *spirv_compiler;
	SDL_GPUShader *builtin_vert_2d;
	SDL_GPUShader *builtin_frag_vertex_color;
	SDL_GPUShader *builtin_frag_textured_color;

	SDL_GPUTexture *window_color_target;
	SDL_GPUTexture *window_presented_target;
	/* Until the next window write, both logical views use presented. */
	bool window_color_needs_presented_seed;
	SDL_GPUTexture *window_depth_target;
	te4_renderer_extent_2d window_target_extent;
	te4_renderer_target_signature window_target_signature;
	SDL_GPUTextureFormat window_depth_sdl_format;
	te4_renderer_extent_2d last_window_target_extent;
	uint64_t window_target_generation;

	SDL_GPUCommandBuffer *cmd;
	SDL_GPUFence *pending_fence;
	uint64_t pending_serial;
	uint64_t completed_serial;
	te4_renderer_bool fence_sync_failed;
	te4_renderer_error fence_sync_error;
	te4_renderer_backend_frame_desc active_frame;
	te4_renderer_bool in_frame;
	te4_renderer_bool in_pass;
	te4_renderer_bool executed_work;
	te4_renderer_pass_desc active_pass;

	/* Staging CPU arrays for the currently active render pass. */
	te4_renderer_vertex_2d *pass_vertices;
	size_t pass_vertices_count;
	size_t pass_vertices_capacity;
	uint16_t *pass_indices;
	size_t pass_indices_count;
	size_t pass_indices_capacity;
	te4_sdl_gpu_recorded_draw *pass_draws;
	size_t pass_draws_count;
	size_t pass_draws_capacity;
	uint8_t *uniform_scratch;
	size_t uniform_scratch_capacity;

	/* Reusable transient GPU buffers (linearly sub-allocated per frame). */
	SDL_GPUBuffer *vertex_buffer;
	uint32_t vertex_buffer_capacity;
	uint32_t vertex_buffer_offset;
	te4_renderer_bool vertex_buffer_needs_cycle;
	SDL_GPUBuffer *index_buffer;
	uint32_t index_buffer_capacity;
	uint32_t index_buffer_offset;
	te4_renderer_bool index_buffer_needs_cycle;
	SDL_GPUTransferBuffer *upload_transfer;
	uint32_t upload_transfer_capacity;
	uint32_t upload_transfer_offset;
	te4_renderer_bool upload_transfer_needs_cycle;
	SDL_GPUTransferBuffer *download_transfer;
	uint32_t download_transfer_capacity;

	/* Handle tables & caches. */
	te4_sdl_gpu_texture *textures;
	size_t texture_count;
	size_t texture_capacity;
	struct te4_sdl_gpu_index_entry {
		uint64_t key;
		size_t index; /* SIZE_MAX marks an empty slot. */
	} *texture_index;
	size_t texture_index_capacity;
	te4_sdl_gpu_render_target *render_targets;
	size_t render_target_count;
	size_t render_target_capacity;
	te4_sdl_gpu_shader_program *shader_programs;
	size_t shader_program_count;
	size_t shader_program_capacity;
	te4_sdl_gpu_pipeline *pipelines;
	size_t pipeline_count;
	size_t pipeline_capacity;
	struct te4_sdl_gpu_index_entry *pipeline_index;
	size_t pipeline_index_capacity;
	te4_sdl_gpu_sampler_entry *samplers;
	size_t sampler_count;
	size_t sampler_capacity;
	uint32_t max_texture_size;
} te4_sdl_gpu_state;

static void te4_sdl_gpu_copy_info(char *destination, const char *source)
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

static te4_renderer_bool te4_sdl_gpu_format_to_sdl(
	SDL_GPUDevice *device,
	te4_renderer_format format,
	SDL_GPUTextureType type,
	SDL_GPUTextureUsageFlags usage,
	SDL_GPUTextureFormat *out_format)
{
	SDL_GPUTextureFormat candidate = SDL_GPU_TEXTUREFORMAT_INVALID;

	if (!out_format) return TE4_RENDERER_FALSE;
	*out_format = SDL_GPU_TEXTUREFORMAT_INVALID;
	switch (format) {
	case TE4_RENDERER_FORMAT_RGBA8_UNORM:
		candidate = SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM;
		break;
	case TE4_RENDERER_FORMAT_BGRA8_UNORM:
		candidate = SDL_GPU_TEXTUREFORMAT_B8G8R8A8_UNORM;
		break;
	case TE4_RENDERER_FORMAT_DEPTH16_UNORM:
		candidate = SDL_GPU_TEXTUREFORMAT_D16_UNORM;
		break;
	case TE4_RENDERER_FORMAT_DEPTH24_UNORM:
		if (device && SDL_GPUTextureSupportsFormat(device,
				SDL_GPU_TEXTUREFORMAT_D24_UNORM, type, usage)) {
			candidate = SDL_GPU_TEXTUREFORMAT_D24_UNORM;
		} else if (device && SDL_GPUTextureSupportsFormat(device,
				SDL_GPU_TEXTUREFORMAT_D24_UNORM_S8_UINT, type, usage)) {
			candidate = SDL_GPU_TEXTUREFORMAT_D24_UNORM_S8_UINT;
		} else {
			candidate = SDL_GPU_TEXTUREFORMAT_D32_FLOAT;
		}
		break;
	case TE4_RENDERER_FORMAT_DEPTH32_FLOAT:
		candidate = SDL_GPU_TEXTUREFORMAT_D32_FLOAT;
		break;
	default:
		return TE4_RENDERER_FALSE;
	}
	if (device && !SDL_GPUTextureSupportsFormat(device, candidate, type, usage))
		return TE4_RENDERER_FALSE;
	*out_format = candidate;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_sdl_gpu_pixel_format_is_bgra(
	te4_renderer_pixel_format fmt)
{
	return fmt == TE4_RENDERER_PIXEL_BGRA8_UNORM ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_sdl_gpu_texture_format_is_bgra(
	te4_renderer_format fmt)
{
	return fmt == TE4_RENDERER_FORMAT_BGRA8_UNORM ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static void te4_sdl_gpu_copy_row_rgba(uint8_t *dst, const uint8_t *src,
	uint32_t width, te4_renderer_bool swizzle_rb)
{
	uint32_t x;

	if (!swizzle_rb) {
		memcpy(dst, src, (size_t)width * 4u);
		return;
	}
	for (x = 0; x < width; ++x) {
		dst[x * 4u + 0u] = src[x * 4u + 2u];
		dst[x * 4u + 1u] = src[x * 4u + 1u];
		dst[x * 4u + 2u] = src[x * 4u + 0u];
		dst[x * 4u + 3u] = src[x * 4u + 3u];
	}
}

static size_t te4_sdl_gpu_hash_u64(uint64_t x)
{
	x ^= x >> 30;
	x *= UINT64_C(0xbf58476d1ce4e5b9);
	x ^= x >> 27;
	x *= UINT64_C(0x94d049bb133111eb);
	x ^= x >> 31;
	return (size_t)x;
}

static void te4_sdl_gpu_index_set_raw(
	struct te4_sdl_gpu_index_entry *entries,
	size_t capacity,
	uint64_t key,
	size_t value)
{
	size_t mask = capacity - 1u;
	size_t pos = te4_sdl_gpu_hash_u64(key) & mask;

	while (entries[pos].index != SIZE_MAX && entries[pos].key != key)
		pos = (pos + 1u) & mask;
	entries[pos].key = key;
	entries[pos].index = value;
}

static bool te4_sdl_gpu_index_reserve(
	struct te4_sdl_gpu_index_entry **entries_ptr,
	size_t *capacity_ptr,
	size_t min_count)
{
	struct te4_sdl_gpu_index_entry *old_entries = *entries_ptr;
	size_t old_cap = *capacity_ptr;
	struct te4_sdl_gpu_index_entry *new_entries;
	size_t needed;
	size_t new_cap;
	size_t i;

	if (min_count > SIZE_MAX / 2u) return false;
	needed = min_count * 2u;
	if (old_cap >= needed && old_cap > 0u) return true;
	new_cap = old_cap == 0u ? 32u : old_cap;
	while (new_cap < needed) {
		if (new_cap > SIZE_MAX / 2u) return false;
		new_cap *= 2u;
	}
	if (new_cap > SIZE_MAX / sizeof(*new_entries)) return false;
	new_entries = (struct te4_sdl_gpu_index_entry *)malloc(
		new_cap * sizeof(*new_entries));
	if (!new_entries) return false;
	for (i = 0u; i < new_cap; ++i) {
		new_entries[i].key = 0u;
		new_entries[i].index = SIZE_MAX;
	}
	for (i = 0u; i < old_cap; ++i) {
		if (old_entries[i].index != SIZE_MAX) {
			te4_sdl_gpu_index_set_raw(new_entries, new_cap,
				old_entries[i].key, old_entries[i].index);
		}
	}
	free(old_entries);
	*entries_ptr = new_entries;
	*capacity_ptr = new_cap;
	return true;
}

static size_t te4_sdl_gpu_index_find(
	const struct te4_sdl_gpu_index_entry *entries,
	size_t capacity,
	uint64_t key)
{
	size_t mask;
	size_t pos;

	if (!entries || capacity == 0u) return SIZE_MAX;
	mask = capacity - 1u;
	pos = te4_sdl_gpu_hash_u64(key) & mask;
	while (entries[pos].index != SIZE_MAX) {
		if (entries[pos].key == key) return entries[pos].index;
		pos = (pos + 1u) & mask;
	}
	return SIZE_MAX;
}

static void te4_sdl_gpu_index_erase(
	struct te4_sdl_gpu_index_entry *entries,
	size_t capacity,
	uint64_t key)
{
	size_t mask;
	size_t pos;
	size_t hole;
	size_t cur;

	if (!entries || capacity == 0u) return;
	mask = capacity - 1u;
	pos = te4_sdl_gpu_hash_u64(key) & mask;
	while (entries[pos].index != SIZE_MAX) {
		if (entries[pos].key == key) break;
		pos = (pos + 1u) & mask;
	}
	if (entries[pos].index == SIZE_MAX) return;
	hole = pos;
	cur = (hole + 1u) & mask;
	while (entries[cur].index != SIZE_MAX) {
		size_t home = te4_sdl_gpu_hash_u64(entries[cur].key) & mask;
		if (((hole - home) & mask) < ((cur - home) & mask)) {
			entries[hole] = entries[cur];
			hole = cur;
		}
		cur = (cur + 1u) & mask;
	}
	entries[hole].key = 0u;
	entries[hole].index = SIZE_MAX;
}

static te4_sdl_gpu_texture *te4_sdl_gpu_find_texture(
	te4_sdl_gpu_state *state, te4_renderer_handle handle)
{
	size_t i = te4_sdl_gpu_index_find(state->texture_index,
		state->texture_index_capacity, (uint64_t)handle.opaque);

	return (i < state->texture_count) ? &state->textures[i] : NULL;
}

static te4_sdl_gpu_render_target *te4_sdl_gpu_find_render_target(
	te4_sdl_gpu_state *state, te4_renderer_handle handle)
{
	size_t i;

	for (i = 0; i < state->render_target_count; ++i) {
		if (state->render_targets[i].handle.opaque == handle.opaque)
			return &state->render_targets[i];
	}
	return NULL;
}

static te4_sdl_gpu_pipeline *te4_sdl_gpu_find_pipeline(
	te4_sdl_gpu_state *state, te4_renderer_handle handle)
{
	size_t i = te4_sdl_gpu_index_find(state->pipeline_index,
		state->pipeline_index_capacity, (uint64_t)handle.opaque);

	return (i < state->pipeline_count) ? &state->pipelines[i] : NULL;
}

static te4_sdl_gpu_shader_program *te4_sdl_gpu_find_shader_program(
	te4_sdl_gpu_state *state, te4_renderer_handle handle)
{
	size_t i;

	for (i = 0; i < state->shader_program_count; ++i) {
		if (state->shader_programs[i].handle.opaque == handle.opaque)
			return &state->shader_programs[i];
	}
	return NULL;
}

static void te4_sdl_gpu_release_shader_program_fields(
	SDL_GPUDevice *device, te4_sdl_gpu_shader_program *program)
{
	if (!program) return;
	if (device) {
		if (program->vert_shader)
			SDL_ReleaseGPUShader(device, program->vert_shader);
		if (program->frag_shader)
			SDL_ReleaseGPUShader(device, program->frag_shader);
	}
	free(program->uniforms);
	free(program->samplers);
	memset(program, 0, sizeof(*program));
}

static void te4_sdl_gpu_clear_pass_staging(te4_sdl_gpu_state *state)
{
	size_t i;

	if (!state) return;
	for (i = 0; i < state->pass_draws_count; ++i) {
		if (state->pass_draws[i].shader_payload) {
			te4_renderer_shader_draw_payload_release(
				state->pass_draws[i].shader_payload);
			state->pass_draws[i].shader_payload = NULL;
		}
	}
	state->pass_vertices_count = 0;
	state->pass_indices_count = 0;
	state->pass_draws_count = 0;
}

static te4_renderer_bool te4_sdl_gpu_ensure_capacity(
	void **buffer, size_t *capacity, size_t needed, size_t elem_size)
{
	size_t next_cap;
	void *resized;

	if (needed <= *capacity) return TE4_RENDERER_TRUE;
	next_cap = *capacity ? *capacity : 16u;
	while (next_cap < needed) {
		if (next_cap > SIZE_MAX / 2u) return TE4_RENDERER_FALSE;
		next_cap *= 2u;
	}
	if (next_cap > SIZE_MAX / elem_size) return TE4_RENDERER_FALSE;
	resized = realloc(*buffer, next_cap * elem_size);
	if (!resized) return TE4_RENDERER_FALSE;
	*buffer = resized;
	*capacity = next_cap;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_sdl_gpu_align_u32(
	uint32_t value,
	uint32_t alignment,
	uint32_t *out_aligned)
{
	uint32_t rem;

	if (alignment <= 1u) {
		*out_aligned = value;
		return TE4_RENDERER_TRUE;
	}
	rem = value % alignment;
	if (rem == 0u) {
		*out_aligned = value;
		return TE4_RENDERER_TRUE;
	}
	if (value > UINT32_MAX - (alignment - rem)) return TE4_RENDERER_FALSE;
	*out_aligned = value + (alignment - rem);
	return TE4_RENDERER_TRUE;
}

static void te4_sdl_gpu_reset_transient_arenas(te4_sdl_gpu_state *state)
{
	if (!state) return;
	state->vertex_buffer_offset = 0u;
	state->vertex_buffer_needs_cycle =
		state->vertex_buffer ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
	state->index_buffer_offset = 0u;
	state->index_buffer_needs_cycle =
		state->index_buffer ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
	state->upload_transfer_offset = 0u;
	state->upload_transfer_needs_cycle =
		state->upload_transfer ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_sdl_gpu_acquire_upload_slice(
	te4_sdl_gpu_state *state,
	uint32_t size,
	uint32_t alignment,
	SDL_GPUTransferBuffer **out_tb,
	uint32_t *out_offset,
	te4_renderer_bool *out_release_after,
	uint8_t **out_mapped,
	te4_renderer_error *error)
{
	SDL_GPUTransferBuffer *tb = NULL;
	uint32_t offset = 0u;
	te4_renderer_bool owned = TE4_RENDERER_FALSE;
	bool cycle = false;
	uint8_t *base;

	if (size > TE4_SDL_GPU_UPLOAD_CHUNK_BYTES) {
		SDL_GPUTransferBufferCreateInfo info;

		memset(&info, 0, sizeof(info));
		info.usage = SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD;
		info.size = size;
		tb = SDL_CreateGPUTransferBuffer(state->device, &info);
		if (!tb) {
			te4_renderer_error_set(error, SDL_GetError());
			return TE4_RENDERER_FALSE;
		}
		owned = TE4_RENDERER_TRUE;
	} else {
		if (!state->upload_transfer ||
			!te4_sdl_gpu_align_u32(
				state->upload_transfer_offset, alignment, &offset) ||
			size > state->upload_transfer_capacity ||
			offset > state->upload_transfer_capacity - size) {
			SDL_GPUTransferBufferCreateInfo info;
			SDL_GPUTransferBuffer *created;

			memset(&info, 0, sizeof(info));
			info.usage = SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD;
			info.size = TE4_SDL_GPU_UPLOAD_CHUNK_BYTES;
			created = SDL_CreateGPUTransferBuffer(state->device, &info);
			if (!created) {
				te4_renderer_error_set(error, SDL_GetError());
				return TE4_RENDERER_FALSE;
			}
			if (state->upload_transfer) {
				SDL_ReleaseGPUTransferBuffer(
					state->device, state->upload_transfer);
			}
			state->upload_transfer = created;
			state->upload_transfer_capacity = TE4_SDL_GPU_UPLOAD_CHUNK_BYTES;
			state->upload_transfer_offset = 0u;
			state->upload_transfer_needs_cycle = TE4_RENDERER_FALSE;
			offset = 0u;
		}
		tb = state->upload_transfer;
		cycle = (state->upload_transfer_needs_cycle != TE4_RENDERER_FALSE);
	}

	base = (uint8_t *)SDL_MapGPUTransferBuffer(state->device, tb, cycle);
	if (!base) {
		te4_renderer_error_set(error, SDL_GetError());
		if (owned) SDL_ReleaseGPUTransferBuffer(state->device, tb);
		return TE4_RENDERER_FALSE;
	}

	if (!owned) {
		state->upload_transfer_offset = offset + size;
		state->upload_transfer_needs_cycle = TE4_RENDERER_FALSE;
	}
	*out_tb = tb;
	*out_offset = offset;
	*out_release_after = owned;
	*out_mapped = base + offset;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_sdl_gpu_acquire_geometry_slice(
	SDL_GPUDevice *device,
	SDL_GPUBuffer **arena,
	uint32_t *capacity,
	uint32_t *cursor,
	te4_renderer_bool *needs_cycle,
	uint32_t size,
	SDL_GPUBufferUsageFlags usage,
	SDL_GPUBuffer **out_buf,
	uint32_t *out_offset,
	bool *out_cycle,
	te4_renderer_bool *out_release_after,
	te4_renderer_error *error)
{
	if (size > TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES) {
		SDL_GPUBufferCreateInfo info;
		SDL_GPUBuffer *created;

		memset(&info, 0, sizeof(info));
		info.usage = usage;
		info.size = size;
		created = SDL_CreateGPUBuffer(device, &info);
		if (!created) {
			te4_renderer_error_set(error, SDL_GetError());
			return TE4_RENDERER_FALSE;
		}
		*out_buf = created;
		*out_offset = 0u;
		*out_cycle = false;
		*out_release_after = TE4_RENDERER_TRUE;
		return TE4_RENDERER_TRUE;
	}

	uint32_t offset = 0u;
	if (!*arena ||
		!te4_sdl_gpu_align_u32(
			*cursor, TE4_SDL_GPU_BUFFER_UPLOAD_ALIGN, &offset) ||
		size > *capacity ||
		offset > *capacity - size) {
		SDL_GPUBufferCreateInfo info;
		SDL_GPUBuffer *created;

		memset(&info, 0, sizeof(info));
		info.usage = usage;
		info.size = TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES;
		created = SDL_CreateGPUBuffer(device, &info);
		if (!created) {
			te4_renderer_error_set(error, SDL_GetError());
			return TE4_RENDERER_FALSE;
		}
		if (*arena) SDL_ReleaseGPUBuffer(device, *arena);
		*arena = created;
		*capacity = TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES;
		*cursor = 0u;
		*needs_cycle = TE4_RENDERER_FALSE;
		offset = 0u;
	}

	*out_buf = *arena;
	*out_offset = offset;
	*out_cycle = (*needs_cycle != TE4_RENDERER_FALSE);
	*out_release_after = TE4_RENDERER_FALSE;
	*cursor = offset + size;
	*needs_cycle = TE4_RENDERER_FALSE;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_sdl_gpu_ensure_transfer_buffer(
	SDL_GPUDevice *device,
	SDL_GPUTransferBuffer **buffer,
	uint32_t *capacity,
	uint32_t needed,
	SDL_GPUTransferBufferUsage usage,
	te4_renderer_error *error)
{
	uint32_t next_cap;
	SDL_GPUTransferBufferCreateInfo info;
	SDL_GPUTransferBuffer *created;

	if (needed <= *capacity && *buffer) return TE4_RENDERER_TRUE;
	next_cap = *capacity ? *capacity : 16384u;
	while (next_cap < needed) {
		if (next_cap > UINT32_MAX / 2u) {
			next_cap = needed;
			break;
		}
		next_cap *= 2u;
	}
	memset(&info, 0, sizeof(info));
	info.usage = usage;
	info.size = next_cap;
	created = SDL_CreateGPUTransferBuffer(device, &info);
	if (!created) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_FALSE;
	}
	if (*buffer) SDL_ReleaseGPUTransferBuffer(device, *buffer);
	*buffer = created;
	*capacity = next_cap;
	return TE4_RENDERER_TRUE;
}

#define TE4_SDL_GPU_MAX_PASS_UPLOAD_BYTES (256u * 1024u * 1024u)

static te4_renderer_bool te4_sdl_gpu_checked_pass_upload_layout(
	size_t vertex_count,
	size_t index_count,
	uint32_t *out_vb_bytes,
	uint32_t *out_ib_bytes,
	uint32_t *out_ib_offset,
	uint32_t *out_total_bytes)
{
	size_t vb_bytes;
	size_t ib_bytes;
	size_t ib_offset;
	size_t total_bytes;

	if (vertex_count > (size_t)INT32_MAX || index_count > (size_t)UINT32_MAX)
		return TE4_RENDERER_FALSE;
	if (vertex_count > SIZE_MAX / sizeof(te4_renderer_vertex_2d))
		return TE4_RENDERER_FALSE;
	if (index_count > SIZE_MAX / sizeof(uint16_t))
		return TE4_RENDERER_FALSE;
	vb_bytes = vertex_count * sizeof(te4_renderer_vertex_2d);
	ib_bytes = index_count * sizeof(uint16_t);
	if (vb_bytes > SIZE_MAX - 3u)
		return TE4_RENDERER_FALSE;
	ib_offset = (vb_bytes + 3u) & ~(size_t)3u;
	if (ib_offset > SIZE_MAX - ib_bytes)
		return TE4_RENDERER_FALSE;
	total_bytes = ib_offset + ib_bytes;
	if (total_bytes > (size_t)TE4_SDL_GPU_MAX_PASS_UPLOAD_BYTES ||
		total_bytes > (size_t)UINT32_MAX)
		return TE4_RENDERER_FALSE;
	if (out_vb_bytes) *out_vb_bytes = (uint32_t)vb_bytes;
	if (out_ib_bytes) *out_ib_bytes = (uint32_t)ib_bytes;
	if (out_ib_offset) *out_ib_offset = (uint32_t)ib_offset;
	if (out_total_bytes) *out_total_bytes = (uint32_t)total_bytes;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_status te4_sdl_gpu_check_fence_sync_failed(
	const te4_sdl_gpu_state *state,
	te4_renderer_error *error)
{
	if (!state || !state->fence_sync_failed) return TE4_RENDERER_OK;
	te4_renderer_error_set(error,
		state->fence_sync_error.message[0] ?
			state->fence_sync_error.message :
			"SDL_GPU pending fence synchronization failed");
	return TE4_RENDERER_BACKEND_FAILURE;
}

static te4_renderer_status te4_sdl_gpu_wait_pending_fence(
	te4_sdl_gpu_state *state,
	te4_renderer_error *error)
{
	const char *sdl_err;

	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!state || !state->device || !state->pending_fence)
		return TE4_RENDERER_OK;
	if (!SDL_WaitForGPUFences(state->device, true, &state->pending_fence, 1)) {
		/* Do NOT advance completed_serial or release the fence on wait failure;
		 * keep pending_fence for teardown so Core cannot reclaim live work, and
		 * latch the failure so status-returning entry points propagate it even
		 * when first observed inside completed_serial(). */
		sdl_err = SDL_GetError();
		state->fence_sync_failed = TE4_RENDERER_TRUE;
		te4_renderer_error_set(&state->fence_sync_error,
			(sdl_err && sdl_err[0]) ? sdl_err :
				"SDL_GPU pending fence wait failed");
		te4_renderer_error_set(error, state->fence_sync_error.message);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	SDL_ReleaseGPUFence(state->device, state->pending_fence);
	state->pending_fence = NULL;
	if (state->pending_serial > state->completed_serial)
		state->completed_serial = state->pending_serial;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_poll_fence_nonblocking(
	te4_sdl_gpu_state *state,
	te4_renderer_error *error)
{
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!state || !state->device || !state->pending_fence)
		return TE4_RENDERER_OK;
	if (SDL_QueryGPUFence(state->device, state->pending_fence)) {
		/* SDL3's Vulkan SDL_QueryGPUFence checks fence status without
		 * retiring finished command buffers / releasing internal buffer refs,
		 * so a frame-limited loop that never calls SDL_WaitForGPUFences leaks
		 * cycled buffer slots every frame. Because the fence is already
		 * signaled, waiting on it does not block while flushing retirement. */
		return te4_sdl_gpu_wait_pending_fence(state, error);
	}
	return TE4_RENDERER_OK;
}

static void te4_sdl_gpu_release_window_targets(te4_sdl_gpu_state *state)
{
	if (!state || !state->device) return;
	if (state->window_color_target) {
		SDL_ReleaseGPUTexture(state->device, state->window_color_target);
		state->window_color_target = NULL;
	}
	if (state->window_presented_target) {
		SDL_ReleaseGPUTexture(state->device, state->window_presented_target);
		state->window_presented_target = NULL;
	}
	if (state->window_depth_target) {
		SDL_ReleaseGPUTexture(state->device, state->window_depth_target);
		state->window_depth_target = NULL;
	}
	state->window_target_extent.width = 0;
	state->window_target_extent.height = 0;
}

static te4_renderer_status te4_sdl_gpu_ensure_window_targets(
	te4_sdl_gpu_state *state,
	uint32_t width,
	uint32_t height,
	te4_renderer_error *error)
{
	SDL_GPUTextureCreateInfo color_info;
	SDL_GPUTextureCreateInfo depth_info;
	SDL_GPUTexture *color = NULL;
	SDL_GPUTexture *presented = NULL;
	SDL_GPUTexture *depth = NULL;
	SDL_GPUCommandBuffer *init_cmd;

	if (state->window_color_target &&
		state->window_target_extent.width == width &&
		state->window_target_extent.height == height) {
		return TE4_RENDERER_OK;
	}
	memset(&color_info, 0, sizeof(color_info));
	color_info.type = SDL_GPU_TEXTURETYPE_2D;
	color_info.format = SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM;
	color_info.usage = SDL_GPU_TEXTUREUSAGE_COLOR_TARGET |
		SDL_GPU_TEXTUREUSAGE_SAMPLER;
	color_info.width = width;
	color_info.height = height;
	color_info.layer_count_or_depth = 1;
	color_info.num_levels = 1;
	color_info.sample_count = SDL_GPU_SAMPLECOUNT_1;
	color = SDL_CreateGPUTexture(state->device, &color_info);
	if (!color) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	presented = SDL_CreateGPUTexture(state->device, &color_info);
	if (!presented) {
		SDL_ReleaseGPUTexture(state->device, color);
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (state->window_target_signature.has_depth) {
		memset(&depth_info, 0, sizeof(depth_info));
		depth_info.type = SDL_GPU_TEXTURETYPE_2D;
		depth_info.format = state->window_depth_sdl_format;
		depth_info.usage = SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET;
		depth_info.width = width;
		depth_info.height = height;
		depth_info.layer_count_or_depth = 1;
		depth_info.num_levels = 1;
		depth_info.sample_count = SDL_GPU_SAMPLECOUNT_1;
		depth = SDL_CreateGPUTexture(state->device, &depth_info);
		if (!depth) {
			SDL_ReleaseGPUTexture(state->device, presented);
			SDL_ReleaseGPUTexture(state->device, color);
			te4_renderer_error_set(error, SDL_GetError());
			return TE4_RENDERER_BACKEND_FAILURE;
		}
	}

	/* Initialize freshly allocated window targets to deterministic black so an
	 * immediate LOAD pass or PRESENTED readback never reads undefined contents.
	 * Keep initialization transactional: only install targets after submit succeeds. */
	init_cmd = SDL_AcquireGPUCommandBuffer(state->device);
	if (!init_cmd) {
		te4_renderer_error_set(error, SDL_GetError());
		if (depth) SDL_ReleaseGPUTexture(state->device, depth);
		SDL_ReleaseGPUTexture(state->device, presented);
		SDL_ReleaseGPUTexture(state->device, color);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	{
		SDL_GPUColorTargetInfo cinfo;
		SDL_GPUDepthStencilTargetInfo dinfo;
		SDL_GPURenderPass *rp;

		memset(&cinfo, 0, sizeof(cinfo));
		cinfo.texture = color;
		cinfo.load_op = SDL_GPU_LOADOP_CLEAR;
		cinfo.store_op = SDL_GPU_STOREOP_STORE;
		memset(&dinfo, 0, sizeof(dinfo));
		if (depth) {
			dinfo.texture = depth;
			dinfo.load_op = SDL_GPU_LOADOP_CLEAR;
			dinfo.store_op = SDL_GPU_STOREOP_STORE;
			dinfo.stencil_load_op = SDL_GPU_LOADOP_DONT_CARE;
			dinfo.stencil_store_op = SDL_GPU_STOREOP_DONT_CARE;
			dinfo.clear_depth = 1.0f;
		}
		rp = SDL_BeginGPURenderPass(init_cmd, &cinfo, 1,
			depth ? &dinfo : NULL);
		if (!rp) {
			te4_renderer_error_set(error, SDL_GetError());
			SDL_CancelGPUCommandBuffer(init_cmd);
			if (depth) SDL_ReleaseGPUTexture(state->device, depth);
			SDL_ReleaseGPUTexture(state->device, presented);
			SDL_ReleaseGPUTexture(state->device, color);
			return TE4_RENDERER_BACKEND_FAILURE;
		}
		SDL_EndGPURenderPass(rp);

		cinfo.texture = presented;
		rp = SDL_BeginGPURenderPass(init_cmd, &cinfo, 1, NULL);
		if (!rp) {
			te4_renderer_error_set(error, SDL_GetError());
			SDL_CancelGPUCommandBuffer(init_cmd);
			if (depth) SDL_ReleaseGPUTexture(state->device, depth);
			SDL_ReleaseGPUTexture(state->device, presented);
			SDL_ReleaseGPUTexture(state->device, color);
			return TE4_RENDERER_BACKEND_FAILURE;
		}
		SDL_EndGPURenderPass(rp);

		if (!SDL_SubmitGPUCommandBuffer(init_cmd)) {
			te4_renderer_error_set(error, SDL_GetError());
			if (depth) SDL_ReleaseGPUTexture(state->device, depth);
			SDL_ReleaseGPUTexture(state->device, presented);
			SDL_ReleaseGPUTexture(state->device, color);
			return TE4_RENDERER_BACKEND_FAILURE;
		}
	}

	te4_sdl_gpu_release_window_targets(state);
	state->window_color_needs_presented_seed = false;
	state->window_color_target = color;
	state->window_presented_target = presented;
	state->window_depth_target = depth;
	state->window_target_extent.width = width;
	state->window_target_extent.height = height;
	return TE4_RENDERER_OK;
}

static SDL_GPUShader *te4_sdl_gpu_create_spv_shader(
	SDL_GPUDevice *device,
	const uint32_t *words,
	size_t byte_size,
	SDL_GPUShaderStage stage,
	uint32_t num_samplers,
	uint32_t num_uniform_buffers,
	te4_renderer_error *error)
{
	SDL_GPUShaderCreateInfo info;
	SDL_GPUShader *shader;

	memset(&info, 0, sizeof(info));
	info.code = (const Uint8 *)words;
	info.code_size = byte_size;
	info.entrypoint = "main";
	info.format = SDL_GPU_SHADERFORMAT_SPIRV;
	info.stage = stage;
	info.num_samplers = num_samplers;
	info.num_uniform_buffers = num_uniform_buffers;
	shader = SDL_CreateGPUShader(device, &info);
	if (!shader) te4_renderer_error_set(error, SDL_GetError());
	return shader;
}

static SDL_GPUSampler *te4_sdl_gpu_get_sampler(
	te4_sdl_gpu_state *state,
	const te4_renderer_sampler_key *key,
	te4_renderer_error *error)
{
	size_t i;
	SDL_GPUSamplerCreateInfo info;
	SDL_GPUSampler *sampler;

	for (i = 0; i < state->sampler_count; ++i) {
		if (memcmp(&state->samplers[i].key, key, sizeof(*key)) == 0)
			return state->samplers[i].gpu_sampler;
	}
	memset(&info, 0, sizeof(info));
	info.min_filter = key->min_filter == TE4_RENDERER_FILTER_NEAREST ?
		SDL_GPU_FILTER_NEAREST : SDL_GPU_FILTER_LINEAR;
	info.mag_filter = key->mag_filter == TE4_RENDERER_FILTER_NEAREST ?
		SDL_GPU_FILTER_NEAREST : SDL_GPU_FILTER_LINEAR;
	info.mipmap_mode = SDL_GPU_SAMPLERMIPMAPMODE_NEAREST;
	info.address_mode_u = key->address_u == TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE ?
		SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE :
		SDL_GPU_SAMPLERADDRESSMODE_REPEAT;
	info.address_mode_v = key->address_v == TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE ?
		SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE :
		SDL_GPU_SAMPLERADDRESSMODE_REPEAT;
	info.address_mode_w = key->address_w == TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE ?
		SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE :
		SDL_GPU_SAMPLERADDRESSMODE_REPEAT;
	sampler = SDL_CreateGPUSampler(state->device, &info);
	if (!sampler) {
		te4_renderer_error_set(error, SDL_GetError());
		return NULL;
	}
	if (!te4_sdl_gpu_ensure_capacity((void **)&state->samplers,
			&state->sampler_capacity, state->sampler_count + 1u,
			sizeof(*state->samplers))) {
		SDL_ReleaseGPUSampler(state->device, sampler);
		te4_renderer_error_set(error, "out of memory caching SDL_GPU sampler");
		return NULL;
	}
	state->samplers[state->sampler_count].key = *key;
	state->samplers[state->sampler_count].gpu_sampler = sampler;
	++state->sampler_count;
	return sampler;
}

static void te4_sdl_gpu_destroy(void *backend_state)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	size_t i;

	if (!state) return;
	te4_sdl_gpu_clear_pass_staging(state);
	if (state->cmd) {
		SDL_CancelGPUCommandBuffer(state->cmd);
		state->cmd = NULL;
	}
	if (state->device) {
		if (state->pending_fence) {
			(void)SDL_WaitForGPUFences(state->device, true, &state->pending_fence, 1);
			SDL_ReleaseGPUFence(state->device, state->pending_fence);
			state->pending_fence = NULL;
		}
		SDL_WaitForGPUIdle(state->device);
		for (i = 0; i < state->pipeline_count; ++i) {
			if (state->pipelines[i].gpu_pipeline)
				SDL_ReleaseGPUGraphicsPipeline(state->device,
					state->pipelines[i].gpu_pipeline);
		}
		for (i = 0; i < state->shader_program_count; ++i) {
			te4_sdl_gpu_release_shader_program_fields(state->device,
				&state->shader_programs[i]);
		}
		for (i = 0; i < state->texture_count; ++i) {
			if (state->textures[i].gpu_texture)
				SDL_ReleaseGPUTexture(state->device,
					state->textures[i].gpu_texture);
		}
		for (i = 0; i < state->sampler_count; ++i) {
			if (state->samplers[i].gpu_sampler)
				SDL_ReleaseGPUSampler(state->device,
					state->samplers[i].gpu_sampler);
		}
		if (state->vertex_buffer)
			SDL_ReleaseGPUBuffer(state->device, state->vertex_buffer);
		if (state->index_buffer)
			SDL_ReleaseGPUBuffer(state->device, state->index_buffer);
		if (state->upload_transfer)
			SDL_ReleaseGPUTransferBuffer(state->device, state->upload_transfer);
		if (state->download_transfer)
			SDL_ReleaseGPUTransferBuffer(state->device,
				state->download_transfer);
		te4_sdl_gpu_release_window_targets(state);
		if (state->builtin_vert_2d)
			SDL_ReleaseGPUShader(state->device, state->builtin_vert_2d);
		if (state->builtin_frag_vertex_color)
			SDL_ReleaseGPUShader(state->device,
				state->builtin_frag_vertex_color);
		if (state->builtin_frag_textured_color)
			SDL_ReleaseGPUShader(state->device,
				state->builtin_frag_textured_color);
		if (state->window)
			SDL_ReleaseWindowFromGPUDevice(state->device, state->window);
		SDL_DestroyGPUDevice(state->device);
	}
	te4_sdl_gpu_spirv_compiler_destroy(state->spirv_compiler);
	free(state->pass_vertices);
	free(state->pass_indices);
	free(state->pass_draws);
	free(state->uniform_scratch);
	free(state->texture_index);
	free(state->textures);
	free(state->render_targets);
	free(state->shader_programs);
	free(state->pipeline_index);
	free(state->pipelines);
	free(state->samplers);
	free(state);
}

static te4_renderer_status te4_sdl_gpu_create(
	const te4_renderer_context_desc *desc,
	void *user_data,
	void **out_backend_state,
	te4_renderer_error *error)
{
	SDL_Window *window = (SDL_Window *)user_data;
	te4_sdl_gpu_state *state;
	const char *debug_env;
	bool debug_mode = false;

	(void)desc;
	if (out_backend_state) *out_backend_state = NULL;
	if (!window || !out_backend_state) {
		te4_renderer_error_set(error,
			"SDL_GPU backend requires a valid SDL_Window");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	state = (te4_sdl_gpu_state *)calloc(1, sizeof(*state));
	if (!state) {
		te4_renderer_error_set(error, "out of memory creating SDL_GPU state");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	state->window = window;

	debug_env = SDL_getenv("TE4_RENDERER_SDL_GPU_DEBUG");
	if (debug_env && debug_env[0] != '\0' && strcmp(debug_env, "0") != 0)
		debug_mode = true;
#ifdef _DEBUG
	if (!debug_env) debug_mode = true;
#endif

	int chosen_present_mode = -1;

	{
		/* Opt out of optional Vulkan 1.0 device features the 2D renderer never
		 * uses so mobile GPUs (e.g. ARM Mali / PowerVR / older Adreno lacking
		 * depthClamp/clipDistance/independentBlend/sampleRateShading/imageCubeArray)
		 * are accepted by SDL_CreateGPUDeviceWithProperties(). */
		SDL_PropertiesID props = SDL_CreateProperties();
		if (!props ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_SHADERS_SPIRV_BOOLEAN, true) ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_DEBUGMODE_BOOLEAN, debug_mode) ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_FEATURE_ANISOTROPY_BOOLEAN, false) ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_FEATURE_DEPTH_CLAMPING_BOOLEAN, false) ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_FEATURE_CLIP_DISTANCE_BOOLEAN, false) ||
			!SDL_SetBooleanProperty(props,
				SDL_PROP_GPU_DEVICE_CREATE_FEATURE_INDIRECT_DRAW_FIRST_INSTANCE_BOOLEAN,
				false) ||
			!SDL_SetBooleanProperty(props,
				"te4.gpu.device.create.feature.independent_blend", false) ||
			!SDL_SetBooleanProperty(props,
				"te4.gpu.device.create.feature.sample_rate_shading", false) ||
			!SDL_SetBooleanProperty(props,
				"te4.gpu.device.create.feature.image_cube_array", false)) {
			te4_renderer_error_set(error, SDL_GetError());
			if (props) SDL_DestroyProperties(props);
			free(state);
			return TE4_RENDERER_BACKEND_FAILURE;
		}
		state->device = SDL_CreateGPUDeviceWithProperties(props);
		if (!state->device) {
			te4_renderer_error_set(error, SDL_GetError());
			SDL_DestroyProperties(props);
			free(state);
			return TE4_RENDERER_BACKEND_FAILURE;
		}
		SDL_DestroyProperties(props);
	}
	if (!SDL_ClaimWindowForGPUDevice(state->device, window)) {
		te4_renderer_error_set(error, SDL_GetError());
		SDL_DestroyGPUDevice(state->device);
		free(state);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (SDL_WindowSupportsGPUSwapchainComposition(state->device, window,
			SDL_GPU_SWAPCHAINCOMPOSITION_SDR)) {
		SDL_GPUPresentMode present_mode = SDL_GPU_PRESENTMODE_VSYNC;
#ifndef __ANDROID__
		if (SDL_WindowSupportsGPUPresentMode(state->device, window,
				SDL_GPU_PRESENTMODE_MAILBOX)) {
			present_mode = SDL_GPU_PRESENTMODE_MAILBOX;
		} else if (SDL_WindowSupportsGPUPresentMode(state->device, window,
				SDL_GPU_PRESENTMODE_IMMEDIATE)) {
			present_mode = SDL_GPU_PRESENTMODE_IMMEDIATE;
		}
#endif
		if (!SDL_SetGPUSwapchainParameters(state->device, window,
				SDL_GPU_SWAPCHAINCOMPOSITION_SDR, present_mode)) {
			fprintf(stderr,
				"[RENDERER] SDL_GPU: SDL_SetGPUSwapchainParameters(mode=%d) "
				"failed: %s\n", (int)present_mode, SDL_GetError());
			if (present_mode != SDL_GPU_PRESENTMODE_VSYNC) {
				if (!SDL_SetGPUSwapchainParameters(state->device, window,
						SDL_GPU_SWAPCHAINCOMPOSITION_SDR,
						SDL_GPU_PRESENTMODE_VSYNC)) {
					fprintf(stderr,
						"[RENDERER] SDL_GPU: fallback VSYNC swapchain parameters "
						"failed: %s\n", SDL_GetError());
				} else {
					chosen_present_mode = (int)SDL_GPU_PRESENTMODE_VSYNC;
				}
			}
		} else {
			chosen_present_mode = (int)present_mode;
		}
	}

	state->window_target_signature.color_format =
		TE4_RENDERER_FORMAT_RGBA8_UNORM;
	state->window_target_signature.sample_count = 1u;
	if (SDL_GPUTextureSupportsFormat(state->device,
			SDL_GPU_TEXTUREFORMAT_D32_FLOAT, SDL_GPU_TEXTURETYPE_2D,
			SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET)) {
		state->window_target_signature.has_depth = TE4_RENDERER_TRUE;
		state->window_target_signature.depth_format =
			TE4_RENDERER_FORMAT_DEPTH32_FLOAT;
		state->window_depth_sdl_format = SDL_GPU_TEXTUREFORMAT_D32_FLOAT;
	} else if (SDL_GPUTextureSupportsFormat(state->device,
			SDL_GPU_TEXTUREFORMAT_D24_UNORM, SDL_GPU_TEXTURETYPE_2D,
			SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET)) {
		state->window_target_signature.has_depth = TE4_RENDERER_TRUE;
		state->window_target_signature.depth_format =
			TE4_RENDERER_FORMAT_DEPTH24_UNORM;
		state->window_depth_sdl_format = SDL_GPU_TEXTUREFORMAT_D24_UNORM;
	} else if (SDL_GPUTextureSupportsFormat(state->device,
			SDL_GPU_TEXTUREFORMAT_D16_UNORM, SDL_GPU_TEXTURETYPE_2D,
			SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET)) {
		state->window_target_signature.has_depth = TE4_RENDERER_TRUE;
		state->window_target_signature.depth_format =
			TE4_RENDERER_FORMAT_DEPTH16_UNORM;
		state->window_depth_sdl_format = SDL_GPU_TEXTUREFORMAT_D16_UNORM;
	}

	state->builtin_vert_2d = te4_sdl_gpu_create_spv_shader(
		state->device, te4_sdl_gpu_builtin_2d_vert_spv,
		sizeof(te4_sdl_gpu_builtin_2d_vert_spv),
		SDL_GPU_SHADERSTAGE_VERTEX, 0u, 1u, error);
	state->builtin_frag_vertex_color = state->builtin_vert_2d ?
		te4_sdl_gpu_create_spv_shader(
			state->device, te4_sdl_gpu_builtin_vertex_color_frag_spv,
			sizeof(te4_sdl_gpu_builtin_vertex_color_frag_spv),
			SDL_GPU_SHADERSTAGE_FRAGMENT, 0u, 0u, error) : NULL;
	state->builtin_frag_textured_color = state->builtin_frag_vertex_color ?
		te4_sdl_gpu_create_spv_shader(
			state->device, te4_sdl_gpu_builtin_textured_color_frag_spv,
			sizeof(te4_sdl_gpu_builtin_textured_color_frag_spv),
			SDL_GPU_SHADERSTAGE_FRAGMENT, 1u, 0u, error) : NULL;
	if (!state->builtin_vert_2d || !state->builtin_frag_vertex_color ||
		!state->builtin_frag_textured_color) {
		te4_sdl_gpu_destroy(state);
		return TE4_RENDERER_BACKEND_FAILURE;
	}

	{
		SDL_PropertiesID dev_props = SDL_GetGPUDeviceProperties(state->device);
		Sint64 raw_max_tex = dev_props ?
			SDL_GetNumberProperty(dev_props,
				"te4.gpu.device.max_image_dimension_2d", 0) : 0;
		uint32_t max_tex;
		if (raw_max_tex > 0) {
			if (raw_max_tex < 2048) max_tex = 2048u;
			else if (raw_max_tex > 16384) max_tex = 16384u;
			else max_tex = (uint32_t)raw_max_tex;
		} else {
#ifdef __ANDROID__
			max_tex = 4096u;
#else
			max_tex = 8192u;
#endif
		}
		state->max_texture_size = max_tex;
		fprintf(stderr,
			"[RENDERER] SDL_GPU device=\"%s\" driver=\"%s\" version=\"%s\" "
			"info=\"%s\" max_tex_2d=%u depth=%d present_mode=%d "
			"shader_formats=0x%x\n",
			dev_props ? SDL_GetStringProperty(dev_props,
				SDL_PROP_GPU_DEVICE_NAME_STRING, "unknown") : "unknown",
			dev_props ? SDL_GetStringProperty(dev_props,
				SDL_PROP_GPU_DEVICE_DRIVER_NAME_STRING, "unknown") : "unknown",
			dev_props ? SDL_GetStringProperty(dev_props,
				SDL_PROP_GPU_DEVICE_DRIVER_VERSION_STRING, "unknown") : "unknown",
			dev_props ? SDL_GetStringProperty(dev_props,
				SDL_PROP_GPU_DEVICE_DRIVER_INFO_STRING, "unknown") : "unknown",
			(unsigned)state->max_texture_size,
			(int)state->window_depth_sdl_format,
			chosen_present_mode,
			(unsigned)SDL_GetGPUShaderFormats(state->device));
	}

	*out_backend_state = state;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_window_target_snapshot(
	void *backend_state,
	te4_renderer_window_target_snapshot *out_snapshot,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	int width = 0;
	int height = 0;

	if (out_snapshot) memset(out_snapshot, 0, sizeof(*out_snapshot));
	if (!state || !state->window || !out_snapshot) {
		te4_renderer_error_set(error,
			"SDL_GPU window target snapshot output is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!SDL_GetWindowSizeInPixels(state->window, &width, &height)) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (width <= 0 || height <= 0) {
		te4_renderer_error_set(error,
			"SDL_GPU window drawable has an empty extent");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (state->window_target_generation == 0u ||
		(uint32_t)width != state->last_window_target_extent.width ||
		(uint32_t)height != state->last_window_target_extent.height) {
		if (state->window_target_generation == UINT64_MAX) {
			te4_renderer_error_set(error,
				"SDL_GPU window target generation space is exhausted");
			return TE4_RENDERER_UNSUPPORTED;
		}
		++state->window_target_generation;
		state->last_window_target_extent.width = (uint32_t)width;
		state->last_window_target_extent.height = (uint32_t)height;
	}
	out_snapshot->extent.width = (uint32_t)width;
	out_snapshot->extent.height = (uint32_t)height;
	out_snapshot->signature = state->window_target_signature;
	out_snapshot->generation = state->window_target_generation;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_query_info(
	void *backend_state,
	te4_renderer_backend_info *out_info,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	const char *driver;
	SDL_PropertiesID props;

	if (!state || !state->device || !out_info) {
		te4_renderer_error_set(error, "SDL_GPU query_info requires valid state");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	memset(out_info, 0, sizeof(*out_info));
	driver = SDL_GetGPUDeviceDriver(state->device);
	props = SDL_GetGPUDeviceProperties(state->device);
	te4_sdl_gpu_copy_info(out_info->api, "SDL_GPU");
	te4_sdl_gpu_copy_info(out_info->api_version,
		driver ? driver : "unknown");
	te4_sdl_gpu_copy_info(out_info->vendor,
		SDL_GetStringProperty(props, SDL_PROP_GPU_DEVICE_DRIVER_NAME_STRING,
			"unknown"));
	te4_sdl_gpu_copy_info(out_info->device,
		SDL_GetStringProperty(props, SDL_PROP_GPU_DEVICE_NAME_STRING,
			"unknown"));
	te4_sdl_gpu_copy_info(out_info->driver,
		SDL_GetStringProperty(props, SDL_PROP_GPU_DEVICE_DRIVER_INFO_STRING,
			SDL_GetStringProperty(props,
				SDL_PROP_GPU_DEVICE_DRIVER_VERSION_STRING, "unknown")));
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_begin_frame(
	void *backend_state,
	const te4_renderer_backend_frame_desc *frame,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	te4_renderer_window_target_snapshot current;
	te4_renderer_status status;

	if (!state || !frame || state->in_frame) {
		te4_renderer_error_set(error, "SDL_GPU begin_frame invalid state");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_sdl_gpu_poll_fence_nonblocking(state, error);
	if (status != TE4_RENDERER_OK) return status;
	status = te4_sdl_gpu_window_target_snapshot(state, &current, error);
	if (status != TE4_RENDERER_OK) return status;
	if (current.generation != frame->window_target.generation ||
		current.extent.width != frame->window_target.extent.width ||
		current.extent.height != frame->window_target.extent.height) {
		te4_renderer_error_set(error,
			"SDL_GPU window target changed before begin_frame");
		return TE4_RENDERER_TARGET_CHANGED;
	}
	status = te4_sdl_gpu_ensure_window_targets(state,
		current.extent.width, current.extent.height, error);
	if (status != TE4_RENDERER_OK) return status;
	state->cmd = SDL_AcquireGPUCommandBuffer(state->device);
	if (!state->cmd) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	te4_sdl_gpu_reset_transient_arenas(state);
	state->active_frame = *frame;
	state->in_frame = TE4_RENDERER_TRUE;
	state->in_pass = TE4_RENDERER_FALSE;
	state->executed_work = TE4_RENDERER_FALSE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_abort_frame(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;

	if (!state || !state->in_frame || state->in_pass || state->executed_work) {
		te4_renderer_error_set(error,
			"SDL_GPU abort_frame requires an active frame with no executed work");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (state->cmd) {
		SDL_CancelGPUCommandBuffer(state->cmd);
		state->cmd = NULL;
	}
	te4_sdl_gpu_reset_transient_arenas(state);
	te4_sdl_gpu_clear_pass_staging(state);
	state->in_frame = TE4_RENDERER_FALSE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_clear(
	void *backend_state,
	const te4_renderer_clear_desc *clear,
	te4_renderer_error *error)
{
	(void)backend_state;
	(void)clear;
	te4_renderer_error_set(error,
		"SDL_GPU backend does not accept implicit Clear outside a planned pass");
	return TE4_RENDERER_UNSUPPORTED;
}

static te4_renderer_status te4_sdl_gpu_create_texture(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_texture_desc *desc,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	SDL_GPUTextureCreateInfo info;
	SDL_GPUTextureType type;
	SDL_GPUTextureUsageFlags usage = 0;
	SDL_GPUTextureFormat sdl_fmt;
	SDL_GPUTexture *gpu_tex;

	if (!state || !desc ||
		te4_renderer_texture_desc_validate(desc) != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"SDL_GPU texture requires a supported descriptor");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (desc->dimension == TE4_RENDERER_TEXTURE_2D)
		type = SDL_GPU_TEXTURETYPE_2D;
	else if (desc->dimension == TE4_RENDERER_TEXTURE_3D)
		type = SDL_GPU_TEXTURETYPE_3D;
	else {
		te4_renderer_error_set(error, "unsupported SDL_GPU texture dimension");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (desc->usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED)
		usage |= SDL_GPU_TEXTUREUSAGE_SAMPLER;
	if (desc->usage & TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET)
		usage |= SDL_GPU_TEXTUREUSAGE_COLOR_TARGET;
	if (desc->usage & TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET)
		usage |= SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET;
	if (usage == 0) usage = SDL_GPU_TEXTUREUSAGE_SAMPLER;

	if (!te4_sdl_gpu_format_to_sdl(state->device, desc->format, type, usage,
			&sdl_fmt)) {
		te4_renderer_error_set(error, "unsupported SDL_GPU texture format");
		return TE4_RENDERER_UNSUPPORTED;
	}
	memset(&info, 0, sizeof(info));
	info.type = type;
	info.format = sdl_fmt;
	info.usage = usage;
	info.width = desc->width;
	info.height = desc->height;
	info.layer_count_or_depth = desc->dimension == TE4_RENDERER_TEXTURE_3D ?
		desc->depth : 1u;
	info.num_levels = 1;
	info.sample_count = SDL_GPU_SAMPLECOUNT_1;
	gpu_tex = SDL_CreateGPUTexture(state->device, &info);
	if (!gpu_tex) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (!te4_sdl_gpu_ensure_capacity((void **)&state->textures,
			&state->texture_capacity, state->texture_count + 1u,
			sizeof(*state->textures)) ||
		!te4_sdl_gpu_index_reserve(&state->texture_index,
			&state->texture_index_capacity, state->texture_count + 1u)) {
		SDL_ReleaseGPUTexture(state->device, gpu_tex);
		te4_renderer_error_set(error, "out of memory storing SDL_GPU texture");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	state->textures[state->texture_count].handle = handle;
	state->textures[state->texture_count].desc = *desc;
	state->textures[state->texture_count].gpu_texture = gpu_tex;
	state->textures[state->texture_count].gpu_format = sdl_fmt;
	te4_sdl_gpu_index_set_raw(state->texture_index,
		state->texture_index_capacity, (uint64_t)handle.opaque,
		state->texture_count);
	++state->texture_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_upload_texture(
	void *backend_state,
	const te4_renderer_texture_upload_desc *upload,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	te4_sdl_gpu_texture *tex;
	uint32_t w, h, d;
	size_t dst_row_bytes, dst_slice_bytes, total_bytes;
	te4_renderer_bool swizzle;
	SDL_GPUTransferBuffer *upload_tb = NULL;
	uint32_t upload_offset = 0u;
	te4_renderer_bool upload_owned = TE4_RENDERER_FALSE;
	uint8_t *mapped = NULL;
	uint32_t z, y;
	SDL_GPUCopyPass *cp;
	SDL_GPUTextureTransferInfo src_info;
	SDL_GPUTextureRegion dst_region;

	if (!state || !state->in_frame || state->in_pass || !upload) {
		te4_renderer_error_set(error,
			"SDL_GPU upload_texture requires an active frame outside a pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	tex = te4_sdl_gpu_find_texture(state, upload->texture);
	if (!tex) {
		te4_renderer_error_set(error, "SDL_GPU upload_texture unknown handle");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (te4_renderer_format_is_depth(tex->desc.format)) {
		te4_renderer_error_set(error,
			"SDL_GPU upload_texture does not support depth-target textures");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	w = upload->region.width;
	h = upload->region.height;
	d = upload->region.depth ? upload->region.depth : 1u;
	dst_row_bytes = (size_t)w * 4u;
	dst_slice_bytes = dst_row_bytes * (size_t)h;
	total_bytes = dst_slice_bytes * (size_t)d;
	if (total_bytes > UINT32_MAX) {
		te4_renderer_error_set(error, "SDL_GPU texture upload exceeds 4GB");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!te4_sdl_gpu_acquire_upload_slice(state, (uint32_t)total_bytes,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &upload_tb, &upload_offset,
			&upload_owned, &mapped, error)) {
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	swizzle = te4_sdl_gpu_pixel_format_is_bgra(upload->source_format) !=
		te4_sdl_gpu_texture_format_is_bgra(tex->desc.format);
	{
		size_t src_row_pitch = upload->row_pitch ?
			upload->row_pitch : dst_row_bytes;
		size_t src_slice_pitch = upload->slice_pitch ?
			upload->slice_pitch : src_row_pitch * (size_t)h;
		const uint8_t *src_base = (const uint8_t *)upload->pixels;
		for (z = 0; z < d; ++z) {
			const uint8_t *src_slice = src_base + (size_t)z * src_slice_pitch;
			uint8_t *dst_slice = mapped + (size_t)z * dst_slice_bytes;
			for (y = 0; y < h; ++y) {
				te4_sdl_gpu_copy_row_rgba(dst_slice + (size_t)y * dst_row_bytes,
					src_slice + (size_t)y * src_row_pitch, w, swizzle);
			}
		}
	}
	SDL_UnmapGPUTransferBuffer(state->device, upload_tb);

	cp = SDL_BeginGPUCopyPass(state->cmd);
	if (!cp) {
		te4_renderer_error_set(error, SDL_GetError());
		if (upload_owned) SDL_ReleaseGPUTransferBuffer(state->device, upload_tb);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	memset(&src_info, 0, sizeof(src_info));
	src_info.transfer_buffer = upload_tb;
	src_info.offset = upload_offset;
	src_info.pixels_per_row = w;
	src_info.rows_per_layer = h;
	memset(&dst_region, 0, sizeof(dst_region));
	dst_region.texture = tex->gpu_texture;
	dst_region.x = upload->region.x;
	dst_region.y = upload->region.y;
	dst_region.z = upload->region.z;
	dst_region.w = w;
	dst_region.h = h;
	dst_region.d = d;
	SDL_UploadToGPUTexture(cp, &src_info, &dst_region, false);
	SDL_EndGPUCopyPass(cp);
	if (upload_owned) SDL_ReleaseGPUTransferBuffer(state->device, upload_tb);
	state->executed_work = TE4_RENDERER_TRUE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_download_sync(
	te4_sdl_gpu_state *state,
	SDL_GPUTexture *gpu_tex,
	te4_renderer_format tex_format,
	const te4_renderer_texture_region *region,
	te4_renderer_pixel_format dst_format,
	size_t dst_row_pitch,
	size_t dst_slice_pitch,
	void *dst_pixels,
	te4_renderer_error *error)
{
	uint32_t w = region->width;
	uint32_t h = region->height;
	uint32_t d = region->depth ? region->depth : 1u;
	size_t src_row_bytes = (size_t)w * 4u;
	size_t src_slice_bytes = src_row_bytes * (size_t)h;
	size_t total_bytes = src_slice_bytes * (size_t)d;
	SDL_GPUCopyPass *cp;
	SDL_GPUTextureRegion src_region;
	SDL_GPUTextureTransferInfo dst_info;
	SDL_GPUFence *fence;
	const uint8_t *mapped;
	te4_renderer_bool swizzle;
	uint32_t z, y;

	if (!state->in_frame || state->in_pass) {
		te4_renderer_error_set(error,
			"SDL_GPU readback requires an active frame outside a pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (total_bytes > UINT32_MAX) {
		te4_renderer_error_set(error, "SDL_GPU readback exceeds 4GB");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!te4_sdl_gpu_ensure_transfer_buffer(state->device,
			&state->download_transfer, &state->download_transfer_capacity,
			(uint32_t)total_bytes, SDL_GPU_TRANSFERBUFFERUSAGE_DOWNLOAD,
			error)) {
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	cp = SDL_BeginGPUCopyPass(state->cmd);
	if (!cp) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	memset(&src_region, 0, sizeof(src_region));
	src_region.texture = gpu_tex;
	src_region.x = region->x;
	src_region.y = region->y;
	src_region.z = region->z;
	src_region.w = w;
	src_region.h = h;
	src_region.d = d;
	memset(&dst_info, 0, sizeof(dst_info));
	dst_info.transfer_buffer = state->download_transfer;
	dst_info.offset = 0;
	dst_info.pixels_per_row = w;
	dst_info.rows_per_layer = h;
	SDL_DownloadFromGPUTexture(cp, &src_region, &dst_info);
	SDL_EndGPUCopyPass(cp);
	state->executed_work = TE4_RENDERER_TRUE;

	fence = SDL_SubmitGPUCommandBufferAndAcquireFence(state->cmd);
	state->cmd = NULL;
	if (!fence) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (!SDL_WaitForGPUFences(state->device, true, &fence, 1)) {
		te4_renderer_error_set(error, SDL_GetError());
		SDL_ReleaseGPUFence(state->device, fence);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	SDL_ReleaseGPUFence(state->device, fence);
	te4_sdl_gpu_reset_transient_arenas(state);

	mapped = (const uint8_t *)SDL_MapGPUTransferBuffer(
		state->device, state->download_transfer, false);
	if (!mapped) {
		te4_renderer_error_set(error, SDL_GetError());
		state->cmd = SDL_AcquireGPUCommandBuffer(state->device);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	swizzle = te4_sdl_gpu_texture_format_is_bgra(tex_format) !=
		te4_sdl_gpu_pixel_format_is_bgra(dst_format);
	if (!dst_row_pitch) dst_row_pitch = src_row_bytes;
	if (!dst_slice_pitch) dst_slice_pitch = dst_row_pitch * (size_t)h;
	for (z = 0; z < d; ++z) {
		const uint8_t *src_slice = mapped + (size_t)z * src_slice_bytes;
		uint8_t *dst_slice = (uint8_t *)dst_pixels + (size_t)z * dst_slice_pitch;
		for (y = 0; y < h; ++y) {
			te4_sdl_gpu_copy_row_rgba(dst_slice + (size_t)y * dst_row_pitch,
				src_slice + (size_t)y * src_row_bytes, w, swizzle);
		}
	}
	SDL_UnmapGPUTransferBuffer(state->device, state->download_transfer);

	state->cmd = SDL_AcquireGPUCommandBuffer(state->device);
	if (!state->cmd) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_readback_texture(
	void *backend_state,
	const te4_renderer_texture_readback_desc *readback,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	te4_sdl_gpu_texture *tex;

	if (!state || !readback) return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	tex = te4_sdl_gpu_find_texture(state, readback->texture);
	if (!tex) {
		te4_renderer_error_set(error, "SDL_GPU readback_texture unknown handle");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (te4_renderer_format_is_depth(tex->desc.format)) {
		te4_renderer_error_set(error,
			"SDL_GPU readback_texture does not support depth-target textures");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	return te4_sdl_gpu_download_sync(state, tex->gpu_texture, tex->desc.format,
		&readback->region, readback->destination_format, readback->row_pitch,
		readback->slice_pitch, readback->pixels, error);
}

static te4_renderer_status te4_sdl_gpu_readback_window(
	void *backend_state,
	const te4_renderer_window_readback_desc *readback,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	SDL_GPUTexture *source_tex;

	if (!state || !readback) return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (readback->target_width != state->window_target_extent.width ||
		readback->target_height != state->window_target_extent.height) {
		te4_renderer_error_set(error,
			"SDL_GPU window readback extent does not match window target");
		return TE4_RENDERER_TARGET_CHANGED;
	}
	source_tex = state->window_color_needs_presented_seed ||
		readback->source == TE4_RENDERER_WINDOW_READBACK_PRESENTED ?
		state->window_presented_target : state->window_color_target;
	if (!source_tex) {
		te4_renderer_error_set(error, "SDL_GPU window target not allocated");
		return TE4_RENDERER_INVALID_STATE;
	}
	return te4_sdl_gpu_download_sync(state, source_tex,
		TE4_RENDERER_FORMAT_RGBA8_UNORM, &readback->region,
		readback->destination_format, readback->row_pitch, 0,
		readback->pixels, error);
}

static te4_renderer_status te4_sdl_gpu_create_render_target(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_render_target_info *info,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	te4_sdl_gpu_texture *ct;
	te4_renderer_bool has_depth;

	if (!state || !info ||
		!te4_renderer_target_signature_validate(&info->signature) ||
		info->signature.sample_count != 1u) {
		te4_renderer_error_set(error,
			"SDL_GPU render target requires a valid single-sample descriptor");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	has_depth = !te4_renderer_handle_is_null(info->attachments.depth_texture);
	if ((info->signature.has_depth != TE4_RENDERER_FALSE) !=
		(has_depth != TE4_RENDERER_FALSE)) {
		te4_renderer_error_set(error,
			"SDL_GPU render target depth attachment does not match signature");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (has_depth && te4_renderer_handle_equal(info->attachments.color_texture,
		info->attachments.depth_texture)) {
		te4_renderer_error_set(error,
			"SDL_GPU render target color and depth attachments must be distinct");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	ct = te4_sdl_gpu_find_texture(state, info->attachments.color_texture);
	if (!ct || ct->desc.dimension != TE4_RENDERER_TEXTURE_2D ||
		(ct->desc.usage & TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET) == 0 ||
		ct->desc.width != info->extent.width ||
		ct->desc.height != info->extent.height ||
		ct->desc.format != info->signature.color_format) {
		te4_renderer_error_set(error,
			"SDL_GPU render target missing or incompatible color texture");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (has_depth) {
		te4_sdl_gpu_texture *dt = te4_sdl_gpu_find_texture(state,
			info->attachments.depth_texture);
		SDL_GPUTextureFormat expected_depth_fmt = SDL_GPU_TEXTUREFORMAT_INVALID;
		if (!dt || dt->desc.dimension != TE4_RENDERER_TEXTURE_2D ||
			dt->desc.usage != TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET ||
			dt->desc.width != info->extent.width ||
			dt->desc.height != info->extent.height ||
			dt->desc.format != info->signature.depth_format) {
			te4_renderer_error_set(error,
				"SDL_GPU render target missing or incompatible depth texture");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		if (!te4_sdl_gpu_format_to_sdl(state->device,
				info->signature.depth_format, SDL_GPU_TEXTURETYPE_2D,
				SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET,
				&expected_depth_fmt) ||
			dt->gpu_format != expected_depth_fmt) {
			te4_renderer_error_set(error,
				"SDL_GPU depth texture physical format mismatches pipeline format");
			return TE4_RENDERER_INVALID_STATE;
		}
	}
	if (!te4_sdl_gpu_ensure_capacity((void **)&state->render_targets,
			&state->render_target_capacity, state->render_target_count + 1u,
			sizeof(*state->render_targets))) {
		te4_renderer_error_set(error,
			"out of memory storing SDL_GPU render target");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	state->render_targets[state->render_target_count].handle = handle;
	state->render_targets[state->render_target_count].info = *info;
	++state->render_target_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_sdl_gpu_uniform_target_fits(
	const te4_renderer_shader_manifest_uniform_target_info *target,
	uint32_t block_size)
{
	if (!target || target->uniform_slot != 0u) return TE4_RENDERER_FALSE;
	if (target->offset > block_size) return TE4_RENDERER_FALSE;
	if (target->size > block_size - target->offset) return TE4_RENDERER_FALSE;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_status te4_sdl_gpu_create_shader_program(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_shader_program_artifact *artifact,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	const te4_renderer_shader_manifest *manifest;
	const te4_renderer_shader_normalized_program *normalized;
	te4_renderer_shader_normalized_program *owned_normalized = NULL;
	te4_renderer_shader_normalized_stage_info vert_stage;
	te4_renderer_shader_normalized_stage_info frag_stage;
	te4_sdl_gpu_shader_program prog;
	uint8_t vert_sampler_used[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	uint8_t frag_sampler_used[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	uint32_t *vert_spv = NULL;
	size_t vert_spv_bytes = 0;
	uint32_t *frag_spv = NULL;
	size_t frag_spv_bytes = 0;
	size_t i;
	size_t count;
	te4_renderer_status status = TE4_RENDERER_BACKEND_FAILURE;

	if (!state || !state->device || !artifact ||
		te4_renderer_handle_is_null(handle)) {
		te4_renderer_error_set(error,
			"SDL_GPU create_shader_program requires state, artifact, and handle");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (te4_sdl_gpu_find_shader_program(state, handle)) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram handle is already registered");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	manifest = te4_renderer_shader_program_artifact_manifest(artifact);
	if (!manifest) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram requires a normalized shader manifest");
		return TE4_RENDERER_UNSUPPORTED;
	}
	normalized = te4_renderer_shader_program_artifact_normalized_program(
		artifact);
	if (!normalized) {
		te4_renderer_shader_normalizer_diagnostic diag;
		memset(&diag, 0, sizeof(diag));
		status = te4_renderer_shader_normalize_program(
			manifest, &owned_normalized, &diag);
		if (status != TE4_RENDERER_OK) {
			if (diag.message[0]) te4_renderer_error_set(error, diag.message);
			else te4_renderer_error_set(error,
				"SDL_GPU failed to normalize shader manifest");
			return status;
		}
		normalized = owned_normalized;
	}

	memset(&prog, 0, sizeof(prog));
	memset(vert_sampler_used, 0, sizeof(vert_sampler_used));
	memset(frag_sampler_used, 0, sizeof(frag_sampler_used));
	memset(&vert_stage, 0, sizeof(vert_stage));
	memset(&frag_stage, 0, sizeof(frag_stage));
	prog.handle = handle;
	prog.artifact_identity =
		te4_renderer_shader_program_artifact_identity(artifact);

	if (!te4_renderer_shader_normalized_program_stage(normalized,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &vert_stage) ||
		!te4_renderer_shader_normalized_program_stage(normalized,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &frag_stage) ||
		!vert_stage.source || vert_stage.source_size == 0 ||
		!frag_stage.source || frag_stage.source_size == 0 ||
		!vert_stage.entrypoint || strcmp(vert_stage.entrypoint, "main") != 0 ||
		!frag_stage.entrypoint || strcmp(frag_stage.entrypoint, "main") != 0) {
		te4_renderer_error_set(error,
			"SDL_GPU normalized ShaderProgram is missing vertex/fragment stage");
		status = TE4_RENDERER_INVALID_ARGUMENT;
		goto cleanup;
	}

	if ((vert_stage.uniform_block_size > 0u && vert_stage.uniform_slot != 0u) ||
		(frag_stage.uniform_block_size > 0u && frag_stage.uniform_slot != 0u)) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram requires uniform slot 0 per stage");
		status = TE4_RENDERER_UNSUPPORTED;
		goto cleanup;
	}
	if (vert_stage.uniform_block_size > TE4_SDL_GPU_MAX_UNIFORM_BLOCK_BYTES ||
		frag_stage.uniform_block_size > TE4_SDL_GPU_MAX_UNIFORM_BLOCK_BYTES) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram uniform block exceeds 4096-byte limit");
		status = TE4_RENDERER_UNSUPPORTED;
		goto cleanup;
	}
	prog.vert_ubo_size = vert_stage.uniform_block_size;
	prog.vert_ubo_push_size = (prog.vert_ubo_size + 15u) & ~15u;
	prog.frag_ubo_size = frag_stage.uniform_block_size;
	prog.frag_ubo_push_size = (prog.frag_ubo_size + 15u) & ~15u;
	if (prog.vert_ubo_push_size > TE4_SDL_GPU_MAX_UNIFORM_BLOCK_BYTES ||
		prog.frag_ubo_push_size > TE4_SDL_GPU_MAX_UNIFORM_BLOCK_BYTES) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram aligned uniform block exceeds 4096-byte limit");
		status = TE4_RENDERER_UNSUPPORTED;
		goto cleanup;
	}

	/* Verify normalized vertex input interface matches fixed 2D layout. */
	count = te4_renderer_shader_normalized_program_interface_target_count(
		normalized);
	for (i = 0; i < count; ++i) {
		const te4_renderer_shader_interface_target_info *iface =
			te4_renderer_shader_normalized_program_interface_target_at(
				normalized, i);
		if (!iface || iface->stage != TE4_RENDERER_SHADER_STAGE_VERTEX ||
			iface->direction != TE4_RENDERER_SHADER_INTERFACE_INPUT)
			continue;
		if (!((iface->location == 0u && iface->name &&
				strcmp(iface->name, "_tome_vertexPosition") == 0) ||
			(iface->location == 1u && iface->name &&
				strcmp(iface->name, "_tome_vertexTexCoord0") == 0) ||
			(iface->location == 2u && iface->name &&
				strcmp(iface->name, "_tome_vertexColor") == 0))) {
			prog.has_unsupported_vertex_inputs = TE4_RENDERER_TRUE;
		}
	}

	/* Copy uniform symbol metadata without retaining artifact/manifest pointers. */
	prog.uniform_count =
		te4_renderer_shader_program_artifact_symbol_count(artifact);
	if (prog.uniform_count !=
		te4_renderer_shader_manifest_uniform_count(manifest)) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderProgram symbol count disagrees with manifest");
		status = TE4_RENDERER_INVALID_STATE;
		goto cleanup;
	}
	if (prog.uniform_count > 0u) {
		if (prog.uniform_count > SIZE_MAX / sizeof(*prog.uniforms)) {
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto cleanup;
		}
		prog.uniforms = (te4_sdl_gpu_shader_uniform *)calloc(
			prog.uniform_count, sizeof(*prog.uniforms));
		if (!prog.uniforms) {
			te4_renderer_error_set(error,
				"out of memory storing SDL_GPU shader uniform metadata");
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto cleanup;
		}
	}
	for (i = 0; i < prog.uniform_count; ++i) {
		const te4_renderer_shader_symbol_info *sym =
			te4_renderer_shader_program_artifact_symbol_at(artifact, i);
		te4_sdl_gpu_shader_uniform *u = &prog.uniforms[i];
		if (!sym || sym->array_length == 0u) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram contains invalid symbol entry");
			status = TE4_RENDERER_INVALID_STATE;
			goto cleanup;
		}
		u->type = sym->type;
		u->array_length = sym->array_length;
		u->stages = sym->stages;
		if (te4_renderer_shader_value_type_is_sampler(sym->type))
			continue;
		if (sym->stages & TE4_RENDERER_SHADER_STAGE_MASK_VERTEX) {
			if (!te4_renderer_shader_manifest_uniform_target(manifest, i,
					TE4_RENDERER_SHADER_STAGE_VERTEX, &u->vert_target) ||
				!te4_sdl_gpu_uniform_target_fits(&u->vert_target,
					prog.vert_ubo_size)) {
				te4_renderer_error_set(error,
					"SDL_GPU ShaderProgram vertex uniform layout out of bounds");
				status = TE4_RENDERER_INVALID_STATE;
				goto cleanup;
			}
			u->has_vert_target = TE4_RENDERER_TRUE;
		}
		if (sym->stages & TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT) {
			if (!te4_renderer_shader_manifest_uniform_target(manifest, i,
					TE4_RENDERER_SHADER_STAGE_FRAGMENT, &u->frag_target) ||
				!te4_sdl_gpu_uniform_target_fits(&u->frag_target,
					prog.frag_ubo_size)) {
				te4_renderer_error_set(error,
					"SDL_GPU ShaderProgram fragment uniform layout out of bounds");
				status = TE4_RENDERER_INVALID_STATE;
				goto cleanup;
			}
			u->has_frag_target = TE4_RENDERER_TRUE;
		}
	}

	/* Copy declared sampler element targets and validate dense slot spans. */
	prog.sampler_count =
		te4_renderer_shader_normalized_program_sampler_target_count(normalized);
	if (prog.sampler_count > 0u) {
		if (prog.sampler_count > SIZE_MAX / sizeof(*prog.samplers)) {
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto cleanup;
		}
		prog.samplers = (te4_sdl_gpu_shader_sampler_target *)calloc(
			prog.sampler_count, sizeof(*prog.samplers));
		if (!prog.samplers) {
			te4_renderer_error_set(error,
				"out of memory storing SDL_GPU shader sampler metadata");
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto cleanup;
		}
	}
	for (i = 0; i < prog.sampler_count; ++i) {
		const te4_renderer_shader_sampler_target_info *st =
			te4_renderer_shader_normalized_program_sampler_target_at(
				normalized, i);
		size_t sym_idx = 0;
		const te4_renderer_shader_symbol_info *sym;
		uint32_t expected_set;
		uint8_t *used_map;
		uint32_t *stage_count;

		if (!st || !st->name ||
			!te4_renderer_shader_program_artifact_find_symbol(
				artifact, st->name, &sym_idx)) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram sampler target references unknown symbol");
			status = TE4_RENDERER_INVALID_STATE;
			goto cleanup;
		}
		sym = te4_renderer_shader_program_artifact_symbol_at(artifact, sym_idx);
		if (!sym || sym->type != st->type || sym->is_array != st->is_array ||
			st->element_index >= sym->array_length ||
			st->spirv_binding != st->resource_index ||
			st->resource_index >= TE4_SDL_GPU_MAX_STAGE_SAMPLERS) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram sampler target layout is unsupported");
			status = TE4_RENDERER_UNSUPPORTED;
			goto cleanup;
		}
		if (st->stage == TE4_RENDERER_SHADER_STAGE_VERTEX) {
			expected_set = 0u;
			used_map = vert_sampler_used;
			stage_count = &prog.vert_num_samplers;
		} else if (st->stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT) {
			expected_set = 2u;
			used_map = frag_sampler_used;
			stage_count = &prog.frag_num_samplers;
		} else {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram sampler target has invalid stage");
			status = TE4_RENDERER_INVALID_STATE;
			goto cleanup;
		}
		if (st->spirv_set != expected_set || used_map[st->resource_index]) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram sampler descriptor set/slot mismatch");
			status = TE4_RENDERER_INVALID_STATE;
			goto cleanup;
		}
		used_map[st->resource_index] = 1u;
		if (st->resource_index + 1u > *stage_count)
			*stage_count = st->resource_index + 1u;
		prog.samplers[i].stage = st->stage;
		prog.samplers[i].type = st->type;
		prog.samplers[i].symbol_index = sym_idx;
		prog.samplers[i].element_index = st->element_index;
		prog.samplers[i].resource_index = st->resource_index;
	}
	for (i = 0; i < prog.vert_num_samplers; ++i) {
		if (!vert_sampler_used[i]) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram vertex sampler slots must be dense");
			status = TE4_RENDERER_UNSUPPORTED;
			goto cleanup;
		}
	}
	for (i = 0; i < prog.frag_num_samplers; ++i) {
		if (!frag_sampler_used[i]) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram fragment sampler slots must be dense");
			status = TE4_RENDERER_UNSUPPORTED;
			goto cleanup;
		}
	}

	/* Copy generated builtin uniform targets. */
	count = te4_renderer_shader_normalized_program_builtin_target_count(
		normalized);
	for (i = 0; i < count; ++i) {
		const te4_renderer_shader_builtin_target_info *bt =
			te4_renderer_shader_normalized_program_builtin_target_at(
				normalized, i);
		if (!bt) continue;
		if (bt->kind == TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION &&
			bt->stage == TE4_RENDERER_SHADER_STAGE_VERTEX &&
			bt->uniform_slot == 0u && bt->size == 64u &&
			bt->offset <= prog.vert_ubo_size &&
			64u <= prog.vert_ubo_size - bt->offset) {
			prog.has_vert_mvp = TE4_RENDERER_TRUE;
			prog.vert_mvp_offset = bt->offset;
		} else if (bt->kind ==
				TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT &&
			bt->stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT &&
			bt->uniform_slot == 0u && bt->size == 8u &&
			bt->offset <= prog.frag_ubo_size &&
			8u <= prog.frag_ubo_size - bt->offset) {
			prog.has_frag_extent = TE4_RENDERER_TRUE;
			prog.frag_extent_offset = bt->offset;
		} else {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderProgram contains unsupported builtin target");
			status = TE4_RENDERER_UNSUPPORTED;
			goto cleanup;
		}
	}

	if (!state->spirv_compiler) {
		state->spirv_compiler = te4_sdl_gpu_spirv_compiler_create(error);
		if (!state->spirv_compiler) {
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto cleanup;
		}
	}
	status = te4_sdl_gpu_spirv_compile(state->spirv_compiler,
		TE4_RENDERER_SHADER_STAGE_VERTEX, vert_stage.source_name,
		vert_stage.entrypoint, vert_stage.source, vert_stage.source_size,
		&vert_spv, &vert_spv_bytes, error);
	if (status != TE4_RENDERER_OK) goto cleanup;
	status = te4_sdl_gpu_spirv_compile(state->spirv_compiler,
		TE4_RENDERER_SHADER_STAGE_FRAGMENT, frag_stage.source_name,
		frag_stage.entrypoint, frag_stage.source, frag_stage.source_size,
		&frag_spv, &frag_spv_bytes, error);
	if (status != TE4_RENDERER_OK) goto cleanup;

	prog.vert_shader = te4_sdl_gpu_create_spv_shader(state->device,
		vert_spv, vert_spv_bytes, SDL_GPU_SHADERSTAGE_VERTEX,
		prog.vert_num_samplers, prog.vert_ubo_size > 0u ? 1u : 0u, error);
	if (!prog.vert_shader) {
		status = TE4_RENDERER_BACKEND_FAILURE;
		goto cleanup;
	}
	prog.frag_shader = te4_sdl_gpu_create_spv_shader(state->device,
		frag_spv, frag_spv_bytes, SDL_GPU_SHADERSTAGE_FRAGMENT,
		prog.frag_num_samplers, prog.frag_ubo_size > 0u ? 1u : 0u, error);
	if (!prog.frag_shader) {
		status = TE4_RENDERER_BACKEND_FAILURE;
		goto cleanup;
	}

	if (!te4_sdl_gpu_ensure_capacity((void **)&state->shader_programs,
			&state->shader_program_capacity, state->shader_program_count + 1u,
			sizeof(*state->shader_programs))) {
		te4_renderer_error_set(error,
			"out of memory storing SDL_GPU shader program");
		status = TE4_RENDERER_OUT_OF_MEMORY;
		goto cleanup;
	}
	state->shader_programs[state->shader_program_count++] = prog;
	memset(&prog, 0, sizeof(prog));
	status = TE4_RENDERER_OK;

cleanup:
	te4_sdl_gpu_release_shader_program_fields(state->device, &prog);
	free(vert_spv);
	free(frag_spv);
	if (owned_normalized)
		te4_renderer_shader_normalized_program_release(owned_normalized);
	return status;
}

static void te4_sdl_gpu_fill_blend(te4_renderer_blend_mode mode,
	SDL_GPUColorTargetBlendState *blend)
{
	memset(blend, 0, sizeof(*blend));
	if (mode == TE4_RENDERER_BLEND_REPLACE) {
		blend->enable_blend = false;
		return;
	}
	blend->enable_blend = true;
	blend->color_blend_op = SDL_GPU_BLENDOP_ADD;
	blend->alpha_blend_op = SDL_GPU_BLENDOP_ADD;
	switch (mode) {
	case TE4_RENDERER_BLEND_NORMAL:
		blend->src_color_blendfactor = SDL_GPU_BLENDFACTOR_SRC_ALPHA;
		blend->dst_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
		blend->src_alpha_blendfactor = SDL_GPU_BLENDFACTOR_SRC_ALPHA;
		blend->dst_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
		break;
	case TE4_RENDERER_BLEND_SHINY:
		blend->src_color_blendfactor = SDL_GPU_BLENDFACTOR_SRC_ALPHA;
		blend->dst_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->src_alpha_blendfactor = SDL_GPU_BLENDFACTOR_SRC_ALPHA;
		blend->dst_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		break;
	case TE4_RENDERER_BLEND_ADDITIVE:
		blend->src_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->dst_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->src_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->dst_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		break;
	case TE4_RENDERER_BLEND_MIXED:
		blend->src_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->dst_color_blendfactor = SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
		blend->src_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE;
		blend->dst_alpha_blendfactor = SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
		break;
	default:
		blend->enable_blend = false;
		break;
	}
}

/* An unmapped VkResult cannot establish shader rejection. Only accept
 * the exact operation and named result from this SDL Vulkan version. */
static te4_renderer_status te4_sdl_gpu_custom_pipeline_failure(
	SDL_GPUDevice *device, const char *diagnostic, te4_renderer_error *error)
{
	const char *driver = SDL_GetGPUDeviceDriver(device);

	if (SDL_GetVersion() != SDL_VERSIONNUM(3, 4, 22) ||
		!driver || strcmp(driver, "vulkan") != 0 || !diagnostic)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!strcmp(diagnostic, "vkCreateGraphicsPipelines VK_ERROR_DEVICE_LOST"))
		return TE4_RENDERER_DEVICE_LOST;
	if (!strcmp(diagnostic, "vkCreateGraphicsPipelines VK_ERROR_OUT_OF_HOST_MEMORY") ||
		!strcmp(diagnostic, "vkCreateGraphicsPipelines VK_ERROR_OUT_OF_DEVICE_MEMORY"))
		return TE4_RENDERER_OUT_OF_MEMORY;
	if (strcmp(diagnostic, "vkCreateGraphicsPipelines VK_ERROR_INVALID_SHADER_NV") != 0)
		return TE4_RENDERER_BACKEND_FAILURE;

	/* A synchronous health check only on first rejection. This does not
	 * submit the current command buffer or retire the pending fence. */
	if (!SDL_WaitForGPUIdle(device)) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	return TE4_RENDERER_PIPELINE_REJECTED;
}

static te4_renderer_status te4_sdl_gpu_create_pipeline(
	void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_pipeline_key *key,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	SDL_GPUShader *vert_shader;
	SDL_GPUShader *frag_shader;
	te4_renderer_bool is_custom = TE4_RENDERER_FALSE;
	SDL_GPUTextureFormat color_fmt;
	SDL_GPUTextureFormat depth_fmt = SDL_GPU_TEXTUREFORMAT_INVALID;
	SDL_GPUVertexBufferDescription vb_desc;
	SDL_GPUVertexAttribute attrs[3];
	SDL_GPUColorTargetDescription color_desc;
	SDL_GPUGraphicsPipelineCreateInfo info;
	SDL_GPUGraphicsPipeline *gpu_pipe;

	if (!state || !key) return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!te4_renderer_handle_is_null(key->shader_program)) {
		te4_sdl_gpu_shader_program *prog =
			te4_sdl_gpu_find_shader_program(state, key->shader_program);
		if (!prog) {
			te4_renderer_error_set(error,
				"SDL_GPU create_pipeline references unknown ShaderProgram");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		if (prog->has_unsupported_vertex_inputs) {
			te4_renderer_error_set(error,
				"SDL_GPU custom shader declares vertex inputs beyond position/uv/color");
			return TE4_RENDERER_UNSUPPORTED;
		}
		vert_shader = prog->vert_shader;
		frag_shader = prog->frag_shader;
		is_custom = TE4_RENDERER_TRUE;
	} else {
		vert_shader = state->builtin_vert_2d;
		if (key->builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D) {
			frag_shader = state->builtin_frag_vertex_color;
		} else if (key->builtin_program ==
				TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) {
			frag_shader = state->builtin_frag_textured_color;
		} else {
			te4_renderer_error_set(error, "unsupported SDL_GPU builtin program");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	if (key->vertex_layout != TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2 ||
		key->topology != TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST ||
		key->cull_mode != TE4_RENDERER_CULL_NONE ||
		key->target.sample_count != 1u) {
		te4_renderer_error_set(error, "unsupported SDL_GPU pipeline state");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!te4_sdl_gpu_format_to_sdl(state->device, key->target.color_format,
			SDL_GPU_TEXTURETYPE_2D, SDL_GPU_TEXTUREUSAGE_COLOR_TARGET,
			&color_fmt)) {
		te4_renderer_error_set(error,
			"unsupported SDL_GPU pipeline color format");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (key->target.has_depth &&
		!te4_sdl_gpu_format_to_sdl(state->device, key->target.depth_format,
			SDL_GPU_TEXTURETYPE_2D, SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET,
			&depth_fmt)) {
		te4_renderer_error_set(error,
			"unsupported SDL_GPU pipeline depth format");
		return TE4_RENDERER_UNSUPPORTED;
	}

	memset(&vb_desc, 0, sizeof(vb_desc));
	vb_desc.slot = 0;
	vb_desc.pitch = (Uint32)sizeof(te4_renderer_vertex_2d);
	vb_desc.input_rate = SDL_GPU_VERTEXINPUTRATE_VERTEX;

	memset(attrs, 0, sizeof(attrs));
	attrs[0].location = 0;
	attrs[0].buffer_slot = 0;
	attrs[0].format = SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3;
	attrs[0].offset = (Uint32)offsetof(te4_renderer_vertex_2d, position);
	if (is_custom) {
		/* Normalized legacy-glsl-v1 interface: 0=position, 1=texCoord0, 2=color. */
		attrs[1].location = 1;
		attrs[1].buffer_slot = 0;
		attrs[1].format = SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2;
		attrs[1].offset = (Uint32)offsetof(te4_renderer_vertex_2d, uv);
		attrs[2].location = 2;
		attrs[2].buffer_slot = 0;
		attrs[2].format = SDL_GPU_VERTEXELEMENTFORMAT_FLOAT4;
		attrs[2].offset = (Uint32)offsetof(te4_renderer_vertex_2d, color);
	} else {
		attrs[1].location = 1;
		attrs[1].buffer_slot = 0;
		attrs[1].format = SDL_GPU_VERTEXELEMENTFORMAT_FLOAT4;
		attrs[1].offset = (Uint32)offsetof(te4_renderer_vertex_2d, color);
		attrs[2].location = 2;
		attrs[2].buffer_slot = 0;
		attrs[2].format = SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2;
		attrs[2].offset = (Uint32)offsetof(te4_renderer_vertex_2d, uv);
	}

	memset(&color_desc, 0, sizeof(color_desc));
	color_desc.format = color_fmt;
	te4_sdl_gpu_fill_blend(key->blend_mode, &color_desc.blend_state);

	memset(&info, 0, sizeof(info));
	info.vertex_shader = vert_shader;
	info.fragment_shader = frag_shader;
	info.vertex_input_state.vertex_buffer_descriptions = &vb_desc;
	info.vertex_input_state.num_vertex_buffers = 1;
	info.vertex_input_state.vertex_attributes = attrs;
	info.vertex_input_state.num_vertex_attributes = 3;
	info.primitive_type = SDL_GPU_PRIMITIVETYPE_TRIANGLELIST;
	info.rasterizer_state.fill_mode = SDL_GPU_FILLMODE_FILL;
	info.rasterizer_state.cull_mode = SDL_GPU_CULLMODE_NONE;
	info.rasterizer_state.front_face = SDL_GPU_FRONTFACE_COUNTER_CLOCKWISE;
	/* SDL3 maps depthClampEnable = !enable_depth_clip; depth clamping is
	 * opted out at device creation, so depth clip must be explicitly enabled. */
	info.rasterizer_state.enable_depth_clip = true;
	info.multisample_state.sample_count = SDL_GPU_SAMPLECOUNT_1;
	info.depth_stencil_state.enable_depth_test =
		key->effective_depth_test != TE4_RENDERER_FALSE;
	info.depth_stencil_state.enable_depth_write =
		key->effective_depth_write != TE4_RENDERER_FALSE;
	info.depth_stencil_state.compare_op =
		key->effective_depth_compare == TE4_RENDERER_COMPARE_LESS_EQUAL ?
		SDL_GPU_COMPAREOP_LESS_OR_EQUAL : SDL_GPU_COMPAREOP_ALWAYS;
	info.target_info.color_target_descriptions = &color_desc;
	info.target_info.num_color_targets = 1;
	info.target_info.has_depth_stencil_target =
		key->target.has_depth != TE4_RENDERER_FALSE;
	info.target_info.depth_stencil_format = depth_fmt;

	SDL_ClearError();
	gpu_pipe = SDL_CreateGPUGraphicsPipeline(state->device, &info);
	if (!gpu_pipe) {
		const char *diagnostic = SDL_GetError();
		te4_renderer_error_set(error, diagnostic);
		/* Only custom programs can be rejected before command recording.
		 * Built-in pipelines are required even on the degraded path. */
		if (is_custom)
			return te4_sdl_gpu_custom_pipeline_failure(state->device,
				diagnostic, error);
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	if (!te4_sdl_gpu_ensure_capacity((void **)&state->pipelines,
			&state->pipeline_capacity, state->pipeline_count + 1u,
			sizeof(*state->pipelines)) ||
		!te4_sdl_gpu_index_reserve(&state->pipeline_index,
			&state->pipeline_index_capacity, state->pipeline_count + 1u)) {
		SDL_ReleaseGPUGraphicsPipeline(state->device, gpu_pipe);
		te4_renderer_error_set(error, "out of memory storing SDL_GPU pipeline");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	state->pipelines[state->pipeline_count].handle = handle;
	state->pipelines[state->pipeline_count].key = *key;
	state->pipelines[state->pipeline_count].depth_format = depth_fmt;
	state->pipelines[state->pipeline_count].gpu_pipeline = gpu_pipe;
	te4_sdl_gpu_index_set_raw(state->pipeline_index,
		state->pipeline_index_capacity, (uint64_t)handle.opaque,
		state->pipeline_count);
	++state->pipeline_count;
	return TE4_RENDERER_OK;
}

static void te4_sdl_gpu_destroy_resource(
	void *backend_state,
	te4_renderer_handle handle,
	te4_renderer_resource_kind kind)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	size_t i;

	if (!state) return;
	if (kind == TE4_RENDERER_RESOURCE_TEXTURE) {
		i = te4_sdl_gpu_index_find(state->texture_index,
			state->texture_index_capacity, (uint64_t)handle.opaque);
		if (i < state->texture_count) {
			if (state->textures[i].gpu_texture)
				SDL_ReleaseGPUTexture(state->device,
					state->textures[i].gpu_texture);
			te4_sdl_gpu_index_erase(state->texture_index,
				state->texture_index_capacity, (uint64_t)handle.opaque);
			--state->texture_count;
			if (i != state->texture_count) {
				state->textures[i] = state->textures[state->texture_count];
				te4_sdl_gpu_index_set_raw(state->texture_index,
					state->texture_index_capacity,
					(uint64_t)state->textures[i].handle.opaque, i);
			}
		}
		return;
	} else if (kind == TE4_RENDERER_RESOURCE_RENDER_TARGET) {
		for (i = 0; i < state->render_target_count; ++i) {
			if (state->render_targets[i].handle.opaque == handle.opaque) {
				state->render_targets[i] =
					state->render_targets[--state->render_target_count];
				return;
			}
		}
	} else if (kind == TE4_RENDERER_RESOURCE_PIPELINE) {
		i = te4_sdl_gpu_index_find(state->pipeline_index,
			state->pipeline_index_capacity, (uint64_t)handle.opaque);
		if (i < state->pipeline_count) {
			if (state->pipelines[i].gpu_pipeline)
				SDL_ReleaseGPUGraphicsPipeline(state->device,
					state->pipelines[i].gpu_pipeline);
			te4_sdl_gpu_index_erase(state->pipeline_index,
				state->pipeline_index_capacity, (uint64_t)handle.opaque);
			--state->pipeline_count;
			if (i != state->pipeline_count) {
				state->pipelines[i] = state->pipelines[state->pipeline_count];
				te4_sdl_gpu_index_set_raw(state->pipeline_index,
					state->pipeline_index_capacity,
					(uint64_t)state->pipelines[i].handle.opaque, i);
			}
		}
		return;
	} else if (kind == TE4_RENDERER_RESOURCE_SHADER_PROGRAM) {
		for (i = 0; i < state->shader_program_count; ++i) {
			if (state->shader_programs[i].handle.opaque == handle.opaque) {
				te4_sdl_gpu_release_shader_program_fields(state->device,
					&state->shader_programs[i]);
				state->shader_programs[i] =
					state->shader_programs[--state->shader_program_count];
				return;
			}
		}
	}
}

static te4_renderer_status te4_sdl_gpu_begin_pass(
	void *backend_state,
	const te4_renderer_pass_desc *pass,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;

	if (!state || !state->in_frame || state->in_pass || !pass) {
		te4_renderer_error_set(error, "SDL_GPU begin_pass invalid state");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (te4_renderer_handle_is_null(pass->target)) {
		if (pass->extent.width != state->window_target_extent.width ||
			pass->extent.height != state->window_target_extent.height) {
			te4_renderer_error_set(error,
				"SDL_GPU window pass extent does not match window target");
			return TE4_RENDERER_TARGET_CHANGED;
		}
	} else {
		te4_sdl_gpu_render_target *rt =
			te4_sdl_gpu_find_render_target(state, pass->target);
		if (!rt) {
			te4_renderer_error_set(error,
				"SDL_GPU begin_pass unknown render target");
			return TE4_RENDERER_INVALID_HANDLE;
		}
	}
	state->active_pass = *pass;
	te4_sdl_gpu_clear_pass_staging(state);
	state->in_pass = TE4_RENDERER_TRUE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_draw_indexed(
	void *backend_state,
	const te4_renderer_draw_desc *draw,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	te4_sdl_gpu_recorded_draw rec;

	if (!state || !state->in_frame || !state->in_pass || !draw) {
		te4_renderer_error_set(error, "SDL_GPU draw_indexed invalid state");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_sdl_gpu_check_fence_sync_failed(state, error) != TE4_RENDERER_OK)
		return TE4_RENDERER_BACKEND_FAILURE;
	if (!te4_sdl_gpu_find_pipeline(state, draw->pipeline)) {
		te4_renderer_error_set(error, "SDL_GPU draw_indexed unknown pipeline");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (draw->vertex_count == 0 || draw->index_count == 0)
		return TE4_RENDERER_OK;
	if (state->pass_vertices_count > SIZE_MAX - draw->vertex_count ||
		state->pass_indices_count > SIZE_MAX - draw->index_count ||
		state->pass_draws_count == SIZE_MAX ||
		!te4_sdl_gpu_checked_pass_upload_layout(
			state->pass_vertices_count + draw->vertex_count,
			state->pass_indices_count + draw->index_count,
			NULL, NULL, NULL, NULL)) {
		te4_renderer_error_set(error,
			"SDL_GPU pass geometry exceeds upload budget or index limits");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	if (!te4_sdl_gpu_ensure_capacity((void **)&state->pass_vertices,
			&state->pass_vertices_capacity,
			state->pass_vertices_count + draw->vertex_count,
			sizeof(*state->pass_vertices)) ||
		!te4_sdl_gpu_ensure_capacity((void **)&state->pass_indices,
			&state->pass_indices_capacity,
			state->pass_indices_count + draw->index_count,
			sizeof(*state->pass_indices)) ||
		!te4_sdl_gpu_ensure_capacity((void **)&state->pass_draws,
			&state->pass_draws_capacity,
			state->pass_draws_count + 1u,
			sizeof(*state->pass_draws))) {
		te4_renderer_error_set(error,
			"out of memory staging SDL_GPU pass draw");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	if (draw->texture_binding_count > TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		te4_renderer_error_set(error,
			"SDL_GPU draw_indexed exceeds max texture binding count");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	memcpy(state->pass_vertices + state->pass_vertices_count,
		draw->vertices, (size_t)draw->vertex_count * sizeof(*draw->vertices));
	memcpy(state->pass_indices + state->pass_indices_count,
		draw->indices, (size_t)draw->index_count * sizeof(*draw->indices));

	memset(&rec, 0, sizeof(rec));
	rec.pipeline = draw->pipeline;
	if (draw->shader_payload) {
		te4_renderer_status retain_status =
			te4_renderer_shader_draw_payload_retain(draw->shader_payload);
		if (retain_status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"SDL_GPU failed to retain ShaderDrawPayload for staged pass");
			return retain_status;
		}
		rec.shader_payload = draw->shader_payload;
	}
	rec.state = draw->state;
	rec.first_vertex = (uint32_t)state->pass_vertices_count;
	rec.first_index = (uint32_t)state->pass_indices_count;
	rec.index_count = draw->index_count;
	rec.texture_binding_count = draw->texture_binding_count;
	if (draw->texture_binding_count > 0) {
		memcpy(rec.texture_bindings, draw->texture_bindings,
			draw->texture_binding_count * sizeof(rec.texture_bindings[0]));
	}
	state->pass_draws[state->pass_draws_count++] = rec;
	state->pass_vertices_count += draw->vertex_count;
	state->pass_indices_count += draw->index_count;
	return TE4_RENDERER_OK;
}

static SDL_GPULoadOp te4_sdl_gpu_load_op(te4_renderer_load_op op)
{
	switch (op) {
	case TE4_RENDERER_LOAD: return SDL_GPU_LOADOP_LOAD;
	case TE4_RENDERER_CLEAR: return SDL_GPU_LOADOP_CLEAR;
	default: return SDL_GPU_LOADOP_DONT_CARE;
	}
}

static SDL_GPUStoreOp te4_sdl_gpu_store_op(te4_renderer_store_op op)
{
	switch (op) {
	case TE4_RENDERER_STORE: return SDL_GPU_STOREOP_STORE;
	default: return SDL_GPU_STOREOP_DONT_CARE;
	}
}

static te4_renderer_bool te4_sdl_gpu_pack_std140_uniform(
	uint8_t *dst,
	uint32_t dst_size,
	const te4_renderer_shader_manifest_uniform_target_info *target,
	const te4_renderer_shader_draw_value_view *value)
{
	size_t comp_count;
	uint32_t array_stride;
	uint32_t mat_stride;
	uint32_t elem;

	if (!dst || !target || !value || !value->float_values)
		return TE4_RENDERER_FALSE;
	comp_count = te4_renderer_shader_value_component_count(value->type);
	if (comp_count == 0u) return TE4_RENDERER_FALSE;
	array_stride = target->array_stride;
	mat_stride = target->matrix_stride ? target->matrix_stride : 16u;
	if (value->array_length == 0u ||
		value->array_length > SIZE_MAX / comp_count ||
		value->float_value_count != (size_t)value->array_length * comp_count)
		return TE4_RENDERER_FALSE;
	if (value->array_length > 1u && array_stride == 0u)
		return TE4_RENDERER_FALSE;

	for (elem = 0u; elem < value->array_length; ++elem) {
		uint64_t elem_off = (uint64_t)target->offset +
			(uint64_t)elem * (uint64_t)array_stride;
		const float *src = value->float_values + (size_t)elem * comp_count;
		if (elem_off > dst_size) return TE4_RENDERER_FALSE;
		switch (value->type) {
		case TE4_RENDERER_SHADER_VALUE_FLOAT:
		case TE4_RENDERER_SHADER_VALUE_VEC2:
		case TE4_RENDERER_SHADER_VALUE_VEC3:
		case TE4_RENDERER_SHADER_VALUE_VEC4: {
			size_t bytes = comp_count * sizeof(float);
			if (bytes > dst_size - (size_t)elem_off)
				return TE4_RENDERER_FALSE;
			memcpy(dst + elem_off, src, bytes);
			break;
		}
		case TE4_RENDERER_SHADER_VALUE_MAT3:
		case TE4_RENDERER_SHADER_VALUE_MAT4: {
			uint32_t cols = value->type == TE4_RENDERER_SHADER_VALUE_MAT3 ? 3u : 4u;
			size_t col_bytes = (size_t)cols * sizeof(float);
			uint32_t col;
			for (col = 0u; col < cols; ++col) {
				uint64_t col_off = elem_off + (uint64_t)col * (uint64_t)mat_stride;
				if (col_off > dst_size || col_bytes > dst_size - (size_t)col_off)
					return TE4_RENDERER_FALSE;
				memcpy(dst + col_off, src + (size_t)col * cols, col_bytes);
			}
			break;
		}
		default:
			return TE4_RENDERER_FALSE;
		}
	}
	return TE4_RENDERER_TRUE;
}

#define TE4_SDL_GPU_UBO_CACHE_BYTES 256u

typedef struct te4_sdl_gpu_pass_bind_cache {
	SDL_GPUGraphicsPipeline *pipeline;
	bool vert_samplers_valid;
	uint32_t vert_sampler_count;
	SDL_GPUTextureSamplerBinding vert_samplers[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	bool frag_samplers_valid;
	uint32_t frag_sampler_count;
	SDL_GPUTextureSamplerBinding frag_samplers[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	bool vert_ubo_valid;
	uint32_t vert_ubo_size;
	uint8_t vert_ubo[TE4_SDL_GPU_UBO_CACHE_BYTES];
	bool frag_ubo_valid;
	uint32_t frag_ubo_size;
	uint8_t frag_ubo[TE4_SDL_GPU_UBO_CACHE_BYTES];
} te4_sdl_gpu_pass_bind_cache;

static bool te4_sdl_gpu_samplers_equal(
	const SDL_GPUTextureSamplerBinding *a,
	const SDL_GPUTextureSamplerBinding *b,
	uint32_t count)
{
	uint32_t i;

	for (i = 0u; i < count; ++i) {
		if (a[i].texture != b[i].texture || a[i].sampler != b[i].sampler)
			return false;
	}
	return true;
}

static void te4_sdl_gpu_push_vert_ubo_cached(
	SDL_GPUCommandBuffer *cmd,
	te4_sdl_gpu_pass_bind_cache *cache,
	const void *data,
	uint32_t size)
{
	if (size <= TE4_SDL_GPU_UBO_CACHE_BYTES && cache->vert_ubo_valid &&
		cache->vert_ubo_size == size &&
		memcmp(cache->vert_ubo, data, size) == 0)
		return;
	SDL_PushGPUVertexUniformData(cmd, 0u, data, size);
	if (size <= TE4_SDL_GPU_UBO_CACHE_BYTES) {
		memcpy(cache->vert_ubo, data, size);
		cache->vert_ubo_size = size;
		cache->vert_ubo_valid = true;
	} else {
		cache->vert_ubo_valid = false;
	}
}

static void te4_sdl_gpu_push_frag_ubo_cached(
	SDL_GPUCommandBuffer *cmd,
	te4_sdl_gpu_pass_bind_cache *cache,
	const void *data,
	uint32_t size)
{
	if (size <= TE4_SDL_GPU_UBO_CACHE_BYTES && cache->frag_ubo_valid &&
		cache->frag_ubo_size == size &&
		memcmp(cache->frag_ubo, data, size) == 0)
		return;
	SDL_PushGPUFragmentUniformData(cmd, 0u, data, size);
	if (size <= TE4_SDL_GPU_UBO_CACHE_BYTES) {
		memcpy(cache->frag_ubo, data, size);
		cache->frag_ubo_size = size;
		cache->frag_ubo_valid = true;
	} else {
		cache->frag_ubo_valid = false;
	}
}

static te4_renderer_status te4_sdl_gpu_bind_custom_draw(
	te4_sdl_gpu_state *state,
	SDL_GPURenderPass *rp,
	te4_sdl_gpu_pass_bind_cache *cache,
	const te4_sdl_gpu_pipeline *pipe,
	const te4_sdl_gpu_recorded_draw *d,
	te4_renderer_error *error)
{
	te4_sdl_gpu_shader_program *prog;
	size_t max_ubo;
	uint8_t *vert_buf = NULL;
	uint8_t *frag_buf = NULL;
	SDL_GPUTextureSamplerBinding vert_binds[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	SDL_GPUTextureSamplerBinding frag_binds[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	uint8_t vert_bound[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	uint8_t frag_bound[TE4_SDL_GPU_MAX_STAGE_SAMPLERS];
	size_t i;

	prog = te4_sdl_gpu_find_shader_program(state, pipe->key.shader_program);
	if (!prog || !d->shader_payload) {
		te4_renderer_error_set(error,
			"SDL_GPU custom draw references missing ShaderProgram or payload");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	if (prog->artifact_identity !=
			te4_renderer_shader_draw_payload_program_identity(d->shader_payload) ||
		prog->uniform_count !=
			te4_renderer_shader_draw_payload_value_count(d->shader_payload)) {
		te4_renderer_error_set(error,
			"SDL_GPU ShaderDrawPayload does not match its materialized program");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	max_ubo = (size_t)prog->vert_ubo_push_size + (size_t)prog->frag_ubo_push_size;
	if (max_ubo > 0u) {
		if (!te4_sdl_gpu_ensure_capacity((void **)&state->uniform_scratch,
				&state->uniform_scratch_capacity, max_ubo, 1u)) {
			te4_renderer_error_set(error,
				"out of memory allocating SDL_GPU uniform staging scratch");
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		memset(state->uniform_scratch, 0, max_ubo);
		if (prog->vert_ubo_push_size > 0u)
			vert_buf = state->uniform_scratch;
		if (prog->frag_ubo_push_size > 0u)
			frag_buf = state->uniform_scratch + prog->vert_ubo_push_size;
	}

	for (i = 0; i < prog->uniform_count; ++i) {
		const te4_sdl_gpu_shader_uniform *u = &prog->uniforms[i];
		te4_renderer_shader_draw_value_view val;
		if (te4_renderer_shader_draw_payload_value_at(d->shader_payload, i,
				&val) != TE4_RENDERER_OK ||
			val.type != u->type || val.array_length != u->array_length ||
			val.stages != u->stages) {
			te4_renderer_error_set(error,
				"SDL_GPU ShaderDrawPayload value layout is invalid");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (u->has_vert_target &&
			!te4_sdl_gpu_pack_std140_uniform(vert_buf, prog->vert_ubo_size,
				&u->vert_target, &val)) {
			te4_renderer_error_set(error,
				"SDL_GPU failed to pack vertex std140 uniform");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (u->has_frag_target &&
			!te4_sdl_gpu_pack_std140_uniform(frag_buf, prog->frag_ubo_size,
				&u->frag_target, &val)) {
			te4_renderer_error_set(error,
				"SDL_GPU failed to pack fragment std140 uniform");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}

	if (prog->has_vert_mvp && vert_buf) {
		memcpy(vert_buf + prog->vert_mvp_offset,
			d->state.mvp.elements, 16u * sizeof(float));
	}
	if (prog->has_frag_extent && frag_buf) {
		float extent[2] = {
			(float)d->state.target_extent.width,
			(float)d->state.target_extent.height
		};
		memcpy(frag_buf + prog->frag_extent_offset, extent, sizeof(extent));
	}

	if (prog->vert_ubo_push_size > 0u) {
		te4_sdl_gpu_push_vert_ubo_cached(state->cmd, cache, vert_buf,
			prog->vert_ubo_push_size);
	}
	if (prog->frag_ubo_push_size > 0u) {
		te4_sdl_gpu_push_frag_ubo_cached(state->cmd, cache, frag_buf,
			prog->frag_ubo_push_size);
	}

	if (prog->sampler_count > 0u) {
		memset(vert_binds, 0, sizeof(vert_binds));
		memset(frag_binds, 0, sizeof(frag_binds));
		memset(vert_bound, 0, sizeof(vert_bound));
		memset(frag_bound, 0, sizeof(frag_bound));
		for (i = 0; i < prog->sampler_count; ++i) {
			const te4_sdl_gpu_shader_sampler_target *st = &prog->samplers[i];
			te4_renderer_shader_draw_value_view val;
			uint32_t logical_unit;
			const te4_renderer_texture_binding *tb = NULL;
			te4_sdl_gpu_texture *tex;
			te4_renderer_texture_dimension expected_dim;
			SDL_GPUSampler *sampler;
			uint32_t bi;

			if (te4_renderer_shader_draw_payload_value_at(d->shader_payload,
					st->symbol_index, &val) != TE4_RENDERER_OK ||
				!val.logical_texture_units ||
				st->element_index >= val.logical_texture_unit_count) {
				te4_renderer_error_set(error,
					"SDL_GPU custom draw missing sampler logical texture unit");
				return TE4_RENDERER_INVALID_ARGUMENT;
			}
			logical_unit = val.logical_texture_units[st->element_index];
			for (bi = 0; bi < d->texture_binding_count; ++bi) {
				if (d->texture_bindings[bi].logical_unit == logical_unit) {
					tb = &d->texture_bindings[bi];
					break;
				}
			}
			tex = tb ? te4_sdl_gpu_find_texture(state, tb->view.texture) : NULL;
			if (!tb || !tex) {
				te4_renderer_error_set(error,
					"SDL_GPU custom draw missing texture for logical unit");
				return TE4_RENDERER_INVALID_HANDLE;
			}
			expected_dim = st->type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D ?
				TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D;
			if (tex->desc.dimension != expected_dim) {
				te4_renderer_error_set(error,
					"SDL_GPU custom draw texture dimension disagrees with sampler");
				return TE4_RENDERER_INVALID_ARGUMENT;
			}
			sampler = te4_sdl_gpu_get_sampler(state, &tb->sampler, error);
			if (!sampler) return TE4_RENDERER_BACKEND_FAILURE;
			if (st->stage == TE4_RENDERER_SHADER_STAGE_VERTEX) {
				vert_binds[st->resource_index].texture = tex->gpu_texture;
				vert_binds[st->resource_index].sampler = sampler;
				vert_bound[st->resource_index] = 1u;
			} else {
				frag_binds[st->resource_index].texture = tex->gpu_texture;
				frag_binds[st->resource_index].sampler = sampler;
				frag_bound[st->resource_index] = 1u;
			}
		}
		for (i = 0; i < prog->vert_num_samplers; ++i) {
			if (!vert_bound[i]) {
				te4_renderer_error_set(error,
					"SDL_GPU custom draw left a vertex sampler slot unbound");
				return TE4_RENDERER_INVALID_STATE;
			}
		}
		for (i = 0; i < prog->frag_num_samplers; ++i) {
			if (!frag_bound[i]) {
				te4_renderer_error_set(error,
					"SDL_GPU custom draw left a fragment sampler slot unbound");
				return TE4_RENDERER_INVALID_STATE;
			}
		}
		if (prog->vert_num_samplers > 0u) {
			if (!cache->vert_samplers_valid ||
				cache->vert_sampler_count != prog->vert_num_samplers ||
				!te4_sdl_gpu_samplers_equal(cache->vert_samplers, vert_binds,
					prog->vert_num_samplers)) {
				SDL_BindGPUVertexSamplers(rp, 0u, vert_binds,
					prog->vert_num_samplers);
				memcpy(cache->vert_samplers, vert_binds,
					prog->vert_num_samplers * sizeof(vert_binds[0]));
				cache->vert_sampler_count = prog->vert_num_samplers;
				cache->vert_samplers_valid = true;
			}
		}
		if (prog->frag_num_samplers > 0u) {
			if (!cache->frag_samplers_valid ||
				cache->frag_sampler_count != prog->frag_num_samplers ||
				!te4_sdl_gpu_samplers_equal(cache->frag_samplers, frag_binds,
					prog->frag_num_samplers)) {
				SDL_BindGPUFragmentSamplers(rp, 0u, frag_binds,
					prog->frag_num_samplers);
				memcpy(cache->frag_samplers, frag_binds,
					prog->frag_num_samplers * sizeof(frag_binds[0]));
				cache->frag_sampler_count = prog->frag_num_samplers;
				cache->frag_samplers_valid = true;
			}
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_sdl_gpu_end_pass(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	SDL_GPUTexture *color_tex = NULL;
	SDL_GPUTexture *depth_tex = NULL;
	SDL_GPUTextureFormat pass_depth_fmt = SDL_GPU_TEXTUREFORMAT_INVALID;
	SDL_GPUColorTargetInfo color_info;
	SDL_GPUDepthStencilTargetInfo depth_info;
	SDL_GPURenderPass *rp = NULL;
	SDL_GPUBuffer *pass_vb = NULL;
	uint32_t pass_vb_offset = 0u;
	te4_renderer_bool pass_vb_owned = TE4_RENDERER_FALSE;
	SDL_GPUBuffer *pass_ib = NULL;
	uint32_t pass_ib_offset = 0u;
	te4_renderer_bool pass_ib_owned = TE4_RENDERER_FALSE;
	SDL_GPUTransferBuffer *upload_tb = NULL;
	te4_renderer_bool upload_owned = TE4_RENDERER_FALSE;
	te4_renderer_status status = TE4_RENDERER_OK;
	size_t i;

	if (!state || !state->in_frame || !state->in_pass) {
		te4_renderer_error_set(error, "SDL_GPU end_pass invalid state");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_sdl_gpu_check_fence_sync_failed(state, error);
	if (status != TE4_RENDERER_OK) goto done;
	if (te4_renderer_handle_is_null(state->active_pass.target)) {
		color_tex = state->window_color_target;
		depth_tex = state->window_depth_target;
		if (depth_tex) pass_depth_fmt = state->window_depth_sdl_format;
	} else {
		te4_sdl_gpu_render_target *rt = te4_sdl_gpu_find_render_target(
			state, state->active_pass.target);
		te4_sdl_gpu_texture *ct = rt ?
			te4_sdl_gpu_find_texture(state, rt->info.attachments.color_texture)
			: NULL;
		if (!rt || !ct) {
			te4_renderer_error_set(error,
				"SDL_GPU end_pass render target no longer valid");
			status = TE4_RENDERER_INVALID_HANDLE;
			goto done;
		}
		color_tex = ct->gpu_texture;
		if (!te4_renderer_handle_is_null(rt->info.attachments.depth_texture)) {
			te4_sdl_gpu_texture *dt = te4_sdl_gpu_find_texture(
				state, rt->info.attachments.depth_texture);
			if (!dt) {
				te4_renderer_error_set(error,
					"SDL_GPU end_pass render target depth texture no longer valid");
				status = TE4_RENDERER_INVALID_HANDLE;
				goto done;
			}
			depth_tex = dt->gpu_texture;
			pass_depth_fmt = dt->gpu_format;
		}
	}

	/* Upload staged pass geometry in a copy pass strictly before the render pass. */
	if (state->pass_vertices_count > 0 && state->pass_indices_count > 0) {
		uint32_t vb_bytes = 0;
		uint32_t ib_bytes = 0;
		uint32_t ib_offset = 0;
		uint32_t total_bytes = 0;
		uint32_t upload_offset = 0u;
		bool vb_cycle = false;
		bool ib_cycle = false;
		uint8_t *mapped = NULL;
		SDL_GPUCopyPass *cp;
		SDL_GPUTransferBufferLocation tloc;
		SDL_GPUBufferRegion breg;

		if (!te4_sdl_gpu_checked_pass_upload_layout(
				state->pass_vertices_count, state->pass_indices_count,
				&vb_bytes, &ib_bytes, &ib_offset, &total_bytes)) {
			te4_renderer_error_set(error,
				"SDL_GPU pass geometry exceeds upload budget");
			status = TE4_RENDERER_OUT_OF_MEMORY;
			goto done;
		}
		if (!te4_sdl_gpu_acquire_geometry_slice(state->device,
				&state->vertex_buffer, &state->vertex_buffer_capacity,
				&state->vertex_buffer_offset, &state->vertex_buffer_needs_cycle,
				vb_bytes, SDL_GPU_BUFFERUSAGE_VERTEX,
				&pass_vb, &pass_vb_offset, &vb_cycle, &pass_vb_owned, error)) {
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto done;
		}
		if (!te4_sdl_gpu_acquire_geometry_slice(state->device,
				&state->index_buffer, &state->index_buffer_capacity,
				&state->index_buffer_offset, &state->index_buffer_needs_cycle,
				ib_bytes, SDL_GPU_BUFFERUSAGE_INDEX,
				&pass_ib, &pass_ib_offset, &ib_cycle, &pass_ib_owned, error)) {
			if (vb_cycle) state->vertex_buffer_needs_cycle = TE4_RENDERER_TRUE;
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto done;
		}
		if (!te4_sdl_gpu_acquire_upload_slice(state, total_bytes,
				TE4_SDL_GPU_BUFFER_UPLOAD_ALIGN, &upload_tb, &upload_offset,
				&upload_owned, &mapped, error)) {
			if (vb_cycle) state->vertex_buffer_needs_cycle = TE4_RENDERER_TRUE;
			if (ib_cycle) state->index_buffer_needs_cycle = TE4_RENDERER_TRUE;
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto done;
		}
		memcpy(mapped, state->pass_vertices, vb_bytes);
		memcpy(mapped + ib_offset, state->pass_indices, ib_bytes);
		SDL_UnmapGPUTransferBuffer(state->device, upload_tb);

		cp = SDL_BeginGPUCopyPass(state->cmd);
		if (!cp) {
			if (vb_cycle) state->vertex_buffer_needs_cycle = TE4_RENDERER_TRUE;
			if (ib_cycle) state->index_buffer_needs_cycle = TE4_RENDERER_TRUE;
			te4_renderer_error_set(error, SDL_GetError());
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto done;
		}
		memset(&tloc, 0, sizeof(tloc));
		tloc.transfer_buffer = upload_tb;
		tloc.offset = upload_offset;
		memset(&breg, 0, sizeof(breg));
		breg.buffer = pass_vb;
		breg.offset = pass_vb_offset;
		breg.size = vb_bytes;
		SDL_UploadToGPUBuffer(cp, &tloc, &breg, vb_cycle);

		tloc.offset = upload_offset + ib_offset;
		breg.buffer = pass_ib;
		breg.offset = pass_ib_offset;
		breg.size = ib_bytes;
		SDL_UploadToGPUBuffer(cp, &tloc, &breg, ib_cycle);
		SDL_EndGPUCopyPass(cp);
		if (upload_owned) {
			SDL_ReleaseGPUTransferBuffer(state->device, upload_tb);
			upload_tb = NULL;
			upload_owned = TE4_RENDERER_FALSE;
		}
	}

	/* Preserve the last submission only for a window LOAD. CLEAR and
	 * DONT_CARE overwrite the spare target without reading it. */
	if (color_tex == state->window_color_target &&
		state->window_color_needs_presented_seed &&
		state->active_pass.color_load == TE4_RENDERER_LOAD) {
		SDL_GPUTextureLocation src = {0}, dst = {0};
		SDL_GPUCopyPass *seed = SDL_BeginGPUCopyPass(state->cmd);
		if (!seed) {
			te4_renderer_error_set(error, SDL_GetError());
			status = TE4_RENDERER_BACKEND_FAILURE;
			goto done;
		}
		src.texture = state->window_presented_target;
		dst.texture = color_tex;
		SDL_CopyGPUTextureToTexture(seed, &src, &dst,
			state->window_target_extent.width, state->window_target_extent.height,
			1, false);
		SDL_EndGPUCopyPass(seed);
	}

	memset(&color_info, 0, sizeof(color_info));
	color_info.texture = color_tex;
	color_info.load_op = te4_sdl_gpu_load_op(state->active_pass.color_load);
	color_info.store_op = te4_sdl_gpu_store_op(state->active_pass.color_store);
	color_info.clear_color.r = state->active_pass.clear_color.r;
	color_info.clear_color.g = state->active_pass.clear_color.g;
	color_info.clear_color.b = state->active_pass.clear_color.b;
	color_info.clear_color.a = state->active_pass.clear_color.a;

	memset(&depth_info, 0, sizeof(depth_info));
	if (depth_tex) {
		depth_info.texture = depth_tex;
		depth_info.load_op = te4_sdl_gpu_load_op(state->active_pass.depth_load);
		depth_info.store_op =
			te4_sdl_gpu_store_op(state->active_pass.depth_store);
		depth_info.stencil_load_op = SDL_GPU_LOADOP_DONT_CARE;
		depth_info.stencil_store_op = SDL_GPU_STOREOP_DONT_CARE;
		depth_info.clear_depth = state->active_pass.clear_depth;
	}

	rp = SDL_BeginGPURenderPass(state->cmd, &color_info, 1,
		depth_tex ? &depth_info : NULL);
	if (!rp) {
		te4_renderer_error_set(error, SDL_GetError());
		status = TE4_RENDERER_BACKEND_FAILURE;
		goto done;
	}
	state->executed_work = TE4_RENDERER_TRUE;

	{
		te4_sdl_gpu_pass_bind_cache cache;

		memset(&cache, 0, sizeof(cache));
		/* pass_vb and pass_ib cover all draws in this pass with fixed 16-bit
		 * indices (per-draw offsets travel via first_vertex / first_index). */
		if (state->pass_draws_count > 0 && pass_vb && pass_ib) {
			SDL_GPUBufferBinding vb_bind;
			SDL_GPUBufferBinding ib_bind;

			vb_bind.buffer = pass_vb;
			vb_bind.offset = pass_vb_offset;
			SDL_BindGPUVertexBuffers(rp, 0, &vb_bind, 1);
			ib_bind.buffer = pass_ib;
			ib_bind.offset = pass_ib_offset;
			SDL_BindGPUIndexBuffer(rp, &ib_bind,
				SDL_GPU_INDEXELEMENTSIZE_16BIT);
		}

		for (i = 0; i < state->pass_draws_count; ++i) {
			const te4_sdl_gpu_recorded_draw *d = &state->pass_draws[i];
			te4_sdl_gpu_pipeline *pipe =
				te4_sdl_gpu_find_pipeline(state, d->pipeline);
			SDL_GPUViewport vp;
			SDL_Rect sc;

			if (!pipe) {
				te4_renderer_error_set(error,
					"SDL_GPU end_pass encountered unknown pipeline handle");
				status = TE4_RENDERER_INVALID_STATE;
				goto done;
			}
			if ((pipe->key.target.has_depth != TE4_RENDERER_FALSE) !=
					(depth_tex != NULL) ||
				(depth_tex && pipe->depth_format != pass_depth_fmt)) {
				te4_renderer_error_set(error,
					"SDL_GPU pipeline depth format does not match render pass target");
				status = TE4_RENDERER_INVALID_STATE;
				goto done;
			}
			if (pipe->gpu_pipeline != cache.pipeline) {
				SDL_BindGPUGraphicsPipeline(rp, pipe->gpu_pipeline);
				memset(&cache, 0, sizeof(cache));
				cache.pipeline = pipe->gpu_pipeline;
			}

			vp.x = (float)d->state.viewport.x;
			vp.y = (float)d->state.viewport.y;
			vp.w = (float)d->state.viewport.width;
			vp.h = (float)d->state.viewport.height;
			vp.min_depth = d->state.min_depth;
			vp.max_depth = d->state.max_depth;
			SDL_SetGPUViewport(rp, &vp);

			if (d->state.scissor_enabled) {
				sc.x = (int)d->state.scissor.x;
				sc.y = (int)d->state.scissor.y;
				sc.w = (int)d->state.scissor.width;
				sc.h = (int)d->state.scissor.height;
			} else {
				sc.x = 0;
				sc.y = 0;
				sc.w = (int)d->state.target_extent.width;
				sc.h = (int)d->state.target_extent.height;
			}
			SDL_SetGPUScissor(rp, &sc);

			if (!te4_renderer_handle_is_null(pipe->key.shader_program)) {
				status = te4_sdl_gpu_bind_custom_draw(state, rp, &cache, pipe,
					d, error);
				if (status != TE4_RENDERER_OK) goto done;
			} else {
				te4_sdl_gpu_draw_uniforms u;
				memcpy(u.mvp, d->state.mvp.elements, sizeof(u.mvp));
				u.uv_xform[0] = 1.0f;
				u.uv_xform[1] = 1.0f;
				u.uv_xform[2] = 0.0f;
				u.uv_xform[3] = 0.0f;

				if (pipe->key.builtin_program ==
						TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D) {
					const te4_renderer_texture_binding *b0 = NULL;
					uint32_t bi;
					te4_sdl_gpu_texture *tex;
					SDL_GPUSampler *sampler;
					SDL_GPUTextureSamplerBinding ts_bind;

					for (bi = 0; bi < d->texture_binding_count; ++bi) {
						if (d->texture_bindings[bi].logical_unit == 0u) {
							b0 = &d->texture_bindings[bi];
							break;
						}
					}
					tex = b0 ? te4_sdl_gpu_find_texture(state, b0->view.texture) : NULL;
					if (!b0 || !tex) {
						te4_renderer_error_set(error,
							"SDL_GPU textured draw missing unit-0 texture binding");
						status = TE4_RENDERER_INVALID_HANDLE;
						goto done;
					}
					sampler = te4_sdl_gpu_get_sampler(state, &b0->sampler, error);
					if (!sampler) {
						status = TE4_RENDERER_BACKEND_FAILURE;
						goto done;
					}
					u.uv_xform[0] = b0->view.uv_scale[0];
					u.uv_xform[1] = b0->view.uv_scale[1];
					u.uv_xform[2] = b0->view.uv_bias[0];
					u.uv_xform[3] = b0->view.uv_bias[1];
					ts_bind.texture = tex->gpu_texture;
					ts_bind.sampler = sampler;
					if (!cache.frag_samplers_valid ||
						cache.frag_sampler_count != 1u ||
						cache.frag_samplers[0].texture != ts_bind.texture ||
						cache.frag_samplers[0].sampler != ts_bind.sampler) {
						SDL_BindGPUFragmentSamplers(rp, 0, &ts_bind, 1);
						cache.frag_samplers[0] = ts_bind;
						cache.frag_sampler_count = 1u;
						cache.frag_samplers_valid = true;
					}
				}
				te4_sdl_gpu_push_vert_ubo_cached(state->cmd, &cache, &u,
					sizeof(u));
			}

			SDL_DrawGPUIndexedPrimitives(rp, d->index_count, 1,
				d->first_index, (Sint32)d->first_vertex, 0);
		}
	}

	if (color_tex == state->window_color_target)
		state->window_color_needs_presented_seed = false;
done:
	if (rp) SDL_EndGPURenderPass(rp);
	if (upload_owned && upload_tb)
		SDL_ReleaseGPUTransferBuffer(state->device, upload_tb);
	if (pass_vb_owned && pass_vb)
		SDL_ReleaseGPUBuffer(state->device, pass_vb);
	if (pass_ib_owned && pass_ib)
		SDL_ReleaseGPUBuffer(state->device, pass_ib);
	te4_sdl_gpu_clear_pass_staging(state);
	state->in_pass = TE4_RENDERER_FALSE;
	return status;
}

static te4_renderer_status te4_sdl_gpu_end_frame(
	void *backend_state,
	te4_renderer_error *error)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;
	SDL_GPUFence *fence;

	if (!state || !state->in_frame || state->in_pass || !state->cmd) {
		te4_renderer_error_set(error,
			"SDL_GPU end_frame requires an active frame with no open pass");
		return TE4_RENDERER_INVALID_STATE;
	}

	/* Wait for the previous frame fence BEFORE acquiring any swapchain texture
	 * so that on wait failure we can still cancel state->cmd per SDL_GPU rules. */
	if (te4_sdl_gpu_wait_pending_fence(state, error) != TE4_RENDERER_OK) {
		SDL_CancelGPUCommandBuffer(state->cmd);
		state->cmd = NULL;
		state->in_frame = TE4_RENDERER_FALSE;
		return TE4_RENDERER_BACKEND_FAILURE;
	}

	if (state->active_frame.present && state->window_color_target &&
		state->window_presented_target) {
		/* A frame with only offscreen passes presents the same image. */
		SDL_GPUTexture *current = state->window_color_needs_presented_seed ?
			state->window_presented_target : state->window_color_target;
		if (!(SDL_GetWindowFlags(state->window) &
				(SDL_WINDOW_HIDDEN | SDL_WINDOW_MINIMIZED))) {
			SDL_GPUTexture *swapchain = NULL;
			Uint32 sw_w = 0, sw_h = 0;
			if (!SDL_AcquireGPUSwapchainTexture(state->cmd, state->window,
					&swapchain, &sw_w, &sw_h)) {
				/* Returning false is an actual API error (no swapchain texture
				 * was acquired), so cancel state->cmd so window_presented_target
				 * is not updated for a failed present. */
				te4_renderer_error_set(error, SDL_GetError());
				SDL_CancelGPUCommandBuffer(state->cmd);
				state->cmd = NULL;
				state->in_frame = TE4_RENDERER_FALSE;
				return TE4_RENDERER_BACKEND_FAILURE;
			}
			/* Returning true with swapchain == NULL is a valid transient
			 * condition (e.g. frames-in-flight throttling); once swapchain is
			 * acquired, state->cmd must be submitted (never cancelled). */
			if (swapchain && sw_w > 0 && sw_h > 0) {
				SDL_GPUBlitInfo blit;
				memset(&blit, 0, sizeof(blit));
				blit.source.texture = current;
				blit.source.w = state->window_target_extent.width;
				blit.source.h = state->window_target_extent.height;
				blit.destination.texture = swapchain;
				blit.destination.w = sw_w;
				blit.destination.h = sw_h;
				blit.load_op = SDL_GPU_LOADOP_DONT_CARE;
				blit.filter = (sw_w == state->window_target_extent.width &&
					sw_h == state->window_target_extent.height) ?
					SDL_GPU_FILTER_NEAREST : SDL_GPU_FILTER_LINEAR;
				SDL_BlitGPUTexture(state->cmd, &blit);
			}
		}
	}

	fence = SDL_SubmitGPUCommandBufferAndAcquireFence(state->cmd);
	state->cmd = NULL;
	state->in_frame = TE4_RENDERER_FALSE;
	if (!fence) {
		te4_renderer_error_set(error, SDL_GetError());
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	state->pending_fence = fence;
	state->pending_serial = state->active_frame.submission_serial;
	if (state->active_frame.present && state->window_color_target &&
		state->window_presented_target && !state->window_color_needs_presented_seed) {
		SDL_GPUTexture *previous = state->window_presented_target;
		state->window_presented_target = state->window_color_target;
		state->window_color_target = previous;
		state->window_color_needs_presented_seed = true;
	}
	return TE4_RENDERER_OK;
}

static uint64_t te4_sdl_gpu_completed_serial(void *backend_state)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;

	if (!state) return 0;
	(void)te4_sdl_gpu_poll_fence_nonblocking(state, NULL);
	return state->completed_serial;
}

static uint32_t te4_sdl_gpu_max_texture_size(void *backend_state)
{
	te4_sdl_gpu_state *state = (te4_sdl_gpu_state *)backend_state;

	return state ? state->max_texture_size : 0u;
}

static const te4_renderer_backend_vtable te4_sdl_gpu_vtable = {
	.abi_version = TE4_RENDERER_BACKEND_ABI_VERSION,
	.name = "sdl-gpu",
	.create = te4_sdl_gpu_create,
	.destroy = te4_sdl_gpu_destroy,
	.window_target_snapshot = te4_sdl_gpu_window_target_snapshot,
	.query_info = te4_sdl_gpu_query_info,
	.begin_frame = te4_sdl_gpu_begin_frame,
	.abort_frame = te4_sdl_gpu_abort_frame,
	.clear = te4_sdl_gpu_clear,
	.create_texture = te4_sdl_gpu_create_texture,
	.upload_texture = te4_sdl_gpu_upload_texture,
	.readback_texture = te4_sdl_gpu_readback_texture,
	.readback_window = te4_sdl_gpu_readback_window,
	.create_render_target = te4_sdl_gpu_create_render_target,
	.create_shader_program = te4_sdl_gpu_create_shader_program,
	.create_pipeline = te4_sdl_gpu_create_pipeline,
	.destroy_resource = te4_sdl_gpu_destroy_resource,
	.draw_indexed = te4_sdl_gpu_draw_indexed,
	.begin_pass = te4_sdl_gpu_begin_pass,
	.end_pass = te4_sdl_gpu_end_pass,
	.end_frame = te4_sdl_gpu_end_frame,
	.completed_serial = te4_sdl_gpu_completed_serial,
	.get_max_texture_size = te4_sdl_gpu_max_texture_size,
};

te4_renderer_backend_desc te4_renderer_sdl_gpu_backend_desc(
	void *native_window)
{
	te4_renderer_backend_desc desc;

	desc.vtable = &te4_sdl_gpu_vtable;
	desc.user_data = native_window;
	return desc;
}
