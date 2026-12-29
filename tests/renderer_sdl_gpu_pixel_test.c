#include <SDL3/SDL.h>
#include <SDL3_ttf/SDL_ttf.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef TE4_TEST_WEBGL2
#include "webgl2_backend.h"
#define TEST_BACKEND_NAME "webgl2"
#define TEST_BACKEND_DESC te4_renderer_webgl2_backend_desc
#else
#include "renderer/backend/sdl_gpu/sdl_gpu_backend.h"
#define TEST_BACKEND_NAME "sdl-gpu"
#define TEST_BACKEND_DESC te4_renderer_sdl_gpu_backend_desc
#endif
#include "renderer/geometry.h"
#include "renderer/pipeline.h"
#include "renderer/render_target.h"
#include "renderer/renderer.h"
#include "renderer/renderer_draw.h"
#include "renderer/shader.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"
#include "renderer/texture.h"

#define TEST_W 64u
#define TEST_H 64u

static int fail_status(const char *op, te4_renderer_status st,
	const te4_renderer_error *err)
{
	fprintf(stderr, "SDL_GPU_TEST FAIL: %s (%s): %s\n", op,
		te4_renderer_status_name(st),
		(err && err->message[0]) ? err->message : "(no message)");
	return 1;
}

static uint64_t fnv1a_64(const uint8_t *data, size_t len)
{
	uint64_t h = UINT64_C(14695981039346656037);
	size_t i;
	for (i = 0; i < len; ++i) {
		h ^= data[i];
		h *= UINT64_C(1099511628211);
	}
	return h;
}

static int abs_diff(int a, int b) { return a > b ? a - b : b - a; }

static int check_pixel(const char *label, const uint8_t *buf, uint32_t w,
	uint32_t x, uint32_t y, uint8_t er, uint8_t eg, uint8_t eb, uint8_t ea,
	int tol)
{
	const uint8_t *p = buf + ((size_t)y * w + x) * 4u;
	if (abs_diff(p[0], er) > tol || abs_diff(p[1], eg) > tol ||
		abs_diff(p[2], eb) > tol || abs_diff(p[3], ea) > tol) {
		fprintf(stderr,
			"SDL_GPU_TEST FAIL: %s at (%u,%u) got (%u,%u,%u,%u), expected (%u,%u,%u,%u) tol=%d\n",
			label, x, y, p[0], p[1], p[2], p[3], er, eg, eb, ea, tol);
		return 1;
	}
	return 0;
}

static void fill_quad(te4_renderer_triangle_quad *q,
	float x, float y, float w, float h, float z,
	float r, float g, float b, float a,
	float u0, float v0, float u1, float v1)
{
	te4_renderer_legacy_quad lq;
	memset(&lq, 0, sizeof(lq));
	lq.position[0][0] = x;     lq.position[0][1] = y;     lq.position[0][2] = z;
	lq.position[1][0] = x + w; lq.position[1][1] = y;     lq.position[1][2] = z;
	lq.position[2][0] = x + w; lq.position[2][1] = y + h; lq.position[2][2] = z;
	lq.position[3][0] = x;     lq.position[3][1] = y + h; lq.position[3][2] = z;
	for (int i = 0; i < 4; ++i) {
		lq.color[i][0] = r; lq.color[i][1] = g;
		lq.color[i][2] = b; lq.color[i][3] = a;
	}
	lq.uv[0][0] = u0; lq.uv[0][1] = v0;
	lq.uv[1][0] = u1; lq.uv[1][1] = v0;
	lq.uv[2][0] = u1; lq.uv[2][1] = v1;
	lq.uv[3][0] = u0; lq.uv[3][1] = v1;
	te4_renderer_legacy_quad_to_triangles(&lq, q);
}

static int readback_window(te4_renderer_context *ctx,
	te4_renderer_window_readback_source src, uint8_t *out, size_t bytes,
	uint32_t w, uint32_t h)
{
	te4_renderer_window_readback_desc rb;
	te4_renderer_error err;
	te4_renderer_status st;
	memset(&rb, 0, sizeof(rb));
	rb.source = src;
	rb.target_width = w;
	rb.target_height = h;
	rb.region.width = w;
	rb.region.height = h;
	rb.region.depth = 1;
	rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	rb.row_pitch = (size_t)w * 4u;
	rb.pixels = out;
	rb.byte_count = bytes;
	st = te4_renderer_context_readback_window(ctx, &rb, &err);
	if (st != TE4_RENDERER_OK) return fail_status("readback_window", st, &err);
	return 0;
}

static te4_renderer_status make_pipeline(te4_renderer_context *ctx,
	const te4_renderer_target_signature *sig,
	te4_renderer_builtin_program prog,
	te4_renderer_blend_mode blend,
	te4_renderer_bool depth_test,
	te4_renderer_bool depth_write,
	te4_renderer_handle *out,
	te4_renderer_error *err)
{
	te4_renderer_pipeline_desc d;
	memset(&d, 0, sizeof(d));
	d.builtin_program = prog;
	d.vertex_layout = TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	d.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	d.blend_mode = blend;
	d.depth_test = depth_test;
	d.depth_write = depth_write;
	d.depth_compare = depth_test ?
		TE4_RENDERER_COMPARE_LESS_EQUAL : TE4_RENDERER_COMPARE_ALWAYS;
	d.cull_mode = TE4_RENDERER_CULL_NONE;
	d.target = *sig;
	return te4_renderer_context_create_pipeline(ctx, &d, "test", out, err);
}

#ifdef TE4_TEST_WEBGL2
#include "web_stream_test.h"
#else
static int check_shader_create_status(te4_renderer_context *ctx,
	const char *label, const char *vsrc, const char *fsrc,
	te4_renderer_status expected)
{
	te4_renderer_shader_stage_desc sd;
	te4_renderer_shader_stage_artifact *vs = NULL, *fs = NULL;
	te4_renderer_shader_manifest_source_desc ms[2];
	te4_renderer_shader_manifest_desc md;
	te4_renderer_shader_manifest_diagnostic mdiag;
	te4_renderer_shader_manifest *man = NULL;
	te4_renderer_shader_program_desc pd;
	te4_renderer_shader_program_artifact *art = NULL;
	te4_renderer_handle prog = te4_renderer_null_handle();
	te4_renderer_error err;
	te4_renderer_status st;
	int failed = 1;

	memset(&err, 0, sizeof(err));
	memset(&sd, 0, sizeof(sd));
	sd.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	sd.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sd.source_name = label;
	sd.source = vsrc;
	sd.source_size = strlen(vsrc);
	if ((st = te4_renderer_shader_stage_artifact_create(&sd, &vs)) != TE4_RENDERER_OK) {
		fail_status(label, st, NULL);
		goto done;
	}
	sd.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sd.source = fsrc;
	sd.source_size = strlen(fsrc);
	if ((st = te4_renderer_shader_stage_artifact_create(&sd, &fs)) != TE4_RENDERER_OK) {
		fail_status(label, st, NULL);
		goto done;
	}
	memset(ms, 0, sizeof(ms));
	ms[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	ms[0].source_name = label;
	ms[0].source = vsrc;
	ms[0].source_size = strlen(vsrc);
	ms[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	ms[1].source_name = label;
	ms[1].source = fsrc;
	ms[1].source_size = strlen(fsrc);
	memset(&md, 0, sizeof(md));
	md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	md.sources = ms;
	md.source_count = 2;
	memset(&mdiag, 0, sizeof(mdiag));
	if ((st = te4_renderer_shader_manifest_create(&md, &man, &mdiag)) != TE4_RENDERER_OK) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: %s manifest (%s): %s\n",
			label, te4_renderer_status_name(st), mdiag.message);
		goto done;
	}
	memset(&pd, 0, sizeof(pd));
	pd.debug_label = label;
	pd.vertex_stage = vs;
	pd.fragment_stage = fs;
	pd.manifest = man;
	if ((st = te4_renderer_shader_program_artifact_create(&pd, &art)) != TE4_RENDERER_OK) {
		fail_status(label, st, NULL);
		goto done;
	}
	st = te4_renderer_context_create_shader_program(ctx, art, label, &prog, &err);
	if (st != expected) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: %s expected %s, got %s (%s)\n",
			label, te4_renderer_status_name(expected),
			te4_renderer_status_name(st), err.message);
		goto done;
	}
	if (!te4_renderer_handle_is_null(prog)) {
		st = te4_renderer_context_destroy_shader_program(ctx, prog, &err);
		if (st != TE4_RENDERER_OK) {
			fail_status(label, st, &err);
			goto done;
		}
		prog = te4_renderer_null_handle();
	}
	failed = 0;

