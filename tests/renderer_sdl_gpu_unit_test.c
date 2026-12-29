/*
 * Headless unit and fault-injection tests for SDL_GPU transient buffer
 * sub-allocation boundaries and pending-fence wait failure latching (N52).
 *
 * Includes sdl_gpu_backend.c directly after redirecting the relevant SDL_GPU
 * entry points to in-process mocks so production code requires zero test hooks
 * and sdl_gpu_backend.h stays free of SDL_GPU leaks.
 */

#include <SDL3/SDL.h>
#include <SDL3/SDL_gpu.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct mock_tb {
	uint64_t id;
	uint32_t size;
	uint8_t *data;
	int map_count;
	bool cycle_seen;
} mock_tb;

typedef struct mock_buf {
	uint64_t id;
	uint32_t size;
	SDL_GPUBufferUsageFlags usage;
} mock_buf;

typedef struct mock_fence {
	uint64_t id;
} mock_fence;

typedef struct mock_cmd {
	uint64_t id;
	bool submitted;
	bool cancelled;
} mock_cmd;

#define MOCK_MAX_LIVE 256u

typedef struct mock_live_table {
	uintptr_t ptrs[MOCK_MAX_LIVE];
	uint64_t ids[MOCK_MAX_LIVE];
	size_t count;
} mock_live_table;

static struct {
	const char *last_error;

	int fail_create_tb_after; /* <0 never fail; 0 fail next; >0 countdown */
	int fail_map_tb_after;
	int fail_create_buf_after;
	int fail_begin_copy_pass_after;
	int fail_submit_after;
	int fail_acquire_cmd_after;
	int fail_wait_fence_after;
	int fail_create_props_after;
	int fail_set_bool_prop_after;
	bool fail_wait_fence_always;
	bool query_fence_signaled;

	int tb_creates;
	int tb_releases;
	int tb_map_attempts;
	int tb_maps_succeeded;
	int tb_unmaps;
	bool last_map_cycle;

	int buf_creates;
	int buf_releases;

	int copy_pass_begins;
	int copy_pass_ends;
	int render_pass_begins;
	int render_pass_ends;

	int upload_tex_calls;
	uint32_t last_upload_tex_offset;
	int upload_buf_calls;
	uint32_t upload_buf_offsets[8];
	uint32_t upload_buf_sizes[8];
	bool upload_buf_cycles[8];
	int download_tex_calls;

	int cmd_acquires;
	int cmd_submits;
	int cmd_cancels;

	int fence_creates;
	int fence_waits;
	int fence_queries;
	int fence_releases;
	int swapchain_acquires;
	bool fail_swapchain;
	SDL_GPUTexture *copy_src, *copy_dst;
	int wait_idle_calls;
	bool fail_wait_idle;
	int destroy_device_calls;
	int device_creates;
	int props_creates;
	int props_destroys;
	int set_bool_prop_calls;
	int pipeline_creates;
	bool last_pipeline_enable_depth_clip;
	int set_viewport_calls;
	int set_scissor_calls;
	SDL_Rect last_scissor;
	int bind_pipeline_calls;
	int bind_vertex_buffers_calls;
	int bind_index_buffer_calls;

	mock_live_table live_tbs;
	mock_live_table live_bufs;
	mock_live_table live_fences;
	mock_live_table live_cmds;

	uint64_t next_id;
	uint8_t download_fill[4];
} g_mock;

static int dummy_copy_pass;
static int dummy_render_pass;
static int dummy_device;
static int dummy_window;
static int dummy_tex;
static int dummy_pipe;
static int dummy_shader;

static void mock_reset(void)
{
	memset(&g_mock, 0, sizeof(g_mock));
	g_mock.last_error = "mock SDL error";
	g_mock.fail_create_tb_after = -1;
	g_mock.fail_map_tb_after = -1;
	g_mock.fail_create_buf_after = -1;
	g_mock.fail_begin_copy_pass_after = -1;
	g_mock.fail_submit_after = -1;
	g_mock.fail_acquire_cmd_after = -1;
	g_mock.fail_wait_fence_after = -1;
	g_mock.fail_create_props_after = -1;
	g_mock.fail_set_bool_prop_after = -1;
	g_mock.next_id = 1u;
	g_mock.download_fill[0] = 0x11;
	g_mock.download_fill[1] = 0x22;
	g_mock.download_fill[2] = 0x33;
	g_mock.download_fill[3] = 0xFF;
}

static bool mock_should_fail(int *countdown, const char *msg)
{
	if (*countdown < 0) return false;
	if (*countdown == 0) {
		*countdown = -1;
		g_mock.last_error = msg;
		return true;
	}
	--(*countdown);
	return false;
}

static void mock_live_add(mock_live_table *tbl, const void *ptr, uint64_t id,
	const char *kind)
{
	if (tbl->count >= MOCK_MAX_LIVE) {
		fprintf(stderr, "MOCK FAIL: %s live table overflow\n", kind);
		abort();
	}
	tbl->ptrs[tbl->count] = (uintptr_t)ptr;
	tbl->ids[tbl->count] = id;
	++tbl->count;
}

static uint64_t mock_live_find_id(const mock_live_table *tbl, const void *ptr)
{
	uintptr_t key = (uintptr_t)ptr;
	size_t i;

	if (!ptr) return 0u;
	for (i = 0u; i < tbl->count; ++i) {
		if (tbl->ptrs[i] == key) return tbl->ids[i];
	}
	return 0u;
}

static uint64_t mock_live_remove(mock_live_table *tbl, const void *ptr,
	const char *kind)
{
	uintptr_t key = (uintptr_t)ptr;
	size_t i;

	for (i = 0u; i < tbl->count; ++i) {
		if (tbl->ptrs[i] == key) {
			uint64_t id = tbl->ids[i];
			tbl->ptrs[i] = tbl->ptrs[tbl->count - 1u];
			tbl->ids[i] = tbl->ids[tbl->count - 1u];
			--tbl->count;
			return id;
		}
	}
	fprintf(stderr, "MOCK FAIL: double release or unknown %s\n", kind);
	abort();
}

static uint64_t mock_tb_id(const SDL_GPUTransferBuffer *tb)
{
	uint64_t id = mock_live_find_id(&g_mock.live_tbs, tb);
	if (id == 0u) {
		fprintf(stderr, "MOCK FAIL: queried id of non-live transfer buffer\n");
		abort();
	}
	return id;
}

static uint64_t mock_buf_id(const SDL_GPUBuffer *buf)
{
	uint64_t id = mock_live_find_id(&g_mock.live_bufs, buf);
	if (id == 0u) {
		fprintf(stderr, "MOCK FAIL: queried id of non-live GPU buffer\n");
		abort();
	}
	return id;
}

static const char *mock_SDL_GetError(void)
{
	return g_mock.last_error ? g_mock.last_error : "";
}

static SDL_GPUTransferBuffer *mock_SDL_CreateGPUTransferBuffer(
	SDL_GPUDevice *device,
	const SDL_GPUTransferBufferCreateInfo *info)
{
	mock_tb *tb;

	(void)device;
	if (mock_should_fail(&g_mock.fail_create_tb_after,
			"injected SDL_CreateGPUTransferBuffer failure"))
		return NULL;
	tb = (mock_tb *)calloc(1, sizeof(*tb));
	if (!tb) return NULL;
	tb->id = g_mock.next_id++;
	tb->size = info ? info->size : 0u;
	if (tb->size > 0u) {
		tb->data = (uint8_t *)calloc(1, tb->size);
		if (!tb->data) {
			free(tb);
			return NULL;
		}
	}
	mock_live_add(&g_mock.live_tbs, tb, tb->id, "transfer buffer");
	++g_mock.tb_creates;
	return (SDL_GPUTransferBuffer *)tb;
}

static void mock_SDL_ReleaseGPUTransferBuffer(
	SDL_GPUDevice *device,
	SDL_GPUTransferBuffer *transfer_buffer)
{
	mock_tb *tb = (mock_tb *)transfer_buffer;

	(void)device;
	if (!tb) return;
	(void)mock_live_remove(&g_mock.live_tbs, tb, "transfer buffer");
	if (tb->map_count != 0) {
		fprintf(stderr, "MOCK FAIL: releasing mapped transfer buffer\n");
		abort();
	}
	free(tb->data);
	free(tb);
	++g_mock.tb_releases;
}

static void *mock_SDL_MapGPUTransferBuffer(
	SDL_GPUDevice *device,
	SDL_GPUTransferBuffer *transfer_buffer,
	bool cycle)
{
	mock_tb *tb = (mock_tb *)transfer_buffer;

	(void)device;
	++g_mock.tb_map_attempts;
	g_mock.last_map_cycle = cycle;
	if (mock_live_find_id(&g_mock.live_tbs, tb) == 0u) {
		fprintf(stderr, "MOCK FAIL: map on invalid transfer buffer\n");
		abort();
	}
	if (mock_should_fail(&g_mock.fail_map_tb_after,
			"injected SDL_MapGPUTransferBuffer failure"))
		return NULL;
	++g_mock.tb_maps_succeeded;
	++tb->map_count;
	tb->cycle_seen = cycle;
	return tb->data;
}

static void mock_SDL_UnmapGPUTransferBuffer(
	SDL_GPUDevice *device,
	SDL_GPUTransferBuffer *transfer_buffer)
{
	mock_tb *tb = (mock_tb *)transfer_buffer;

	(void)device;
	if (mock_live_find_id(&g_mock.live_tbs, tb) == 0u || tb->map_count <= 0) {
		fprintf(stderr, "MOCK FAIL: unmap without matching map\n");
		abort();
	}
	--tb->map_count;
	++g_mock.tb_unmaps;
}

static SDL_GPUBuffer *mock_SDL_CreateGPUBuffer(
	SDL_GPUDevice *device,
	const SDL_GPUBufferCreateInfo *info)
{
	mock_buf *buf;

	(void)device;
	if (mock_should_fail(&g_mock.fail_create_buf_after,
			"injected SDL_CreateGPUBuffer failure"))
		return NULL;
	buf = (mock_buf *)calloc(1, sizeof(*buf));
	if (!buf) return NULL;
	buf->id = g_mock.next_id++;
	buf->size = info ? info->size : 0u;
	buf->usage = info ? info->usage : 0u;
	mock_live_add(&g_mock.live_bufs, buf, buf->id, "GPU buffer");
	++g_mock.buf_creates;
	return (SDL_GPUBuffer *)buf;
}

static void mock_SDL_ReleaseGPUBuffer(
	SDL_GPUDevice *device,
	SDL_GPUBuffer *buffer)
{
	mock_buf *buf = (mock_buf *)buffer;

	(void)device;
	if (!buf) return;
	(void)mock_live_remove(&g_mock.live_bufs, buf, "GPU buffer");
	free(buf);
	++g_mock.buf_releases;
}

static SDL_GPUCopyPass *mock_SDL_BeginGPUCopyPass(SDL_GPUCommandBuffer *cmd)
{
	(void)cmd;
	++g_mock.copy_pass_begins;
	if (mock_should_fail(&g_mock.fail_begin_copy_pass_after,
			"injected SDL_BeginGPUCopyPass failure"))
		return NULL;
	return (SDL_GPUCopyPass *)&dummy_copy_pass;
}

static void mock_SDL_EndGPUCopyPass(SDL_GPUCopyPass *cp)
{
	(void)cp;
	++g_mock.copy_pass_ends;
}

static SDL_GPURenderPass *mock_SDL_BeginGPURenderPass(
	SDL_GPUCommandBuffer *cmd,
	const SDL_GPUColorTargetInfo *color_target_infos,
	Uint32 num_color_targets,
	const SDL_GPUDepthStencilTargetInfo *depth_stencil_target_info)
{
	(void)cmd;
	(void)color_target_infos;
	(void)num_color_targets;
	(void)depth_stencil_target_info;
	++g_mock.render_pass_begins;
	return (SDL_GPURenderPass *)&dummy_render_pass;
}

static void mock_SDL_EndGPURenderPass(SDL_GPURenderPass *rp)
{
	(void)rp;
	++g_mock.render_pass_ends;
}

static void mock_SDL_SetGPUViewport(
	SDL_GPURenderPass *rp, const SDL_GPUViewport *vp)
{
	(void)rp;
	(void)vp;
	++g_mock.set_viewport_calls;
}

static void mock_SDL_SetGPUScissor(
	SDL_GPURenderPass *rp, const SDL_Rect *r)
{
	(void)rp;
	++g_mock.set_scissor_calls;
	if (r) g_mock.last_scissor = *r;
}

static void mock_SDL_BindGPUGraphicsPipeline(
	SDL_GPURenderPass *rp, SDL_GPUGraphicsPipeline *p)
{
	(void)rp;
	(void)p;
	++g_mock.bind_pipeline_calls;
}

static void mock_SDL_BindGPUVertexBuffers(
	SDL_GPURenderPass *rp, Uint32 first,
	const SDL_GPUBufferBinding *bindings, Uint32 count)
{
	(void)rp;
	(void)first;
	(void)bindings;
	(void)count;
	++g_mock.bind_vertex_buffers_calls;
}

static void mock_SDL_BindGPUIndexBuffer(
	SDL_GPURenderPass *rp, const SDL_GPUBufferBinding *binding,
	SDL_GPUIndexElementSize elem_size)
{
	(void)rp;
	(void)binding;
	(void)elem_size;
	++g_mock.bind_index_buffer_calls;
}

static void mock_SDL_DrawGPUIndexedPrimitives(
	SDL_GPURenderPass *rp, Uint32 num_indices, Uint32 num_instances,
	Uint32 first_index, Sint32 vertex_offset, Uint32 first_instance)
{
	(void)rp;
	(void)num_indices;
	(void)num_instances;
	(void)first_index;
	(void)vertex_offset;
	(void)first_instance;
}

static void mock_SDL_PushGPUVertexUniformData(
	SDL_GPUCommandBuffer *cmd, Uint32 slot, const void *data, Uint32 len)
{
	(void)cmd;
	(void)slot;
	(void)data;
	(void)len;
}

static void mock_SDL_UploadToGPUTexture(
	SDL_GPUCopyPass *cp,
	const SDL_GPUTextureTransferInfo *src,
	const SDL_GPUTextureRegion *dst,
	bool cycle)
{
	(void)cp;
	(void)dst;
	(void)cycle;
	++g_mock.upload_tex_calls;
	if (src) g_mock.last_upload_tex_offset = src->offset;
}

static void mock_SDL_UploadToGPUBuffer(
	SDL_GPUCopyPass *cp,
	const SDL_GPUTransferBufferLocation *src,
	const SDL_GPUBufferRegion *dst,
	bool cycle)
{
	int idx = g_mock.upload_buf_calls;

	(void)cp;
	(void)src;
	if (idx < 8 && dst) {
		g_mock.upload_buf_offsets[idx] = dst->offset;
		g_mock.upload_buf_sizes[idx] = dst->size;
		g_mock.upload_buf_cycles[idx] = cycle;
	}
	++g_mock.upload_buf_calls;
}

static void mock_SDL_CopyGPUTextureToTexture(
	SDL_GPUCopyPass *cp,
	const SDL_GPUTextureLocation *src,
	const SDL_GPUTextureLocation *dst,
	Uint32 w, Uint32 h, Uint32 d, bool cycle)
{
	(void)cp;
	g_mock.copy_src = src->texture;
	g_mock.copy_dst = dst->texture;
	(void)w;
	(void)h;
	(void)d;
	(void)cycle;
}

static void mock_SDL_DownloadFromGPUTexture(
	SDL_GPUCopyPass *cp,
	const SDL_GPUTextureRegion *src,
	const SDL_GPUTextureTransferInfo *dst)
{
	mock_tb *tb = dst ? (mock_tb *)dst->transfer_buffer : NULL;
	uint32_t pixels = src ? src->w * src->h * (src->d ? src->d : 1u) : 0u;
	uint32_t i;

	(void)cp;
	++g_mock.download_tex_calls;
	if (tb && tb->data && dst->offset + pixels * 4u <= tb->size) {
		for (i = 0; i < pixels; ++i) {
			memcpy(tb->data + dst->offset + i * 4u, g_mock.download_fill, 4u);
		}
	}
}

static void mock_SDL_BlitGPUTexture(
	SDL_GPUCommandBuffer *cmd, const SDL_GPUBlitInfo *info)
{
	(void)cmd;
	(void)info;
}

static SDL_GPUCommandBuffer *mock_SDL_AcquireGPUCommandBuffer(
	SDL_GPUDevice *device)
{
	mock_cmd *cmd;

	(void)device;
	if (mock_should_fail(&g_mock.fail_acquire_cmd_after,
			"injected SDL_AcquireGPUCommandBuffer failure"))
		return NULL;
	cmd = (mock_cmd *)calloc(1, sizeof(*cmd));
	if (!cmd) return NULL;
	cmd->id = g_mock.next_id++;
	mock_live_add(&g_mock.live_cmds, cmd, cmd->id, "command buffer");
	++g_mock.cmd_acquires;
	return (SDL_GPUCommandBuffer *)cmd;
}

static SDL_GPUFence *mock_SDL_SubmitGPUCommandBufferAndAcquireFence(
	SDL_GPUCommandBuffer *command_buffer)
{
	mock_cmd *cmd = (mock_cmd *)command_buffer;
	mock_fence *fence;

	if (cmd) {
		(void)mock_live_remove(&g_mock.live_cmds, cmd, "command buffer");
		cmd->submitted = true;
		free(cmd);
	}
	++g_mock.cmd_submits;
	if (mock_should_fail(&g_mock.fail_submit_after,
			"injected SDL_SubmitGPUCommandBufferAndAcquireFence failure"))
		return NULL;
	fence = (mock_fence *)calloc(1, sizeof(*fence));
	if (!fence) return NULL;
	fence->id = g_mock.next_id++;
	mock_live_add(&g_mock.live_fences, fence, fence->id, "GPU fence");
	++g_mock.fence_creates;
	return (SDL_GPUFence *)fence;
}

static bool mock_SDL_CancelGPUCommandBuffer(
	SDL_GPUCommandBuffer *command_buffer)
{
	mock_cmd *cmd = (mock_cmd *)command_buffer;

	if (cmd) {
		(void)mock_live_remove(&g_mock.live_cmds, cmd, "command buffer");
		cmd->cancelled = true;
		free(cmd);
	}
	++g_mock.cmd_cancels;
	return true;
}

static bool mock_SDL_WaitForGPUFences(
	SDL_GPUDevice *device,
	bool wait_all,
	SDL_GPUFence *const *fences,
	Uint32 num_fences)
{
	(void)device;
	(void)wait_all;
	(void)fences;
	(void)num_fences;
	++g_mock.fence_waits;
	if (g_mock.fail_wait_fence_always) {
		g_mock.last_error = "injected permanent SDL_WaitForGPUFences failure";
		return false;
	}
	if (mock_should_fail(&g_mock.fail_wait_fence_after,
			"injected SDL_WaitForGPUFences failure"))
		return false;
	return true;
}

static bool mock_SDL_QueryGPUFence(SDL_GPUDevice *device, SDL_GPUFence *fence)
{
	(void)device;
	(void)fence;
	++g_mock.fence_queries;
	return g_mock.query_fence_signaled;
}

static void mock_SDL_ReleaseGPUFence(SDL_GPUDevice *device, SDL_GPUFence *fence)
{
	mock_fence *f = (mock_fence *)fence;

	(void)device;
	if (!f) return;
	(void)mock_live_remove(&g_mock.live_fences, f, "GPU fence");
	free(f);
	++g_mock.fence_releases;
}

static bool mock_SDL_WaitForGPUIdle(SDL_GPUDevice *device)
{
	(void)device;
	++g_mock.wait_idle_calls;
	return !g_mock.fail_wait_idle;
}

static void mock_SDL_DestroyGPUDevice(SDL_GPUDevice *device)
{
	(void)device;
	++g_mock.destroy_device_calls;
}

static void mock_SDL_ReleaseWindowFromGPUDevice(
	SDL_GPUDevice *device, SDL_Window *window)
{
	(void)device;
	(void)window;
}

static void mock_SDL_ReleaseGPUTexture(
	SDL_GPUDevice *device, SDL_GPUTexture *tex)
{
	(void)device;
	(void)tex;
}