done:
	if (!te4_renderer_handle_is_null(prog))
		(void)te4_renderer_context_destroy_shader_program(ctx, prog, NULL);
	if (art) te4_renderer_shader_program_artifact_release(art);
	if (man) te4_renderer_shader_manifest_release(man);
	if (fs) te4_renderer_shader_stage_artifact_release(fs);
	if (vs) te4_renderer_shader_stage_artifact_release(vs);
	return failed;
}
#endif

int main(void)
{
	SDL_Window *window = NULL;
	te4_renderer_context *ctx = NULL;
	te4_renderer_error err;
	te4_renderer_status st;
	te4_renderer_backend_info info;
	te4_renderer_target_signature win_sig;
	uint32_t win_w = 0, win_h = 0;
	uint8_t *buf = NULL;
	uint8_t *buf2 = NULL;
	size_t buf_bytes = 0;
	uint64_t seq = 1;
	int rc = 1;
	bool ttf_inited = false;

	if (!SDL_Init(SDL_INIT_VIDEO)) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: SDL_Init: %s\n", SDL_GetError());
		goto cleanup;
	}
	if (!TTF_Init()) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: TTF_Init: %s\n", SDL_GetError());
		goto cleanup;
	}
	ttf_inited = true;

	/* NOTE: No SDL_WINDOW_OPENGL flag! */
	window = SDL_CreateWindow("te4-sdl-gpu-pixeltest", (int)TEST_W, (int)TEST_H,
		SDL_WINDOW_HIDDEN);
	if (!window) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: SDL_CreateWindow: %s\n",
			SDL_GetError());
		goto cleanup;
	}

	{
		te4_renderer_context_desc cdesc = { "sdl-gpu-pixeltest" };
		te4_renderer_backend_desc bdesc = TEST_BACKEND_DESC(window);
		st = te4_renderer_context_create_for_backend(&cdesc, &bdesc, &ctx, &err);
		if (st != TE4_RENDERER_OK) {
			fail_status("create_for_backend", st, &err);
			goto cleanup;
		}
	}

	if (strcmp(te4_renderer_context_backend_name(ctx), TEST_BACKEND_NAME) != 0) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: unexpected backend name %s\n",
			te4_renderer_context_backend_name(ctx));
		goto cleanup;
	}
	st = te4_renderer_context_query_backend_info(ctx, &info, &err);
	if (st != TE4_RENDERER_OK) { fail_status("query_info", st, &err); goto cleanup; }
	printf("renderer SDL_GPU info: api=%s driver_api=%s vendor=%s device=%s driver=%s\n",
		info.api, info.api_version, info.vendor, info.device, info.driver);

	st = te4_renderer_context_window_target_extent(ctx, &win_w, &win_h, &err);
	if (st != TE4_RENDERER_OK || win_w != TEST_W || win_h != TEST_H) {
		fprintf(stderr, "SDL_GPU_TEST FAIL: window extent %ux%u (status=%s)\n",
			win_w, win_h, te4_renderer_status_name(st));
		goto cleanup;
	}
	st = te4_renderer_context_window_target_signature(ctx, &win_sig);
	if (st != TE4_RENDERER_OK) { fail_status("win_sig", st, NULL); goto cleanup; }

	buf_bytes = (size_t)win_w * win_h * 4u;
	buf = (uint8_t *)calloc(1, buf_bytes);
	buf2 = (uint8_t *)calloc(1, buf_bytes);
	if (!buf || !buf2) goto cleanup;

	/* --- 1. Clear --- */
	{
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd;
		memset(&cd, 0, sizeof(cd));
		cd.clear_color = TE4_RENDERER_TRUE;
		cd.color.r = 32.0f / 255.0f;
		cd.color.g = 96.0f / 255.0f;
		cd.color.b = 160.0f / 255.0f;
		cd.color.a = 224.0f / 255.0f;
		cd.clear_depth = TE4_RENDERER_TRUE;
		cd.depth = 1.0f;
		if ((st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &cd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("clear frame", st, &err);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h)) goto cleanup;
		if (check_pixel("clear TL", buf, win_w, 0, 0, 32, 96, 160, 224, 0) ||
			check_pixel("clear BR", buf, win_w, 63, 63, 32, 96, 160, 224, 0))
			goto cleanup;
		printf("renderer SDL_GPU clear: ok (64x64, hash=%016llx)\n",
			(unsigned long long)fnv1a_64(buf, buf_bytes));
	}

	/* --- 2. Untextured Quad + Scissor + Unscissor + Depth --- */
	{
		te4_renderer_handle pipe_replace = {0}, pipe_depth = {0};
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_TRUE, 1.0f };
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;

		if ((st = make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
				&pipe_replace, &err)) != TE4_RENDERER_OK ||
			(st = make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_TRUE, TE4_RENDERER_TRUE,
				&pipe_depth, &err)) != TE4_RENDERER_OK) {
			fail_status("quad pipelines", st, &err);
			goto cleanup;
		}
		te4_renderer_context_begin_frame(ctx, &fd, &err);
		te4_renderer_context_clear(ctx, &cd, &err);

		/* Scissored red quad [0,64)x[0,64) clipped to [10,20)x[10,20) */
		fill_quad(&q, 0, 0, 64, 64, 0.5f, 1, 0, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pipe_replace;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
		dd.state.scissor_enabled = TE4_RENDERER_TRUE;
		dd.state.scissor.x = 10; dd.state.scissor.y = 10;
		dd.state.scissor.width = 10; dd.state.scissor.height = 10;
		te4_renderer_context_draw_indexed(ctx, &dd, &err);

		/* Unscissored green quad at [30,40)x[10,20) -> proves scissor resets */
		fill_quad(&q, 30, 10, 10, 10, 0.5f, 0, 1, 0, 1, 0, 0, 1, 1);
		te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
		te4_renderer_context_draw_indexed(ctx, &dd, &err);

		/* Depth test: near blue (z=0.25) drawn first, far yellow (z=0.75) drawn second */
		dd.pipeline = pipe_depth;
		fill_quad(&q, 10, 30, 20, 20, 0.25f, 0, 0, 1, 1, 0, 0, 1, 1);
		te4_renderer_context_draw_indexed(ctx, &dd, &err);
		fill_quad(&q, 20, 30, 20, 20, 0.75f, 1, 1, 0, 1, 0, 0, 1, 1);
		te4_renderer_context_draw_indexed(ctx, &dd, &err);

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("quad end_frame", st, &err);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h)) goto cleanup;
		if (check_pixel("bg", buf, win_w, 5, 5, 0, 0, 0, 255, 0) ||
			check_pixel("scissor inside", buf, win_w, 15, 15, 255, 0, 0, 255, 0) ||
			check_pixel("scissor outside", buf, win_w, 25, 15, 0, 0, 0, 255, 0) ||
			check_pixel("unscissored", buf, win_w, 35, 15, 0, 255, 0, 255, 0) ||
			check_pixel("depth near only", buf, win_w, 15, 40, 0, 0, 255, 255, 0) ||
			check_pixel("depth overlap (near wins)", buf, win_w, 25, 40, 0, 0, 255, 255, 0) ||
			check_pixel("depth far only", buf, win_w, 35, 40, 255, 255, 0, 255, 0))
			goto cleanup;
		te4_renderer_context_destroy_pipeline(ctx, pipe_replace, &err);
		te4_renderer_context_destroy_pipeline(ctx, pipe_depth, &err);
		printf("renderer SDL_GPU quad/scissor/depth: ok (hash=%016llx)\n",
			(unsigned long long)fnv1a_64(buf, buf_bytes));
	}

	/* --- 3. Texture upload/sample (BGRA8 swizzle + padded pitch + uv_scale/bias + 3D) --- */
	{
		te4_renderer_texture_desc td;
		te4_renderer_handle tex2d = {0}, tex3d = {0}, pipe_tex = {0};
		/* 2x2 BGRA8 with row_pitch = 16 (8 bytes padding per row):
		 * TL=red (0,0,255,255), TR=green (0,255,0,255),
		 * BL=blue (255,0,0,255), BR=white (255,255,255,255) */
		uint8_t bgra_padded[32];
		memset(bgra_padded, 0xaa, sizeof(bgra_padded));
		bgra_padded[0]=0;   bgra_padded[1]=0;   bgra_padded[2]=255; bgra_padded[3]=255;
		bgra_padded[4]=0;   bgra_padded[5]=255; bgra_padded[6]=0;   bgra_padded[7]=255;
		bgra_padded[16]=255;bgra_padded[17]=0;  bgra_padded[18]=0;  bgra_padded[19]=255;
		bgra_padded[20]=255;bgra_padded[21]=255;bgra_padded[22]=255;bgra_padded[23]=255;

		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 2; td.height = 2; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
		if ((st = te4_renderer_context_create_texture(ctx, &td, "tex2d", &tex2d, &err)) != TE4_RENDERER_OK ||
			(st = make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
				&pipe_tex, &err)) != TE4_RENDERER_OK) {
			fail_status("tex2d create", st, &err);
			goto cleanup;
		}
		{
			te4_renderer_texture_upload_desc up;
			memset(&up, 0, sizeof(up));
			up.texture = tex2d;
			up.region.width = 2; up.region.height = 2; up.region.depth = 1;
			up.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
			up.row_pitch = 16;
			up.slice_pitch = 32;
			up.pixels = bgra_padded;
			up.byte_count = sizeof(bgra_padded);
			if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
				fail_status("tex2d upload", st, &err);
				goto cleanup;
			}
		}
		{
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_FALSE, 1.0f };
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			te4_renderer_context_begin_frame(ctx, &fd, &err);
			te4_renderer_context_clear(ctx, &cd, &err);

			/* Draw full 2x2 texture onto [0,32)x[0,32) */
			fill_quad(&q, 0, 0, 32, 32, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipe_tex;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
			dd.texture_binding_count = 1;
			dd.texture_bindings[0].logical_unit = 0;
			dd.texture_bindings[0].view.texture = tex2d;
			dd.texture_bindings[0].view.uv_scale[0] = 1.0f;
			dd.texture_bindings[0].view.uv_scale[1] = 1.0f;
			dd.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
			dd.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
			dd.texture_bindings[0].sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			dd.texture_bindings[0].sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			dd.texture_bindings[0].sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			te4_renderer_context_draw_indexed(ctx, &dd, &err);

			/* Draw only BR quadrant (white) tinted cyan onto [32,64)x[0,32) via uv_scale/bias */
			fill_quad(&q, 32, 0, 32, 32, 0, 0, 1, 1, 1, 0, 0, 1, 1);
			dd.texture_bindings[0].view.uv_scale[0] = 0.5f;
			dd.texture_bindings[0].view.uv_scale[1] = 0.5f;
			dd.texture_bindings[0].view.uv_bias[0] = 0.5f;
			dd.texture_bindings[0].view.uv_bias[1] = 0.5f;
			te4_renderer_context_draw_indexed(ctx, &dd, &err);

			if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
				fail_status("tex2d end_frame", st, &err);
				goto cleanup;
			}
			if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
					buf_bytes, win_w, win_h)) goto cleanup;
			if (check_pixel("tex TL red", buf, win_w, 8, 8, 255, 0, 0, 255, 0) ||
				check_pixel("tex TR green", buf, win_w, 24, 8, 0, 255, 0, 255, 0) ||
				check_pixel("tex BL blue", buf, win_w, 8, 24, 0, 0, 255, 255, 0) ||
				check_pixel("tex BR white", buf, win_w, 24, 24, 255, 255, 255, 255, 0) ||
				check_pixel("tex uv subrect cyan", buf, win_w, 48, 16, 0, 255, 255, 255, 0))
				goto cleanup;
		}
		/* 3D 2x2x2 upload/readback round-trip */
		{
			uint8_t src3d[32], dst3d[32];
			for (int i = 0; i < 32; ++i) src3d[i] = (uint8_t)(i * 7 + 3);
			td.dimension = TE4_RENDERER_TEXTURE_3D;
			td.depth = 2;
			if ((st = te4_renderer_context_create_texture(ctx, &td, "tex3d", &tex3d, &err)) != TE4_RENDERER_OK) {
				fail_status("tex3d create", st, &err);
				goto cleanup;
			}
			te4_renderer_texture_upload_desc up;
			memset(&up, 0, sizeof(up));
			up.texture = tex3d;
			up.region.width = 2; up.region.height = 2; up.region.depth = 2;
			up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			up.row_pitch = 8; up.slice_pitch = 16;
			up.pixels = src3d; up.byte_count = sizeof(src3d);
			te4_renderer_texture_readback_desc rb;
			memset(&rb, 0, sizeof(rb));
			rb.texture = tex3d;
			rb.region.width = 2; rb.region.height = 2; rb.region.depth = 2;
			rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			rb.row_pitch = 8; rb.slice_pitch = 16;
			rb.pixels = dst3d; rb.byte_count = sizeof(dst3d);
			if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK ||
				(st = te4_renderer_context_readback_texture(ctx, &rb, &err)) != TE4_RENDERER_OK) {
				fail_status("tex3d roundtrip", st, &err);
				goto cleanup;
			}
			if (memcmp(src3d, dst3d, sizeof(src3d)) != 0) {
				fprintf(stderr, "SDL_GPU_TEST FAIL: tex3d readback mismatch\n");
				goto cleanup;
			}
		}
		te4_renderer_context_destroy_texture(ctx, tex2d, &err);
		te4_renderer_context_destroy_texture(ctx, tex3d, &err);
		te4_renderer_context_destroy_pipeline(ctx, pipe_tex, &err);
		printf("renderer SDL_GPU texture (2D BGRA/padded/uv + 3D): ok\n");
	}

	/* --- 4. Alpha / Blend (all 5 modes) --- */
	{
		static const te4_renderer_blend_mode modes[5] = {
			TE4_RENDERER_BLEND_NORMAL,
			TE4_RENDERER_BLEND_SHINY,
			TE4_RENDERER_BLEND_ADDITIVE,
			TE4_RENDERER_BLEND_MIXED,
			TE4_RENDERER_BLEND_REPLACE,
		};
		/* dst=(100,50,25,128), src=(200,100,60,128), sa=128/255≈0.50196 */
		static const uint8_t expected[5][4] = {
			{ 150, 75, 43, 128 },   /* NORMAL: s*sa + d*(1-sa) */
			{ 200, 100, 55, 192 },  /* SHINY: s*sa + d */
			{ 255, 150, 85, 255 },  /* ADDITIVE: s + d */
			{ 250, 125, 72, 192 },  /* MIXED: s + d*(1-sa) */
			{ 200, 100, 60, 128 },  /* REPLACE: s */
		};
		te4_renderer_handle pipes[5];
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE,
			{ 100.0f/255.0f, 50.0f/255.0f, 25.0f/255.0f, 128.0f/255.0f },
			TE4_RENDERER_FALSE, 1.0f
		};
		te4_renderer_context_begin_frame(ctx, &fd, &err);
		te4_renderer_context_clear(ctx, &cd, &err);
		for (int i = 0; i < 5; ++i) {
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			if ((st = make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
					modes[i], TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
					&pipes[i], &err)) != TE4_RENDERER_OK) {
				fail_status("blend pipeline", st, &err);
				goto cleanup;
			}
			fill_quad(&q, (float)(i * 12), 0, 12, 12, 0,
				200.0f/255.0f, 100.0f/255.0f, 60.0f/255.0f, 128.0f/255.0f,
				0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipes[i];
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
			te4_renderer_context_draw_indexed(ctx, &dd, &err);
		}
		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("blend end_frame", st, &err);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h)) goto cleanup;
		for (int i = 0; i < 5; ++i) {
			char lbl[32];
			snprintf(lbl, sizeof(lbl), "blend[%d]", i);
			if (check_pixel(lbl, buf, win_w, (uint32_t)(i * 12 + 6), 6,
					expected[i][0], expected[i][1], expected[i][2], expected[i][3], 1))
				goto cleanup;
			te4_renderer_context_destroy_pipeline(ctx, pipes[i], &err);
		}
		printf("renderer SDL_GPU blend (5 modes): ok\n");
	}

	/* --- 5. Text rendering via SDL3_ttf --- */
	{
		TTF_Font *font = TTF_OpenFont("game/engines/default/data/font/DroidSans.ttf", 20.0f);
		if (!font) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: TTF_OpenFont: %s\n", SDL_GetError());
			goto cleanup;
		}
		SDL_Color white = { 255, 255, 255, 255 };
		SDL_Surface *raw = TTF_RenderText_Blended(font, "Hi", 0, white);
		TTF_CloseFont(font);
		if (!raw) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: TTF_RenderText_Blended: %s\n", SDL_GetError());
			goto cleanup;
		}
		SDL_Surface *surf = (raw->format == SDL_PIXELFORMAT_RGBA32 ||
			raw->format == SDL_PIXELFORMAT_BGRA32) ? raw :
			SDL_ConvertSurface(raw, SDL_PIXELFORMAT_RGBA32);
		if (surf != raw) SDL_DestroySurface(raw);
		if (!surf) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: SDL_ConvertSurface: %s\n", SDL_GetError());
			goto cleanup;
		}

		te4_renderer_texture_desc td;
		te4_renderer_handle tex = {0}, pipe_tex = {0};
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = (uint32_t)surf->w; td.height = (uint32_t)surf->h; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		if ((st = te4_renderer_context_create_texture(ctx, &td, "text", &tex, &err)) != TE4_RENDERER_OK ||
			(st = make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
				TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
				&pipe_tex, &err)) != TE4_RENDERER_OK) {
			fail_status("text create", st, &err);
			SDL_DestroySurface(surf);
			goto cleanup;
		}

		te4_renderer_texture_upload_desc up;
		memset(&up, 0, sizeof(up));
		up.texture = tex;
		up.region.width = (uint32_t)surf->w;
		up.region.height = (uint32_t)surf->h;
		up.region.depth = 1;
		up.source_format = surf->format == SDL_PIXELFORMAT_BGRA32 ?
			TE4_RENDERER_PIXEL_BGRA8_UNORM : TE4_RENDERER_PIXEL_RGBA8_UNORM;
		up.row_pitch = (size_t)surf->pitch;
		up.slice_pitch = (size_t)surf->pitch * (size_t)surf->h;
		up.pixels = surf->pixels;
		up.byte_count = (size_t)surf->pitch * (size_t)surf->h;
		if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
			fail_status("text upload", st, &err);
			SDL_DestroySurface(surf);
			goto cleanup;
		}

		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_FALSE, 1.0f };
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		fill_quad(&q, 4, 4, (float)surf->w, (float)surf->h, 0, 0, 1, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pipe_tex;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
		dd.texture_binding_count = 1;
		dd.texture_bindings[0].logical_unit = 0;
		dd.texture_bindings[0].view.texture = tex;
		dd.texture_bindings[0].view.uv_scale[0] = 1.0f;
		dd.texture_bindings[0].view.uv_scale[1] = 1.0f;
		dd.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
		dd.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
		dd.texture_bindings[0].sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;

		if ((st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &cd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_draw_indexed(ctx, &dd, &err)) != TE4_RENDERER_OK) {
			fail_status("text draw", st, &err);
			SDL_DestroySurface(surf);
			goto cleanup;
		}
		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("text end_frame", st, &err);
			SDL_DestroySurface(surf);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h)) {
			SDL_DestroySurface(surf);
			goto cleanup;
		}
		size_t green_pixels = 0, blended_pixels = 0;
		for (size_t i = 0; i < win_w * win_h; ++i) {
			if (buf[i*4+1] > 200 && buf[i*4+0] == 0 && buf[i*4+2] == 0) ++green_pixels;
			if (buf[i*4+1] > 10 && buf[i*4+1] < 200) ++blended_pixels;
		}
		if (green_pixels < 10 || blended_pixels < 5) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: text rasterization missing (green=%zu blended=%zu)\n",
				green_pixels, blended_pixels);
			SDL_DestroySurface(surf);
			goto cleanup;
		}
		printf("renderer SDL_GPU text (SDL3_ttf %dx%d): ok (lit=%zu aa=%zu, hash=%016llx)\n",
			surf->w, surf->h, green_pixels, blended_pixels,
			(unsigned long long)fnv1a_64(buf, buf_bytes));
		SDL_DestroySurface(surf);
		te4_renderer_context_destroy_texture(ctx, tex, &err);
		te4_renderer_context_destroy_pipeline(ctx, pipe_tex, &err);
	}

	/* --- 6. Offscreen RenderTarget + render-to-sample --- */
	{
		te4_renderer_texture_desc td;
		te4_renderer_handle rt_tex = {0}, rt = {0}, pipe_off = {0}, pipe_win = {0};
		te4_renderer_render_target_desc rtd;
		te4_renderer_render_target_info rti;
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 8; td.height = 6; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
		te4_renderer_context_create_texture(ctx, &td, "rt_tex", &rt_tex, &err);
		memset(&rtd, 0, sizeof(rtd));
		rtd.color_texture = rt_tex;
		te4_renderer_context_create_render_target(ctx, &rtd, "rt", &rt, &err);
		te4_renderer_context_render_target_info(ctx, rt, &rti);
		make_pipeline(ctx, &rti.signature, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pipe_off, &err);
		make_pipeline(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pipe_win, &err);

		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_pass_desc pd;
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
#ifdef TE4_TEST_WEBGL2
		fd.present = TE4_RENDERER_TRUE;
#endif
		te4_renderer_context_begin_frame(ctx, &fd, &err);

		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 8; pd.extent.height = 6;
		pd.color_load = TE4_RENDERER_CLEAR; pd.color_store = TE4_RENDERER_STORE;
		pd.depth_load = TE4_RENDERER_DONT_CARE; pd.depth_store = TE4_RENDERER_DISCARD;
		pd.clear_color.b = 1.0f; pd.clear_color.a = 1.0f;
		if ((st = te4_renderer_context_begin_pass(ctx, &pd, &err)) != TE4_RENDERER_OK) {
			fail_status("offscreen begin_pass", st, &err);
			goto cleanup;
		}
		fill_quad(&q, 0, 0, 4, 3, 0, 1, 0, 0, 1, 0, 0, 1, 1); /* TL red */
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = pipe_off;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		te4_renderer_draw_state_2d(8, 6, &dd.state);
		te4_renderer_context_draw_indexed(ctx, &dd, &err);
		te4_renderer_context_end_pass(ctx, &err);

		/* Sample offscreen RT into window (top-down, no Y-flip!) */
		fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pipe_win;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		te4_renderer_draw_state_2d(win_w, win_h, &dd.state);
		dd.texture_binding_count = 1;
		dd.texture_bindings[0].logical_unit = 0;
		dd.texture_bindings[0].view.texture = rt_tex;
		dd.texture_bindings[0].view.uv_scale[0] = 1.0f;
		dd.texture_bindings[0].view.uv_scale[1] = 1.0f;
		dd.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		te4_renderer_context_draw_indexed(ctx, &dd, &err);

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("offscreen end_frame", st, &err);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h)) goto cleanup;
		if (check_pixel("rt->win TL red", buf, win_w, 8, 8, 255, 0, 0, 255, 0) ||
			check_pixel("rt->win BR blue", buf, win_w, 56, 56, 0, 0, 255, 255, 0))
			goto cleanup;
		te4_renderer_context_destroy_render_target(ctx, rt, &err);
		te4_renderer_context_destroy_texture(ctx, rt_tex, &err);
		te4_renderer_context_destroy_pipeline(ctx, pipe_off, &err);
		te4_renderer_context_destroy_pipeline(ctx, pipe_win, &err);
		printf("renderer SDL_GPU offscreen render-to-sample: ok\n");
	}

	/* --- 7. Window readback CURRENT vs PRESENTED --- */
	{
		te4_renderer_frame_desc fd_pres = { seq++, TE4_RENDERER_TRUE };
		te4_renderer_frame_desc fd_load = { seq++, TE4_RENDERER_TRUE };
		te4_renderer_frame_desc fd_nopres = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc red = { TE4_RENDERER_TRUE, {1, 0, 0, 1}, TE4_RENDERER_FALSE, 1.0f };
		te4_renderer_clear_desc green = { TE4_RENDERER_TRUE, {0, 1, 0, 1}, TE4_RENDERER_FALSE, 1.0f };

		if ((st = te4_renderer_context_begin_frame(ctx, &fd_pres, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &red, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("present red", st, &err);
			goto cleanup;
		}
		te4_renderer_pass_desc load = {0};
		load.extent.width = win_w;
		load.extent.height = win_h;
		load.color_load = TE4_RENDERER_LOAD;
		load.color_store = TE4_RENDERER_STORE;
		load.depth_load = TE4_RENDERER_DONT_CARE;
		load.depth_store = TE4_RENDERER_DISCARD;
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h) ||
			check_pixel("CURRENT after present", buf, win_w, 32, 32, 255, 0, 0, 255, 0))
			goto cleanup;
		if ((st = te4_renderer_context_begin_frame(ctx, &fd_load, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_begin_pass(ctx, &load, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_end_pass(ctx, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("preserve red through LOAD", st, &err);
			goto cleanup;
		}
		if ((st = te4_renderer_context_begin_frame(ctx, &fd_nopres, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &green, &err)) != TE4_RENDERER_OK) {
			fail_status("nopresent green begin/clear", st, &err);
			goto cleanup;
		}
		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_status("nopresent green", st, &err);
			goto cleanup;
		}
		if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
				buf_bytes, win_w, win_h) ||
			readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_PRESENTED, buf2,
				buf_bytes, win_w, win_h))
			goto cleanup;
		if (check_pixel("CURRENT green", buf, win_w, 32, 32, 0, 255, 0, 255, 0) ||
			check_pixel("PRESENTED red", buf2, win_w, 32, 32, 255, 0, 0, 255, 0))
			goto cleanup;
		printf("renderer SDL_GPU window readback CURRENT/PRESENTED: ok\n");
	}