static void mock_SDL_ReleaseGPUShader(
	SDL_GPUDevice *device, SDL_GPUShader *shader)
{
	(void)device;
	(void)shader;
}

static void mock_SDL_ReleaseGPUGraphicsPipeline(
	SDL_GPUDevice *device, SDL_GPUGraphicsPipeline *pipe)
{
	(void)device;
	(void)pipe;
}

static void mock_SDL_ReleaseGPUSampler(
	SDL_GPUDevice *device, SDL_GPUSampler *sampler)
{
	(void)device;
	(void)sampler;
}

static bool mock_SDL_GetWindowSizeInPixels(
	SDL_Window *window, int *w, int *h)
{
	(void)window;
	if (w) *w = 64;
	if (h) *h = 64;
	return true;
}

static SDL_WindowFlags mock_SDL_GetWindowFlags(SDL_Window *window)
{
	(void)window;
	return 0;
}

static bool mock_SDL_AcquireGPUSwapchainTexture(
	SDL_GPUCommandBuffer *cmd,
	SDL_Window *window,
	SDL_GPUTexture **swapchain_texture,
	Uint32 *swapchain_texture_width,
	Uint32 *swapchain_texture_height)
{
	(void)cmd;
	(void)window;
	++g_mock.swapchain_acquires;
	if (g_mock.fail_swapchain) return false;
	if (swapchain_texture) *swapchain_texture = NULL;
	if (swapchain_texture_width) *swapchain_texture_width = 0;
	if (swapchain_texture_height) *swapchain_texture_height = 0;
	return true;
}

static SDL_PropertiesID mock_SDL_CreateProperties(void)
{
	if (mock_should_fail(&g_mock.fail_create_props_after,
			"mock create properties failed")) {
		return 0;
	}
	++g_mock.props_creates;
	return (SDL_PropertiesID)g_mock.props_creates;
}

static bool mock_SDL_SetBooleanProperty(
	SDL_PropertiesID props, const char *name, bool value)
{
	(void)props;
	(void)name;
	(void)value;
	++g_mock.set_bool_prop_calls;
	if (mock_should_fail(&g_mock.fail_set_bool_prop_after,
			"mock set boolean property failed")) {
		return false;
	}
	return true;
}

static void mock_SDL_DestroyProperties(SDL_PropertiesID props)
{
	if (props != 0) ++g_mock.props_destroys;
}

static SDL_GPUDevice *mock_SDL_CreateGPUDeviceWithProperties(
	SDL_PropertiesID props)
{
	(void)props;
	++g_mock.device_creates;
	g_mock.last_error = "mock create device stopped";
	return NULL;
}

static bool mock_SDL_GPUTextureSupportsFormat(
	SDL_GPUDevice *device,
	SDL_GPUTextureFormat format,
	SDL_GPUTextureType type,
	SDL_GPUTextureUsageFlags usage)
{
	(void)device;
	(void)format;
	(void)type;
	(void)usage;
	return true;
}

static SDL_GPUGraphicsPipeline *mock_SDL_CreateGPUGraphicsPipeline(
	SDL_GPUDevice *device,
	const SDL_GPUGraphicsPipelineCreateInfo *createinfo)
{
	(void)device;
	++g_mock.pipeline_creates;
	g_mock.last_pipeline_enable_depth_clip =
		createinfo ? createinfo->rasterizer_state.enable_depth_clip : false;
	return (SDL_GPUGraphicsPipeline *)&dummy_pipe;
}

/* Redirect SDL_GPU calls inside sdl_gpu_backend.c to the mock functions. */
#define SDL_GetVersion() SDL_VERSIONNUM(3, 4, 22)
#define SDL_GetGPUDeviceDriver(device) "vulkan"
#define SDL_GetError mock_SDL_GetError
#define SDL_CreateGPUTransferBuffer mock_SDL_CreateGPUTransferBuffer
#define SDL_ReleaseGPUTransferBuffer mock_SDL_ReleaseGPUTransferBuffer
#define SDL_MapGPUTransferBuffer mock_SDL_MapGPUTransferBuffer
#define SDL_UnmapGPUTransferBuffer mock_SDL_UnmapGPUTransferBuffer
#define SDL_CreateGPUBuffer mock_SDL_CreateGPUBuffer
#define SDL_ReleaseGPUBuffer mock_SDL_ReleaseGPUBuffer
static SDL_GPUTexture *mock_create_window_texture(SDL_GPUDevice *device,
	const SDL_GPUTextureCreateInfo *info)
{
	static int targets[2];
	(void)device;
	(void)info;
	return (SDL_GPUTexture *)&targets[g_mock.next_id++ % 2];
}

static bool mock_submit_init(SDL_GPUCommandBuffer *cmd)
{
	SDL_GPUFence *fence = mock_SDL_SubmitGPUCommandBufferAndAcquireFence(cmd);
	if (!fence) return false;
	mock_SDL_ReleaseGPUFence(NULL, fence);
	return true;
}

#define SDL_CreateGPUTexture mock_create_window_texture
#define SDL_SubmitGPUCommandBuffer mock_submit_init
#define SDL_BeginGPUCopyPass mock_SDL_BeginGPUCopyPass
#define SDL_EndGPUCopyPass mock_SDL_EndGPUCopyPass
#define SDL_BeginGPURenderPass mock_SDL_BeginGPURenderPass
#define SDL_EndGPURenderPass mock_SDL_EndGPURenderPass
#define SDL_SetGPUViewport mock_SDL_SetGPUViewport
#define SDL_SetGPUScissor mock_SDL_SetGPUScissor
#define SDL_BindGPUGraphicsPipeline mock_SDL_BindGPUGraphicsPipeline
#define SDL_BindGPUVertexBuffers mock_SDL_BindGPUVertexBuffers
#define SDL_BindGPUIndexBuffer mock_SDL_BindGPUIndexBuffer
#define SDL_DrawGPUIndexedPrimitives mock_SDL_DrawGPUIndexedPrimitives
#define SDL_PushGPUVertexUniformData mock_SDL_PushGPUVertexUniformData
#define SDL_UploadToGPUTexture mock_SDL_UploadToGPUTexture
#define SDL_UploadToGPUBuffer mock_SDL_UploadToGPUBuffer
#define SDL_CopyGPUTextureToTexture mock_SDL_CopyGPUTextureToTexture
#define SDL_DownloadFromGPUTexture mock_SDL_DownloadFromGPUTexture
#define SDL_BlitGPUTexture mock_SDL_BlitGPUTexture
#define SDL_AcquireGPUCommandBuffer mock_SDL_AcquireGPUCommandBuffer
#define SDL_SubmitGPUCommandBufferAndAcquireFence \
	mock_SDL_SubmitGPUCommandBufferAndAcquireFence
#define SDL_CancelGPUCommandBuffer mock_SDL_CancelGPUCommandBuffer
#define SDL_WaitForGPUFences mock_SDL_WaitForGPUFences
#define SDL_QueryGPUFence mock_SDL_QueryGPUFence
#define SDL_ReleaseGPUFence mock_SDL_ReleaseGPUFence
#define SDL_WaitForGPUIdle mock_SDL_WaitForGPUIdle
#define SDL_DestroyGPUDevice mock_SDL_DestroyGPUDevice
#define SDL_ReleaseWindowFromGPUDevice mock_SDL_ReleaseWindowFromGPUDevice
#define SDL_ReleaseGPUTexture mock_SDL_ReleaseGPUTexture
#define SDL_ReleaseGPUShader mock_SDL_ReleaseGPUShader
#define SDL_ReleaseGPUGraphicsPipeline mock_SDL_ReleaseGPUGraphicsPipeline
#define SDL_ReleaseGPUSampler mock_SDL_ReleaseGPUSampler
#define SDL_GetWindowSizeInPixels mock_SDL_GetWindowSizeInPixels
#define SDL_GetWindowFlags mock_SDL_GetWindowFlags
#define SDL_AcquireGPUSwapchainTexture mock_SDL_AcquireGPUSwapchainTexture
#define SDL_CreateProperties mock_SDL_CreateProperties
#define SDL_SetBooleanProperty mock_SDL_SetBooleanProperty
#define SDL_DestroyProperties mock_SDL_DestroyProperties
#define SDL_CreateGPUDeviceWithProperties mock_SDL_CreateGPUDeviceWithProperties
#define SDL_GPUTextureSupportsFormat mock_SDL_GPUTextureSupportsFormat
#define SDL_CreateGPUGraphicsPipeline mock_SDL_CreateGPUGraphicsPipeline

#include "renderer/backend/sdl_gpu/sdl_gpu_backend.c"

#define CHECK(cond, msg) do { \
	if (!(cond)) { \
		fprintf(stderr, "SDL_GPU_UNIT FAIL [%s:%d]: %s\n", \
			__func__, __LINE__, (msg)); \
		return 1; \
	} \
} while (0)

static te4_sdl_gpu_state *make_mock_state(void)
{
	te4_sdl_gpu_state *s = (te4_sdl_gpu_state *)calloc(1, sizeof(*s));
	if (!s) abort();
	s->device = (SDL_GPUDevice *)&dummy_device;
	s->window = (SDL_Window *)&dummy_window;
	s->window_color_target = (SDL_GPUTexture *)&dummy_tex;
	s->window_presented_target = (SDL_GPUTexture *)&dummy_tex;
	s->window_target_extent.width = 64u;
	s->window_target_extent.height = 64u;
	s->window_target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	s->window_target_signature.has_depth = TE4_RENDERER_FALSE;
	s->window_target_signature.sample_count = 1u;
	s->last_window_target_extent = s->window_target_extent;
	s->window_target_generation = 1u;
	return s;
}

static void add_mock_texture(te4_sdl_gpu_state *s, te4_renderer_handle handle,
	uint32_t w, uint32_t h)
{
	if (!te4_sdl_gpu_ensure_capacity((void **)&s->textures,
			&s->texture_capacity, s->texture_count + 1u, sizeof(*s->textures)) ||
		!te4_sdl_gpu_index_reserve(&s->texture_index,
			&s->texture_index_capacity, s->texture_count + 1u))
		abort();
	memset(&s->textures[s->texture_count], 0, sizeof(*s->textures));
	s->textures[s->texture_count].handle = handle;
	s->textures[s->texture_count].desc.dimension = TE4_RENDERER_TEXTURE_2D;
	s->textures[s->texture_count].desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	s->textures[s->texture_count].desc.width = w;
	s->textures[s->texture_count].desc.height = h;
	s->textures[s->texture_count].desc.depth = 1u;
	s->textures[s->texture_count].desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	s->textures[s->texture_count].gpu_texture = (SDL_GPUTexture *)&dummy_tex;
	s->textures[s->texture_count].gpu_format = SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM;
	te4_sdl_gpu_index_set_raw(s->texture_index, s->texture_index_capacity,
		(uint64_t)handle.opaque, s->texture_count);
	++s->texture_count;
}

static void add_mock_pipeline(te4_sdl_gpu_state *s, te4_renderer_handle handle)
{
	if (!te4_sdl_gpu_ensure_capacity((void **)&s->pipelines,
			&s->pipeline_capacity, s->pipeline_count + 1u, sizeof(*s->pipelines)) ||
		!te4_sdl_gpu_index_reserve(&s->pipeline_index,
			&s->pipeline_index_capacity, s->pipeline_count + 1u))
		abort();
	memset(&s->pipelines[s->pipeline_count], 0, sizeof(*s->pipelines));
	s->pipelines[s->pipeline_count].handle = handle;
	s->pipelines[s->pipeline_count].key.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	s->pipelines[s->pipeline_count].gpu_pipeline =
		(SDL_GPUGraphicsPipeline *)&dummy_pipe;
	te4_sdl_gpu_index_set_raw(s->pipeline_index, s->pipeline_index_capacity,
		(uint64_t)handle.opaque, s->pipeline_count);
	++s->pipeline_count;
}

static int stage_pass_geometry(te4_sdl_gpu_state *s, te4_renderer_handle pipe,
	size_t vcount, size_t icount)
{
	te4_renderer_pass_desc pass;
	te4_renderer_error err;
	size_t i;

	memset(&pass, 0, sizeof(pass));
	pass.target = te4_renderer_null_handle();
	pass.extent = s->window_target_extent;
	pass.color_load = TE4_RENDERER_LOAD;
	pass.color_store = TE4_RENDERER_STORE;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	if (te4_sdl_gpu_begin_pass(s, &pass, &err) != TE4_RENDERER_OK) return 1;

	if (!te4_sdl_gpu_ensure_capacity((void **)&s->pass_vertices,
			&s->pass_vertices_capacity, vcount, sizeof(*s->pass_vertices)))
		return 1;
	if (!te4_sdl_gpu_ensure_capacity((void **)&s->pass_indices,
			&s->pass_indices_capacity, icount, sizeof(*s->pass_indices)))
		return 1;
	if (!te4_sdl_gpu_ensure_capacity((void **)&s->pass_draws,
			&s->pass_draws_capacity, 1u, sizeof(*s->pass_draws)))
		return 1;

	memset(s->pass_vertices, 0, vcount * sizeof(*s->pass_vertices));
	for (i = 0; i < icount; ++i) s->pass_indices[i] = 0u;
	memset(&s->pass_draws[0], 0, sizeof(s->pass_draws[0]));
	s->pass_draws[0].pipeline = pipe;
	s->pass_draws[0].first_vertex = 0u;
	s->pass_draws[0].first_index = 0u;
	s->pass_draws[0].index_count = (uint32_t)icount;
	s->pass_vertices_count = vcount;
	s->pass_indices_count = icount;
	s->pass_draws_count = 1u;
	return 0;
}

static int assert_no_leaks(void)
{
	CHECK(g_mock.tb_creates == g_mock.tb_releases && g_mock.live_tbs.count == 0u,
		"transfer buffer leak detected");
	CHECK(g_mock.tb_maps_succeeded == g_mock.tb_unmaps,
		"transfer buffer map/unmap mismatch");
	CHECK(g_mock.buf_creates == g_mock.buf_releases && g_mock.live_bufs.count == 0u,
		"GPU buffer leak detected");
	CHECK(g_mock.fence_creates == g_mock.fence_releases &&
		g_mock.live_fences.count == 0u,
		"GPU fence leak detected");
	CHECK(g_mock.cmd_acquires == g_mock.cmd_submits + g_mock.cmd_cancels &&
		g_mock.live_cmds.count == 0u,
		"command buffer leak detected");
	return 0;
}

static int test_align_u32(void)
{
	uint32_t out = 0u;

	CHECK(te4_sdl_gpu_align_u32(13u, 0u, &out) && out == 13u, "align 0");
	CHECK(te4_sdl_gpu_align_u32(13u, 1u, &out) && out == 13u, "align 1");
	CHECK(te4_sdl_gpu_align_u32(0u, 512u, &out) && out == 0u, "align 0/512");
	CHECK(te4_sdl_gpu_align_u32(512u, 512u, &out) && out == 512u, "aligned 512");
	CHECK(te4_sdl_gpu_align_u32(1u, 512u, &out) && out == 512u, "align 1->512");
	CHECK(te4_sdl_gpu_align_u32(513u, 512u, &out) && out == 1024u, "align 513->1024");
	CHECK(te4_sdl_gpu_align_u32(UINT32_MAX - 15u, 16u, &out) &&
		out == UINT32_MAX - 15u, "align max aligned");
	CHECK(!te4_sdl_gpu_align_u32(UINT32_MAX - 14u, 16u, &out),
		"align overflow rejected");
	return 0;
}