#ifndef TE4_TEST_WEBGL2
	/* --- 8. Custom shader lifecycle & negative paths --- */
	{
		static const char vsrc[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_FrontColor = gl_Color;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
			"}\n";
		static const char fsrc_ok[] =
			"#version 120\n"
			"uniform vec4 u_color;\n"
			"void main() {\n"
			"    gl_FragColor = u_color;\n"
			"}\n";
		static const char fsrc_bad[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_FragColor = vec4(te4_undefined_symbol);\n"
			"}\n";
		te4_renderer_shader_stage_desc sd;
		te4_renderer_shader_stage_artifact *vs = NULL, *fs_ok = NULL, *fs_bad = NULL;
		te4_renderer_shader_manifest_source_desc ms[2];
		te4_renderer_shader_manifest_desc md;
		te4_renderer_shader_manifest_diagnostic mdiag;
		te4_renderer_shader_manifest *man_ok = NULL, *man_bad = NULL;
		te4_renderer_shader_program_desc pd;
		te4_renderer_shader_program_artifact *art_noman = NULL, *art_bad = NULL, *art_ok = NULL;
		te4_renderer_shader_instance *inst = NULL;
		te4_renderer_shader_draw_payload_desc pdesc;
		te4_renderer_shader_draw_payload *payload = NULL;
		te4_renderer_handle prog = {0}, pipe = {0};
		int ok8 = 0;

		memset(&sd, 0, sizeof(sd));
		sd.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
		sd.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
		sd.source_name = "test8.vert";
		sd.source = vsrc;
		sd.source_size = strlen(vsrc);
		if ((st = te4_renderer_shader_stage_artifact_create(&sd, &vs)) != TE4_RENDERER_OK) {
			fail_status("shader8 vs", st, NULL);
			goto cleanup8;
		}
		sd.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		sd.source_name = "test8_ok.frag";
		sd.source = fsrc_ok;
		sd.source_size = strlen(fsrc_ok);
		if ((st = te4_renderer_shader_stage_artifact_create(&sd, &fs_ok)) != TE4_RENDERER_OK) {
			fail_status("shader8 fs_ok", st, NULL);
			goto cleanup8;
		}
		sd.source_name = "test8_bad.frag";
		sd.source = fsrc_bad;
		sd.source_size = strlen(fsrc_bad);
		if ((st = te4_renderer_shader_stage_artifact_create(&sd, &fs_bad)) != TE4_RENDERER_OK) {
			fail_status("shader8 fs_bad", st, NULL);
			goto cleanup8;
		}

		/* 8a. Missing manifest -> TE4_RENDERER_UNSUPPORTED */
		memset(&pd, 0, sizeof(pd));
		pd.debug_label = "test8-noman";
		pd.vertex_stage = vs;
		pd.fragment_stage = fs_ok;
		if ((st = te4_renderer_shader_program_artifact_create(&pd, &art_noman)) != TE4_RENDERER_OK) {
			fail_status("shader8 art_noman", st, NULL);
			goto cleanup8;
		}
		st = te4_renderer_context_create_shader_program(ctx, art_noman, "noman", &prog, &err);
		if (st != TE4_RENDERER_UNSUPPORTED) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: shader8 missing manifest expected UNSUPPORTED, got %s\n",
				te4_renderer_status_name(st));
			goto cleanup8;
		}

		/* 8b. Invalid GLSL -> TE4_RENDERER_UNSUPPORTED */
		memset(ms, 0, sizeof(ms));
		ms[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
		ms[0].source_name = "test8.vert";
		ms[0].source = vsrc;
		ms[0].source_size = strlen(vsrc);
		ms[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		ms[1].source_name = "test8_bad.frag";
		ms[1].source = fsrc_bad;
		ms[1].source_size = strlen(fsrc_bad);
		memset(&md, 0, sizeof(md));
		md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
		md.sources = ms;
		md.source_count = 2;
		memset(&mdiag, 0, sizeof(mdiag));
		if ((st = te4_renderer_shader_manifest_create(&md, &man_bad, &mdiag)) != TE4_RENDERER_OK) {
			fail_status("shader8 man_bad", st, NULL);
			goto cleanup8;
		}
		memset(&pd, 0, sizeof(pd));
		pd.debug_label = "test8-bad";
		pd.vertex_stage = vs;
		pd.fragment_stage = fs_bad;
		pd.manifest = man_bad;
		if ((st = te4_renderer_shader_program_artifact_create(&pd, &art_bad)) != TE4_RENDERER_OK) {
			fail_status("shader8 art_bad", st, NULL);
			goto cleanup8;
		}
		st = te4_renderer_context_create_shader_program(ctx, art_bad, "bad", &prog, &err);
		if (st != TE4_RENDERER_UNSUPPORTED || te4_renderer_context_is_failed(ctx) ||
			!te4_renderer_handle_is_null(prog) || !err.message[0]) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: shader8 invalid GLSL expected UNSUPPORTED, got %s\n",
				te4_renderer_status_name(st));
			goto cleanup8;
		}

		/* 8c. Manifest-only (normalized_program == NULL) auto-normalizes, compiles,
		 * and renders even when payload is released immediately after draw_indexed. */
		ms[1].source_name = "test8_ok.frag";
		ms[1].source = fsrc_ok;
		ms[1].source_size = strlen(fsrc_ok);
		memset(&mdiag, 0, sizeof(mdiag));
		if ((st = te4_renderer_shader_manifest_create(&md, &man_ok, &mdiag)) != TE4_RENDERER_OK) {
			fail_status("shader8 man_ok", st, NULL);
			goto cleanup8;
		}
		memset(&pd, 0, sizeof(pd));
		pd.debug_label = "test8-ok";
		pd.vertex_stage = vs;
		pd.fragment_stage = fs_ok;
		pd.manifest = man_ok;
		pd.normalized_program = NULL;
		if ((st = te4_renderer_shader_program_artifact_create(&pd, &art_ok)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_create_shader_program(ctx, art_ok, "ok", &prog, &err)) != TE4_RENDERER_OK) {
			fail_status("shader8 create ok", st, &err);
			goto cleanup8;
		}
		{
			te4_renderer_pipeline_desc pld;
			memset(&pld, 0, sizeof(pld));
			pld.shader_program = prog;
			pld.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
			pld.vertex_layout = TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
			pld.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
			pld.blend_mode = TE4_RENDERER_BLEND_REPLACE;
			pld.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
			pld.cull_mode = TE4_RENDERER_CULL_NONE;
			pld.target = win_sig;
			if ((st = te4_renderer_context_create_pipeline(ctx, &pld, "test8-pipe", &pipe, &err)) != TE4_RENDERER_OK) {
				fail_status("shader8 pipe", st, &err);
				goto cleanup8;
			}
		}
		{
			size_t sym = 0;
			float col[4] = { 12.0f / 255.0f, 180.0f / 255.0f, 95.0f / 255.0f, 1.0f };
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_FALSE, 1.0f };
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;

			if ((st = te4_renderer_shader_instance_create(art_ok, &inst)) != TE4_RENDERER_OK ||
				!te4_renderer_shader_program_artifact_find_symbol(art_ok, "u_color", &sym) ||
				(st = te4_renderer_shader_instance_set_float_range(inst,
					TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, col, 4)) != TE4_RENDERER_OK) {
				fail_status("shader8 inst", st, NULL);
				goto cleanup8;
			}
			memset(&pdesc, 0, sizeof(pdesc));
			pdesc.instance = inst;
			if ((st = te4_renderer_shader_draw_payload_create(&pdesc, &payload)) != TE4_RENDERER_OK) {
				fail_status("shader8 payload", st, NULL);
				goto cleanup8;
			}
			if ((st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK ||
				(st = te4_renderer_context_clear(ctx, &cd, &err)) != TE4_RENDERER_OK) {
				fail_status("shader8 begin/clear", st, &err);
				goto cleanup8;
			}
			fill_quad(&q, 16, 16, 32, 32, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipe;
			dd.shader_payload = payload;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			if ((st = te4_renderer_draw_state_2d(win_w, win_h, &dd.state)) != TE4_RENDERER_OK ||
				(st = te4_renderer_context_draw_indexed(ctx, &dd, &err)) != TE4_RENDERER_OK) {
				fail_status("shader8 draw", st, &err);
				goto cleanup8;
			}
			/* Release payload, instance, and artifact before end_frame to verify backend retention/borrowing. */
			te4_renderer_shader_draw_payload_release(payload); payload = NULL;
			te4_renderer_shader_instance_destroy(inst); inst = NULL;
			te4_renderer_shader_program_artifact_release(art_ok); art_ok = NULL;
			if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
				fail_status("shader8 end_frame", st, &err);
				goto cleanup8;
			}
			if (readback_window(ctx, TE4_RENDERER_WINDOW_READBACK_CURRENT, buf,
					buf_bytes, win_w, win_h) ||
				check_pixel("shader8 center", buf, win_w, 32, 32, 12, 180, 95, 255, 0) ||
				check_pixel("shader8 corner", buf, win_w, 4, 4, 0, 0, 0, 255, 0))
				goto cleanup8;
		}
		if ((st = te4_renderer_context_destroy_pipeline(ctx, pipe, &err)) != TE4_RENDERER_OK) {
			fail_status("shader8 destroy_pipe", st, &err);
			goto cleanup8;
		}
		pipe = te4_renderer_null_handle();
		if ((st = te4_renderer_context_destroy_shader_program(ctx, prog, &err)) != TE4_RENDERER_OK) {
			fail_status("shader8 destroy_prog", st, &err);
			goto cleanup8;
		}
		prog = te4_renderer_null_handle();

		/* 8d. UBO 4096-byte limit (B1): raw, over-limit, and builtin-uniform pushed over limit. */
		{
			static const char f_min[] =
				"#version 120\nvoid main() { gl_FragColor = vec4(1.0); }\n";
			static const char f_ubo_4096[] =
				"#version 120\nuniform vec4 a[256];\n"
				"void main() { gl_FragColor = a[255]; }\n";
			static const char f_ubo_4112[] =
				"#version 120\nuniform vec4 a[257];\n"
				"void main() { gl_FragColor = a[256]; }\n";
			static const char f_ubo_builtin_ok[] =
				"#version 120\nuniform vec4 a[255];\n"
				"void main() { gl_FragColor = a[254] + vec4(gl_FragCoord.x * 0.0); }\n";
			static const char f_ubo_builtin_over[] =
				"#version 120\nuniform vec4 a[256];\n"
				"void main() { gl_FragColor = a[255] + vec4(gl_FragCoord.x * 0.0); }\n";
			static const char v_ubo_builtin_ok[] =
				"#version 120\nuniform vec4 a[252];\n"
				"void main() { gl_Position = gl_ModelViewProjectionMatrix * (gl_Vertex + a[251]); }\n";
			static const char v_ubo_builtin_over[] =
				"#version 120\nuniform vec4 a[253];\n"
				"void main() { gl_Position = gl_ModelViewProjectionMatrix * (gl_Vertex + a[252]); }\n";
			if (check_shader_create_status(ctx, "ubo-frag-4096", vsrc, f_ubo_4096, TE4_RENDERER_OK) ||
				check_shader_create_status(ctx, "ubo-frag-4112", vsrc, f_ubo_4112, TE4_RENDERER_UNSUPPORTED) ||
				check_shader_create_status(ctx, "ubo-frag-builtin-ok", vsrc, f_ubo_builtin_ok, TE4_RENDERER_OK) ||
				check_shader_create_status(ctx, "ubo-frag-builtin-over", vsrc, f_ubo_builtin_over, TE4_RENDERER_UNSUPPORTED) ||
				check_shader_create_status(ctx, "ubo-vert-builtin-ok", v_ubo_builtin_ok, f_min, TE4_RENDERER_OK) ||
				check_shader_create_status(ctx, "ubo-vert-builtin-over", v_ubo_builtin_over, f_min, TE4_RENDERER_UNSUPPORTED))
				goto cleanup8;
		}

		/* 8e. Per-stage 16-sampler limit (M1): fragment and vertex 16/17 boundaries. */
		{
			static const char f_min[] =
				"#version 120\nvoid main() { gl_FragColor = vec4(1.0); }\n";
			static const char f_samp_16[] =
				"#version 120\nuniform sampler2D a[16];\n"
				"void main() { gl_FragColor = texture2D(a[15], vec2(0.0)); }\n";
			static const char f_samp_17[] =
				"#version 120\nuniform sampler2D a[17];\n"
				"void main() { gl_FragColor = texture2D(a[16], vec2(0.0)); }\n";
			static const char v_samp_16[] =
				"#version 120\nuniform sampler2D a[16];\n"
				"void main() { gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex + texture2D(a[15], vec2(0.0)) * 0.0; }\n";
			static const char v_samp_17[] =
				"#version 120\nuniform sampler2D a[17];\n"
				"void main() { gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex + texture2D(a[16], vec2(0.0)) * 0.0; }\n";
			if (check_shader_create_status(ctx, "samp-frag-16", vsrc, f_samp_16, TE4_RENDERER_OK) ||
				check_shader_create_status(ctx, "samp-frag-17", vsrc, f_samp_17, TE4_RENDERER_UNSUPPORTED) ||
				check_shader_create_status(ctx, "samp-vert-16", v_samp_16, f_min, TE4_RENDERER_OK) ||
				check_shader_create_status(ctx, "samp-vert-17", v_samp_17, f_min, TE4_RENDERER_UNSUPPORTED))
				goto cleanup8;
		}

		printf("renderer SDL_GPU custom shader lifecycle/negatives: ok\n");
		ok8 = 1;

	cleanup8:
		if (payload) te4_renderer_shader_draw_payload_release(payload);
		if (inst) te4_renderer_shader_instance_destroy(inst);
		if (art_ok) te4_renderer_shader_program_artifact_release(art_ok);
		if (art_bad) te4_renderer_shader_program_artifact_release(art_bad);
		if (art_noman) te4_renderer_shader_program_artifact_release(art_noman);
		if (man_ok) te4_renderer_shader_manifest_release(man_ok);
		if (man_bad) te4_renderer_shader_manifest_release(man_bad);
		if (fs_bad) te4_renderer_shader_stage_artifact_release(fs_bad);
		if (fs_ok) te4_renderer_shader_stage_artifact_release(fs_ok);
		if (vs) te4_renderer_shader_stage_artifact_release(vs);
		if (!te4_renderer_handle_is_null(pipe))
			(void)te4_renderer_context_destroy_pipeline(ctx, pipe, NULL);
		if (!te4_renderer_handle_is_null(prog))
			(void)te4_renderer_context_destroy_shader_program(ctx, prog, NULL);
		if (!ok8) goto cleanup;
	}