static int test_upload_slice_boundaries(void)
{
	te4_sdl_gpu_state *s;
	SDL_GPUTransferBuffer *tb1 = NULL, *tb2 = NULL, *tb3 = NULL, *tb_big = NULL;
	uint64_t tb1_id = 0u, tb2_id = 0u, orig_arena_id = 0u;
	uint32_t off = 0u;
	te4_renderer_bool owned = TE4_RENDERER_FALSE;
	uint8_t *mapped = NULL;
	te4_renderer_error err;
	const uint32_t chunk = TE4_SDL_GPU_UPLOAD_CHUNK_BYTES;

	mock_reset();
	s = make_mock_state();

	/* 1. Exact 2 MiB fill creates a single chunk with no rollover. */
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, chunk,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb1, &off, &owned, &mapped, &err),
		"exact 2 MiB upload slice");
	CHECK(off == 0u, "exact fill offset 0");
	CHECK(!owned, "exact fill is arena-owned, not one-shot");
	CHECK(!g_mock.last_map_cycle, "fresh chunk does not cycle");
	CHECK(s->upload_transfer == tb1, "arena stored");
	CHECK(s->upload_transfer_capacity == chunk, "arena capacity 2 MiB");
	CHECK(s->upload_transfer_offset == chunk, "arena cursor at 2 MiB");
	CHECK(g_mock.tb_creates == 1 && g_mock.tb_releases == 0, "1 create, 0 release");
	tb1_id = mock_tb_id(tb1);
	SDL_UnmapGPUTransferBuffer(s->device, tb1);

	/* 2. Even 1 more byte triggers rollover and releases the previous chunk. */
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 4u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb2, &off, &owned, &mapped, &err),
		"rollover after exact 2 MiB");
	tb2_id = mock_tb_id(tb2);
	CHECK(tb2_id != tb1_id, "new chunk allocated on rollover");
	CHECK(off == 0u && !owned && !g_mock.last_map_cycle, "rollover fresh offset/cycle");
	CHECK(s->upload_transfer_offset == 4u, "cursor advanced by 4");
	CHECK(g_mock.tb_creates == 2 && g_mock.tb_releases == 1, "old chunk released");
	SDL_UnmapGPUTransferBuffer(s->device, tb2);

	/* 3. Consecutive small uploads stay in the same chunk with 512B alignment. */
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 12u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
		"second small upload");
	CHECK(mock_tb_id(tb3) == tb2_id && off == 512u && !owned && !g_mock.last_map_cycle,
		"aligned to 512 without cycling");
	CHECK(s->upload_transfer_offset == 524u, "cursor 524");
	SDL_UnmapGPUTransferBuffer(s->device, tb3);

	/* 4. Oversized (> 2 MiB) one-shot leaves existing arena untouched. */
	orig_arena_id = mock_tb_id(s->upload_transfer);
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, chunk + 1u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb_big, &off, &owned, &mapped, &err),
		"oversized one-shot upload");
	CHECK(owned && mock_tb_id(tb_big) != orig_arena_id && off == 0u &&
		!g_mock.last_map_cycle,
		"one-shot owned & distinct");
	CHECK(mock_tb_id(s->upload_transfer) == orig_arena_id &&
		s->upload_transfer_offset == 524u &&
		!s->upload_transfer_needs_cycle,
		"arena untouched by one-shot");
	SDL_UnmapGPUTransferBuffer(s->device, tb_big);
	SDL_ReleaseGPUTransferBuffer(s->device, tb_big);

	/* 5. Alignment pushing offset past capacity triggers rollover. */
	s->upload_transfer_offset = chunk - 16u; /* aligns to chunk at 512B */
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 16u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
		"alignment-induced rollover");
	CHECK(mock_tb_id(tb3) != orig_arena_id && off == 0u && !owned,
		"rolled over cleanly");
	SDL_UnmapGPUTransferBuffer(s->device, tb3);

	/* 6. Reset transient arenas: next upload cycles ONCE and reuses the chunk. */
	orig_arena_id = mock_tb_id(s->upload_transfer);
	te4_sdl_gpu_reset_transient_arenas(s);
	CHECK(s->upload_transfer_offset == 0u && s->upload_transfer_needs_cycle,
		"reset sets offset 0 and needs_cycle");
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 64u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
		"first upload after reset");
	CHECK(mock_tb_id(tb3) == orig_arena_id && off == 0u && g_mock.last_map_cycle,
		"reuses chunk with cycle=true");
	CHECK(!s->upload_transfer_needs_cycle, "needs_cycle cleared");
	SDL_UnmapGPUTransferBuffer(s->device, tb3);

	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 64u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
		"second upload after reset");
	CHECK(mock_tb_id(tb3) == orig_arena_id && off == 512u && !g_mock.last_map_cycle,
		"second upload has cycle=false");
	SDL_UnmapGPUTransferBuffer(s->device, tb3);

	/* 7. Oversized one-shot does NOT clear needs_cycle on a reset arena. */
	te4_sdl_gpu_reset_transient_arenas(s);
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, chunk + 512u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb_big, &off, &owned, &mapped, &err),
		"one-shot while needs_cycle");
	CHECK(owned && s->upload_transfer_needs_cycle && s->upload_transfer_offset == 0u,
		"one-shot preserves needs_cycle");
	SDL_UnmapGPUTransferBuffer(s->device, tb_big);
	SDL_ReleaseGPUTransferBuffer(s->device, tb_big);

	/* 8. Failure injection: rollover create failure preserves old arena. */
	s->upload_transfer_offset = chunk;
	s->upload_transfer_needs_cycle = TE4_RENDERER_FALSE;
	orig_arena_id = mock_tb_id(s->upload_transfer);
	g_mock.fail_create_tb_after = 0;
	CHECK(!te4_sdl_gpu_acquire_upload_slice(s, 64u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
		"rollover create failure returned false");
	CHECK(mock_tb_id(s->upload_transfer) == orig_arena_id &&
		s->upload_transfer_offset == chunk,
		"old arena preserved on rollover create failure");

	/* 9. Failure injection: map failure on one-shot releases it; on arena keeps it. */
	{
		int attempts_before = g_mock.tb_map_attempts;
		int succ_before = g_mock.tb_maps_succeeded;
		g_mock.fail_map_tb_after = 0;
		CHECK(!te4_sdl_gpu_acquire_upload_slice(s, chunk + 4u,
				TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb_big, &off, &owned, &mapped, &err),
			"one-shot map failure");
		CHECK(g_mock.tb_map_attempts == attempts_before + 1 &&
			g_mock.tb_maps_succeeded == succ_before,
			"one-shot failed map counted only as attempt");
	}

	s->upload_transfer_offset = 0u;
	s->upload_transfer_needs_cycle = TE4_RENDERER_TRUE;
	{
		int attempts_before = g_mock.tb_map_attempts;
		int succ_before = g_mock.tb_maps_succeeded;
		g_mock.fail_map_tb_after = 0;
		CHECK(!te4_sdl_gpu_acquire_upload_slice(s, 64u,
				TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb3, &off, &owned, &mapped, &err),
			"arena map failure");
		CHECK(g_mock.tb_map_attempts == attempts_before + 1 &&
			g_mock.tb_maps_succeeded == succ_before,
			"arena failed map counted only as attempt");
	}
	CHECK(mock_tb_id(s->upload_transfer) == orig_arena_id &&
		s->upload_transfer_offset == 0u &&
		s->upload_transfer_needs_cycle,
		"arena map failure does not advance cursor or clear needs_cycle");

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_geometry_slice_boundaries(void)
{
	te4_sdl_gpu_state *s;
	SDL_GPUBuffer *b1 = NULL, *b2 = NULL, *b3 = NULL, *b_big = NULL;
	uint64_t b1_id = 0u, b2_id = 0u;
	uint32_t off = 0u;
	bool cycle = false;
	te4_renderer_bool owned = TE4_RENDERER_FALSE;
	te4_renderer_error err;
	const uint32_t chunk = TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES;

	mock_reset();
	s = make_mock_state();

	/* Exact 2 MiB fill. */
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			chunk, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b1, &off, &cycle, &owned, &err),
		"exact 2 MiB vertex slice");
	CHECK(b1 == s->vertex_buffer && off == 0u && !cycle && !owned,
		"exact fill state");
	b1_id = mock_buf_id(b1);
	CHECK(s->vertex_buffer_offset == chunk, "cursor at 2 MiB");

	/* Rollover on next byte. */
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			6u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b2, &off, &cycle, &owned, &err),
		"rollover vertex slice");
	b2_id = mock_buf_id(b2);
	CHECK(b2_id != b1_id && off == 0u && !cycle && !owned, "rolled over");
	CHECK(s->vertex_buffer_offset == 6u, "cursor 6");
	CHECK(g_mock.buf_creates == 2 && g_mock.buf_releases == 1, "old VB released");

	/* Consecutive small slice aligned to 16B. */
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			10u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b3, &off, &cycle, &owned, &err),
		"second small vertex slice");
	CHECK(mock_buf_id(b3) == b2_id && off == 16u && !cycle && !owned,
		"aligned to 16B");
	CHECK(s->vertex_buffer_offset == 26u, "cursor 26");

	/* Oversized one-shot leaves arena intact. */
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			chunk + 16u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b_big, &off, &cycle, &owned, &err),
		"oversized vertex one-shot");
	CHECK(owned && mock_buf_id(b_big) != b2_id && off == 0u && !cycle,
		"one-shot VB");
	CHECK(mock_buf_id(s->vertex_buffer) == b2_id && s->vertex_buffer_offset == 26u,
		"VB arena untouched");
	SDL_ReleaseGPUBuffer(s->device, b_big);

	/* Reset -> first slice sets cycle=true, second cycle=false. */
	te4_sdl_gpu_reset_transient_arenas(s);
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			32u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b3, &off, &cycle, &owned, &err),
		"post-reset first VB slice");
	CHECK(b3 == b2 && off == 0u && cycle && !owned, "post-reset cycle=true");
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			32u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b3, &off, &cycle, &owned, &err),
		"post-reset second VB slice");
	CHECK(b3 == b2 && off == 32u && !cycle && !owned, "post-reset cycle=false");

	/* Rollover create failure preserves old arena. */
	s->vertex_buffer_offset = chunk;
	g_mock.fail_create_buf_after = 0;
	CHECK(!te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			32u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&b3, &off, &cycle, &owned, &err),
		"VB rollover create failure");
	CHECK(s->vertex_buffer == b2 && s->vertex_buffer_offset == chunk,
		"old VB preserved on create failure");

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_copy_pass_failure_cleanup(void)
{
	te4_sdl_gpu_state *s;
	te4_renderer_handle tex_h = { 1u };
	te4_renderer_handle pipe_h = { 2u };
	te4_renderer_texture_upload_desc up;
	te4_renderer_error err;
	uint8_t small_px[16];
	uint8_t *big_px;
	const uint32_t big_w = 1024u;
	const uint32_t big_h = 513u; /* 2,101,248 bytes > 2 MiB */

	mock_reset();
	s = make_mock_state();
	add_mock_texture(s, tex_h, big_w, big_h);
	add_mock_pipeline(s, pipe_h);
	s->in_frame = TE4_RENDERER_TRUE;
	s->cmd = SDL_AcquireGPUCommandBuffer(s->device);
	memset(small_px, 0xAA, sizeof(small_px));
	big_px = (uint8_t *)calloc(1, (size_t)big_w * big_h * 4u);
	CHECK(big_px != NULL, "alloc big_px");

	/* 1. upload_texture copy pass failure on arena slice. */
	memset(&up, 0, sizeof(up));
	up.texture = tex_h;
	up.region.width = 2u;
	up.region.height = 2u;
	up.region.depth = 1u;
	up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	up.pixels = small_px;
	up.byte_count = sizeof(small_px);
	g_mock.fail_begin_copy_pass_after = 0;
	CHECK(te4_sdl_gpu_upload_texture(s, &up, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"upload_texture arena copy pass fail");
	CHECK(s->upload_transfer != NULL, "arena kept after copy pass fail");
	CHECK(!s->executed_work, "executed_work stays false on copy pass fail");

	/* 2. upload_texture copy pass failure on oversized one-shot releases it. */
	up.region.width = big_w;
	up.region.height = big_h;
	up.pixels = big_px;
	up.byte_count = (size_t)big_w * big_h * 4u;
	{
		int rel_before = g_mock.tb_releases;
		g_mock.fail_begin_copy_pass_after = 0;
		CHECK(te4_sdl_gpu_upload_texture(s, &up, &err) ==
				TE4_RENDERER_BACKEND_FAILURE,
			"upload_texture one-shot copy pass fail");
		CHECK(g_mock.tb_releases == rel_before + 1,
			"one-shot transfer buffer released on copy pass fail");
	}
	free(big_px);

	/* 3. end_pass: seed arenas, reset so needs_cycle=true, then fail copy pass. */
	{
		SDL_GPUBuffer *tmp;
		uint32_t off;
		bool cyc;
		te4_renderer_bool owned;
		CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
				&s->vertex_buffer, &s->vertex_buffer_capacity,
				&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
				32u, SDL_GPU_BUFFERUSAGE_VERTEX,
				&tmp, &off, &cyc, &owned, &err),
			"seed VB");
		CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
				&s->index_buffer, &s->index_buffer_capacity,
				&s->index_buffer_offset, &s->index_buffer_needs_cycle,
				32u, SDL_GPU_BUFFERUSAGE_INDEX,
				&tmp, &off, &cyc, &owned, &err),
			"seed IB");
		te4_sdl_gpu_reset_transient_arenas(s);
		CHECK(s->vertex_buffer_needs_cycle && s->index_buffer_needs_cycle,
			"seeded needs_cycle=true");
	}

	/* 3a. end_pass copy pass failure restores both needs_cycle flags. */
	CHECK(stage_pass_geometry(s, pipe_h, 3u, 3u) == 0, "stage pass 3a");
	g_mock.fail_begin_copy_pass_after = 0;
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"end_pass copy pass fail");
	CHECK(s->vertex_buffer_needs_cycle && s->index_buffer_needs_cycle,
		"VB and IB needs_cycle restored on copy pass fail");
	CHECK(!s->in_pass && s->pass_draws_count == 0u, "pass staging cleared");

	/* 3b. end_pass upload slice failure restores both needs_cycle flags. */
	CHECK(stage_pass_geometry(s, pipe_h, 3u, 3u) == 0, "stage pass 3b");
	g_mock.fail_map_tb_after = 0;
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"end_pass upload slice map fail");
	CHECK(s->vertex_buffer_needs_cycle && s->index_buffer_needs_cycle,
		"VB and IB needs_cycle restored on upload slice fail");

	/* 3c. end_pass IB rollover create failure restores VB needs_cycle flag. */
	s->index_buffer_offset = TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES;
	s->index_buffer_needs_cycle = TE4_RENDERER_FALSE;
	CHECK(stage_pass_geometry(s, pipe_h, 3u, 3u) == 0, "stage pass 3c");
	g_mock.fail_create_buf_after = 0;
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"end_pass IB create fail");
	CHECK(s->vertex_buffer_needs_cycle,
		"VB needs_cycle restored on IB create fail");

	/* 3d. end_pass copy pass failure with oversized VB one-shot (> 2 MiB) releases it. */
	{
		size_t big_verts = (TE4_SDL_GPU_GEOMETRY_CHUNK_BYTES /
			sizeof(te4_renderer_vertex_2d)) + 4u;
		int buf_rel_before = g_mock.buf_releases;
		int tb_rel_before = g_mock.tb_releases;
		s->index_buffer_offset = 0u;
		CHECK(stage_pass_geometry(s, pipe_h, big_verts, 3u) == 0, "stage pass 3d");
		g_mock.fail_begin_copy_pass_after = 0;
		CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
			"end_pass oversized VB copy pass fail");
		CHECK(g_mock.buf_releases == buf_rel_before + 1,
			"oversized one-shot VB released");
		CHECK(g_mock.tb_releases == tb_rel_before + 1,
			"oversized one-shot upload TB released");
	}

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_readback_resets_arenas(void)
{
	te4_sdl_gpu_state *s;
	SDL_GPUTransferBuffer *orig_tb = NULL, *tb = NULL;
	SDL_GPUBuffer *orig_vb = NULL, *vb = NULL;
	uint32_t off = 0u;
	bool cyc = false;
	te4_renderer_bool owned = TE4_RENDERER_FALSE;
	uint8_t *mapped = NULL;
	uint8_t px[16];
	te4_renderer_texture_region reg = { 0u, 0u, 0u, 2u, 2u, 1u };
	te4_renderer_error err;
	int tb_creates_before, buf_creates_before;

	mock_reset();
	s = make_mock_state();
	s->in_frame = TE4_RENDERER_TRUE;
	s->cmd = SDL_AcquireGPUCommandBuffer(s->device);

	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 100u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &orig_tb, &off, &owned, &mapped, &err),
		"initial upload slice");
	SDL_UnmapGPUTransferBuffer(s->device, orig_tb);
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			48u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&orig_vb, &off, &cyc, &owned, &err),
		"initial VB slice");
	CHECK(s->upload_transfer_offset == 100u && s->vertex_buffer_offset == 48u,
		"offsets advanced before readback");

	/* Readback succeeds -> arenas reset to offset 0 with needs_cycle=true. */
	memset(px, 0, sizeof(px));
	CHECK(te4_sdl_gpu_download_sync(s, (SDL_GPUTexture *)&dummy_tex,
			TE4_RENDERER_FORMAT_RGBA8_UNORM, &reg,
			TE4_RENDERER_PIXEL_RGBA8_UNORM, 8u, 16u, px, &err) == TE4_RENDERER_OK,
		"download_sync succeeds");
	CHECK(px[0] == 0x11 && px[1] == 0x22 && px[2] == 0x33 && px[3] == 0xFF,
		"readback pixels copied");
	CHECK(s->cmd != NULL, "new cmd acquired after readback");
	CHECK(s->upload_transfer_offset == 0u && s->upload_transfer_needs_cycle,
		"upload arena reset after readback");
	CHECK(s->vertex_buffer_offset == 0u && s->vertex_buffer_needs_cycle,
		"VB arena reset after readback");

	/* Re-allocation after readback reuses existing chunks with cycle=true. */
	tb_creates_before = g_mock.tb_creates;
	buf_creates_before = g_mock.buf_creates;
	CHECK(te4_sdl_gpu_acquire_upload_slice(s, 64u,
			TE4_SDL_GPU_TEXTURE_UPLOAD_ALIGN, &tb, &off, &owned, &mapped, &err),
		"re-alloc upload after readback");
	CHECK(tb == orig_tb && off == 0u && g_mock.last_map_cycle && !owned,
		"reused upload chunk with cycle=true");
	SDL_UnmapGPUTransferBuffer(s->device, tb);
	CHECK(te4_sdl_gpu_acquire_geometry_slice(s->device,
			&s->vertex_buffer, &s->vertex_buffer_capacity,
			&s->vertex_buffer_offset, &s->vertex_buffer_needs_cycle,
			32u, SDL_GPU_BUFFERUSAGE_VERTEX,
			&vb, &off, &cyc, &owned, &err),
		"re-alloc VB after readback");
	CHECK(vb == orig_vb && off == 0u && cyc && !owned,
		"reused VB chunk with cycle=true");
	CHECK(g_mock.tb_creates == tb_creates_before &&
		g_mock.buf_creates == buf_creates_before,
		"no extra buffers created after readback");

	/* Readback fence wait failure does NOT map download buffer or reset arenas. */
	{
		int maps_before = g_mock.tb_map_attempts;
		int frel_before = g_mock.fence_releases;
		g_mock.fail_wait_fence_after = 0;
		CHECK(te4_sdl_gpu_download_sync(s, (SDL_GPUTexture *)&dummy_tex,
				TE4_RENDERER_FORMAT_RGBA8_UNORM, &reg,
				TE4_RENDERER_PIXEL_RGBA8_UNORM, 8u, 16u, px, &err) ==
				TE4_RENDERER_BACKEND_FAILURE,
			"download_sync fence wait failure");
		CHECK(g_mock.tb_map_attempts == maps_before,
			"download buffer not mapped on fence wait failure");
		CHECK(g_mock.fence_releases == frel_before + 1,
			"temporary readback fence released");
		CHECK(s->upload_transfer_offset == 64u && !s->upload_transfer_needs_cycle,
			"upload arena not reset on readback fence failure");
		CHECK(s->vertex_buffer_offset == 32u && !s->vertex_buffer_needs_cycle,
			"VB arena not reset on readback fence failure");
		CHECK(s->cmd == NULL, "cmd cleared after submit");
	}

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static SDL_GPUFence *make_mock_fence(void)
{
	mock_fence *f = (mock_fence *)calloc(1, sizeof(*f));
	if (!f) abort();
	f->id = g_mock.next_id++;
	mock_live_add(&g_mock.live_fences, f, f->id, "GPU fence");
	++g_mock.fence_creates;
	return (SDL_GPUFence *)f;
}