#endif

	/* --- 8b. Transient upload sub-allocation boundaries (exact 2 MiB, rollover,
	 *         oversized one-shot, consecutive small uploads, post-readback) --- */
	{
		te4_renderer_handle tex_exact = te4_renderer_null_handle();
		te4_renderer_handle tex_over = te4_renderer_null_handle();
		te4_renderer_handle tex_small[4];
		uint8_t *px_exact = NULL;
		uint8_t *px_over = NULL;
		uint8_t *rb_exact = NULL;
		uint8_t *rb_over = NULL;
		uint8_t rb_small[16 * 16 * 4];
		int ok_sub = 0;
		const uint32_t ew = 1024u, eh = 512u; /* exact 2 MiB RGBA8 */
		const uint32_t ow = 1024u, oh = 513u; /* 2,101,248 B > 2 MiB */
		const uint32_t sw[4] = { 1u, 3u, 7u, 13u };
		const uint32_t sh[4] = { 1u, 3u, 5u, 11u };
		const uint8_t sc[4][4] = {
			{ 200, 10, 20, 255 },
			{ 30, 210, 40, 255 },
			{ 50, 60, 220, 255 },
			{ 230, 240, 70, 255 },
		};
		size_t ebytes = (size_t)ew * eh * 4u;
		size_t obytes = (size_t)ow * oh * 4u;
		int si;
		for (si = 0; si < 4; ++si) tex_small[si] = te4_renderer_null_handle();

		px_exact = (uint8_t *)calloc(1, ebytes);
		px_over = (uint8_t *)calloc(1, obytes);
		rb_exact = (uint8_t *)calloc(1, ebytes);
		rb_over = (uint8_t *)calloc(1, obytes);
		if (!px_exact || !px_over || !rb_exact || !rb_over) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: alloc transient suballoc buffers\n");
			goto cleanup_sub;
		}
		{
			size_t i;
			for (i = 0; i < (size_t)ew * eh; ++i) {
				px_exact[i * 4 + 0] = 12;
				px_exact[i * 4 + 1] = 34;
				px_exact[i * 4 + 2] = 56;
				px_exact[i * 4 + 3] = 255;
			}
			px_exact[0] = 251; px_exact[1] = 2; px_exact[2] = 3; px_exact[3] = 255;
			px_exact[ebytes - 4] = 4; px_exact[ebytes - 3] = 252;
			px_exact[ebytes - 2] = 5; px_exact[ebytes - 1] = 255;

			for (i = 0; i < (size_t)ow * oh; ++i) {
				px_over[i * 4 + 0] = 78;
				px_over[i * 4 + 1] = 90;
				px_over[i * 4 + 2] = 112;
				px_over[i * 4 + 3] = 255;
			}
			px_over[0] = 6; px_over[1] = 7; px_over[2] = 253; px_over[3] = 255;
			px_over[obytes - 4] = 254; px_over[obytes - 3] = 8;
			px_over[obytes - 2] = 250; px_over[obytes - 1] = 255;
		}
		{
			te4_renderer_texture_desc td;
			memset(&td, 0, sizeof(td));
			td.dimension = TE4_RENDERER_TEXTURE_2D;
			td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
			td.depth = 1u;
			td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
				TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST |
				TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
			td.width = ew; td.height = eh;
			if ((st = te4_renderer_context_create_texture(ctx, &td, "suballoc-exact", &tex_exact, &err)) != TE4_RENDERER_OK) {
				fail_status("create tex_exact", st, &err);
				goto cleanup_sub;
			}
			td.width = ow; td.height = oh;
			if ((st = te4_renderer_context_create_texture(ctx, &td, "suballoc-over", &tex_over, &err)) != TE4_RENDERER_OK) {
				fail_status("create tex_over", st, &err);
				goto cleanup_sub;
			}
			for (si = 0; si < 4; ++si) {
				td.width = sw[si]; td.height = sh[si];
				if ((st = te4_renderer_context_create_texture(ctx, &td, "suballoc-small", &tex_small[si], &err)) != TE4_RENDERER_OK) {
					fail_status("create tex_small", st, &err);
					goto cleanup_sub;
				}
			}
		}
		/* Single frame: exact 2 MiB + rollover small uploads + oversized one-shot. */
		{
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_texture_upload_desc up;
			if ((st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK) {
				fail_status("suballoc begin_frame", st, &err);
				goto cleanup_sub;
			}
			memset(&up, 0, sizeof(up));
			up.texture = tex_exact;
			up.region.width = ew; up.region.height = eh; up.region.depth = 1u;
			up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			up.row_pitch = (size_t)ew * 4u;
			up.slice_pitch = ebytes;
			up.pixels = px_exact;
			up.byte_count = ebytes;
			if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
				fail_status("upload tex_exact", st, &err);
				goto cleanup_sub;
			}
			for (si = 0; si < 4; ++si) {
				uint8_t sbuf[16 * 16 * 4];
				size_t p, n = (size_t)sw[si] * sh[si];
				for (p = 0; p < n; ++p) memcpy(&sbuf[p * 4], sc[si], 4u);
				memset(&up, 0, sizeof(up));
				up.texture = tex_small[si];
				up.region.width = sw[si]; up.region.height = sh[si]; up.region.depth = 1u;
				up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
				up.row_pitch = (size_t)sw[si] * 4u;
				up.slice_pitch = n * 4u;
				up.pixels = sbuf;
				up.byte_count = n * 4u;
				if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
					fail_status("upload tex_small", st, &err);
					goto cleanup_sub;
				}
			}
			memset(&up, 0, sizeof(up));
			up.texture = tex_over;
			up.region.width = ow; up.region.height = oh; up.region.depth = 1u;
			up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			up.row_pitch = (size_t)ow * 4u;
			up.slice_pitch = obytes;
			up.pixels = px_over;
			up.byte_count = obytes;
			if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
				fail_status("upload tex_over", st, &err);
				goto cleanup_sub;
			}
			/* Mid-frame readback followed by another upload to exercise reset. */
			{
				te4_renderer_texture_readback_desc rb;
				uint8_t after_px[4] = { 99, 188, 77, 255 };
				memset(&rb, 0, sizeof(rb));
				rb.texture = tex_small[0];
				rb.region.width = 1u; rb.region.height = 1u; rb.region.depth = 1u;
				rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
				rb.row_pitch = 4u;
				rb.slice_pitch = 4u;
				rb.pixels = rb_small;
				rb.byte_count = 4u;
				if ((st = te4_renderer_context_readback_texture(ctx, &rb, &err)) != TE4_RENDERER_OK) {
					fail_status("readback tex_small[0] mid-frame", st, &err);
					goto cleanup_sub;
				}
				if (check_pixel("suballoc small[0] pre-reupload", rb_small, 1u, 0u, 0u,
						sc[0][0], sc[0][1], sc[0][2], sc[0][3], 0))
					goto cleanup_sub;
				memset(&up, 0, sizeof(up));
				up.texture = tex_small[0];
				up.region.width = 1u; up.region.height = 1u; up.region.depth = 1u;
				up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
				up.row_pitch = 4u;
				up.slice_pitch = 4u;
				up.pixels = after_px;
				up.byte_count = 4u;
				if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK) {
					fail_status("upload tex_small[0] post-readback", st, &err);
					goto cleanup_sub;
				}
			}
			if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
				fail_status("suballoc end_frame", st, &err);
				goto cleanup_sub;
			}
		}
		{
			te4_renderer_texture_readback_desc rb;
			memset(&rb, 0, sizeof(rb));
			rb.texture = tex_exact;
			rb.region.width = ew; rb.region.height = eh; rb.region.depth = 1u;
			rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			rb.row_pitch = (size_t)ew * 4u;
			rb.slice_pitch = ebytes;
			rb.pixels = rb_exact;
			rb.byte_count = ebytes;
			if ((st = te4_renderer_context_readback_texture(ctx, &rb, &err)) != TE4_RENDERER_OK) {
				fail_status("readback tex_exact", st, &err);
				goto cleanup_sub;
			}
			if (check_pixel("suballoc exact (0,0)", rb_exact, ew, 0u, 0u, 251, 2, 3, 255, 0) ||
				check_pixel("suballoc exact (last)", rb_exact, ew, ew - 1u, eh - 1u, 4, 252, 5, 255, 0))
				goto cleanup_sub;

			rb.texture = tex_over;
			rb.region.width = ow; rb.region.height = oh; rb.region.depth = 1u;
			rb.row_pitch = (size_t)ow * 4u;
			rb.slice_pitch = obytes;
			rb.pixels = rb_over;
			rb.byte_count = obytes;
			if ((st = te4_renderer_context_readback_texture(ctx, &rb, &err)) != TE4_RENDERER_OK) {
				fail_status("readback tex_over", st, &err);
				goto cleanup_sub;
			}
			if (check_pixel("suballoc over (0,0)", rb_over, ow, 0u, 0u, 6, 7, 253, 255, 0) ||
				check_pixel("suballoc over (last)", rb_over, ow, ow - 1u, oh - 1u, 254, 8, 250, 255, 0))
				goto cleanup_sub;

			for (si = 0; si < 4; ++si) {
				const uint8_t *exp = (si == 0) ? (const uint8_t *)"\x63\xbc\x4d\xff" : sc[si];
				size_t nbytes = (size_t)sw[si] * sh[si] * 4u;
				rb.texture = tex_small[si];
				rb.region.width = sw[si]; rb.region.height = sh[si]; rb.region.depth = 1u;
				rb.row_pitch = (size_t)sw[si] * 4u;
				rb.slice_pitch = nbytes;
				rb.pixels = rb_small;
				rb.byte_count = nbytes;
				if ((st = te4_renderer_context_readback_texture(ctx, &rb, &err)) != TE4_RENDERER_OK) {
					fail_status("readback tex_small", st, &err);
					goto cleanup_sub;
				}
				if (check_pixel("suballoc small", rb_small, sw[si], sw[si] - 1u, sh[si] - 1u,
						exp[0], exp[1], exp[2], exp[3], 0))
					goto cleanup_sub;
			}
		}
		printf("renderer SDL_GPU transient upload boundaries: ok\n");
		ok_sub = 1;

	cleanup_sub:
		free(px_exact);
		free(px_over);
		free(rb_exact);
		free(rb_over);
		if (!te4_renderer_handle_is_null(tex_exact))
			(void)te4_renderer_context_destroy_texture(ctx, tex_exact, NULL);
		if (!te4_renderer_handle_is_null(tex_over))
			(void)te4_renderer_context_destroy_texture(ctx, tex_over, NULL);
		for (si = 0; si < 4; ++si) {
			if (!te4_renderer_handle_is_null(tex_small[si]))
				(void)te4_renderer_context_destroy_texture(ctx, tex_small[si], NULL);
		}
		if (!ok_sub) goto cleanup;
	}

#ifdef TE4_TEST_WEBGL2
	/* The browser presents to the existing canvas. Section 7 checks its
	 * logical readback, and the browser harness observes the canvas itself. */
	if (check_browser_stream(ctx, &win_sig, buf, seq)) goto cleanup;
	rc = 0;
	printf("ALL WEBGL2 PIXEL TESTS PASSED (9/9)\n");
#else
	/* Release the hidden-window device before creating a visible-window device
	 * so we do not hold two simultaneous SDL_GPU Vulkan devices on the same display. */
	te4_renderer_context_destroy(ctx);
	ctx = NULL;
	SDL_DestroyWindow(window);
	window = NULL;

	/* --- 9. Visible window real swapchain present --- */
	{
		const char *skip_visible = getenv("TE4_SDL_GPU_SKIP_VISIBLE_PRESENT");
		if (skip_visible && skip_visible[0] != '\0' && strcmp(skip_visible, "0") != 0) {
			printf("renderer SDL_GPU visible window present: skipped (TE4_SDL_GPU_SKIP_VISIBLE_PRESENT=%s)\n",
				skip_visible);
			rc = 0;
			printf("ALL SDL_GPU PIXEL TESTS PASSED (9/10, 1 skipped)\n");
			goto cleanup;
		}
	}
	{
		SDL_Window *vwin = SDL_CreateWindow("te4-sdl-gpu-visible-present",
			(int)win_w, (int)win_h, 0);
		te4_renderer_context *vctx = NULL;
		uint8_t *vbuf = NULL;
		uint32_t vw = 0, vh = 0;
		size_t vbytes = 0;
		if (!vwin) {
			fprintf(stderr, "SDL_GPU_TEST FAIL: visible window: %s\n", SDL_GetError());
			goto cleanup;
		}
		(void)SDL_SyncWindow(vwin);
		SDL_PumpEvents();
		{
			te4_renderer_context_desc vcd = { "visible-present" };
			te4_renderer_backend_desc vbd = te4_renderer_sdl_gpu_backend_desc(vwin);
			st = te4_renderer_context_create_for_backend(&vcd, &vbd, &vctx, &err);
		}
		if (st != TE4_RENDERER_OK) {
			fail_status("visible create", st, &err);
			SDL_DestroyWindow(vwin);
			goto cleanup;
		}
		st = te4_renderer_context_window_target_extent(vctx, &vw, &vh, &err);
		if (st != TE4_RENDERER_OK || vw == 0 || vh == 0) {
			fail_status("visible extent", st, &err);
			te4_renderer_context_destroy(vctx);
			SDL_DestroyWindow(vwin);
			goto cleanup;
		}
		vbytes = (size_t)vw * (size_t)vh * 4u;
		vbuf = (uint8_t *)calloc(1, vbytes);
		if (!vbuf) {
			te4_renderer_context_destroy(vctx);
			SDL_DestroyWindow(vwin);
			goto cleanup;
		}
		{
			te4_renderer_frame_desc fd_pres = { 1, TE4_RENDERER_TRUE };
			te4_renderer_clear_desc mag = { TE4_RENDERER_TRUE, {1, 0, 1, 1}, TE4_RENDERER_FALSE, 1.0f };
			st = te4_renderer_context_begin_frame(vctx, &fd_pres, &err);
			if (st == TE4_RENDERER_OK)
				st = te4_renderer_context_clear(vctx, &mag, &err);
			if (st == TE4_RENDERER_OK)
				st = te4_renderer_context_end_frame(vctx, &err);
		}
		if (st != TE4_RENDERER_OK) {
			fail_status("visible present", st, &err);
			free(vbuf);
			te4_renderer_context_destroy(vctx);
			SDL_DestroyWindow(vwin);
			goto cleanup;
		}
		if (readback_window(vctx, TE4_RENDERER_WINDOW_READBACK_PRESENTED, vbuf,
				vbytes, vw, vh) ||
			check_pixel("VISIBLE PRESENTED magenta", vbuf, vw, vw / 2u, vh / 2u,
				255, 0, 255, 255, 0)) {
			free(vbuf);
			te4_renderer_context_destroy(vctx);
			SDL_DestroyWindow(vwin);
			goto cleanup;
		}
		free(vbuf);
		te4_renderer_context_destroy(vctx);
		SDL_DestroyWindow(vwin);
		printf("renderer SDL_GPU visible window present (%ux%u): ok\n", vw, vh);
	}
	rc = 0;
	printf("ALL SDL_GPU PIXEL TESTS PASSED (10/10)\n");

#endif

cleanup:
	free(buf);
	free(buf2);
	if (ctx) te4_renderer_context_destroy(ctx);
	if (window) SDL_DestroyWindow(window);
	if (ttf_inited) TTF_Quit();
	SDL_Quit();
	return rc;
}