static int test_fence_wait_failure_latch_via_completed_serial(void)
{
	te4_sdl_gpu_state *s;
	te4_renderer_error err;
	te4_renderer_window_target_snapshot snap;
	te4_renderer_backend_frame_desc fdesc;
	te4_renderer_texture_desc tdesc;
	te4_renderer_texture_upload_desc udesc;
	te4_renderer_texture_readback_desc rtdesc;
	te4_renderer_window_readback_desc rwdesc;
	te4_renderer_render_target_info rtinfo;
	te4_renderer_pipeline_key pkey;
	te4_renderer_pass_desc pass;
	te4_renderer_draw_desc draw;
	te4_renderer_handle h = { 1u };
	int dummy_artifact = 0;

	mock_reset();
	s = make_mock_state();
	s->completed_serial = 1u;
	s->pending_serial = 2u;
	s->pending_fence = make_mock_fence();
	g_mock.query_fence_signaled = true;
	g_mock.fail_wait_fence_always = true;

	/* Trigger inside completed_serial() -> poll_fence_nonblocking(). */
	CHECK(te4_sdl_gpu_completed_serial(s) == 1u,
		"completed_serial does not advance on wait failure");
	CHECK(s->fence_sync_failed == TE4_RENDERER_TRUE, "failure latched");
	CHECK(strstr(s->fence_sync_error.message, "SDL_WaitForGPUFences") != NULL,
		"latched error message preserved");
	CHECK(s->pending_fence != NULL && g_mock.fence_releases == 0,
		"pending_fence retained until destroy");

	/* Subsequent status-returning vtable entries propagate BACKEND_FAILURE. */
	CHECK(te4_sdl_gpu_window_target_snapshot(s, &snap, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"window_target_snapshot latched");
	memset(&fdesc, 0, sizeof(fdesc));
	CHECK(te4_sdl_gpu_begin_frame(s, &fdesc, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"begin_frame latched");
	CHECK(g_mock.cmd_acquires == 0, "begin_frame did not acquire cmd");

	memset(&tdesc, 0, sizeof(tdesc));
	tdesc.dimension = TE4_RENDERER_TEXTURE_2D;
	tdesc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	tdesc.width = 4u;
	tdesc.height = 4u;
	tdesc.depth = 1u;
	tdesc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	CHECK(te4_sdl_gpu_create_texture(s, h, &tdesc, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"create_texture latched");

	memset(&rtdesc, 0, sizeof(rtdesc));
	CHECK(te4_sdl_gpu_readback_texture(s, &rtdesc, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"readback_texture latched");
	memset(&rwdesc, 0, sizeof(rwdesc));
	CHECK(te4_sdl_gpu_readback_window(s, &rwdesc, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"readback_window latched");

	memset(&rtinfo, 0, sizeof(rtinfo));
	rtinfo.signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	rtinfo.signature.sample_count = 1u;
	CHECK(te4_sdl_gpu_create_render_target(s, h, &rtinfo, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"create_render_target latched");
	CHECK(te4_sdl_gpu_create_shader_program(s, h,
			(const te4_renderer_shader_program_artifact *)&dummy_artifact,
			&err) == TE4_RENDERER_BACKEND_FAILURE,
		"create_shader_program latched");
	memset(&pkey, 0, sizeof(pkey));
	CHECK(te4_sdl_gpu_create_pipeline(s, h, &pkey, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"create_pipeline latched");

	/* In-frame / in-pass entry points. */
	s->in_frame = TE4_RENDERER_TRUE;
	memset(&udesc, 0, sizeof(udesc));
	CHECK(te4_sdl_gpu_upload_texture(s, &udesc, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"upload_texture latched");
	memset(&pass, 0, sizeof(pass));
	CHECK(te4_sdl_gpu_begin_pass(s, &pass, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"begin_pass latched");
	s->in_pass = TE4_RENDERER_TRUE;
	memset(&draw, 0, sizeof(draw));
	CHECK(te4_sdl_gpu_draw_indexed(s, &draw, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"draw_indexed latched");
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"end_pass latched");
	CHECK(!s->in_pass, "end_pass cleared in_pass even when latched");

	/* Even if the mock would now succeed, latched failure sticks. */
	g_mock.fail_wait_fence_always = false;
	CHECK(te4_sdl_gpu_completed_serial(s) == 1u,
		"completed_serial remains stuck once latched");
	CHECK(te4_sdl_gpu_window_target_snapshot(s, &snap, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
		"latch persists after transient failure clears");

	/* Destroy performs best-effort wait and releases the retained fence. */
	te4_sdl_gpu_destroy(s);
	CHECK(g_mock.fence_releases == 1, "pending_fence released on destroy");
	return assert_no_leaks();
}

static int test_window_present_swap(void)
{
	te4_renderer_error err = {0};
	mock_reset();
	te4_sdl_gpu_state *s = make_mock_state();
	CHECK(te4_sdl_gpu_ensure_window_targets(s, 80, 60, &err) == TE4_RENDERER_OK,
		"create distinct window targets");
	SDL_GPUTexture *a = s->window_color_target, *b = s->window_presented_target;
	CHECK(a != b, "independent window images");
	for (int i = 0; i < 4; ++i) {
		s->in_frame = s->in_pass = TE4_RENDERER_TRUE;
		s->active_frame.present = TE4_RENDERER_TRUE;
		s->cmd = SDL_AcquireGPUCommandBuffer(s->device);
		s->active_pass.color_load = i == 2 ? TE4_RENDERER_LOAD : TE4_RENDERER_CLEAR;
		s->active_pass.color_store = TE4_RENDERER_STORE;
		CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_OK, "window render");
		if (i == 3) {
			g_mock.fail_swapchain = true;
			CHECK(te4_sdl_gpu_end_frame(s, &err) == TE4_RENDERER_BACKEND_FAILURE &&
				g_mock.cmd_cancels == 1 && s->window_presented_target == a,
				"failed acquire cancels without replacing presented");
			break;
		}
		CHECK(te4_sdl_gpu_end_frame(s, &err) == TE4_RENDERER_OK &&
			s->window_presented_target == (i == 1 ? b : a) &&
			s->window_color_needs_presented_seed, "null swapchain still commits");
		CHECK(g_mock.copy_pass_begins == (i == 2 ? 1 : 0),
			"only a LOAD needs a copy pass");
	}
	CHECK(g_mock.copy_src == b && g_mock.copy_dst == a, "LOAD seeds from presented");
	te4_sdl_gpu_destroy(s);

	mock_reset();
	s = make_mock_state();
	s->window_color_needs_presented_seed = true;
	g_mock.fail_submit_after = 0;
	CHECK(te4_sdl_gpu_ensure_window_targets(s, 32, 32, &err) == TE4_RENDERER_BACKEND_FAILURE &&
		s->window_color_needs_presented_seed && s->window_target_extent.width == 64,
		"failed resize preserves seed and extent");
	g_mock.fail_submit_after = -1;
	CHECK(te4_sdl_gpu_ensure_window_targets(s, 32, 32, &err) == TE4_RENDERER_OK &&
		!s->window_color_needs_presented_seed && s->window_target_extent.width == 32,
		"resize installs cleared images without a stale seed");
	te4_sdl_gpu_destroy(s);
	return 0;
}

static int test_fence_wait_failure_in_end_frame(void)
{
	te4_sdl_gpu_state *s;
	te4_renderer_error err;

	mock_reset();
	s = make_mock_state();
	s->completed_serial = 5u;
	s->pending_serial = 6u;
	s->pending_fence = make_mock_fence();
	s->in_frame = TE4_RENDERER_TRUE;
	s->active_frame.present = TE4_RENDERER_TRUE;
	s->active_frame.submission_serial = 7u;
	s->cmd = SDL_AcquireGPUCommandBuffer(s->device);
	g_mock.fail_wait_fence_after = 0;

	CHECK(te4_sdl_gpu_end_frame(s, &err) == TE4_RENDERER_BACKEND_FAILURE,
		"end_frame propagates fence wait failure");
	CHECK(g_mock.swapchain_acquires == 0,
		"swapchain NOT acquired before previous fence wait");
	CHECK(g_mock.cmd_cancels == 1 && g_mock.cmd_submits == 0,
		"cmd cancelled instead of submitted");
	CHECK(s->cmd == NULL && !s->in_frame, "frame state cleared");
	CHECK(s->completed_serial == 5u && s->pending_fence != NULL &&
		g_mock.fence_releases == 0,
		"serial unchanged and pending_fence retained");
	CHECK(s->fence_sync_failed == TE4_RENDERER_TRUE, "failure latched");

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_fence_retire_on_signaled_poll(void)
{
	te4_sdl_gpu_state *s;

	mock_reset();
	s = make_mock_state();
	s->completed_serial = 10u;
	s->pending_serial = 11u;
	s->pending_fence = make_mock_fence();
	g_mock.query_fence_signaled = true;

	CHECK(te4_sdl_gpu_completed_serial(s) == 11u,
		"completed_serial advances when signaled");
	CHECK(g_mock.fence_queries == 1 && g_mock.fence_waits == 1 &&
		g_mock.fence_releases == 1,
		"signaled poll calls wait to retire command buffer then releases");
	CHECK(s->pending_fence == NULL && !s->fence_sync_failed,
		"fence cleared without failure");

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_pipeline_enables_depth_clip(void)
{
	te4_sdl_gpu_state *s;
	te4_renderer_pipeline_key key;
	te4_renderer_error err;
	te4_renderer_handle handle = { 1u };

	mock_reset();
	s = make_mock_state();
	s->builtin_vert_2d = (SDL_GPUShader *)&dummy_shader;
	s->builtin_frag_vertex_color = (SDL_GPUShader *)&dummy_shader;
	s->builtin_frag_textured_color = (SDL_GPUShader *)&dummy_shader;

	memset(&key, 0, sizeof(key));
	key.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	key.vertex_layout = TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	key.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	key.cull_mode = TE4_RENDERER_CULL_NONE;
	key.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	key.target.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	key.target.sample_count = 1u;

	memset(&err, 0, sizeof(err));
	CHECK(te4_sdl_gpu_create_pipeline(s, handle, &key, &err) == TE4_RENDERER_OK,
		"builtin pipeline creation succeeds");
	CHECK(g_mock.pipeline_creates == 1 && g_mock.last_pipeline_enable_depth_clip,
		"pipeline explicitly sets enable_depth_clip when depth clamping is disabled");

	handle = (te4_renderer_handle){ 2u };
	key.target.has_depth = TE4_RENDERER_TRUE;
	key.target.depth_format = TE4_RENDERER_FORMAT_DEPTH32_FLOAT;
	key.effective_depth_test = TE4_RENDERER_TRUE;
	key.effective_depth_write = TE4_RENDERER_TRUE;
	key.effective_depth_compare = TE4_RENDERER_COMPARE_LESS_EQUAL;
	g_mock.last_pipeline_enable_depth_clip = false;
	CHECK(te4_sdl_gpu_create_pipeline(s, handle, &key, &err) == TE4_RENDERER_OK,
		"depth-enabled pipeline creation succeeds");
	CHECK(g_mock.pipeline_creates == 2 && g_mock.last_pipeline_enable_depth_clip,
		"depth-enabled pipeline also sets enable_depth_clip");

	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_device_create_checks_properties(void)
{
	void *out = NULL;
	te4_renderer_error err;
	int idx;

	mock_reset();
	g_mock.fail_create_props_after = 0;
	memset(&err, 0, sizeof(err));
	CHECK(te4_sdl_gpu_create(NULL, &dummy_window, &out, &err) ==
		TE4_RENDERER_BACKEND_FAILURE,
		"create fails when SDL_CreateProperties returns 0");
	CHECK(out == NULL && err.message[0] != '\0',
		"create_props failure leaves out NULL and preserves error");
	CHECK(g_mock.device_creates == 0 && g_mock.props_creates == 0 &&
		g_mock.props_destroys == 0,
		"no device created or leaked properties on create_props failure");

	for (idx = 0; idx < 6; ++idx) {
		mock_reset();
		g_mock.fail_set_bool_prop_after = idx;
		out = NULL;
		memset(&err, 0, sizeof(err));
		CHECK(te4_sdl_gpu_create(NULL, &dummy_window, &out, &err) ==
			TE4_RENDERER_BACKEND_FAILURE,
			"create fails when SDL_SetBooleanProperty returns false");
		CHECK(out == NULL && err.message[0] != '\0',
			"set_bool failure leaves out NULL and preserves error");
		CHECK(g_mock.device_creates == 0 && g_mock.props_creates == 1 &&
			g_mock.props_destroys == 1 &&
			g_mock.set_bool_prop_calls == idx + 1,
			"set_bool failure destroys properties and aborts before device creation");
	}
	return 0;
}

static int test_index_map_grow_delete_reinsert_and_collision(void)
{
	struct te4_sdl_gpu_index_entry *entries = NULL;
	size_t cap = 0u;
	uint64_t colliders[4];
	size_t found_colliders = 0u;
	uint64_t k;
	size_t i;

	CHECK(te4_sdl_gpu_index_find(entries, cap, 1u) == SIZE_MAX,
		"empty index map returns SIZE_MAX");
	te4_sdl_gpu_index_erase(entries, cap, 1u);

	/* Find 4 distinct keys sharing bucket 0 in a 32-slot table to force
	 * linear-probing collisions and backward-shift deletion. */
	for (k = 1u; k < 100000u && found_colliders < 4u; ++k) {
		if ((te4_sdl_gpu_hash_u64(k) & 31u) == 0u)
			colliders[found_colliders++] = k;
	}
	CHECK(found_colliders == 4u, "found 4 colliding keys for cap=32");
	CHECK(te4_sdl_gpu_index_reserve(&entries, &cap, 4u) && cap == 32u,
		"initial reserve allocates 32 slots");
	for (i = 0u; i < 4u; ++i)
		te4_sdl_gpu_index_set_raw(entries, cap, colliders[i], i + 100u);
	/* Delete first and third in chain; second and fourth must stay reachable. */
	te4_sdl_gpu_index_erase(entries, cap, colliders[0]);
	te4_sdl_gpu_index_erase(entries, cap, colliders[2]);
	CHECK(te4_sdl_gpu_index_find(entries, cap, colliders[0]) == SIZE_MAX &&
		te4_sdl_gpu_index_find(entries, cap, colliders[1]) == 101u &&
		te4_sdl_gpu_index_find(entries, cap, colliders[2]) == SIZE_MAX &&
		te4_sdl_gpu_index_find(entries, cap, colliders[3]) == 103u,
		"backward-shift delete keeps trailing probe chain intact");
	te4_sdl_gpu_index_set_raw(entries, cap, colliders[1], 201u);
	CHECK(te4_sdl_gpu_index_find(entries, cap, colliders[1]) == 201u,
		"in-place value update succeeds without duplicating key");
	te4_sdl_gpu_index_erase(entries, cap, colliders[1]);
	te4_sdl_gpu_index_erase(entries, cap, colliders[3]);

	/* Insert 512 keys (multiple resizes), delete evens, verify, reinsert + grow. */
	for (i = 0u; i < 512u; ++i) {
		CHECK(te4_sdl_gpu_index_reserve(&entries, &cap, i + 1u),
			"reserve succeeds for 512 inserts");
		te4_sdl_gpu_index_set_raw(entries, cap, (uint64_t)(i * 7u + 3u), i);
	}
	CHECK(cap >= 1024u, "load factor <= 0.5 maintained");
	for (i = 0u; i < 512u; i += 2u)
		te4_sdl_gpu_index_erase(entries, cap, (uint64_t)(i * 7u + 3u));
	for (i = 0u; i < 512u; ++i) {
		size_t got = te4_sdl_gpu_index_find(entries, cap,
			(uint64_t)(i * 7u + 3u));
		if ((i & 1u) == 0u)
			CHECK(got == SIZE_MAX, "deleted even key returns SIZE_MAX");
		else
			CHECK(got == i, "surviving odd key retains exact index");
	}
	for (i = 0u; i < 512u; i += 2u) {
		CHECK(te4_sdl_gpu_index_reserve(&entries, &cap, 256u + i / 2u + 1u),
			"reserve succeeds on reinsert");
		te4_sdl_gpu_index_set_raw(entries, cap, (uint64_t)(i * 7u + 3u),
			i + 1000u);
	}
	/* Overflowing reserve fails cleanly without corrupting existing map. */
	CHECK(!te4_sdl_gpu_index_reserve(&entries, &cap, SIZE_MAX / 2u + 1u),
		"overflow reserve returns false");
	for (i = 0u; i < 512u; ++i) {
		size_t want = ((i & 1u) == 0u) ? (i + 1000u) : i;
		CHECK(te4_sdl_gpu_index_find(entries, cap,
			(uint64_t)(i * 7u + 3u)) == want,
			"all keys intact after reinsert and failed overflow reserve");
	}
	free(entries);
	return 0;
}

static int test_end_pass_resets_viewport_scissor_per_draw(void)
{
	te4_sdl_gpu_state *s;
	te4_renderer_handle pipe_h = { 7u };
	te4_renderer_error err;
	te4_sdl_gpu_recorded_draw d0, d1;

	/* 1. Two identical draws on the same pipeline must still call
	 * SetGPUViewport and SetGPUScissor twice, while pipeline/VB/IB bind once. */
	mock_reset();
	s = make_mock_state();
	add_mock_pipeline(s, pipe_h);
	s->in_frame = TE4_RENDERER_TRUE;
	s->cmd = SDL_AcquireGPUCommandBuffer(s->device);
	CHECK(stage_pass_geometry(s, pipe_h, 6u, 6u) == 0, "stage pass 1");
	CHECK(te4_sdl_gpu_ensure_capacity((void **)&s->pass_draws,
			&s->pass_draws_capacity, 2u, sizeof(*s->pass_draws)),
		"grow pass_draws");
	memset(&d0, 0, sizeof(d0));
	d0.pipeline = pipe_h;
	d0.first_vertex = 0u;
	d0.first_index = 0u;
	d0.index_count = 3u;
	d0.state.target_extent.width = s->window_target_extent.width;
	d0.state.target_extent.height = s->window_target_extent.height;
	d0.state.viewport.width = s->window_target_extent.width;
	d0.state.viewport.height = s->window_target_extent.height;
	d0.state.max_depth = 1.0f;
	d1 = d0;
	d1.first_vertex = 3u;
	d1.first_index = 3u;
	s->pass_draws[0] = d0;
	s->pass_draws[1] = d1;
	s->pass_draws_count = 2u;
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_OK, "end_pass 1");
	CHECK(g_mock.set_viewport_calls == 2,
		"identical draws call SDL_SetGPUViewport twice");
	CHECK(g_mock.set_scissor_calls == 2,
		"identical draws call SDL_SetGPUScissor twice");
	CHECK(g_mock.bind_pipeline_calls == 1,
		"identical draws bind pipeline once");
	CHECK(g_mock.bind_vertex_buffers_calls == 1,
		"identical draws bind vertex buffer once");
	CHECK(g_mock.bind_index_buffer_calls == 1,
		"identical draws bind index buffer once");

	/* 2. Draw 0 enables scissor, draw 1 disables scissor -> draw 1 must reset
	 * scissor back to full target (0, 0, target_w, target_h). */
	g_mock.set_viewport_calls = 0;
	g_mock.set_scissor_calls = 0;
	g_mock.bind_pipeline_calls = 0;
	g_mock.bind_vertex_buffers_calls = 0;
	g_mock.bind_index_buffer_calls = 0;
	CHECK(stage_pass_geometry(s, pipe_h, 6u, 6u) == 0, "stage pass 2");
	d0.state.scissor_enabled = TE4_RENDERER_TRUE;
	d0.state.scissor.x = 4u;
	d0.state.scissor.y = 6u;
	d0.state.scissor.width = 12u;
	d0.state.scissor.height = 10u;
	d1.state.scissor_enabled = TE4_RENDERER_FALSE;
	s->pass_draws[0] = d0;
	s->pass_draws[1] = d1;
	s->pass_draws_count = 2u;
	CHECK(te4_sdl_gpu_end_pass(s, &err) == TE4_RENDERER_OK, "end_pass 2");
	CHECK(g_mock.set_scissor_calls == 2,
		"scissor-enabled then disabled calls SDL_SetGPUScissor twice");
	CHECK(g_mock.last_scissor.x == 0 && g_mock.last_scissor.y == 0 &&
		g_mock.last_scissor.w == (int)s->window_target_extent.width &&
		g_mock.last_scissor.h == (int)s->window_target_extent.height,
		"disabled scissor restores full target extent");
	te4_sdl_gpu_destroy(s);
	return assert_no_leaks();
}

static int test_custom_pipeline_health_check(void)
{
	static const char invalid[] = "vkCreateGraphicsPipelines VK_ERROR_INVALID_SHADER_NV";
	SDL_GPUDevice *device = (SDL_GPUDevice *)&dummy_device;
	te4_renderer_error error = {0};

	mock_reset();
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device,
		"vkCreateGraphicsPipelines VK_ERROR_DEVICE_LOST", &error) ==
		TE4_RENDERER_DEVICE_LOST, "device loss remains fatal");
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device,
		"vkCreateGraphicsPipelines VK_ERROR_OUT_OF_DEVICE_MEMORY", &error) ==
		TE4_RENDERER_OUT_OF_MEMORY, "device memory exhaustion remains fatal");
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device,
		"vkCreateGraphicsPipelines VK_ERROR_OUT_OF_HOST_MEMORY", &error) ==
		TE4_RENDERER_OUT_OF_MEMORY && !g_mock.wait_idle_calls,
		"known fatal errors never take the recovery path");
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device,
		"vkCreateGraphicsPipelines VK_ERROR_UNKNOWN additional-detail", &error) ==
		TE4_RENDERER_BACKEND_FAILURE &&
		te4_sdl_gpu_custom_pipeline_failure(device,
		"vkCreateGraphicsPipelines Unhandled VkResult!", &error) ==
		TE4_RENDERER_BACKEND_FAILURE && !g_mock.wait_idle_calls,
		"unknown diagnostics cannot establish shader rejection");
	g_mock.fail_wait_idle = true;
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device, invalid, &error) ==
		TE4_RENDERER_BACKEND_FAILURE && g_mock.wait_idle_calls == 1,
		"failed idle wait prevents optional shader recovery");
	g_mock.fail_wait_idle = false;
	CHECK(te4_sdl_gpu_custom_pipeline_failure(device, invalid, &error) ==
		TE4_RENDERER_PIPELINE_REJECTED && g_mock.wait_idle_calls == 2,
		"only a healthy device permits custom shader rejection");
	return assert_no_leaks();
}

int main(void)
{
	struct {
		const char *name;
		int (*fn)(void);
	} cases[] = {
		{ "custom_pipeline_health_check", test_custom_pipeline_health_check },
		{ "align_u32", test_align_u32 },
		{ "upload_slice_boundaries", test_upload_slice_boundaries },
		{ "geometry_slice_boundaries", test_geometry_slice_boundaries },
		{ "copy_pass_failure_cleanup", test_copy_pass_failure_cleanup },
		{ "readback_resets_arenas", test_readback_resets_arenas },
		{ "fence_wait_failure_latch_via_completed_serial",
			test_fence_wait_failure_latch_via_completed_serial },
		{ "window_present_swap", test_window_present_swap },
		{ "fence_wait_failure_in_end_frame", test_fence_wait_failure_in_end_frame },
		{ "fence_retire_on_signaled_poll", test_fence_retire_on_signaled_poll },
		{ "pipeline_enables_depth_clip", test_pipeline_enables_depth_clip },
		{ "device_create_checks_properties", test_device_create_checks_properties },
		{ "index_map_grow_delete_reinsert_and_collision",
			test_index_map_grow_delete_reinsert_and_collision },
		{ "end_pass_resets_viewport_scissor_per_draw",
			test_end_pass_resets_viewport_scissor_per_draw },
	};
	size_t i;

	for (i = 0; i < sizeof(cases) / sizeof(cases[0]); ++i) {
		if (cases[i].fn() != 0) {
			fprintf(stderr, "FAILED: %s\n", cases[i].name);
			return 1;
		}
		printf("renderer SDL_GPU unit %s: ok\n", cases[i].name);
	}
	printf("ALL SDL_GPU UNIT TESTS PASSED (%zu/%zu)\n",
		sizeof(cases) / sizeof(cases[0]),
		sizeof(cases) / sizeof(cases[0]));
	return 0;
}
