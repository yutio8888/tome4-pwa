#include <SDL3/SDL.h>
#include <SDL3_ttf/SDL_ttf.h>
#include "glew.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/backend/opengl/opengl_backend.h"
#include "renderer/backend/sdl_gpu/sdl_gpu_backend.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_map_target.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/geometry.h"
#include "renderer/pipeline.h"
#include "renderer/render_target.h"
#include "renderer/renderer.h"
#include "renderer/renderer_draw.h"
#include "renderer/renderer_internal.h"
#include "renderer/shader.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"
#include "renderer/texture.h"

#define DIFF_W 64u
#define DIFF_H 64u
#define DIFF_BYTES ((size_t)DIFF_W * DIFF_H * 4u)
#define NUM_FIXTURES 15

static const char *const FIXTURE_NAMES[NUM_FIXTURES] = {
	"clear",
	"quad_scissor_depth",
	"texture_2d_bgra_padded_uv",
	"blend_5_modes",
	"text_ttf",
	"offscreen_render_to_sample",
	"custom_shader_uniform_tex2d",
	"custom_shader_fragcoord",
	"custom_shader_multitex_3d",
	"offscreen_depth_rt",
	"compat_map_target_outline",
	"compat_texture_draw_bridge",
	"compat_fbo_shader_post_chain",
	"compat_particle_sphere_fan",
	"compat_fbo_fragcoord_orient",
};

static const int FIXTURE_TOLERANCE[NUM_FIXTURES] = {
	0, /* clear */
	0, /* quad_scissor_depth */
	0, /* texture_2d_bgra_padded_uv */
	1, /* blend_5_modes (allow 1-LSB fixed-point rounding across GL/Vulkan) */
	1, /* text_ttf (allow 1-LSB blending rounding across GL/Vulkan) */
	0, /* offscreen_render_to_sample */
	1, /* custom_shader_uniform_tex2d (allow 1-LSB float math rounding) */
	0, /* custom_shader_fragcoord */
	0, /* custom_shader_multitex_3d */
	0, /* offscreen_depth_rt */
	2, /* compat_map_target_outline (allow 1-2 LSB semi-transparent rounding) */
	1, /* compat_texture_draw_bridge (allow 1-LSB fixed-point blend rounding) */
	2, /* compat_fbo_shader_post_chain (allow 1-2 LSB 2-pass float rounding) */
	2, /* compat_particle_sphere_fan (allow 1-2 LSB interpolation/blend rounding) */
	4, /* compat_fbo_fragcoord_orient (allow small trig/refraction rounding across GL/Vulkan) */
};

static const size_t FIXTURE_MAX_DIFF_PIXELS[NUM_FIXTURES] = {
	0,    /* clear */
	0,    /* quad_scissor_depth */
	0,    /* texture_2d_bgra_padded_uv */
	256,  /* blend_5_modes (bounded fraction of 5x12x12=720 blended px) */
	128,  /* text_ttf (bounded fraction of glyph AA px) */
	0,    /* offscreen_render_to_sample */
	256,  /* custom_shader_uniform_tex2d (bounded 1-LSB float rounding) */
	0,    /* custom_shader_fragcoord */
	0,    /* custom_shader_multitex_3d */
	0,    /* offscreen_depth_rt */
	512,  /* compat_map_target_outline (bounded fraction of 3x16x16=768 px) */
	512,  /* compat_texture_draw_bridge (bounded fraction of blended quad px) */
	512,  /* compat_fbo_shader_post_chain (bounded fraction of 2-pass FBO px) */
	512,  /* compat_particle_sphere_fan (bounded fraction of fan/particle px) */
	1024, /* compat_fbo_fragcoord_orient (bounded fraction of underwater/timestop tiles) */
};

typedef struct fixture_outputs {
	uint8_t pixels[NUM_FIXTURES][DIFF_BYTES];
	char backend_name[64];
	te4_renderer_backend_info info;
} fixture_outputs;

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

static int fail_st(const char *backend, const char *op,
	te4_renderer_status st, const te4_renderer_error *err)
{
	fprintf(stderr, "DIFF FAIL [%s]: %s (%s): %s\n", backend, op,
		te4_renderer_status_name(st),
		(err && err->message[0]) ? err->message : "(no message)");
	return 1;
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

static te4_renderer_status make_pipe(te4_renderer_context *ctx,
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
	return te4_renderer_context_create_pipeline(ctx, &d, "diff", out, err);
}

static te4_renderer_status make_custom_pipe(te4_renderer_context *ctx,
	const te4_renderer_target_signature *sig,
	te4_renderer_handle program,
	te4_renderer_blend_mode blend,
	te4_renderer_handle *out,
	te4_renderer_error *err)
{
	te4_renderer_pipeline_desc d;
	memset(&d, 0, sizeof(d));
	d.shader_program = program;
	d.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	d.vertex_layout = TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	d.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	d.blend_mode = blend;
	d.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	d.cull_mode = TE4_RENDERER_CULL_NONE;
	d.target = *sig;
	return te4_renderer_context_create_pipeline(ctx, &d, "diff-custom", out, err);
}

static char *read_text_file(const char *path)
{
	FILE *fp;
	long len;
	char *buf;
	size_t nread;

	fp = fopen(path, "rb");
	if (!fp) return NULL;
	if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
	len = ftell(fp);
	if (len <= 0 || fseek(fp, 0, SEEK_SET) != 0) { fclose(fp); return NULL; }
	buf = (char *)malloc((size_t)len + 1u);
	if (!buf) { fclose(fp); return NULL; }
	nread = fread(buf, 1u, (size_t)len, fp);
	fclose(fp);
	if (nread != (size_t)len) { free(buf); return NULL; }
	buf[len] = '\0';
	return buf;
}

static int expect_rgb_w(const char *tag, const char *label, const uint8_t *buf,
	uint32_t stride_w, uint32_t x, uint32_t y,
	int r, int g, int b, int tol)
{
	const uint8_t *p = buf + ((size_t)y * stride_w + x) * 4u;
	int dr = abs((int)p[0] - r), dg = abs((int)p[1] - g);
	int db = abs((int)p[2] - b);
	if (dr > tol || dg > tol || db > tol) {
		fprintf(stderr,
			"DIFF SEMANTIC FAIL [%s] %s at (%u,%u): got (%u,%u,%u) "
			"expected (%d,%d,%d) tol=%d\n",
			tag, label, x, y, p[0], p[1], p[2], r, g, b, tol);
		return 1;
	}
	return 0;
}

static te4_renderer_status build_custom_program(te4_renderer_context *ctx,
	const char *label,
	const char *vert_src,
	const char *frag_src,
	te4_renderer_shader_program_artifact **out_artifact,
	te4_renderer_handle *out_program,
	te4_renderer_error *err)
{
	te4_renderer_shader_stage_desc sd;
	te4_renderer_shader_stage_artifact *vs = NULL, *fs = NULL;
	te4_renderer_shader_manifest_source_desc ms[2];
	te4_renderer_shader_manifest_desc md;
	te4_renderer_shader_manifest_diagnostic mdiag;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_normalizer_diagnostic ndiag;
	te4_renderer_shader_normalized_program *norm = NULL;
	te4_renderer_shader_program_desc pd;
	te4_renderer_shader_program_artifact *art = NULL;
	te4_renderer_status st;

	*out_artifact = NULL;
	*out_program = te4_renderer_null_handle();
	memset(&sd, 0, sizeof(sd));
	sd.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	sd.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sd.source_name = label;
	sd.source = vert_src;
	sd.source_size = strlen(vert_src);
	st = te4_renderer_shader_stage_artifact_create(&sd, &vs);
	if (st != TE4_RENDERER_OK) goto cleanup;

	sd.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sd.source = frag_src;
	sd.source_size = strlen(frag_src);
	st = te4_renderer_shader_stage_artifact_create(&sd, &fs);
	if (st != TE4_RENDERER_OK) goto cleanup;

	memset(ms, 0, sizeof(ms));
	ms[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	ms[0].source_name = label;
	ms[0].source = vert_src;
	ms[0].source_size = strlen(vert_src);
	ms[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	ms[1].source_name = label;
	ms[1].source = frag_src;
	ms[1].source_size = strlen(frag_src);
	memset(&md, 0, sizeof(md));
	md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	md.sources = ms;
	md.source_count = 2;
	memset(&mdiag, 0, sizeof(mdiag));
	st = te4_renderer_shader_manifest_create(&md, &manifest, &mdiag);
	if (st != TE4_RENDERER_OK) {
		if (err && mdiag.message[0]) snprintf(err->message, sizeof(err->message), "%s", mdiag.message);
		goto cleanup;
	}
	memset(&ndiag, 0, sizeof(ndiag));
	st = te4_renderer_shader_normalize_program(manifest, &norm, &ndiag);
	if (st != TE4_RENDERER_OK) {
		if (err && ndiag.message[0]) snprintf(err->message, sizeof(err->message), "%s", ndiag.message);
		goto cleanup;
	}
	memset(&pd, 0, sizeof(pd));
	pd.debug_label = label;
	pd.vertex_stage = vs;
	pd.fragment_stage = fs;
	pd.manifest = manifest;
	pd.normalized_program = norm;
	st = te4_renderer_shader_program_artifact_create(&pd, &art);
	if (st != TE4_RENDERER_OK) goto cleanup;
	st = te4_renderer_context_create_shader_program(ctx, art, label, out_program, err);
	if (st != TE4_RENDERER_OK) goto cleanup;
	*out_artifact = art;
	art = NULL;

cleanup:
	te4_renderer_shader_program_artifact_release(art);
	te4_renderer_shader_normalized_program_release(norm);
	te4_renderer_shader_manifest_release(manifest);
	te4_renderer_shader_stage_artifact_release(fs);
	te4_renderer_shader_stage_artifact_release(vs);
	return st;
}

static te4_renderer_status build_legacy_shader_program(
	const char *label,
	const char *vert_src,
	const char *frag_src,
	te4_renderer_legacy_shader_program **out_program,
	te4_renderer_error *err)
{
	te4_renderer_shader_manifest_source_desc ms[2];
	te4_renderer_shader_manifest_desc md;
	te4_renderer_shader_manifest_diagnostic mdiag;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_normalizer_diagnostic ndiag;
	te4_renderer_shader_normalized_program *norm = NULL;
	te4_renderer_legacy_shader_program_desc pd;
	te4_renderer_status st;

	*out_program = NULL;
	memset(ms, 0, sizeof(ms));
	ms[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	ms[0].source_name = label;
	ms[0].source = vert_src;
	ms[0].source_size = strlen(vert_src);
	ms[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	ms[1].source_name = label;
	ms[1].source = frag_src;
	ms[1].source_size = strlen(frag_src);
	memset(&md, 0, sizeof(md));
	md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	md.sources = ms;
	md.source_count = 2;
	memset(&mdiag, 0, sizeof(mdiag));
	st = te4_renderer_shader_manifest_create(&md, &manifest, &mdiag);
	if (st != TE4_RENDERER_OK) {
		if (err && mdiag.message[0])
			snprintf(err->message, sizeof(err->message), "%s", mdiag.message);
		goto cleanup;
	}
	memset(&ndiag, 0, sizeof(ndiag));
	st = te4_renderer_shader_normalize_program(manifest, &norm, &ndiag);
	if (st != TE4_RENDERER_OK) {
		if (err && ndiag.message[0])
			snprintf(err->message, sizeof(err->message), "%s", ndiag.message);
		goto cleanup;
	}
	memset(&pd, 0, sizeof(pd));
	pd.debug_label = label;
	pd.vertex_source_name = label;
	pd.vertex_source = vert_src;
	pd.vertex_source_size = strlen(vert_src);
	pd.fragment_source_name = label;
	pd.fragment_source = frag_src;
	pd.fragment_source_size = strlen(frag_src);
	pd.manifest = manifest;
	pd.normalized_program = norm;
	st = te4_renderer_legacy_shader_program_create(&pd, out_program);

cleanup:
	te4_renderer_shader_normalized_program_release(norm);
	te4_renderer_shader_manifest_release(manifest);
	return st;
}

static void set_nearest_binding(te4_renderer_texture_binding *b,
	uint32_t unit, te4_renderer_handle tex)
{
	memset(b, 0, sizeof(*b));
	b->logical_unit = unit;
	b->view.texture = tex;
	b->view.uv_scale[0] = 1.0f;
	b->view.uv_scale[1] = 1.0f;
	b->sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	b->sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	b->sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	b->sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	b->sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
}

static void put_px(uint8_t *buf, uint32_t w, uint32_t x, uint32_t y,
	uint8_t r, uint8_t g, uint8_t b, uint8_t a)
{
	uint8_t *p = buf + ((size_t)y * w + x) * 4u;
	p[0] = r;
	p[1] = g;
	p[2] = b;
	p[3] = a;
}

static void fill_legacy_quad(te4_renderer_legacy_quad *lq,
	float x, float y, float w, float h,
	float r, float g, float b, float a,
	float u0, float v0, float u1, float v1)
{
	memset(lq, 0, sizeof(*lq));
	lq->position[0][0] = x;     lq->position[0][1] = y;
	lq->position[1][0] = x + w; lq->position[1][1] = y;
	lq->position[2][0] = x + w; lq->position[2][1] = y + h;
	lq->position[3][0] = x;     lq->position[3][1] = y + h;
	for (int i = 0; i < 4; ++i) {
		lq->color[i][0] = r;
		lq->color[i][1] = g;
		lq->color[i][2] = b;
		lq->color[i][3] = a;
	}
	lq->uv[0][0] = u0; lq->uv[0][1] = v0;
	lq->uv[1][0] = u1; lq->uv[1][1] = v0;
	lq->uv[2][0] = u1; lq->uv[2][1] = v1;
	lq->uv[3][0] = u0; lq->uv[3][1] = v1;
}

static te4_renderer_status make_rgba_tex(te4_renderer_context *ctx,
	const char *label, uint32_t w, uint32_t h, const uint8_t *pixels,
	te4_renderer_handle *out, te4_renderer_error *err)
{
	te4_renderer_texture_desc td;
	te4_renderer_texture_upload_desc up;
	te4_renderer_status st;

	memset(&td, 0, sizeof(td));
	td.dimension = TE4_RENDERER_TEXTURE_2D;
	td.width = w;
	td.height = h;
	td.depth = 1u;
	td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	st = te4_renderer_context_create_texture(ctx, &td, label, out, err);
	if (st != TE4_RENDERER_OK) return st;

	memset(&up, 0, sizeof(up));
	up.texture = *out;
	up.region.width = w;
	up.region.height = h;
	up.region.depth = 1u;
	up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	up.row_pitch = (size_t)w * 4u;
	up.slice_pitch = (size_t)w * (size_t)h * 4u;
	up.pixels = pixels;
	up.byte_count = up.slice_pitch;
	return te4_renderer_context_upload_texture(ctx, &up, err);
}

static int capture_current(const char *tag, te4_renderer_context *ctx,
	uint8_t *out)
{
	te4_renderer_window_readback_desc rb;
	te4_renderer_error err;
	te4_renderer_status st;
	memset(&rb, 0, sizeof(rb));
	rb.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	rb.target_width = DIFF_W;
	rb.target_height = DIFF_H;
	rb.region.width = DIFF_W;
	rb.region.height = DIFF_H;
	rb.region.depth = 1;
	rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	rb.row_pitch = (size_t)DIFF_W * 4u;
	rb.pixels = out;
	rb.byte_count = DIFF_BYTES;
	st = te4_renderer_context_readback_window(ctx, &rb, &err);
	if (st != TE4_RENDERER_OK) return fail_st(tag, "readback_window", st, &err);
	return 0;
}

static int verify_depth_format_optional(const char *tag,
	te4_renderer_context *ctx,
	const te4_renderer_target_signature *win_sig,
	uint64_t *seq_ptr,
	te4_renderer_format fmt,
	const char *label);

static int expect_px_w(const char *tag, const char *label, const uint8_t *buf,
	uint32_t stride_w, uint32_t x, uint32_t y,
	int r, int g, int b, int a, int tol);

static const uint8_t planet_px[] = {120, 160, 200, 255};

/* Draw the farther sphere last. On a color-only FBO it covers the red
 * sphere. With depth storage the near red sphere must survive. */
static int draw_planets(te4_renderer_context *ctx, te4_renderer_handle target,
	te4_renderer_handle texture, float center_y)
{
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_sphere_mesh mesh = {0};
	te4_renderer_texture_binding binding;
	te4_renderer_error err = {0};
	int failed = 1;
	int layer;

	set_nearest_binding(&binding, 0u, texture);
	if (te4_renderer_legacy_surface_mirror_create(ctx, &mirror, &err) != TE4_RENDERER_OK ||
		te4_renderer_legacy_state_adapter_create(ctx, &state, &err) != TE4_RENDERER_OK ||
		te4_renderer_legacy_texture_draw_bridge_create(ctx, mirror, state, NULL, NULL,
			&bridge, &err) != TE4_RENDERER_OK ||
		te4_renderer_legacy_state_set_target(state, target, 16, 16, 2000, 2000) != TE4_RENDERER_OK ||
		te4_renderer_legacy_state_bind_texture(state, &binding) != TE4_RENDERER_OK ||
		te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_TRUE) != TE4_RENDERER_OK)
		goto done;
	for (layer = 0; layer < 2; ++layer) {
		if (te4_renderer_legacy_sphere_mesh_build(layer ? 304 : 300, 64, 64,
				&mesh, &err) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_load_identity(state) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_translate(state, 1000, center_y, layer ? -350 : 350) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_rotate(state, 120, 0, 1, 0) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_rotate(state, 300, 1, 0, 0) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_rotate(state, 37, 0, 0, 1) != TE4_RENDERER_OK ||
			te4_renderer_legacy_state_set_color(state, 1, layer, layer, 1) != TE4_RENDERER_OK ||
			te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge, &mesh,
				&err) != TE4_RENDERER_LEGACY_DRAW_SUBMITTED)
			goto done;
		te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	}
	failed = 0;
done:
	if (failed) fprintf(stderr, "DIFF FAIL: offscreen spheres: %s\n", err.message);
	te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	return failed;
}

/* The differential harness runs one backend at a time. */
static const te4_renderer_backend_vtable *real_backend;
static unsigned backend_begins;

static te4_renderer_status count_begin_pass(void *state,
	const te4_renderer_pass_desc *pass, te4_renderer_error *error)
{
	++backend_begins;
	return real_backend->begin_pass(state, pass, error);
}

static int expect_passes(const char *tag, const char *label, unsigned expected)
{
	if (backend_begins == expected) return 0;
	fprintf(stderr, "DIFF FAIL [%s] %s: expected %u passes, got %u\n",
		tag, label, expected, backend_begins);
	return 1;
}

static void count_backend_passes(te4_renderer_backend_desc *backend)
{
	static te4_renderer_backend_vtable counted;
	real_backend = backend->vtable;
	counted = *real_backend;
	counted.begin_pass = count_begin_pass;
	backend->vtable = &counted;
}

static int record_all_fixtures(te4_renderer_context *ctx,
	const SDL_Surface *text_surf, fixture_outputs *out)
{
	const char *tag = te4_renderer_context_backend_name(ctx);
	te4_renderer_target_signature win_sig;
	te4_renderer_error err;
	te4_renderer_status st;
	uint64_t seq = 1;

#define CHECK_OK(op, call) \
	do { \
		memset(&err, 0, sizeof(err)); \
		st = (call); \
		if (st != TE4_RENDERER_OK) return fail_st(tag, (op), st, &err); \
	} while (0)

	snprintf(out->backend_name, sizeof(out->backend_name), "%s", tag);
	st = te4_renderer_context_query_backend_info(ctx, &out->info, &err);
	if (st != TE4_RENDERER_OK) return fail_st(tag, "query_info", st, &err);
	st = te4_renderer_context_window_target_signature(ctx, &win_sig);
	if (st != TE4_RENDERER_OK) return fail_st(tag, "win_sig", st, NULL);

	/* 0: clear */
	{
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE,
			{ 32.0f/255.0f, 96.0f/255.0f, 160.0f/255.0f, 224.0f/255.0f },
			TE4_RENDERER_TRUE, 1.0f
		};
		if ((st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &cd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "clear", st, &err);
		if (capture_current(tag, ctx, out->pixels[0])) return 1;
	}

	/* 1: quad_scissor_depth */
	{
		te4_renderer_handle pr = {0}, pd = {0};
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_TRUE, 1.0f };
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;

		if ((st = make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pr, &err)) != TE4_RENDERER_OK ||
			(st = make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_TRUE, TE4_RENDERER_TRUE, &pd, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "quad pipes", st, &err);

		CHECK_OK("begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("clear", te4_renderer_context_clear(ctx, &cd, &err));

		fill_quad(&q, 0, 0, 64, 64, 0.5f, 1, 0, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pr;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
		dd.state.scissor_enabled = TE4_RENDERER_TRUE;
		dd.state.scissor.x = 10; dd.state.scissor.y = 10;
		dd.state.scissor.width = 10; dd.state.scissor.height = 10;
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		fill_quad(&q, 30, 10, 10, 10, 0.5f, 0, 1, 0, 1, 0, 0, 1, 1);
		CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		dd.pipeline = pd;
		fill_quad(&q, 10, 30, 20, 20, 0.25f, 0, 0, 1, 1, 0, 0, 1, 1);
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		fill_quad(&q, 20, 30, 20, 20, 0.75f, 1, 1, 0, 1, 0, 0, 1, 1);
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "quad end_frame", st, &err);
		if (capture_current(tag, ctx, out->pixels[1])) return 1;
		CHECK_OK("destroy_pipeline pr", te4_renderer_context_destroy_pipeline(ctx, pr, &err));
		CHECK_OK("destroy_pipeline pd", te4_renderer_context_destroy_pipeline(ctx, pd, &err));
	}

	/* 2: texture_2d_bgra_padded_uv */
	{
		te4_renderer_texture_desc td;
		te4_renderer_handle tex = {0}, pt = {0};
		uint8_t bgra[32];
		memset(bgra, 0xaa, sizeof(bgra));
		bgra[0]=0;   bgra[1]=0;   bgra[2]=255; bgra[3]=255;
		bgra[4]=0;   bgra[5]=255; bgra[6]=0;   bgra[7]=255;
		bgra[16]=255;bgra[17]=0;  bgra[18]=0;  bgra[19]=255;
		bgra[20]=255;bgra[21]=255;bgra[22]=255;bgra[23]=255;
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 2; td.height = 2; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		if ((st = te4_renderer_context_create_texture(ctx, &td, "t", &tex, &err)) != TE4_RENDERER_OK ||
			(st = make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
				TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pt, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "tex create", st, &err);
		te4_renderer_texture_upload_desc up;
		memset(&up, 0, sizeof(up));
		up.texture = tex;
		up.region.width = 2; up.region.height = 2; up.region.depth = 1;
		up.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
		up.row_pitch = 16; up.slice_pitch = 32;
		up.pixels = bgra; up.byte_count = sizeof(bgra);
		if ((st = te4_renderer_context_upload_texture(ctx, &up, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "tex upload", st, &err);

		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_FALSE, 1.0f };
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		CHECK_OK("begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("clear", te4_renderer_context_clear(ctx, &cd, &err));

		fill_quad(&q, 0, 0, 32, 32, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pt;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
		dd.texture_binding_count = 1;
		dd.texture_bindings[0].logical_unit = 0;
		dd.texture_bindings[0].view.texture = tex;
		dd.texture_bindings[0].view.uv_scale[0] = 1.0f;
		dd.texture_bindings[0].view.uv_scale[1] = 1.0f;
		dd.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		fill_quad(&q, 32, 0, 32, 32, 0, 0, 1, 1, 1, 0, 0, 1, 1);
		dd.texture_bindings[0].view.uv_scale[0] = 0.5f;
		dd.texture_bindings[0].view.uv_scale[1] = 0.5f;
		dd.texture_bindings[0].view.uv_bias[0] = 0.5f;
		dd.texture_bindings[0].view.uv_bias[1] = 0.5f;
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "tex end_frame", st, &err);
		if (capture_current(tag, ctx, out->pixels[2])) return 1;
		CHECK_OK("destroy_texture tex", te4_renderer_context_destroy_texture(ctx, tex, &err));
		CHECK_OK("destroy_pipeline pt", te4_renderer_context_destroy_pipeline(ctx, pt, &err));
	}

	/* 3: blend_5_modes */
	{
		static const te4_renderer_blend_mode modes[5] = {
			TE4_RENDERER_BLEND_NORMAL,
			TE4_RENDERER_BLEND_SHINY,
			TE4_RENDERER_BLEND_ADDITIVE,
			TE4_RENDERER_BLEND_MIXED,
			TE4_RENDERER_BLEND_REPLACE,
		};
		te4_renderer_handle pipes[5];
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE,
			{ 100.0f/255.0f, 50.0f/255.0f, 25.0f/255.0f, 128.0f/255.0f },
			TE4_RENDERER_FALSE, 1.0f
		};
		CHECK_OK("begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("clear", te4_renderer_context_clear(ctx, &cd, &err));
		for (int i = 0; i < 5; ++i) {
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			if ((st = make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
					modes[i], TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pipes[i], &err)) != TE4_RENDERER_OK)
				return fail_st(tag, "blend pipe", st, &err);
			fill_quad(&q, (float)(i * 12), 0, 12, 12, 0,
				200.0f/255.0f, 100.0f/255.0f, 60.0f/255.0f, 128.0f/255.0f,
				0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipes[i];
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
			CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		}
		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "blend end_frame", st, &err);
		if (capture_current(tag, ctx, out->pixels[3])) return 1;
		for (int i = 0; i < 5; ++i)
			CHECK_OK("destroy_pipeline blend", te4_renderer_context_destroy_pipeline(ctx, pipes[i], &err));
	}

	/* 4: text_ttf */
	{
		te4_renderer_texture_desc td;
		te4_renderer_handle tex = {0}, pt = {0};
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = (uint32_t)text_surf->w;
		td.height = (uint32_t)text_surf->h;
		td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		CHECK_OK("create_texture txt", te4_renderer_context_create_texture(ctx, &td, "txt", &tex, &err));
		CHECK_OK("make_pipe txt", make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pt, &err));
		te4_renderer_texture_upload_desc up;
		memset(&up, 0, sizeof(up));
		up.texture = tex;
		up.region.width = (uint32_t)text_surf->w;
		up.region.height = (uint32_t)text_surf->h;
		up.region.depth = 1;
		up.source_format = text_surf->format == SDL_PIXELFORMAT_BGRA32 ?
			TE4_RENDERER_PIXEL_BGRA8_UNORM : TE4_RENDERER_PIXEL_RGBA8_UNORM;
		up.row_pitch = (size_t)text_surf->pitch;
		up.slice_pitch = (size_t)text_surf->pitch * (size_t)text_surf->h;
		up.pixels = text_surf->pixels;
		up.byte_count = up.slice_pitch;
		CHECK_OK("upload_texture txt", te4_renderer_context_upload_texture(ctx, &up, &err));

		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0.1f, 0.2f, 0.3f, 1.0f}, TE4_RENDERER_FALSE, 1.0f };
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		fill_quad(&q, 4, 4, (float)text_surf->w, (float)text_surf->h, 0, 0.9f, 0.8f, 0.2f, 1.0f, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pt;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
		dd.texture_binding_count = 1;
		dd.texture_bindings[0].logical_unit = 0;
		dd.texture_bindings[0].view.texture = tex;
		dd.texture_bindings[0].view.uv_scale[0] = 1.0f;
		dd.texture_bindings[0].view.uv_scale[1] = 1.0f;
		dd.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
		dd.texture_bindings[0].sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		dd.texture_bindings[0].sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;

		CHECK_OK("begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("clear", te4_renderer_context_clear(ctx, &cd, &err));
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "text end_frame", st, &err);
		if (capture_current(tag, ctx, out->pixels[4])) return 1;
		CHECK_OK("destroy_texture tex", te4_renderer_context_destroy_texture(ctx, tex, &err));
		CHECK_OK("destroy_pipeline pt", te4_renderer_context_destroy_pipeline(ctx, pt, &err));
	}

	/* 5: offscreen_render_to_sample */
	{
		te4_renderer_texture_desc td;
		te4_renderer_handle rt_tex = {0}, rt = {0}, poff = {0}, pwin = {0};
		te4_renderer_render_target_desc rtd;
		te4_renderer_render_target_info rti;
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 8; td.height = 6; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
		CHECK_OK("create_texture rt_tex", te4_renderer_context_create_texture(ctx, &td, "rt_tex", &rt_tex, &err));
		memset(&rtd, 0, sizeof(rtd));
		rtd.color_texture = rt_tex;
		CHECK_OK("create_render_target rt", te4_renderer_context_create_render_target(ctx, &rtd, "rt", &rt, &err));
		CHECK_OK("render_target_info rt", te4_renderer_context_render_target_info(ctx, rt, &rti));
		CHECK_OK("make_pipe poff", make_pipe(ctx, &rti.signature, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &poff, &err));
		CHECK_OK("make_pipe pwin", make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pwin, &err));

		te4_renderer_handle child[2], tex[2], copy;
		for (int i = 0; i < 2; ++i) {
			CHECK_OK("child texture", te4_renderer_context_create_texture(ctx, &td, "child", &tex[i], &err));
			rtd.color_texture = tex[i];
			CHECK_OK("child target", te4_renderer_context_create_render_target(ctx, &rtd, "child", &child[i], &err));
		}
		CHECK_OK("copy pipeline", make_pipe(ctx, &rti.signature, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &copy, &err));

		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_pass_desc pd;
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		CHECK_OK("begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err));

		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 8; pd.extent.height = 6;
		pd.color_load = TE4_RENDERER_CLEAR; pd.color_store = TE4_RENDERER_STORE;
		pd.depth_load = TE4_RENDERER_DONT_CARE; pd.depth_store = TE4_RENDERER_DISCARD;
		pd.clear_color.b = 1.0f; pd.clear_color.a = 1.0f;
		/* Each case must reach the backend, even without draws. */
		te4_renderer_pass_desc empty = pd;
		backend_begins = 0;
		empty.color_load = TE4_RENDERER_DONT_CARE;
		empty.color_store = TE4_RENDERER_DISCARD;
		CHECK_OK("discard", te4_renderer_context_begin_pass(ctx, &empty, &err));
		CHECK_OK("end discard", te4_renderer_context_end_pass(ctx, &err));
		empty.color_load = TE4_RENDERER_LOAD;
		CHECK_OK("load discard", te4_renderer_context_begin_pass(ctx, &empty, &err));
		CHECK_OK("end load discard", te4_renderer_context_end_pass(ctx, &err));
		empty.target = te4_renderer_null_handle();
		empty.extent.width = DIFF_W;
		empty.extent.height = DIFF_H;
		empty.color_store = TE4_RENDERER_STORE;
		CHECK_OK("window load", te4_renderer_context_begin_pass(ctx, &empty, &err));
		CHECK_OK("end window load", te4_renderer_context_end_pass(ctx, &err));
		CHECK_OK("flush empty passes", te4_renderer_context_flush(ctx, &err));
		if (expect_passes(tag, "empty actions", 3)) return 1;

		/* Empty CLEAR supplies the blue pixels outside the subsequent LOAD draw. */
		backend_begins = 0;
		CHECK_OK("blue clear", te4_renderer_context_begin_pass(ctx, &pd, &err));
		CHECK_OK("end blue clear", te4_renderer_context_end_pass(ctx, &err));
		pd.color_load = TE4_RENDERER_LOAD;
		if ((st = te4_renderer_context_begin_pass(ctx, &pd, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "offscreen begin_pass", st, &err);
		fill_quad(&q, 0, 0, 4, 3, 0, 1, 0, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state_2d(8x6)", te4_renderer_draw_state_2d(8, 6, &dd.state));
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end_pass offscreen", te4_renderer_context_end_pass(ctx, &err));

		fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pwin;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state_2d", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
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
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end preservation frame", te4_renderer_context_end_frame(ctx, &err));
		if (expect_passes(tag, "preservation", 3) || capture_current(tag, ctx, out->pixels[5]) ||
			expect_px_w(tag, "LOAD red", out->pixels[5], DIFF_W, 8, 8, 255, 0, 0, 255, 0) ||
			expect_px_w(tag, "LOAD preserved blue", out->pixels[5], DIFF_W, 48, 8, 0, 0, 255, 255, 0))
			return 1;

		/* Window clear, full clear, two child passes with two parent
		 * restores each, post-effect clear/draw, window composite. */
		te4_renderer_clear_desc clear = { TE4_RENDERER_TRUE, {0, 0, 0, 1}, win_sig.has_depth, 1.0f };
		fd.sequence = seq++;
		backend_begins = 0;
		CHECK_OK("game frame", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("window clear", te4_renderer_context_clear(ctx, &clear, &err));
		CHECK_OK("window flush", te4_renderer_context_flush(ctx, &err));
		pd.color_load = TE4_RENDERER_CLEAR;
		CHECK_OK("full", te4_renderer_context_begin_pass(ctx, &pd, &err));
		te4_renderer_draw_desc draw = dd;
		CHECK_OK("map state", te4_renderer_draw_state_2d(8, 6, &draw.state));
		for (int i = 0; i < 3; ++i) {
			pd.target = i < 2 ? child[i] : rt;
			pd.clear_color.b = i == 0 ? 1.0f : 0.0f;
			CHECK_OK("map or post", te4_renderer_context_begin_pass(ctx, &pd, &err));
			draw.target = pd.target;
			draw.pipeline = i ? copy : poff;
			draw.texture_binding_count = i ? 1 : 0;
			if (i) draw.texture_bindings[0].view.texture = tex[i - 1];
			if (i)
				fill_quad(&q, 0, 0, 8, 6, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			else
				fill_quad(&q, 0, 0, 4, 3, 0, 1, 0, 0, 1, 0, 0, 1, 1);
			CHECK_OK("map draw", te4_renderer_context_draw_indexed(ctx, &draw, &err));
			CHECK_OK("end map or post", te4_renderer_context_end_pass(ctx, &err));
			if (i < 2)
				CHECK_OK("scope flush", te4_renderer_context_flush(ctx, &err));
			if (i == 1)
				CHECK_OK("end full", te4_renderer_context_end_pass(ctx, &err));
		}
		fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		CHECK_OK("draw_indexed", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK)
			return fail_st(tag, "offscreen end_frame", st, &err);
		printf("[%s] 10 logical segments, %u backend passes\n", tag, backend_begins);
		if (expect_passes(tag, "game frame", 6)) return 1;
		for (int i = 0; i < 2; ++i) {
			CHECK_OK("destroy child", te4_renderer_context_destroy_render_target(ctx, child[i], &err));
			CHECK_OK("destroy child texture", te4_renderer_context_destroy_texture(ctx, tex[i], &err));
		}
		CHECK_OK("destroy copy", te4_renderer_context_destroy_pipeline(ctx, copy, &err));
		if (capture_current(tag, ctx, out->pixels[5])) return 1;
		CHECK_OK("destroy_render_target rt", te4_renderer_context_destroy_render_target(ctx, rt, &err));
		CHECK_OK("destroy_texture rt_tex", te4_renderer_context_destroy_texture(ctx, rt_tex, &err));
		CHECK_OK("destroy_pipeline poff", te4_renderer_context_destroy_pipeline(ctx, poff, &err));
		CHECK_OK("destroy_pipeline pwin", te4_renderer_context_destroy_pipeline(ctx, pwin, &err));
	}

	/* 6: custom_shader_uniform_tex2d (vert vec2 offset + varying + frag sampler2D/vec4/float/mat3) */
	{
		static const char vsrc[] =
			"#version 120\n"
			"uniform vec2 u_offset;\n"
			"varying vec2 v_tag;\n"
			"void main() {\n"
			"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
			"    gl_FrontColor = gl_Color;\n"
			"    v_tag = vec2(gl_MultiTexCoord0.x, gl_MultiTexCoord0.y);\n"
			"    vec4 pos = gl_Vertex;\n"
			"    pos.xy += u_offset;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * pos;\n"
			"}\n";
		static const char fsrc[] =
			"#version 120\n"
			"uniform sampler2D u_tex;\n"
			"uniform vec4 u_tint;\n"
			"uniform float u_mix;\n"
			"uniform mat3 u_swizzle;\n"
			"varying vec2 v_tag;\n"
			"void main() {\n"
			"    vec4 s = texture2D(u_tex, gl_TexCoord[0].xy);\n"
			"    vec3 sw = u_swizzle * s.rgb;\n"
			"    vec3 col = mix(sw * gl_Color.rgb, u_tint.rgb, u_mix);\n"
			"    if (v_tag.x < 0.0) col = vec3(0.0);\n"
			"    gl_FragColor = vec4(col, u_tint.a);\n"
			"}\n";
		te4_renderer_shader_program_artifact *art = NULL;
		te4_renderer_shader_instance *inst = NULL;
		te4_renderer_shader_draw_payload *payload = NULL;
		te4_renderer_handle prog = {0}, pipe = {0}, tex = {0};
		te4_renderer_texture_desc td;
		te4_renderer_texture_upload_desc up;
		te4_renderer_shader_draw_payload_desc pdesc;
		size_t sym = 0;
		/* 2x2 RGBA: TL=(200,40,20,255), TR=(40,200,60,255), BL=(20,60,200,255), BR=(200,200,40,255) */
		uint8_t px[16] = {
			200,  40,  20, 255,   40, 200,  60, 255,
			 20,  60, 200, 255,  200, 200,  40, 255,
		};
		float offset[2] = { 8.0f, 8.0f };
		float tint[4] = { 0.0f, 0.5f, 1.0f, 1.0f };
		float mix_val = 0.25f;
		/* Column-major mat3 that swaps R<->B and keeps G: [0,0,1; 0,1,0; 1,0,0] */
		float swizzle[9] = {
			0.0f, 0.0f, 1.0f,
			0.0f, 1.0f, 0.0f,
			1.0f, 0.0f, 0.0f,
		};
		uint32_t unit0 = 0;

		CHECK_OK("build custom6", build_custom_program(ctx, "custom6", vsrc, fsrc, &art, &prog, &err));
		CHECK_OK("make_custom_pipe6", make_custom_pipe(ctx, &win_sig, prog, TE4_RENDERER_BLEND_REPLACE, &pipe, &err));
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 2; td.height = 2; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED | TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		CHECK_OK("create_tex6", te4_renderer_context_create_texture(ctx, &td, "tex6", &tex, &err));
		memset(&up, 0, sizeof(up));
		up.texture = tex; up.region.width = 2; up.region.height = 2; up.region.depth = 1;
		up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		up.row_pitch = 8; up.slice_pitch = 16; up.pixels = px; up.byte_count = 16;

		CHECK_OK("inst6", te4_renderer_shader_instance_create(art, &inst));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_offset", &sym)) return 1;
		CHECK_OK("set u_offset", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, offset, 2));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_tint", &sym)) return 1;
		CHECK_OK("set u_tint", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, tint, 4));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_mix", &sym)) return 1;
		CHECK_OK("set u_mix", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, &mix_val, 1));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_swizzle", &sym)) return 1;
		CHECK_OK("set u_swizzle", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, swizzle, 9));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_tex", &sym)) return 1;
		CHECK_OK("set u_tex", te4_renderer_shader_instance_set_texture_unit_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, &unit0, 1));
		memset(&pdesc, 0, sizeof(pdesc));
		pdesc.instance = inst;
		CHECK_OK("payload6", te4_renderer_shader_draw_payload_create(&pdesc, &payload));

		{
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_clear_desc cd = { TE4_RENDERER_TRUE, {0.1f, 0.1f, 0.1f, 1.0f}, TE4_RENDERER_FALSE, 1.0f };
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			CHECK_OK("begin_frame6", te4_renderer_context_begin_frame(ctx, &fd, &err));
			CHECK_OK("upload6", te4_renderer_context_upload_texture(ctx, &up, &err));
			CHECK_OK("clear6", te4_renderer_context_clear(ctx, &cd, &err));
			fill_quad(&q, 0, 0, 32, 32, 0, 1.0f, 1.0f, 1.0f, 1.0f, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipe;
			dd.shader_payload = payload;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state6", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
			dd.texture_binding_count = 1;
			set_nearest_binding(&dd.texture_bindings[0], 0, tex);
			CHECK_OK("draw6", te4_renderer_context_draw_indexed(ctx, &dd, &err));
			CHECK_OK("end_frame6", te4_renderer_context_end_frame(ctx, &err));
		}
		if (capture_current(tag, ctx, out->pixels[6])) return 1;
		te4_renderer_shader_draw_payload_release(payload);
		te4_renderer_shader_instance_destroy(inst);
		te4_renderer_shader_program_artifact_release(art);
		CHECK_OK("destroy_tex6", te4_renderer_context_destroy_texture(ctx, tex, &err));
		CHECK_OK("destroy_pipe6", te4_renderer_context_destroy_pipeline(ctx, pipe, &err));
		CHECK_OK("destroy_prog6", te4_renderer_context_destroy_shader_program(ctx, prog, &err));
	}

	/* 7: custom_shader_fragcoord (gl_FragCoord legacy bottom-left on window + offscreen RT) */
	{
		static const char vsrc[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
			"    gl_FrontColor = gl_Color;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
			"}\n";
		static const char fsrc[] =
			"#version 120\n"
			"uniform float u_half;\n"
			"void main() {\n"
			"    float r = (gl_FragCoord.x >= u_half) ? 1.0 : 0.0;\n"
			"    float g = (gl_FragCoord.y >= u_half) ? 1.0 : 0.0;\n"
			"    gl_FragColor = vec4(r, g, 0.25, 1.0);\n"
			"}\n";
		te4_renderer_shader_program_artifact *art = NULL;
		te4_renderer_shader_instance *inst = NULL;
		te4_renderer_shader_draw_payload *pay_win = NULL, *pay_off = NULL;
		te4_renderer_handle prog = {0}, pwin = {0}, poff = {0}, pblit = {0};
		te4_renderer_handle rt_tex = {0}, rt = {0};
		te4_renderer_texture_desc td;
		te4_renderer_render_target_desc rtd;
		te4_renderer_render_target_info rti;
		te4_renderer_shader_draw_payload_desc pdesc;
		size_t sym = 0;
		float half_win = 32.0f, half_off = 8.0f;

		CHECK_OK("build custom7", build_custom_program(ctx, "custom7", vsrc, fsrc, &art, &prog, &err));
		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 16; td.height = 16; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET | TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
		CHECK_OK("create_rt_tex7", te4_renderer_context_create_texture(ctx, &td, "rt7", &rt_tex, &err));
		memset(&rtd, 0, sizeof(rtd));
		rtd.color_texture = rt_tex;
		CHECK_OK("create_rt7", te4_renderer_context_create_render_target(ctx, &rtd, "rt7", &rt, &err));
		CHECK_OK("rt_info7", te4_renderer_context_render_target_info(ctx, rt, &rti));
		CHECK_OK("make_pwin7", make_custom_pipe(ctx, &win_sig, prog, TE4_RENDERER_BLEND_REPLACE, &pwin, &err));
		CHECK_OK("make_poff7", make_custom_pipe(ctx, &rti.signature, prog, TE4_RENDERER_BLEND_REPLACE, &poff, &err));
		CHECK_OK("make_pblit7", make_pipe(ctx, &win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE, &pblit, &err));

		CHECK_OK("inst7", te4_renderer_shader_instance_create(art, &inst));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_half", &sym)) return 1;
		CHECK_OK("set half_win", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, &half_win, 1));
		memset(&pdesc, 0, sizeof(pdesc)); pdesc.instance = inst;
		CHECK_OK("pay_win7", te4_renderer_shader_draw_payload_create(&pdesc, &pay_win));
		CHECK_OK("set half_off", te4_renderer_shader_instance_set_float_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, &half_off, 1));
		CHECK_OK("pay_off7", te4_renderer_shader_draw_payload_create(&pdesc, &pay_off));

		{
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_pass_desc pd;
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			CHECK_OK("begin_frame7", te4_renderer_context_begin_frame(ctx, &fd, &err));

			memset(&pd, 0, sizeof(pd));
			pd.target = rt; pd.extent.width = 16; pd.extent.height = 16;
			pd.color_load = TE4_RENDERER_CLEAR; pd.color_store = TE4_RENDERER_STORE;
			pd.depth_load = TE4_RENDERER_DONT_CARE; pd.depth_store = TE4_RENDERER_DISCARD;
			CHECK_OK("begin_pass7", te4_renderer_context_begin_pass(ctx, &pd, &err));
			fill_quad(&q, 0, 0, 16, 16, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.target = rt; dd.pipeline = poff; dd.shader_payload = pay_off;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state7_off", te4_renderer_draw_state_2d(16, 16, &dd.state));
			CHECK_OK("draw7_off", te4_renderer_context_draw_indexed(ctx, &dd, &err));
			CHECK_OK("end_pass7", te4_renderer_context_end_pass(ctx, &err));

			/* Full-window custom fragcoord quad */
			fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pwin; dd.shader_payload = pay_win;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state7_win", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
			CHECK_OK("draw7_win", te4_renderer_context_draw_indexed(ctx, &dd, &err));

			/* Blit offscreen 16x16 RT into center (24,24..40,40) */
			fill_quad(&q, 24, 24, 16, 16, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pblit;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state7_blit", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
			dd.texture_binding_count = 1;
			set_nearest_binding(&dd.texture_bindings[0], 0, rt_tex);
			CHECK_OK("draw7_blit", te4_renderer_context_draw_indexed(ctx, &dd, &err));
			CHECK_OK("end_frame7", te4_renderer_context_end_frame(ctx, &err));
		}
		if (capture_current(tag, ctx, out->pixels[7])) return 1;
		te4_renderer_shader_draw_payload_release(pay_win);
		te4_renderer_shader_draw_payload_release(pay_off);
		te4_renderer_shader_instance_destroy(inst);
		te4_renderer_shader_program_artifact_release(art);
		CHECK_OK("destroy_rt7", te4_renderer_context_destroy_render_target(ctx, rt, &err));
		CHECK_OK("destroy_rt_tex7", te4_renderer_context_destroy_texture(ctx, rt_tex, &err));
		CHECK_OK("destroy_pwin7", te4_renderer_context_destroy_pipeline(ctx, pwin, &err));
		CHECK_OK("destroy_poff7", te4_renderer_context_destroy_pipeline(ctx, poff, &err));
		CHECK_OK("destroy_pblit7", te4_renderer_context_destroy_pipeline(ctx, pblit, &err));
		CHECK_OK("destroy_prog7", te4_renderer_context_destroy_shader_program(ctx, prog, &err));
	}

	/* 8: custom_shader_multitex_3d (sampler2D[2] array + sampler3D volume texture) */
	{
		static const char vsrc[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
			"}\n";
		static const char fsrc[] =
			"#version 120\n"
			"uniform sampler2D u_tex2[2];\n"
			"uniform sampler3D u_vol;\n"
			"void main() {\n"
			"    vec2 uv = gl_TexCoord[0].xy;\n"
			"    if (uv.y < 0.5) {\n"
			"        if (uv.x < 0.5) gl_FragColor = texture2D(u_tex2[0], vec2(0.5, 0.5));\n"
			"        else gl_FragColor = texture2D(u_tex2[1], vec2(0.5, 0.5));\n"
			"    } else {\n"
			"        float z = (uv.x < 0.5) ? 0.25 : 0.75;\n"
			"        gl_FragColor = texture3D(u_vol, vec3(0.5, 0.5, z));\n"
			"    }\n"
			"}\n";
		te4_renderer_shader_program_artifact *art = NULL;
		te4_renderer_shader_instance *inst = NULL;
		te4_renderer_shader_draw_payload *payload = NULL;
		te4_renderer_handle prog = {0}, pipe = {0}, t0 = {0}, t1 = {0}, t3d = {0};
		te4_renderer_texture_desc td;
		te4_renderer_texture_upload_desc up;
		te4_renderer_shader_draw_payload_desc pdesc;
		size_t sym = 0;
		uint8_t px0[4] = { 240, 30, 10, 255 };
		uint8_t px1[4] = { 10, 230, 50, 255 };
		uint8_t px3d[8] = {
			20, 40, 250, 255,   /* slice z=0 */
			220, 210, 30, 255,  /* slice z=1 */
		};
		uint32_t arr_units[2] = { 0, 1 };
		uint32_t vol_unit = 2;

		CHECK_OK("build custom8", build_custom_program(ctx, "custom8", vsrc, fsrc, &art, &prog, &err));
		CHECK_OK("make_custom_pipe8", make_custom_pipe(ctx, &win_sig, prog, TE4_RENDERER_BLEND_REPLACE, &pipe, &err));

		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 1; td.height = 1; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED | TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		CHECK_OK("create_t0_8", te4_renderer_context_create_texture(ctx, &td, "t0_8", &t0, &err));
		CHECK_OK("create_t1_8", te4_renderer_context_create_texture(ctx, &td, "t1_8", &t1, &err));
		td.dimension = TE4_RENDERER_TEXTURE_3D;
		td.depth = 2;
		CHECK_OK("create_t3d_8", te4_renderer_context_create_texture(ctx, &td, "t3d_8", &t3d, &err));

		CHECK_OK("inst8", te4_renderer_shader_instance_create(art, &inst));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_tex2", &sym)) return 1;
		CHECK_OK("set u_tex2", te4_renderer_shader_instance_set_texture_unit_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 2, arr_units, 2));
		if (!te4_renderer_shader_program_artifact_find_symbol(art, "u_vol", &sym)) return 1;
		CHECK_OK("set u_vol", te4_renderer_shader_instance_set_texture_unit_range(inst, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, sym, 0, 1, &vol_unit, 1));
		memset(&pdesc, 0, sizeof(pdesc)); pdesc.instance = inst;
		CHECK_OK("payload8", te4_renderer_shader_draw_payload_create(&pdesc, &payload));

		{
			te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
			te4_renderer_triangle_quad q;
			te4_renderer_draw_desc dd;
			CHECK_OK("begin_frame8", te4_renderer_context_begin_frame(ctx, &fd, &err));
			memset(&up, 0, sizeof(up));
			up.region.width = 1; up.region.height = 1; up.region.depth = 1;
			up.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			up.row_pitch = 4; up.slice_pitch = 4; up.byte_count = 4;
			up.texture = t0; up.pixels = px0;
			CHECK_OK("up t0_8", te4_renderer_context_upload_texture(ctx, &up, &err));
			up.texture = t1; up.pixels = px1;
			CHECK_OK("up t1_8", te4_renderer_context_upload_texture(ctx, &up, &err));
			up.texture = t3d; up.region.depth = 2; up.byte_count = 8; up.pixels = px3d;
			CHECK_OK("up t3d_8", te4_renderer_context_upload_texture(ctx, &up, &err));

			fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
			memset(&dd, 0, sizeof(dd));
			dd.pipeline = pipe; dd.shader_payload = payload;
			dd.vertices = q.vertices; dd.vertex_count = 4;
			dd.indices = q.indices; dd.index_count = 6;
			CHECK_OK("draw_state8", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
			dd.texture_binding_count = 3;
			set_nearest_binding(&dd.texture_bindings[0], 0, t0);
			set_nearest_binding(&dd.texture_bindings[1], 1, t1);
			set_nearest_binding(&dd.texture_bindings[2], 2, t3d);
			CHECK_OK("draw8", te4_renderer_context_draw_indexed(ctx, &dd, &err));
			CHECK_OK("end_frame8", te4_renderer_context_end_frame(ctx, &err));
		}
		if (capture_current(tag, ctx, out->pixels[8])) return 1;
		te4_renderer_shader_draw_payload_release(payload);
		te4_renderer_shader_instance_destroy(inst);
		te4_renderer_shader_program_artifact_release(art);
		CHECK_OK("destroy_t0_8", te4_renderer_context_destroy_texture(ctx, t0, &err));
		CHECK_OK("destroy_t1_8", te4_renderer_context_destroy_texture(ctx, t1, &err));
		CHECK_OK("destroy_t3d_8", te4_renderer_context_destroy_texture(ctx, t3d, &err));
		CHECK_OK("destroy_pipe8", te4_renderer_context_destroy_pipeline(ctx, pipe, &err));
		CHECK_OK("destroy_prog8", te4_renderer_context_destroy_shader_program(ctx, prog, &err));
	}

	if (verify_depth_format_optional(tag, ctx, &win_sig, &seq,
			TE4_RENDERER_FORMAT_DEPTH16_UNORM, "depth16") != 0)
		return 1;
	if (verify_depth_format_optional(tag, ctx, &win_sig, &seq,
			TE4_RENDERER_FORMAT_DEPTH32_FLOAT, "depth32f") != 0)
		return 1;

	/* 9: offscreen_depth_rt (cross-pass depth STORE/LOAD + depth CLEAR overwrite) */
	{
		te4_renderer_texture_desc td;
		te4_renderer_render_target_desc rtd;
		te4_renderer_render_target_info rti;
		te4_renderer_handle color_tex = {0}, depth_tex = {0}, rt = {0};
		te4_renderer_handle poff = {0}, pwin = {0};
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_pass_desc pd;
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;

		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 16; td.height = 16; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
		CHECK_OK("create_color9", te4_renderer_context_create_texture(ctx, &td, "rt9_color", &color_tex, &err));

		memset(&td, 0, sizeof(td));
		td.dimension = TE4_RENDERER_TEXTURE_2D;
		td.width = 16; td.height = 16; td.depth = 1;
		td.format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
		td.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
		CHECK_OK("create_depth9", te4_renderer_context_create_texture(ctx, &td, "rt9_depth", &depth_tex, &err));

		memset(&rtd, 0, sizeof(rtd));
		rtd.color_texture = color_tex;
		rtd.depth_texture = depth_tex;
		CHECK_OK("create_rt9", te4_renderer_context_create_render_target(ctx, &rtd, "rt9", &rt, &err));
		CHECK_OK("rt_info9", te4_renderer_context_render_target_info(ctx, rt, &rti));
		if (!rti.signature.has_depth ||
			rti.signature.depth_format != TE4_RENDERER_FORMAT_DEPTH24_UNORM) {
			fprintf(stderr, "DIFF FAIL [%s]: rt9 signature missing DEPTH24_UNORM\n", tag);
			return 1;
		}
		CHECK_OK("make_poff9", make_pipe(ctx, &rti.signature,
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_TRUE, TE4_RENDERER_TRUE,
			&poff, &err));
		CHECK_OK("make_pwin9", make_pipe(ctx, &win_sig,
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pwin, &err));

		te4_renderer_handle planet_tex = te4_renderer_null_handle();
		CHECK_OK("planet9", make_rgba_tex(ctx, "planet9", 1, 1, planet_px, &planet_tex, &err));
		CHECK_OK("begin_frame9", te4_renderer_context_begin_frame(ctx, &fd, &err));

		/* Pass A: clear color & depth (1.0), store depth, draw near blue [0..12, 0..16] at z=0.2 */
		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 16; pd.extent.height = 16;
		pd.color_load = TE4_RENDERER_CLEAR; pd.color_store = TE4_RENDERER_STORE;
		pd.clear_color.a = 1.0f;
		pd.depth_load = TE4_RENDERER_CLEAR; pd.depth_store = TE4_RENDERER_STORE;
		pd.clear_depth = 1.0f;
		te4_renderer_pass_desc empty = pd;
		empty.color_load = TE4_RENDERER_LOAD;
		empty.depth_load = TE4_RENDERER_DONT_CARE;
		empty.depth_store = TE4_RENDERER_DISCARD;
		backend_begins = 0;
		CHECK_OK("empty depth", te4_renderer_context_begin_pass(ctx, &empty, &err));
		CHECK_OK("end empty depth", te4_renderer_context_end_pass(ctx, &err));
		CHECK_OK("flush empty depth", te4_renderer_context_flush(ctx, &err));
		if (expect_passes(tag, "depth", 1)) return 1;
		CHECK_OK("begin_pass9_a", te4_renderer_context_begin_pass(ctx, &pd, &err));
		fill_quad(&q, 0, 0, 12, 16, 0.2f, 0, 0, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state9_a", te4_renderer_draw_state_2d(16, 16, &dd.state));
		CHECK_OK("draw9_a", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end_pass9_a", te4_renderer_context_end_pass(ctx, &err));

		/* Pass B: load color & depth, store depth, draw far yellow [4..16, 0..16] at z=0.8 */
		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 16; pd.extent.height = 16;
		pd.color_load = TE4_RENDERER_LOAD; pd.color_store = TE4_RENDERER_STORE;
		pd.depth_load = TE4_RENDERER_LOAD; pd.depth_store = TE4_RENDERER_STORE;
		pd.clear_depth = 1.0f;
		CHECK_OK("begin_pass9_b", te4_renderer_context_begin_pass(ctx, &pd, &err));
		fill_quad(&q, 4, 0, 12, 16, 0.8f, 1, 1, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state9_b", te4_renderer_draw_state_2d(16, 16, &dd.state));
		CHECK_OK("draw9_b", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end_pass9_b", te4_renderer_context_end_pass(ctx, &err));

		/* Pass C: load color, clear depth (1.0), draw far green [0..16, 12..16] at z=0.9 */
		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 16; pd.extent.height = 16;
		pd.color_load = TE4_RENDERER_LOAD; pd.color_store = TE4_RENDERER_STORE;
		pd.depth_load = TE4_RENDERER_CLEAR; pd.depth_store = TE4_RENDERER_STORE;
		pd.clear_depth = 1.0f;
		CHECK_OK("begin_pass9_c", te4_renderer_context_begin_pass(ctx, &pd, &err));
		fill_quad(&q, 0, 12, 16, 4, 0.9f, 0, 1, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state9_c", te4_renderer_draw_state_2d(16, 16, &dd.state));
		CHECK_OK("draw9_c", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end_pass9_c", te4_renderer_context_end_pass(ctx, &err));

		/* Pass D: load color, clear depth to 0.5, z=0.6 rejected (stays blue)
		 * at [0..4, 0..4], z=0.4 accepted (magenta) at [12..16, 0..4] */
		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 16; pd.extent.height = 16;
		pd.color_load = TE4_RENDERER_LOAD; pd.color_store = TE4_RENDERER_STORE;
		pd.depth_load = TE4_RENDERER_CLEAR; pd.depth_store = TE4_RENDERER_STORE;
		pd.clear_depth = 0.5f;
		CHECK_OK("begin_pass9_d", te4_renderer_context_begin_pass(ctx, &pd, &err));
		fill_quad(&q, 0, 0, 4, 4, 0.6f, 1, 0, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state9_d0", te4_renderer_draw_state_2d(16, 16, &dd.state));
		CHECK_OK("draw9_d0", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		fill_quad(&q, 12, 0, 4, 4, 0.4f, 1, 0, 1, 1, 0, 0, 1, 1);
		CHECK_OK("draw_state9_d1", te4_renderer_draw_state_2d(16, 16, &dd.state));
		CHECK_OK("draw9_d1", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		if (draw_planets(ctx, rt, planet_tex, 500)) return 1;
		CHECK_OK("end_pass9_d", te4_renderer_context_end_pass(ctx, &err));

		/* Blit 16x16 offscreen RT to 64x64 window */
		fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pwin;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		CHECK_OK("draw_state9_win", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));
		dd.texture_binding_count = 1;
		set_nearest_binding(&dd.texture_bindings[0], 0, color_tex);
		CHECK_OK("draw9_win", te4_renderer_context_draw_indexed(ctx, &dd, &err));
		CHECK_OK("end_frame9", te4_renderer_context_end_frame(ctx, &err));

		if (capture_current(tag, ctx, out->pixels[9])) return 1;
		CHECK_OK("destroy_planet9", te4_renderer_context_destroy_texture(ctx, planet_tex, &err));
		CHECK_OK("destroy_rt9", te4_renderer_context_destroy_render_target(ctx, rt, &err));
		CHECK_OK("destroy_color9", te4_renderer_context_destroy_texture(ctx, color_tex, &err));
		CHECK_OK("destroy_depth9", te4_renderer_context_destroy_texture(ctx, depth_tex, &err));
		CHECK_OK("destroy_poff9", te4_renderer_context_destroy_pipeline(ctx, poff, &err));
		CHECK_OK("destroy_pwin9", te4_renderer_context_destroy_pipeline(ctx, pwin, &err));
	}

	/* 10: compat_map_target_outline (2-layer map composite + opaque/semi outlines) */
	{
		uint8_t base_px[8 * 8 * 4];
		uint8_t over_px[8 * 8 * 4];
		uint8_t sprite_px[8 * 8 * 4];
		uint8_t comp_px[8 * 8 * 4];
		uint8_t out_opaque_px[8 * 8 * 4];
		uint8_t out_semi_px[8 * 8 * 4];
		te4_renderer_handle base_tex = te4_renderer_null_handle();
		te4_renderer_handle over_tex = te4_renderer_null_handle();
		te4_renderer_handle sprite_tex = te4_renderer_null_handle();
		te4_renderer_handle res_comp = te4_renderer_null_handle();
		te4_renderer_handle res_opaque = te4_renderer_null_handle();
		te4_renderer_handle res_semi = te4_renderer_null_handle();
		te4_renderer_handle pt = te4_renderer_null_handle();
		te4_renderer_legacy_map_layer layers[2];
		te4_renderer_texture_binding sprite_bind;
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE, { 0.0f, 48.0f / 255.0f, 0.0f, 1.0f },
			TE4_RENDERER_FALSE, 1.0f
		};
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;

		memset(base_px, 0, sizeof(base_px));
		put_px(base_px, 8, 1, 1, 240, 20, 10, 255);
		put_px(base_px, 8, 2, 1, 240, 20, 10, 255);
		put_px(base_px, 8, 1, 2, 240, 20, 10, 255);
		put_px(base_px, 8, 2, 2, 240, 20, 10, 255);
		put_px(base_px, 8, 6, 1, 0, 220, 240, 255);
		put_px(base_px, 8, 1, 6, 240, 240, 0, 255);

		memset(over_px, 0, sizeof(over_px));
		for (uint32_t y = 1; y <= 3; ++y) {
			for (uint32_t x = 2; x <= 4; ++x)
				put_px(over_px, 8, x, y, 0, 200, 40, 128);
		}

		memset(sprite_px, 0, sizeof(sprite_px));
		put_px(sprite_px, 8, 1, 1, 255, 255, 255, 255);
		put_px(sprite_px, 8, 1, 2, 255, 255, 255, 255);
		put_px(sprite_px, 8, 1, 3, 255, 255, 255, 255);
		put_px(sprite_px, 8, 2, 3, 255, 255, 255, 255);
		/* N23: adjacent alpha=128 pixels so (+1,0) semi-transparent outline
		 * overlaps a non-opaque source pixel at (6,5). */
		put_px(sprite_px, 8, 5, 5, 255, 255, 255, 128);
		put_px(sprite_px, 8, 6, 5, 0, 200, 100, 128);

		CHECK_OK("tex10 base", make_rgba_tex(ctx, "c10_base", 8, 8, base_px, &base_tex, &err));
		CHECK_OK("tex10 over", make_rgba_tex(ctx, "c10_over", 8, 8, over_px, &over_tex, &err));
		CHECK_OK("tex10 sprite", make_rgba_tex(ctx, "c10_sprite", 8, 8, sprite_px, &sprite_tex, &err));

		memset(layers, 0, sizeof(layers));
		set_nearest_binding(&layers[0].texture, 0, base_tex);
		layers[0].u0 = 0.0f; layers[0].v0 = 0.0f;
		layers[0].u1 = 1.0f; layers[0].v1 = 1.0f;
		set_nearest_binding(&layers[1].texture, 0, over_tex);
		layers[1].u0 = 0.0f; layers[1].v0 = 0.0f;
		layers[1].u1 = 1.0f; layers[1].v1 = 1.0f;

		CHECK_OK("map_layers10", te4_renderer_legacy_map_layers_to_rgba(
			ctx, 8, 8, layers, 2u, comp_px, 8u * 4u, sizeof(comp_px), NULL, &err));

		set_nearest_binding(&sprite_bind, 0, sprite_tex);
		CHECK_OK("outline10_opaque", te4_renderer_legacy_texture_outline_to_rgba(
			ctx, 8, 8, &sprite_bind, 2.0f, 1.0f, 0.0f, 0.0f, 1.0f, 1.0f,
			out_opaque_px, 8u * 4u, sizeof(out_opaque_px), NULL, &err));
		CHECK_OK("outline10_semi", te4_renderer_legacy_texture_outline_to_rgba(
			ctx, 8, 8, &sprite_bind, 1.0f, 0.0f, 1.0f, 0.0f, 1.0f, 128.0f / 255.0f,
			out_semi_px, 8u * 4u, sizeof(out_semi_px), NULL, &err));

		CHECK_OK("tex10 res_comp", make_rgba_tex(ctx, "c10_comp", 8, 8, comp_px, &res_comp, &err));
		CHECK_OK("tex10 res_opaque", make_rgba_tex(ctx, "c10_op", 8, 8, out_opaque_px, &res_opaque, &err));
		CHECK_OK("tex10 res_semi", make_rgba_tex(ctx, "c10_semi", 8, 8, out_semi_px, &res_semi, &err));
		CHECK_OK("pipe10", make_pipe(ctx, &win_sig,
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pt, &err));

		/* Blit all 3 readbacks 2x nearest with REPLACE so RGBA (incl. alpha)
		 * is preserved verbatim; keep row y=63 untouched dark green for bg_diff. */
		CHECK_OK("begin_frame10", te4_renderer_context_begin_frame(ctx, &fd, &err));
		CHECK_OK("clear10", te4_renderer_context_clear(ctx, &cd, &err));
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pt;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		dd.texture_binding_count = 1;
		CHECK_OK("draw_state10", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state));

		fill_quad(&q, 4, 4, 16, 16, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		set_nearest_binding(&dd.texture_bindings[0], 0, res_comp);
		CHECK_OK("draw10_comp", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		fill_quad(&q, 36, 4, 16, 16, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		set_nearest_binding(&dd.texture_bindings[0], 0, res_opaque);
		CHECK_OK("draw10_opaque", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		fill_quad(&q, 4, 36, 16, 16, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		set_nearest_binding(&dd.texture_bindings[0], 0, res_semi);
		CHECK_OK("draw10_semi", te4_renderer_context_draw_indexed(ctx, &dd, &err));

		CHECK_OK("end_frame10", te4_renderer_context_end_frame(ctx, &err));
		if (capture_current(tag, ctx, out->pixels[10])) return 1;

		CHECK_OK("destroy10 base", te4_renderer_context_destroy_texture(ctx, base_tex, &err));
		CHECK_OK("destroy10 over", te4_renderer_context_destroy_texture(ctx, over_tex, &err));
		CHECK_OK("destroy10 sprite", te4_renderer_context_destroy_texture(ctx, sprite_tex, &err));
		CHECK_OK("destroy10 res_comp", te4_renderer_context_destroy_texture(ctx, res_comp, &err));
		CHECK_OK("destroy10 res_opaque", te4_renderer_context_destroy_texture(ctx, res_opaque, &err));
		CHECK_OK("destroy10 res_semi", te4_renderer_context_destroy_texture(ctx, res_semi, &err));
		CHECK_OK("destroy10 pt", te4_renderer_context_destroy_pipeline(ctx, pt, &err));
	}

	/* 11: compat_texture_draw_bridge (vertex-color, sub-rect UV normal/additive,
	 * model_matrix triangle batch, and hardware scissor clipping) */
	{
		static const uint8_t atlas_px[2 * 2 * 4] = {
			200,  40,  20, 255,   40, 200,  80, 255,
			 20,  80, 220, 255,  240, 220,  40, 255,
		};
		static const float vc_pos[8] = {
			0.0f, 0.0f,  16.0f, 0.0f,  16.0f, 16.0f,  0.0f, 16.0f,
		};
		static const float vc_col[16] = {
			216.0f/255.0f, 104.0f/255.0f, 40.0f/255.0f, 128.0f/255.0f,
			216.0f/255.0f, 104.0f/255.0f, 40.0f/255.0f, 128.0f/255.0f,
			216.0f/255.0f, 104.0f/255.0f, 40.0f/255.0f, 128.0f/255.0f,
			216.0f/255.0f, 104.0f/255.0f, 40.0f/255.0f, 128.0f/255.0f,
		};
		static const float unit_uv[8] = {
			0.0f, 0.0f,  1.0f, 0.0f,  1.0f, 1.0f,  0.0f, 1.0f,
		};
		static const float tri_pos[8] = {
			0.0f, 0.0f,  4.0f, 0.0f,  4.0f, 4.0f,  0.0f, 4.0f,
		};
		static const float tri_col[16] = {
			1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
			1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
		};
		static const uint16_t tri_idx[6] = { 0, 1, 2, 0, 2, 3 };
		te4_renderer_handle atlas_tex = te4_renderer_null_handle();
		te4_renderer_legacy_surface_mirror *mirror = NULL;
		te4_renderer_legacy_state_adapter *state = NULL;
		te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
		te4_renderer_texture_binding sub_bind, id_bind;
		te4_renderer_legacy_vertex_color_quad_batch_desc vdesc;
		te4_renderer_legacy_resolved_texture_quad_desc rdesc;
		te4_renderer_legacy_triangle_batch_desc tdesc;
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE,
			{ 16.0f / 255.0f, 24.0f / 255.0f, 40.0f / 255.0f, 1.0f },
			TE4_RENDERER_FALSE, 1.0f
		};
		te4_renderer_legacy_draw_result dres;
		int f11_rc = 1;

		CHECK_OK("tex11 atlas", make_rgba_tex(ctx, "c11_atlas", 2, 2, atlas_px, &atlas_tex, &err));
		CHECK_OK("mirror11", te4_renderer_legacy_surface_mirror_create(ctx, &mirror, &err));
		if ((st = te4_renderer_legacy_state_adapter_create(ctx, &state, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_texture_draw_bridge_create(
				ctx, mirror, state, NULL, NULL, &bridge, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_begin_frame(ctx, &fd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_context_clear(ctx, &cd, &err)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_set_target(state,
				te4_renderer_null_handle(), DIFF_W, DIFF_H,
				(float)DIFF_W, (float)DIFF_H)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_set_blend_mode(state,
				TE4_RENDERER_BLEND_NORMAL)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_set_depth_test(state,
				TE4_RENDERER_FALSE)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_set_scissor(state,
				TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f, 0.0f)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 setup", st, &err);
			goto done11;
		}

		/* A: vertex-color quad (BLEND_NORMAL, unit 0 marked legacy-only) */
		if ((st = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
				state, 0u)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 mark_legacy", st, &err);
			goto done11;
		}
		memset(&vdesc, 0, sizeof(vdesc));
		vdesc.positions = vc_pos;
		vdesc.colors = vc_col;
		vdesc.uvs = unit_uv;
		vdesc.vertex_count = 4u;
		vdesc.translation_x = 4.0f;
		vdesc.translation_y = 4.0f;
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &vdesc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: bridge11 vertex-color quad result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done11;
		}

		/* B: textured quad with TextureView sub-rect (TR green) + tint (BLEND_NORMAL) */
		set_nearest_binding(&sub_bind, 0u, atlas_tex);
		sub_bind.view.uv_scale[0] = 0.5f;
		sub_bind.view.uv_scale[1] = 0.5f;
		sub_bind.view.uv_bias[0] = 0.5f;
		sub_bind.view.uv_bias[1] = 0.0f;
		if ((st = te4_renderer_legacy_state_bind_texture(state, &sub_bind)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 bind sub", st, &err);
			goto done11;
		}
		memset(&rdesc, 0, sizeof(rdesc));
		rdesc.binding = sub_bind;
		rdesc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
		fill_legacy_quad(&rdesc.quad, 24.0f, 4.0f, 16.0f, 16.0f,
			0.5f, 1.0f, 0.5f, 1.0f, 0.0f, 0.0f, 1.0f, 1.0f);
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
			bridge, &rdesc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: bridge11 normal quad result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done11;
		}

		/* C: textured quad with vertex UV sub-rect (BL blue) + tint (BLEND_ADDITIVE) */
		set_nearest_binding(&id_bind, 0u, atlas_tex);
		if ((st = te4_renderer_legacy_state_bind_texture(state, &id_bind)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 bind id", st, &err);
			goto done11;
		}
		memset(&rdesc, 0, sizeof(rdesc));
		rdesc.binding = id_bind;
		rdesc.blend_mode = TE4_RENDERER_BLEND_ADDITIVE;
		fill_legacy_quad(&rdesc.quad, 44.0f, 4.0f, 16.0f, 16.0f,
			1.0f, 0.5f, 0.5f, 1.0f, 0.0f, 0.5f, 0.5f, 1.0f);
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
			bridge, &rdesc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: bridge11 additive quad result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done11;
		}

		/* D: indexed triangle batch with model_matrix translate(4,28) + scale(8,6) */
		if ((st = te4_renderer_legacy_state_push_matrix(state)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_translate(state, 4.0f, 28.0f, 0.0f)) != TE4_RENDERER_OK ||
			(st = te4_renderer_legacy_state_scale(state, 8.0f, 6.0f, 1.0f)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 matrix", st, &err);
			goto done11;
		}
		memset(&tdesc, 0, sizeof(tdesc));
		tdesc.positions = tri_pos;
		tdesc.colors = tri_col;
		tdesc.uvs = unit_uv;
		tdesc.vertex_count = 4u;
		tdesc.indices = tri_idx;
		tdesc.index_count = 6u;
		tdesc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
		tdesc.available_texture_binding_count = 1u;
		tdesc.available_texture_bindings[0] = id_bind;
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &tdesc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: bridge11 triangle batch result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done11;
		}
		if ((st = te4_renderer_legacy_state_pop_matrix(state)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 pop_matrix", st, &err);
			goto done11;
		}

		/* E: hardware scissor clipping [44, 52) x [32, 40) on both backends, plus
		 * empty/out-of-bounds scissor returning FALLBACK with zero extra commands. */
		{
			/* Overlaps bottom half [36..40) of scissor box and extends outside. */
			static const float sc_tri_pos[8] = {
				40.0f, 36.0f,  56.0f, 36.0f,  56.0f, 46.0f,  40.0f, 46.0f,
			};
			/* TR texel of 2x2 atlas: (40, 200, 80, 255). */
			static const float sc_tri_uv[8] = {
				0.5f, 0.0f,  1.0f, 0.0f,  1.0f, 0.5f,  0.5f, 0.5f,
			};
			size_t cmd_before = 0;
			size_t cmd_after = 0;

			if ((st = te4_renderer_legacy_state_set_scissor(state,
					TE4_RENDERER_TRUE, 44.0f, 32.0f, 8.0f, 8.0f)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 scissor on", st, &err);
				goto done11;
			}
			memset(&err, 0, sizeof(err));
			if ((st = te4_renderer_context_flush(ctx, &err)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 flush before scissor", st, &err);
				goto done11;
			}
			cmd_before = te4_renderer_context_debug_executed_command_count(ctx);

			/* Quad [40..60, 28..48] sampling TL texel (200,40,20) * (1,0,1,1) = (200,0,20,255). */
			rdesc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
			fill_legacy_quad(&rdesc.quad, 40.0f, 28.0f, 20.0f, 20.0f,
				1.0f, 0.0f, 1.0f, 1.0f, 0.0f, 0.0f, 0.5f, 0.5f);
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &rdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
				fprintf(stderr, "DIFF FAIL [%s]: bridge11 scissored quad expected SUBMITTED got %d: %s\n",
					tag, (int)dres, err.message[0] ? err.message : "(no message)");
				goto done11;
			}
			tdesc.positions = sc_tri_pos;
			tdesc.uvs = sc_tri_uv;
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &tdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
				fprintf(stderr, "DIFF FAIL [%s]: bridge11 scissored batch expected SUBMITTED got %d: %s\n",
					tag, (int)dres, err.message[0] ? err.message : "(no message)");
				goto done11;
			}

			memset(&err, 0, sizeof(err));
			if ((st = te4_renderer_context_flush(ctx, &err)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 flush after scissor", st, &err);
				goto done11;
			}
			cmd_after = te4_renderer_context_debug_executed_command_count(ctx);
			if (cmd_after != cmd_before + 2u) {
				fprintf(stderr,
					"DIFF FAIL [%s]: bridge11 scissor expected +2 commands (before=%zu after=%zu)\n",
					tag, cmd_before, cmd_after);
				goto done11;
			}

			/* Out-of-bounds and zero-width clips fall back with zero extra commands. */
			if ((st = te4_renderer_legacy_state_set_scissor(state,
					TE4_RENDERER_TRUE, 70.0f, 32.0f, 8.0f, 8.0f)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 scissor oob", st, &err);
				goto done11;
			}
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &rdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
				fprintf(stderr, "DIFF FAIL [%s]: bridge11 OOB scissor quad expected FALLBACK got %d\n",
					tag, (int)dres);
				goto done11;
			}
			if ((st = te4_renderer_legacy_state_set_scissor(state,
					TE4_RENDERER_TRUE, 44.0f, 32.0f, 0.0f, 8.0f)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 scissor empty", st, &err);
				goto done11;
			}
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &tdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
				fprintf(stderr, "DIFF FAIL [%s]: bridge11 empty scissor batch expected FALLBACK got %d\n",
					tag, (int)dres);
				goto done11;
			}
			memset(&err, 0, sizeof(err));
			if ((st = te4_renderer_context_flush(ctx, &err)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 flush after empty scissor", st, &err);
				goto done11;
			}
			if (te4_renderer_context_debug_executed_command_count(ctx) != cmd_after) {
				fprintf(stderr,
					"DIFF FAIL [%s]: bridge11 empty/OOB scissor emitted commands (expected=%zu got=%zu)\n",
					tag, cmd_after,
					te4_renderer_context_debug_executed_command_count(ctx));
				goto done11;
			}
			if ((st = te4_renderer_legacy_state_set_scissor(state,
					TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f, 0.0f)) != TE4_RENDERER_OK) {
				fail_st(tag, "bridge11 scissor off", st, &err);
				goto done11;
			}
		}

		if ((st = te4_renderer_context_end_frame(ctx, &err)) != TE4_RENDERER_OK) {
			fail_st(tag, "bridge11 end_frame", st, &err);
			goto done11;
		}
		if (capture_current(tag, ctx, out->pixels[11]) == 0)
			f11_rc = 0;

	done11:
		te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
		te4_renderer_legacy_state_adapter_destroy(state);
		te4_renderer_legacy_surface_mirror_destroy(mirror);
		if (!te4_renderer_handle_is_null(atlas_tex)) {
			memset(&err, 0, sizeof(err));
			st = te4_renderer_context_destroy_texture(ctx, atlas_tex, &err);
			if (st != TE4_RENDERER_OK) {
				fail_st(tag, "destroy11 atlas", st, &err);
				f11_rc = 1;
			}
		}
		if (f11_rc != 0) return 1;
	}

#define CHECK_GOTO(op, call, label) \
	do { \
		memset(&err, 0, sizeof(err)); \
		st = (call); \
		if (st != TE4_RENDERER_OK) { fail_st(tag, (op), st, &err); goto label; } \
	} while (0)

	/* 12: compat_fbo_shader_post_chain (3x 16x16 FBOs, 2 custom legacy shaders,
	 * 2-pass ping-pong chain source -> scratch -> final, readback + 2x blit) */
	{
		static const char vsrc[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
			"    gl_FrontColor = gl_Color;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
			"}\n";
		static const char fsrc1[] =
			"#version 120\n"
			"uniform sampler2D u_tex;\n"
			"uniform vec4 u_tint;\n"
			"void main() {\n"
			"    vec4 s = texture2D(u_tex, gl_TexCoord[0].xy);\n"
			"    gl_FragColor = vec4(s.rgb * u_tint.rgb, s.a * u_tint.a);\n"
			"}\n";
		static const char fsrc2[] =
			"#version 120\n"
			"uniform sampler2D u_tex;\n"
			"uniform vec4 u_bias;\n"
			"void main() {\n"
			"    vec4 s = texture2D(u_tex, gl_TexCoord[0].xy);\n"
			"    vec3 swapped = vec3(s.g, s.r, s.b);\n"
			"    gl_FragColor = vec4(swapped + u_bias.rgb, s.a);\n"
			"}\n";
		static const float tint1[4] = { 0.5f, 0.75f, 0.5f, 1.0f };
		static const float bias2[4] = {
			20.0f / 255.0f, 10.0f / 255.0f, 30.0f / 255.0f, 0.0f,
		};
		const uint32_t unit0 = 0u;
		int source_owner = 1, scratch_owner = 2, final_owner = 3;
		te4_renderer_legacy_surface_mirror *mirror = NULL;
		te4_renderer_legacy_state_adapter *state = NULL;
		te4_renderer_legacy_fbo_companion *fbo_comp = NULL;
		te4_renderer_legacy_shader_companion *shader_comp = NULL;
		te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
		te4_renderer_legacy_shader_program *prog1 = NULL;
		te4_renderer_legacy_shader_program *prog2 = NULL;
		te4_renderer_legacy_shader_draw_scope *scope = NULL;
		te4_renderer_shader_draw_payload *pay1 = NULL;
		te4_renderer_shader_draw_payload *pay2 = NULL;
		te4_renderer_handle prog1_h = te4_renderer_null_handle();
		te4_renderer_handle prog2_h = te4_renderer_null_handle();
		te4_renderer_handle scope_h = te4_renderer_null_handle();
		te4_renderer_handle poff = te4_renderer_null_handle();
		te4_renderer_handle pwin = te4_renderer_null_handle();
		te4_renderer_legacy_fbo_view src_view, scratch_view, final_view;
		te4_renderer_render_target_info src_rti;
		te4_renderer_legacy_post_effect_pass_desc passes[2];
		te4_renderer_legacy_post_effect_chain_desc chain;
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_color src_clear = {
			40.0f / 255.0f, 80.0f / 255.0f, 120.0f / 255.0f, 1.0f,
		};
		te4_renderer_color zero_clear = { 0.0f, 0.0f, 0.0f, 1.0f };
		te4_renderer_clear_desc win_cd = {
			TE4_RENDERER_TRUE,
			{ 12.0f / 255.0f, 20.0f / 255.0f, 12.0f / 255.0f, 1.0f },
			TE4_RENDERER_FALSE, 1.0f,
		};
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		te4_renderer_legacy_draw_result dres;
		uint8_t src_rb[16 * 16 * 4];
		uint8_t scratch_rb[16 * 16 * 4];
		uint8_t final_rb[16 * 16 * 4];
		int src_open = 0;
		int scratch_open = 0;
		int final_open = 0;
		int rb_fail = 0;
		int f12_rc = 1;
		te4_renderer_handle planet_tex = te4_renderer_null_handle();

		CHECK_GOTO("f12 mirror", te4_renderer_legacy_surface_mirror_create(ctx, &mirror, &err), done12);
		CHECK_GOTO("f12 state", te4_renderer_legacy_state_adapter_create(ctx, &state, &err), done12);
		CHECK_GOTO("f12 fbo_comp", te4_renderer_legacy_fbo_companion_create(ctx, &fbo_comp, &err), done12);
		CHECK_GOTO("f12 shader_comp", te4_renderer_legacy_shader_companion_create(ctx, &shader_comp, &err), done12);
		CHECK_GOTO("f12 bridge", te4_renderer_legacy_texture_draw_bridge_create(
			ctx, mirror, state, shader_comp, fbo_comp, &bridge, &err), done12);

		CHECK_GOTO("f12 add source", te4_renderer_legacy_fbo_companion_add(
			fbo_comp, &source_owner, 16u, 16u, 1u, &err), done12);
		CHECK_GOTO("f12 add scratch", te4_renderer_legacy_fbo_companion_add(
			fbo_comp, &scratch_owner, 16u, 16u, 1u, &err), done12);
		CHECK_GOTO("f12 add final", te4_renderer_legacy_fbo_companion_add(
			fbo_comp, &final_owner, 16u, 16u, 1u, &err), done12);
		if (!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &source_owner, &src_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &scratch_owner, &scratch_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &final_owner, &final_view)) {
			fprintf(stderr, "DIFF FAIL [%s]: f12 FBO companion lookup failed\n", tag);
			goto done12;
		}
		CHECK_GOTO("f12 src rt_info", te4_renderer_context_render_target_info(
			ctx, src_view.target, &src_rti), done12);
		CHECK_GOTO("f12 poff", make_pipe(ctx, &src_rti.signature,
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&poff, &err), done12);
		CHECK_GOTO("f12 pwin", make_pipe(ctx, &win_sig,
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pwin, &err), done12);

		CHECK_GOTO("f12 prog1", build_legacy_shader_program("f12_post1", vsrc, fsrc1, &prog1, &err), done12);
		CHECK_GOTO("f12 prog2", build_legacy_shader_program("f12_post2", vsrc, fsrc2, &prog2, &err), done12);
		CHECK_GOTO("f12 prog1 u_tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog1, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "u_tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done12);
		CHECK_GOTO("f12 prog1 u_tint", te4_renderer_legacy_shader_program_set_float_range(
			prog1, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "u_tint",
			TE4_RENDERER_SHADER_VALUE_VEC4, 0u, 1u, tint1, 4u), done12);
		CHECK_GOTO("f12 prog2 u_tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog2, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "u_tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done12);
		CHECK_GOTO("f12 prog2 u_bias", te4_renderer_legacy_shader_program_set_float_range(
			prog2, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "u_bias",
			TE4_RENDERER_SHADER_VALUE_VEC4, 0u, 1u, bias2, 4u), done12);

		CHECK_GOTO("f12 mat prog1", te4_renderer_legacy_shader_program_materialize(
			shader_comp, prog1, &prog1_h, &err), done12);
		CHECK_GOTO("f12 mat prog2", te4_renderer_legacy_shader_program_materialize(
			shader_comp, prog2, &prog2_h, &err), done12);

		CHECK_GOTO("f12 scope1 begin", te4_renderer_legacy_shader_companion_begin_draw_scope(
			shader_comp, prog1, NULL, 0u, &scope, &scope_h, &err), done12);
		CHECK_GOTO("f12 pay1 snap", te4_renderer_legacy_shader_companion_snapshot_active(
			shader_comp, scope_h, &pay1), done12);
		CHECK_GOTO("f12 scope1 end", te4_renderer_legacy_shader_companion_end_draw_scope(
			shader_comp, scope), done12);
		scope = NULL;

		CHECK_GOTO("f12 scope2 begin", te4_renderer_legacy_shader_companion_begin_draw_scope(
			shader_comp, prog2, NULL, 0u, &scope, &scope_h, &err), done12);
		CHECK_GOTO("f12 pay2 snap", te4_renderer_legacy_shader_companion_snapshot_active(
			shader_comp, scope_h, &pay2), done12);
		CHECK_GOTO("f12 scope2 end", te4_renderer_legacy_shader_companion_end_draw_scope(
			shader_comp, scope), done12);
		scope = NULL;

		if (!te4_renderer_legacy_shader_companion_payload_matches(shader_comp, prog1_h, pay1) ||
			!te4_renderer_legacy_shader_companion_payload_matches(shader_comp, prog2_h, pay2)) {
			fprintf(stderr, "DIFF FAIL [%s]: f12 payload mismatch after scope close\n", tag);
			goto done12;
		}

		CHECK_GOTO("f12 planet texture", make_rgba_tex(ctx, "planet", 1u, 1u,
			planet_px, &planet_tex, &err), done12);
		CHECK_GOTO("f12 private white", te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
			bridge, &err), done12);
		CHECK_GOTO("f12 begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err), done12);

		/* Render asymmetric pattern into 16x16 source FBO (clear BR = (40,80,120)). */
		CHECK_GOTO("f12 src begin", te4_renderer_legacy_fbo_companion_begin(
			fbo_comp, &source_owner, &src_clear, &err), done12);
		src_open = 1;
		memset(&dd, 0, sizeof(dd));
		dd.target = src_view.target;
		dd.pipeline = poff;
		dd.vertices = q.vertices;
		dd.vertex_count = 4u;
		dd.indices = q.indices;
		dd.index_count = 6u;
		CHECK_GOTO("f12 src draw_state", te4_renderer_draw_state_2d(16u, 16u, &dd.state), done12);
		/* TL [0..8, 0..8]: (200, 40, 80) */
		fill_quad(&q, 0.0f, 0.0f, 8.0f, 8.0f, 0.0f,
			200.0f / 255.0f, 40.0f / 255.0f, 80.0f / 255.0f, 1.0f,
			0.0f, 0.0f, 1.0f, 1.0f);
		CHECK_GOTO("f12 src draw tl", te4_renderer_context_draw_indexed(ctx, &dd, &err), done12);
		/* TR [10..15, 2..6]: (40, 200, 160) */
		fill_quad(&q, 10.0f, 2.0f, 5.0f, 4.0f, 0.0f,
			40.0f / 255.0f, 200.0f / 255.0f, 160.0f / 255.0f, 1.0f,
			0.0f, 0.0f, 1.0f, 1.0f);
		CHECK_GOTO("f12 src draw tr", te4_renderer_context_draw_indexed(ctx, &dd, &err), done12);
		/* BL [2..6, 10..15]: (160, 120, 20) */
		fill_quad(&q, 2.0f, 10.0f, 4.0f, 5.0f, 0.0f,
			160.0f / 255.0f, 120.0f / 255.0f, 20.0f / 255.0f, 1.0f,
			0.0f, 0.0f, 1.0f, 1.0f);
		CHECK_GOTO("f12 src draw bl", te4_renderer_context_draw_indexed(ctx, &dd, &err), done12);
		if (draw_planets(ctx, src_view.target, planet_tex, 1000)) goto done12;
		{
			const float xy[] = {0,8, 0,10, 2,10, 2,8};
			const float uv[] = {0,0, 0,1, 1,1, 1,0};
			const float rgba[] = {1,1,1,1, 1,1,1,1, 1,1,1,1, 1,1,1,1};
			te4_renderer_legacy_custom_white_quad_batch_desc quad = {xy, rgba, uv, 4, 0, 0};
			CHECK_GOTO("white target", te4_renderer_legacy_state_set_target(
				state, src_view.target, 16, 16, 16, 16), done12);
			CHECK_GOTO("white bind", te4_renderer_legacy_state_mark_texture_unit_legacy_only(
				state, 0), done12);
			/* The earlier post-effect payload retains its original tint. */
			const float green[] = {0, 1, 0, 1};
			CHECK_GOTO("white tint", te4_renderer_legacy_shader_program_set_float_range(
				prog1, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "u_tint",
				TE4_RENDERER_SHADER_VALUE_VEC4, 0, 1, green, 4), done12);
			CHECK_GOTO("white select", te4_renderer_legacy_shader_companion_select(
				shader_comp, prog1, &scope_h, &err), done12);
			CHECK_GOTO("white shader", te4_renderer_legacy_state_set_shader_program(
				state, scope_h), done12);
			if (te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
					bridge, &quad, &err) != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) goto done12;
			te4_renderer_legacy_shader_companion_clear_selection(shader_comp);
			CHECK_GOTO("white reset", te4_renderer_legacy_state_set_shader_program(
				state, te4_renderer_null_handle()), done12);
		}
		CHECK_GOTO("f12 src end", te4_renderer_legacy_fbo_companion_end(
			fbo_comp, &source_owner, NULL, &err), done12);
		src_open = 0;
		CHECK_GOTO("f12 src auth", te4_renderer_legacy_fbo_companion_set_authoritative(
			fbo_comp, &source_owner, TE4_RENDERER_TRUE, &err), done12);

		/* Run 2-pass ping-pong: source -> scratch (tint) -> final (swap RG + bias).
		 * Each FBO view encodes uv_scale.y=-1, uv_bias.y=1, so legacy bottom-up
		 * quad UVs (v0=1, v1=0) lower to canonical top-left (0..1). */
		memset(passes, 0, sizeof(passes));
		passes[0].target = scratch_view.target;
		passes[0].target_extent.width = 16u;
		passes[0].target_extent.height = 16u;
		passes[0].target_coordinate_width = 16.0f;
		passes[0].target_coordinate_height = 16.0f;
		passes[0].source = src_view.color;
		passes[0].source.logical_unit = 0u;
		passes[0].source.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
		passes[0].source.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
		passes[0].source.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[0].source.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[0].source.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[0].shader_program = prog1_h;
		passes[0].shader_payload = pay1;
		fill_legacy_quad(&passes[0].quad, 0.0f, 0.0f, 16.0f, 16.0f,
			1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 1.0f, 1.0f, 0.0f);

		passes[1].target = final_view.target;
		passes[1].target_extent.width = 16u;
		passes[1].target_extent.height = 16u;
		passes[1].target_coordinate_width = 16.0f;
		passes[1].target_coordinate_height = 16.0f;
		passes[1].source = scratch_view.color;
		passes[1].source.logical_unit = 0u;
		passes[1].source.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
		passes[1].source.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
		passes[1].source.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[1].source.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[1].source.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		passes[1].shader_program = prog2_h;
		passes[1].shader_payload = pay2;
		fill_legacy_quad(&passes[1].quad, 0.0f, 0.0f, 16.0f, 16.0f,
			1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 1.0f, 1.0f, 0.0f);

		chain.passes = passes;
		chain.pass_count = 2u;

		CHECK_GOTO("f12 final begin", te4_renderer_legacy_fbo_companion_begin(
			fbo_comp, &final_owner, &zero_clear, &err), done12);
		final_open = 1;
		CHECK_GOTO("f12 set target", te4_renderer_legacy_state_set_target(
			state, final_view.target, 16u, 16u, 16.0f, 16.0f), done12);
		CHECK_GOTO("f12 depth off", te4_renderer_legacy_state_set_depth_test(
			state, TE4_RENDERER_FALSE), done12);
		CHECK_GOTO("f12 scissor off", te4_renderer_legacy_state_set_scissor(
			state, TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f, 0.0f), done12);
		CHECK_GOTO("f12 identity", te4_renderer_legacy_state_load_identity(state), done12);
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
			bridge, &chain, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: f12 post_effect_chain result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done12;
		}
		CHECK_GOTO("f12 final end", te4_renderer_legacy_fbo_companion_end(
			fbo_comp, &final_owner, NULL, &err), done12);
		final_open = 0;
		CHECK_GOTO("f12 final auth", te4_renderer_legacy_fbo_companion_set_authoritative(
			fbo_comp, &final_owner, TE4_RENDERER_TRUE, &err), done12);
		CHECK_GOTO("f12 scratch auth", te4_renderer_legacy_fbo_companion_set_authoritative(
			fbo_comp, &scratch_owner, TE4_RENDERER_TRUE, &err), done12);

		/* Blit source (left) and final (right) 2x nearest with REPLACE; keep y=63 untouched. */
		CHECK_GOTO("f12 win clear", te4_renderer_context_clear(ctx, &win_cd, &err), done12);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pwin;
		dd.vertices = q.vertices;
		dd.vertex_count = 4u;
		dd.indices = q.indices;
		dd.index_count = 6u;
		dd.texture_binding_count = 1u;
		CHECK_GOTO("f12 win draw_state", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state), done12);

		fill_quad(&q, 0.0f, 12.0f, 32.0f, 32.0f, 0.0f,
			1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 0.0f, 1.0f, 1.0f);
		set_nearest_binding(&dd.texture_bindings[0], 0u, src_view.color.view.texture);
		CHECK_GOTO("f12 win draw src", te4_renderer_context_draw_indexed(ctx, &dd, &err), done12);

		fill_quad(&q, 32.0f, 12.0f, 32.0f, 32.0f, 0.0f,
			1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 0.0f, 1.0f, 1.0f);
		set_nearest_binding(&dd.texture_bindings[0], 0u, final_view.color.view.texture);
		CHECK_GOTO("f12 win draw final", te4_renderer_context_draw_indexed(ctx, &dd, &err), done12);

		CHECK_GOTO("f12 end_frame", te4_renderer_context_end_frame(ctx, &err), done12);
		if (capture_current(tag, ctx, out->pixels[12]) != 0) goto done12;

		/* Verify FBO companion readback directly (top-left row order, no Y-flip).
		 * N24: include intermediate scratch FBO so double Y-flip cannot cancel out. */
		memset(src_rb, 0, sizeof(src_rb));
		memset(scratch_rb, 0, sizeof(scratch_rb));
		memset(final_rb, 0, sizeof(final_rb));
		CHECK_GOTO("f12 readback src", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &source_owner, src_rb, 16u * 4u, sizeof(src_rb), &err), done12);
		CHECK_GOTO("f12 readback scratch", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &scratch_owner, scratch_rb, 16u * 4u, sizeof(scratch_rb), &err), done12);
		CHECK_GOTO("f12 readback final", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, final_rb, 16u * 4u, sizeof(final_rb), &err), done12);
		rb_fail |= expect_px_w(tag, "c12-custom-white", src_rb, 16u, 1u, 9u, 0, 255, 0, 255, 0);
		rb_fail |= expect_px_w(tag, "c12-rb-src-tl", src_rb, 16u, 4u, 4u, 200, 40, 80, 255, 1);
		rb_fail |= expect_px_w(tag, "c12-rb-src-tr", src_rb, 16u, 12u, 4u, 40, 200, 160, 255, 1);
		rb_fail |= expect_px_w(tag, "c12-rb-src-bl", src_rb, 16u, 4u, 12u, 160, 120, 20, 255, 1);
		rb_fail |= expect_px_w(tag, "c12-rb-src-br", src_rb, 16u, 12u, 12u, 40, 80, 120, 255, 1);
		rb_fail |= expect_px_w(tag, "c12-rb-scratch-tl", scratch_rb, 16u, 4u, 4u, 100, 30, 40, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-scratch-tr", scratch_rb, 16u, 12u, 4u, 20, 150, 80, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-scratch-bl", scratch_rb, 16u, 4u, 12u, 80, 90, 10, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-scratch-br", scratch_rb, 16u, 12u, 12u, 20, 60, 60, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-final-tl", final_rb, 16u, 4u, 4u, 50, 110, 70, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-final-tr", final_rb, 16u, 12u, 4u, 170, 30, 110, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-final-bl", final_rb, 16u, 4u, 12u, 110, 90, 40, 255, 2);
		rb_fail |= expect_px_w(tag, "c12-rb-final-br", final_rb, 16u, 12u, 12u, 80, 30, 90, 255, 2);

		/* N26 + N27 + M2: offscreen FBO asymmetric scissor (top-left origin) and
		 * cross-target scissor preservation (window -> FBO and same-size FBO -> FBO
		 * must FALLBACK with 0 extra draws). */
		{
			te4_renderer_legacy_resolved_texture_quad_desc rdesc;
			size_t c0 = 0, c1 = 0, c2 = 0, c3 = 0;
			size_t empty_cmds = 0, fb_cmds = 0, fb_same_size_cmds = 0;

			memset(&rdesc, 0, sizeof(rdesc));
			rdesc.binding = src_view.color;
			rdesc.binding.logical_unit = 0u;
			rdesc.binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
			rdesc.binding.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
			rdesc.binding.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			rdesc.binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			rdesc.binding.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
			rdesc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
			/* src_view.color has uv_scale.y=-1, uv_bias.y=1; v in [0.75..1.0] samples
			 * top-left quadrant (200, 40, 80, 255). */
			fill_legacy_quad(&rdesc.quad, 0.0f, 0.0f, 16.0f, 16.0f,
				1.0f, 1.0f, 1.0f, 1.0f, 0.0f, 1.0f, 0.25f, 0.75f);

			fd.sequence = seq++;
			CHECK_GOTO("f12 n26 begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err), done12);

			/* Baseline empty scratch pass command count (outside pass so flush doesn't suspend). */
			CHECK_GOTO("f12 n26 flush0", te4_renderer_context_flush(ctx, &err), done12);
			c0 = te4_renderer_context_debug_executed_command_count(ctx);
			CHECK_GOTO("f12 n26 empty begin", te4_renderer_legacy_fbo_companion_begin(
				fbo_comp, &scratch_owner, &zero_clear, &err), done12);
			scratch_open = 1;
			CHECK_GOTO("f12 n26 empty end", te4_renderer_legacy_fbo_companion_end(
				fbo_comp, &scratch_owner, NULL, &err), done12);
			scratch_open = 0;
			CHECK_GOTO("f12 n26 flush1", te4_renderer_context_flush(ctx, &err), done12);
			c1 = te4_renderer_context_debug_executed_command_count(ctx);
			empty_cmds = c1 - c0;

			/* Cross-target scissor (set on window, drawn on scratch FBO): must FALLBACK. */
			CHECK_GOTO("f12 n26 fb begin", te4_renderer_legacy_fbo_companion_begin(
				fbo_comp, &scratch_owner, &zero_clear, &err), done12);
			scratch_open = 1;
			CHECK_GOTO("f12 n26 win target", te4_renderer_legacy_state_set_target(
				state, te4_renderer_null_handle(), DIFF_W, DIFF_H,
				(float)DIFF_W, (float)DIFF_H), done12);
			CHECK_GOTO("f12 n26 win scissor", te4_renderer_legacy_state_set_scissor(
				state, TE4_RENDERER_TRUE, 0.0f, 0.0f, 16.0f, 16.0f), done12);
			CHECK_GOTO("f12 n26 scratch target", te4_renderer_legacy_state_set_target(
				state, scratch_view.target, 16u, 16u, 16.0f, 16.0f), done12);
			CHECK_GOTO("f12 n26 blend", te4_renderer_legacy_state_set_blend_mode(
				state, TE4_RENDERER_BLEND_REPLACE), done12);
			CHECK_GOTO("f12 n26 depth off", te4_renderer_legacy_state_set_depth_test(
				state, TE4_RENDERER_FALSE), done12);
			CHECK_GOTO("f12 n26 shader default", te4_renderer_legacy_state_set_shader_program(
				state, te4_renderer_null_handle()), done12);
			CHECK_GOTO("f12 n26 bind src", te4_renderer_legacy_state_bind_texture(
				state, &rdesc.binding), done12);
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &rdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
				fprintf(stderr, "DIFF FAIL [%s]: f12 cross-target scissor expected FALLBACK got %d\n",
					tag, (int)dres);
				goto done12;
			}
			CHECK_GOTO("f12 n26 fb end", te4_renderer_legacy_fbo_companion_end(
				fbo_comp, &scratch_owner, NULL, &err), done12);
			scratch_open = 0;
			CHECK_GOTO("f12 n26 flush2", te4_renderer_context_flush(ctx, &err), done12);
			c2 = te4_renderer_context_debug_executed_command_count(ctx);
			fb_cmds = c2 - c1;
			if (fb_cmds != empty_cmds) {
				fprintf(stderr, "DIFF FAIL [%s]: f12 cross-target scissor emitted commands (empty=%zu got=%zu)\n",
					tag, empty_cmds, fb_cmds);
				goto done12;
			}

			/* N27: same-size, different-handle FBO scissor (final 16x16 -> scratch 16x16):
			 * must FALLBACK with zero extra commands. */
			CHECK_GOTO("f12 n27 fb begin", te4_renderer_legacy_fbo_companion_begin(
				fbo_comp, &scratch_owner, &zero_clear, &err), done12);
			scratch_open = 1;
			CHECK_GOTO("f12 n27 final target", te4_renderer_legacy_state_set_target(
				state, final_view.target, 16u, 16u, 16.0f, 16.0f), done12);
			CHECK_GOTO("f12 n27 final scissor", te4_renderer_legacy_state_set_scissor(
				state, TE4_RENDERER_TRUE, 0.0f, 0.0f, 16.0f, 16.0f), done12);
			CHECK_GOTO("f12 n27 scratch target", te4_renderer_legacy_state_set_target(
				state, scratch_view.target, 16u, 16u, 16.0f, 16.0f), done12);
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &rdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
				fprintf(stderr, "DIFF FAIL [%s]: f12 n27 same-size cross-target scissor expected FALLBACK got %d\n",
					tag, (int)dres);
				goto done12;
			}
			CHECK_GOTO("f12 n27 fb end", te4_renderer_legacy_fbo_companion_end(
				fbo_comp, &scratch_owner, NULL, &err), done12);
			scratch_open = 0;
			CHECK_GOTO("f12 n27 flush3", te4_renderer_context_flush(ctx, &err), done12);
			c3 = te4_renderer_context_debug_executed_command_count(ctx);
			fb_same_size_cmds = c3 - c2;
			if (fb_same_size_cmds != empty_cmds) {
				fprintf(stderr, "DIFF FAIL [%s]: f12 n27 same-size cross-target scissor emitted commands (empty=%zu got=%zu)\n",
					tag, empty_cmds, fb_same_size_cmds);
				goto done12;
			}

			/* Re-bind scissor on 16x16 scratch FBO: [2..6] x [1..4] (top-left origin). */
			CHECK_GOTO("f12 n26 scratch begin", te4_renderer_legacy_fbo_companion_begin(
				fbo_comp, &scratch_owner, &zero_clear, &err), done12);
			scratch_open = 1;
			CHECK_GOTO("f12 n26 fbo scissor", te4_renderer_legacy_state_set_scissor(
				state, TE4_RENDERER_TRUE, 2.0f, 1.0f, 5.0f, 4.0f), done12);
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &rdesc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
				fprintf(stderr, "DIFF FAIL [%s]: f12 offscreen scissor expected SUBMITTED got %d: %s\n",
					tag, (int)dres, err.message[0] ? err.message : "(no message)");
				goto done12;
			}
			CHECK_GOTO("f12 n26 scissor off", te4_renderer_legacy_state_set_scissor(
				state, TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f, 0.0f), done12);
			CHECK_GOTO("f12 n26 scratch end", te4_renderer_legacy_fbo_companion_end(
				fbo_comp, &scratch_owner, NULL, &err), done12);
			scratch_open = 0;
			CHECK_GOTO("f12 n26 scratch auth", te4_renderer_legacy_fbo_companion_set_authoritative(
				fbo_comp, &scratch_owner, TE4_RENDERER_TRUE, &err), done12);
			CHECK_GOTO("f12 n26 end_frame", te4_renderer_context_end_frame(ctx, &err), done12);

			memset(scratch_rb, 0, sizeof(scratch_rb));
			CHECK_GOTO("f12 n26 readback", te4_renderer_legacy_fbo_companion_readback_rgba8(
				fbo_comp, &scratch_owner, scratch_rb, 16u * 4u, sizeof(scratch_rb), &err), done12);
			rb_fail |= expect_px_w(tag, "c12-sc-in-tl", scratch_rb, 16u, 2u, 1u, 200, 40, 80, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-in-tr", scratch_rb, 16u, 6u, 1u, 200, 40, 80, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-in-bl", scratch_rb, 16u, 2u, 4u, 200, 40, 80, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-in-br", scratch_rb, 16u, 6u, 4u, 200, 40, 80, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-out-l", scratch_rb, 16u, 1u, 2u, 0, 0, 0, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-out-r", scratch_rb, 16u, 7u, 2u, 0, 0, 0, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-out-t", scratch_rb, 16u, 4u, 0u, 0, 0, 0, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-out-b", scratch_rb, 16u, 4u, 5u, 0, 0, 0, 255, 1);
			rb_fail |= expect_px_w(tag, "c12-sc-out-yflip", scratch_rb, 16u, 4u, 12u, 0, 0, 0, 255, 1);
		}
		if (rb_fail == 0) f12_rc = 0;

	done12:
		if (scope) {
			(void)te4_renderer_legacy_shader_companion_end_draw_scope(shader_comp, scope);
		}
		if (src_open) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_legacy_fbo_companion_end(fbo_comp, &source_owner, NULL, &err);
		}
		if (scratch_open) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_legacy_fbo_companion_end(fbo_comp, &scratch_owner, NULL, &err);
		}
		if (final_open) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_legacy_fbo_companion_end(fbo_comp, &final_owner, NULL, &err);
		}
		if (te4_renderer_context_is_frame_active(ctx)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_end_frame(ctx, &err);
		}
		te4_renderer_shader_draw_payload_release(pay2);
		te4_renderer_shader_draw_payload_release(pay1);
		te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
		te4_renderer_legacy_fbo_companion_destroy(fbo_comp);
		te4_renderer_legacy_shader_companion_destroy(shader_comp);
		te4_renderer_legacy_shader_program_release(prog2);
		te4_renderer_legacy_shader_program_release(prog1);
		te4_renderer_legacy_state_adapter_destroy(state);
		te4_renderer_legacy_surface_mirror_destroy(mirror);
		if (!te4_renderer_handle_is_null(planet_tex))
			CHECK_OK("destroy planet", te4_renderer_context_destroy_texture(ctx, planet_tex, &err));
		if (!te4_renderer_handle_is_null(poff)) {
			memset(&err, 0, sizeof(err));
			st = te4_renderer_context_destroy_pipeline(ctx, poff, &err);
			if (st != TE4_RENDERER_OK) {
				fail_st(tag, "destroy12 poff", st, &err);
				f12_rc = 1;
			}
		}
		if (!te4_renderer_handle_is_null(pwin)) {
			memset(&err, 0, sizeof(err));
			st = te4_renderer_context_destroy_pipeline(ctx, pwin, &err);
			if (st != TE4_RENDERER_OK) {
				fail_st(tag, "destroy12 pwin", st, &err);
				f12_rc = 1;
			}
		}
		if (f12_rc != 0) return 1;
	}

	/* 13: compat_particle_sphere_fan (vertex-color fan, resolved texture fan,
	 * particle batch with mixed sizes/alphas, and depth-tested sphere mesh) */
	{
		static const uint8_t atlas_px[2 * 2 * 4] = {
			200,  40,  20, 255,   40, 200,  80, 255,
			 20,  80, 220, 255,  240, 220,  40, 255,
		};
		static const uint8_t white_px[4] = { 255, 255, 255, 255 };
		static const float fan_uv[12] = {
			0.5f, 0.5f,  0.0f, 0.0f,  1.0f, 0.0f,
			1.0f, 1.0f,  0.0f, 1.0f,  0.0f, 0.0f,
		};
		/* A: 6-vertex vertex-color fan covering [6..22, 6..22] */
		static const float vc_fan_pos[12] = {
			14.0f, 14.0f,   6.0f,  6.0f,  22.0f,  6.0f,
			22.0f, 22.0f,   6.0f, 22.0f,   6.0f,  6.0f,
		};
		static const float vc_fan_col[24] = {
			1.0f, 1.0f, 1.0f, 1.0f,
			1.0f, 0.0f, 0.0f, 1.0f,
			0.0f, 1.0f, 0.0f, 1.0f,
			0.0f, 0.0f, 1.0f, 1.0f,
			1.0f, 1.0f, 0.0f, 1.0f,
			1.0f, 0.0f, 0.0f, 1.0f,
		};
		/* B: 6-vertex textured fan covering [36..60, 4..28] */
		static const float tex_fan_pos[12] = {
			48.0f, 16.0f,  36.0f,  4.0f,  60.0f,  4.0f,
			60.0f, 28.0f,  36.0f, 28.0f,  36.0f,  4.0f,
		};
		static const float tex_fan_col[24] = {
			1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
			1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
			1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
		};
		/* C: 3 particle quads scaled 2x + translated (4, 34) */
		static const float part_pos[24] = {
			/* P0: [0..4, 0..4] -> [4..12, 34..42] */
			0.0f, 0.0f,  4.0f, 0.0f,   4.0f,  4.0f,  0.0f,  4.0f,
			/* P1: [6..11, 0..4] -> [16..26, 34..42] */
			6.0f, 0.0f, 11.0f, 0.0f,  11.0f,  4.0f,  6.0f,  4.0f,
			/* P2: [2..8, 6..10] -> [8..20, 46..54] */
			2.0f, 6.0f,  8.0f, 6.0f,   8.0f, 10.0f,  2.0f, 10.0f,
		};
		static const float part_col[48] = {
			240.0f/255.0f,  40.0f/255.0f,  60.0f/255.0f, 1.0f,
			240.0f/255.0f,  40.0f/255.0f,  60.0f/255.0f, 1.0f,
			240.0f/255.0f,  40.0f/255.0f,  60.0f/255.0f, 1.0f,
			240.0f/255.0f,  40.0f/255.0f,  60.0f/255.0f, 1.0f,
			 40.0f/255.0f, 220.0f/255.0f, 240.0f/255.0f, 128.0f/255.0f,
			 40.0f/255.0f, 220.0f/255.0f, 240.0f/255.0f, 128.0f/255.0f,
			 40.0f/255.0f, 220.0f/255.0f, 240.0f/255.0f, 128.0f/255.0f,
			 40.0f/255.0f, 220.0f/255.0f, 240.0f/255.0f, 128.0f/255.0f,
			 80.0f/255.0f, 240.0f/255.0f,  40.0f/255.0f, 192.0f/255.0f,
			 80.0f/255.0f, 240.0f/255.0f,  40.0f/255.0f, 192.0f/255.0f,
			 80.0f/255.0f, 240.0f/255.0f,  40.0f/255.0f, 192.0f/255.0f,
			 80.0f/255.0f, 240.0f/255.0f,  40.0f/255.0f, 192.0f/255.0f,
		};
		static const int16_t part_uv[24] = {
			0, 0,  1, 0,  1, 1,  0, 1,
			0, 0,  1, 0,  1, 1,  0, 1,
			0, 0,  1, 0,  1, 1,  0, 1,
		};
		te4_renderer_handle atlas_tex = te4_renderer_null_handle();
		te4_renderer_handle white_tex = te4_renderer_null_handle();
		te4_renderer_legacy_surface_mirror *mirror = NULL;
		te4_renderer_legacy_state_adapter *state = NULL;
		te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
		te4_renderer_legacy_sphere_mesh sphere;
		te4_renderer_texture_binding atlas_bind, white_bind;
		te4_renderer_legacy_vertex_color_fan_desc vcf_desc;
		te4_renderer_legacy_resolved_texture_fan_desc tf_desc;
		te4_renderer_legacy_particle_batch_desc p_desc;
		te4_renderer_frame_desc fd = { seq++, TE4_RENDERER_FALSE };
		te4_renderer_clear_desc cd = {
			TE4_RENDERER_TRUE,
			{ 16.0f / 255.0f, 16.0f / 255.0f, 28.0f / 255.0f, 1.0f },
			TE4_RENDERER_TRUE, 1.0f,
		};
		te4_renderer_legacy_draw_result dres;
		int matrix_pushed = 0;
		int f13_rc = 1;

		memset(&sphere, 0, sizeof(sphere));
		CHECK_GOTO("f13 atlas", make_rgba_tex(ctx, "c13_atlas", 2u, 2u, atlas_px, &atlas_tex, &err), done13);
		CHECK_GOTO("f13 white", make_rgba_tex(ctx, "c13_white", 1u, 1u, white_px, &white_tex, &err), done13);
		CHECK_GOTO("f13 sphere build", te4_renderer_legacy_sphere_mesh_build(
			9.5f, 4u, 2u, &sphere, &err), done13);
		CHECK_GOTO("f13 mirror", te4_renderer_legacy_surface_mirror_create(ctx, &mirror, &err), done13);
		CHECK_GOTO("f13 state", te4_renderer_legacy_state_adapter_create(ctx, &state, &err), done13);
		CHECK_GOTO("f13 bridge", te4_renderer_legacy_texture_draw_bridge_create(
			ctx, mirror, state, NULL, NULL, &bridge, &err), done13);

		set_nearest_binding(&atlas_bind, 0u, atlas_tex);
		set_nearest_binding(&white_bind, 0u, white_tex);

		CHECK_GOTO("f13 begin_frame", te4_renderer_context_begin_frame(ctx, &fd, &err), done13);
		CHECK_GOTO("f13 clear", te4_renderer_context_clear(ctx, &cd, &err), done13);
		CHECK_GOTO("f13 target", te4_renderer_legacy_state_set_target(
			state, te4_renderer_null_handle(), DIFF_W, DIFF_H,
			(float)DIFF_W, (float)DIFF_H), done13);
		CHECK_GOTO("f13 blend", te4_renderer_legacy_state_set_blend_mode(
			state, TE4_RENDERER_BLEND_NORMAL), done13);
		CHECK_GOTO("f13 depth off", te4_renderer_legacy_state_set_depth_test(
			state, TE4_RENDERER_FALSE), done13);
		CHECK_GOTO("f13 scissor off", te4_renderer_legacy_state_set_scissor(
			state, TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f, 0.0f), done13);

		/* A: vertex-color fan (unit 0 marked legacy-only) */
		CHECK_GOTO("f13 mark legacy", te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0u), done13);
		memset(&vcf_desc, 0, sizeof(vcf_desc));
		vcf_desc.positions = vc_fan_pos;
		vcf_desc.colors = vc_fan_col;
		vcf_desc.uvs = fan_uv;
		vcf_desc.vertex_count = 6u;
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &vcf_desc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: f13 vertex_color_fan result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done13;
		}

		/* B: resolved texture fan with 2x2 asymmetric atlas */
		CHECK_GOTO("f13 bind atlas", te4_renderer_legacy_state_bind_texture(
			state, &atlas_bind), done13);
		memset(&tf_desc, 0, sizeof(tf_desc));
		tf_desc.binding = atlas_bind;
		tf_desc.positions = tex_fan_pos;
		tf_desc.colors = tex_fan_col;
		tf_desc.uvs = fan_uv;
		tf_desc.vertex_count = 6u;
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &tf_desc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: f13 resolved_texture_fan result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done13;
		}

		/* C: particle batch (3 quads, chunk size 4, BLEND_NORMAL) */
		CHECK_GOTO("f13 bind white", te4_renderer_legacy_state_bind_texture(
			state, &white_bind), done13);
		memset(&p_desc, 0, sizeof(p_desc));
		p_desc.positions = part_pos;
		p_desc.colors = part_col;
		p_desc.integer_uvs = part_uv;
		p_desc.vertex_count = 12u;
		p_desc.legacy_chunk_vertex_count = 4u;
		p_desc.translation[0] = 4.0f;
		p_desc.translation[1] = 34.0f;
		p_desc.uniform_scale = 2.0f;
		p_desc.rotation_degrees = 0.0f;
		p_desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
		p_desc.available_texture_binding_count = 1u;
		p_desc.available_texture_bindings[0] = white_bind;
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &p_desc, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: f13 particle_batch result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done13;
		}

		/* C2 (N25): textured particle quad [24..36, 46..58] sampling the 2x2
		 * asymmetric atlas so integer_uvs quadrant orientation is verified. */
		{
			static const float part_atlas_pos[8] = {
				0.0f, 0.0f,  12.0f, 0.0f,  12.0f, 12.0f,  0.0f, 12.0f,
			};
			static const float part_atlas_col[16] = {
				1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
				1.0f, 1.0f, 1.0f, 1.0f,  1.0f, 1.0f, 1.0f, 1.0f,
			};
			static const int16_t part_atlas_uv[8] = {
				0, 0,  1, 0,  1, 1,  0, 1,
			};

			CHECK_GOTO("f13 bind atlas part", te4_renderer_legacy_state_bind_texture(
				state, &atlas_bind), done13);
			memset(&p_desc, 0, sizeof(p_desc));
			p_desc.positions = part_atlas_pos;
			p_desc.colors = part_atlas_col;
			p_desc.integer_uvs = part_atlas_uv;
			p_desc.vertex_count = 4u;
			p_desc.legacy_chunk_vertex_count = 4u;
			p_desc.translation[0] = 24.0f;
			p_desc.translation[1] = 46.0f;
			p_desc.uniform_scale = 1.0f;
			p_desc.rotation_degrees = 0.0f;
			p_desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
			p_desc.available_texture_binding_count = 1u;
			p_desc.available_texture_bindings[0] = atlas_bind;
			memset(&err, 0, sizeof(err));
			dres = te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &p_desc, &err);
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
				fprintf(stderr, "DIFF FAIL [%s]: f13 particle_batch atlas result=%d: %s\n",
					tag, (int)dres, err.message[0] ? err.message : "(no message)");
				goto done13;
			}
		}

		/* D: sphere mesh (depth test enabled, centered at (48, 46), r=9.5 keeps
		 * every pixel center >= 0.35 px from the equator edges). */
		CHECK_GOTO("f13 sphere depth on", te4_renderer_legacy_state_set_depth_test(
			state, TE4_RENDERER_TRUE), done13);
		CHECK_GOTO("f13 sphere color", te4_renderer_legacy_state_set_color(
			state, 1.0f, 1.0f, 1.0f, 1.0f), done13);
		CHECK_GOTO("f13 sphere bind atlas", te4_renderer_legacy_state_bind_texture(
			state, &atlas_bind), done13);
		CHECK_GOTO("f13 sphere push", te4_renderer_legacy_state_push_matrix(state), done13);
		matrix_pushed = 1;
		CHECK_GOTO("f13 sphere translate", te4_renderer_legacy_state_translate(
			state, 48.0f, 46.0f, 0.0f), done13);
		memset(&err, 0, sizeof(err));
		dres = te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(
			bridge, &sphere, &err);
		if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			fprintf(stderr, "DIFF FAIL [%s]: f13 sphere_mesh result=%d: %s\n",
				tag, (int)dres, err.message[0] ? err.message : "(no message)");
			goto done13;
		}
		CHECK_GOTO("f13 sphere pop", te4_renderer_legacy_state_pop_matrix(state), done13);
		matrix_pushed = 0;
		CHECK_GOTO("f13 sphere depth off", te4_renderer_legacy_state_set_depth_test(
			state, TE4_RENDERER_FALSE), done13);

		CHECK_GOTO("f13 end_frame", te4_renderer_context_end_frame(ctx, &err), done13);
		if (capture_current(tag, ctx, out->pixels[13]) == 0)
			f13_rc = 0;

	done13:
		if (matrix_pushed && state) {
			(void)te4_renderer_legacy_state_pop_matrix(state);
		}
		if (te4_renderer_context_is_frame_active(ctx)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_end_frame(ctx, &err);
		}
		te4_renderer_legacy_sphere_mesh_destroy(&sphere);
		te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
		te4_renderer_legacy_state_adapter_destroy(state);
		te4_renderer_legacy_surface_mirror_destroy(mirror);
		if (!te4_renderer_handle_is_null(atlas_tex)) {
			memset(&err, 0, sizeof(err));
			st = te4_renderer_context_destroy_texture(ctx, atlas_tex, &err);
			if (st != TE4_RENDERER_OK) {
				fail_st(tag, "destroy13 atlas", st, &err);
				f13_rc = 1;
			}
		}
		if (!te4_renderer_handle_is_null(white_tex)) {
			memset(&err, 0, sizeof(err));
			st = te4_renderer_context_destroy_texture(ctx, white_tex, &err);
			if (st != TE4_RENDERER_OK) {
				fail_st(tag, "destroy13 white", st, &err);
				f13_rc = 1;
			}
		}
		if (f13_rc != 0) return 1;
	}

	/* 14: compat_fbo_fragcoord_orient -- asymmetric 4-quadrant FBO pattern
	 * (TL=Red, TR=Green, BL=Blue, BR=Yellow) verifying normal FBO copy,
	 * gl_TexCoord post-effect, single-sampler gl_FragCoord.xy/texSize,
	 * real underwater.frag, real timestop.frag, chained underwater+timestop
	 * in both orders, direct fbo:toScreen(customShader) with gl_FragCoord,
	 * repeated FBO redraw / alias generation update, multi-sampler FBO alias,
	 * and real full_fbo.frag gamma pass. */
	{
		static const char vsrc[] =
			"#version 120\n"
			"void main() {\n"
			"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
			"    gl_FrontColor = gl_Color;\n"
			"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
			"}\n";
		static const char fsrc_texcoord[] =
			"#version 120\n"
			"uniform sampler2D tex;\n"
			"void main() {\n"
			"    gl_FragColor = texture2D(tex, gl_TexCoord[0].xy);\n"
			"}\n";
		static const char fsrc_fragcoord[] =
			"#version 120\n"
			"uniform sampler2D tex;\n"
			"uniform vec2 texSize;\n"
			"void main() {\n"
			"    gl_FragColor = texture2D(tex, gl_FragCoord.xy / texSize);\n"
			"}\n";
		static const char fsrc_multi[] =
			"#version 120\n"
			"uniform sampler2D tex;\n"
			"uniform sampler2D aux;\n"
			"void main() {\n"
			"    vec4 a = texture2D(tex, gl_TexCoord[0].xy);\n"
			"    vec4 b = texture2D(aux, gl_TexCoord[0].xy);\n"
			"    gl_FragColor = vec4(a.rgb * b.rgb, a.a);\n"
			"}\n";
		const uint32_t fbo_sz = 28u;
		const float fbo_szf = 28.0f;
		const float tex_size_val[2] = { 28.0f, 28.0f };
		const float map_coord_val[2] = { 28.0f, 28.0f };
		const float player_pos_val[2] = { 7.0f, 7.0f };
		const float zero_f = 0.0f;
		const float inner_r = 2.0f;
		const float outer_r = 9.0f;
		const float tick_real = 10.0f;
		const float grow_speed = 1.0f;
		const float gamma_val = 2.0f;
		const uint32_t unit0 = 0u;
		const uint32_t unit1 = 1u;
		int source_owner = 101, scratch_owner = 102, final_owner = 103;
		int tile_uw_owner = 104, tile_ts_owner = 105;
		int tile_chain_owner = 106, tile_mut_owner = 107;
		char *uw_src = NULL;
		char *ts_src = NULL;
		char *full_src = NULL;
		te4_renderer_legacy_surface_mirror *mirror = NULL;
		te4_renderer_legacy_state_adapter *state = NULL;
		te4_renderer_legacy_fbo_companion *fbo_comp = NULL;
		te4_renderer_legacy_shader_companion *shader_comp = NULL;
		te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
		te4_renderer_legacy_shader_program *prog_tc = NULL;
		te4_renderer_legacy_shader_program *prog_fc = NULL;
		te4_renderer_legacy_shader_program *prog_uw = NULL;
		te4_renderer_legacy_shader_program *prog_ts = NULL;
		te4_renderer_legacy_shader_program *prog_multi = NULL;
		te4_renderer_legacy_shader_program *prog_full = NULL;
		te4_renderer_legacy_shader_draw_scope *scope = NULL;
		te4_renderer_shader_draw_payload *pay_tc = NULL;
		te4_renderer_shader_draw_payload *pay_fc = NULL;
		te4_renderer_shader_draw_payload *pay_uw = NULL;
		te4_renderer_shader_draw_payload *pay_ts = NULL;
		te4_renderer_shader_draw_payload *pay_multi = NULL;
		te4_renderer_handle prog_tc_h = te4_renderer_null_handle();
		te4_renderer_handle prog_fc_h = te4_renderer_null_handle();
		te4_renderer_handle prog_uw_h = te4_renderer_null_handle();
		te4_renderer_handle prog_ts_h = te4_renderer_null_handle();
		te4_renderer_handle prog_multi_h = te4_renderer_null_handle();
		te4_renderer_handle prog_full_h = te4_renderer_null_handle();
		te4_renderer_handle scope_h = te4_renderer_null_handle();
		te4_renderer_handle poff = te4_renderer_null_handle();
		te4_renderer_handle pwin = te4_renderer_null_handle();
		te4_renderer_handle aux_tex = te4_renderer_null_handle();
		te4_renderer_legacy_fbo_view src_view, scratch_view, final_view;
		te4_renderer_legacy_fbo_view uw_view, ts_view, chain_view, mut_view;
		te4_renderer_render_target_info src_rti;
		te4_renderer_color zero_clear = { 0.0f, 0.0f, 0.0f, 1.0f };
		te4_renderer_clear_desc win_cd = {
			TE4_RENDERER_TRUE,
			{ 10.0f / 255.0f, 14.0f / 255.0f, 22.0f / 255.0f, 1.0f },
			TE4_RENDERER_FALSE, 1.0f,
		};
		te4_renderer_frame_desc fd;
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		te4_renderer_legacy_post_effect_pass_desc passes[2];
		te4_renderer_legacy_post_effect_chain_desc chain;
		te4_renderer_legacy_resolved_texture_quad_desc rdesc;
		te4_renderer_texture_binding aux_binding;
		te4_renderer_legacy_draw_result dres;
		uint8_t rb[28 * 28 * 4];
		int open_owner_id = 0;
		void *open_owner_ptr = NULL;
		int rb_fail = 0;
		int f14_rc = 1;

		uw_src = read_text_file("game/modules/tome/data/gfx/shaders/main_fbo/underwater.frag");
		ts_src = read_text_file("game/modules/tome/data/gfx/shaders/main_fbo/timestop.frag");
		full_src = read_text_file("game/modules/tome/data/gfx/shaders/full_fbo.frag");
		if (!uw_src || !ts_src || !full_src) {
			fprintf(stderr, "DIFF FAIL [%s]: f14 unable to load real shader files\n", tag);
			goto done14;
		}

		CHECK_GOTO("f14 mirror", te4_renderer_legacy_surface_mirror_create(ctx, &mirror, &err), done14);
		CHECK_GOTO("f14 state", te4_renderer_legacy_state_adapter_create(ctx, &state, &err), done14);
		CHECK_GOTO("f14 fbo_comp", te4_renderer_legacy_fbo_companion_create(ctx, &fbo_comp, &err), done14);
		CHECK_GOTO("f14 shader_comp", te4_renderer_legacy_shader_companion_create(ctx, &shader_comp, &err), done14);
		CHECK_GOTO("f14 bridge", te4_renderer_legacy_texture_draw_bridge_create(
			ctx, mirror, state, shader_comp, fbo_comp, &bridge, &err), done14);

		CHECK_GOTO("f14 add src", te4_renderer_legacy_fbo_companion_add(fbo_comp, &source_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add scratch", te4_renderer_legacy_fbo_companion_add(fbo_comp, &scratch_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add final", te4_renderer_legacy_fbo_companion_add(fbo_comp, &final_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add tile_uw", te4_renderer_legacy_fbo_companion_add(fbo_comp, &tile_uw_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add tile_ts", te4_renderer_legacy_fbo_companion_add(fbo_comp, &tile_ts_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add tile_ch", te4_renderer_legacy_fbo_companion_add(fbo_comp, &tile_chain_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		CHECK_GOTO("f14 add tile_mu", te4_renderer_legacy_fbo_companion_add(fbo_comp, &tile_mut_owner, fbo_sz, fbo_sz, 1u, &err), done14);
		if (!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &source_owner, &src_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &scratch_owner, &scratch_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &final_owner, &final_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &tile_uw_owner, &uw_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &tile_ts_owner, &ts_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &tile_chain_owner, &chain_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, &tile_mut_owner, &mut_view)) {
			fprintf(stderr, "DIFF FAIL [%s]: f14 FBO lookup failed\n", tag);
			goto done14;
		}
		CHECK_GOTO("f14 src rt_info", te4_renderer_context_render_target_info(ctx, src_view.target, &src_rti), done14);
		CHECK_GOTO("f14 poff", make_pipe(ctx, &src_rti.signature,
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&poff, &err), done14);
		CHECK_GOTO("f14 pwin", make_pipe(ctx, &win_sig,
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
			&pwin, &err), done14);

		/* Solid half-tint 2x2 auxiliary texture for multi-sampler FBO alias check. */
		{
			te4_renderer_texture_desc td;
			te4_renderer_texture_upload_desc ud;
			uint8_t px[2 * 2 * 4] = {
				128, 255, 128, 255,  128, 255, 128, 255,
				128, 255, 128, 255,  128, 255, 128, 255,
			};
			memset(&td, 0, sizeof(td));
			td.dimension = TE4_RENDERER_TEXTURE_2D;
			td.width = 2u; td.height = 2u; td.depth = 1u;
			td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
			td.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED | TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
			CHECK_GOTO("f14 aux tex", te4_renderer_context_create_texture(ctx, &td, "f14-aux", &aux_tex, &err), done14);
			memset(&ud, 0, sizeof(ud));
			ud.texture = aux_tex;
			ud.region.width = 2u; ud.region.height = 2u; ud.region.depth = 1u;
			ud.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			ud.pixels = px; ud.row_pitch = 8u; ud.slice_pitch = 16u;
			ud.byte_count = sizeof(px);
			CHECK_GOTO("f14 aux upload", te4_renderer_context_upload_texture(ctx, &ud, &err), done14);
			set_nearest_binding(&aux_binding, 1u, aux_tex);
		}

		/* Build and configure all shaders. */
		CHECK_GOTO("f14 prog_tc", build_legacy_shader_program("f14_tc", vsrc, fsrc_texcoord, &prog_tc, &err), done14);
		CHECK_GOTO("f14 prog_fc", build_legacy_shader_program("f14_fc", vsrc, fsrc_fragcoord, &prog_fc, &err), done14);
		CHECK_GOTO("f14 prog_uw", build_legacy_shader_program("f14_uw", vsrc, uw_src, &prog_uw, &err), done14);
		CHECK_GOTO("f14 prog_ts", build_legacy_shader_program("f14_ts", vsrc, ts_src, &prog_ts, &err), done14);
		CHECK_GOTO("f14 prog_multi", build_legacy_shader_program("f14_multi", vsrc, fsrc_multi, &prog_multi, &err), done14);
		CHECK_GOTO("f14 prog_full", build_legacy_shader_program("f14_full", vsrc, full_src, &prog_full, &err), done14);

		CHECK_GOTO("f14 tc tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_tc, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 fc tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_fc, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 fc texSize", te4_renderer_legacy_shader_program_set_float_range(
			prog_fc, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "texSize", TE4_RENDERER_SHADER_VALUE_VEC2, 0u, 1u, tex_size_val, 2u), done14);

		CHECK_GOTO("f14 uw tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_uw, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 uw texSize", te4_renderer_legacy_shader_program_set_float_range(
			prog_uw, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "texSize", TE4_RENDERER_SHADER_VALUE_VEC2, 0u, 1u, tex_size_val, 2u), done14);
		CHECK_GOTO("f14 uw mapCoord", te4_renderer_legacy_shader_program_set_float_range(
			prog_uw, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "mapCoord", TE4_RENDERER_SHADER_VALUE_VEC2, 0u, 1u, map_coord_val, 2u), done14);
		CHECK_GOTO("f14 uw tick", te4_renderer_legacy_shader_program_set_float_range(
			prog_uw, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tick", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &zero_f, 1u), done14);

		CHECK_GOTO("f14 ts tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 ts texSize", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "texSize", TE4_RENDERER_SHADER_VALUE_VEC2, 0u, 1u, tex_size_val, 2u), done14);
		CHECK_GOTO("f14 ts playerPos", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "playerPos", TE4_RENDERER_SHADER_VALUE_VEC2, 0u, 1u, player_pos_val, 2u), done14);
		CHECK_GOTO("f14 ts inner", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "innerRadius", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &inner_r, 1u), done14);
		CHECK_GOTO("f14 ts outer", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "outerRadius", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &outer_r, 1u), done14);
		CHECK_GOTO("f14 ts tick_start", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tick_start", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &zero_f, 1u), done14);
		CHECK_GOTO("f14 ts tick_real", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tick_real", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &tick_real, 1u), done14);
		CHECK_GOTO("f14 ts growSpeed", te4_renderer_legacy_shader_program_set_float_range(
			prog_ts, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "growSpeed", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &grow_speed, 1u), done14);

		CHECK_GOTO("f14 multi tex", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_multi, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 multi aux", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_multi, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "aux", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit1, 1u), done14);

		CHECK_GOTO("f14 full sceneBuffer", te4_renderer_legacy_shader_program_set_texture_unit_range(
			prog_full, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "sceneBuffer", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit0, 1u), done14);
		CHECK_GOTO("f14 full gamma", te4_renderer_legacy_shader_program_set_float_range(
			prog_full, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "gamma", TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &gamma_val, 1u), done14);

		CHECK_GOTO("f14 mat tc", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_tc, &prog_tc_h, &err), done14);
		CHECK_GOTO("f14 mat fc", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_fc, &prog_fc_h, &err), done14);
		CHECK_GOTO("f14 mat uw", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_uw, &prog_uw_h, &err), done14);
		CHECK_GOTO("f14 mat ts", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_ts, &prog_ts_h, &err), done14);
		CHECK_GOTO("f14 mat multi", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_multi, &prog_multi_h, &err), done14);
		CHECK_GOTO("f14 mat full", te4_renderer_legacy_shader_program_materialize(shader_comp, prog_full, &prog_full_h, &err), done14);

		if (te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_tc_h) ||
			te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_multi_h) ||
			te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_full_h) ||
			!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_fc_h) ||
			!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_uw_h) ||
			!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(shader_comp, prog_ts_h)) {
			fprintf(stderr, "DIFF FAIL [%s]: f14 uses_legacy_fragcoord classification mismatch\n", tag);
			goto done14;
		}

		/* Snapshot immutable post-effect payloads. */
#define F14_SNAP(p_prog, p_out, lbl) \
		do { \
			CHECK_GOTO(lbl " begin", te4_renderer_legacy_shader_companion_begin_draw_scope( \
				shader_comp, (p_prog), NULL, 0u, &scope, &scope_h, &err), done14); \
			CHECK_GOTO(lbl " snap", te4_renderer_legacy_shader_companion_snapshot_active( \
				shader_comp, scope_h, &(p_out)), done14); \
			CHECK_GOTO(lbl " end", te4_renderer_legacy_shader_companion_end_draw_scope( \
				shader_comp, scope), done14); \
			scope = NULL; \
		} while (0)
		F14_SNAP(prog_tc, pay_tc, "f14 pay_tc");
		F14_SNAP(prog_fc, pay_fc, "f14 pay_fc");
		F14_SNAP(prog_uw, pay_uw, "f14 pay_uw");
		F14_SNAP(prog_ts, pay_ts, "f14 pay_ts");
		F14_SNAP(prog_multi, pay_multi, "f14 pay_multi");
#undef F14_SNAP

		/* Helper macro to paint 4 quadrants into source_owner. */
#define F14_DRAW_SOURCE(tl_r,tl_g,tl_b, tr_r,tr_g,tr_b, bl_r,bl_g,bl_b, br_r,br_g,br_b, lbl) \
		do { \
			CHECK_GOTO(lbl " begin", te4_renderer_legacy_fbo_companion_begin( \
				fbo_comp, &source_owner, &zero_clear, &err), done14); \
			open_owner_id = 1; open_owner_ptr = &source_owner; \
			memset(&dd, 0, sizeof(dd)); \
			dd.target = src_view.target; dd.pipeline = poff; \
			dd.vertices = q.vertices; dd.vertex_count = 4u; \
			dd.indices = q.indices; dd.index_count = 6u; \
			CHECK_GOTO(lbl " state", te4_renderer_draw_state_2d(fbo_sz, fbo_sz, &dd.state), done14); \
			fill_quad(&q, 0.0f, 0.0f, 14.0f, 14.0f, 0.0f, (tl_r)/255.0f, (tl_g)/255.0f, (tl_b)/255.0f, 1.0f, 0,0,1,1); \
			CHECK_GOTO(lbl " tl", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14); \
			fill_quad(&q, 14.0f, 0.0f, 14.0f, 14.0f, 0.0f, (tr_r)/255.0f, (tr_g)/255.0f, (tr_b)/255.0f, 1.0f, 0,0,1,1); \
			CHECK_GOTO(lbl " tr", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14); \
			fill_quad(&q, 0.0f, 14.0f, 14.0f, 14.0f, 0.0f, (bl_r)/255.0f, (bl_g)/255.0f, (bl_b)/255.0f, 1.0f, 0,0,1,1); \
			CHECK_GOTO(lbl " bl", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14); \
			fill_quad(&q, 14.0f, 14.0f, 14.0f, 14.0f, 0.0f, (br_r)/255.0f, (br_g)/255.0f, (br_b)/255.0f, 1.0f, 0,0,1,1); \
			CHECK_GOTO(lbl " br", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14); \
			CHECK_GOTO(lbl " end", te4_renderer_legacy_fbo_companion_end( \
				fbo_comp, &source_owner, NULL, &err), done14); \
			open_owner_id = 0; open_owner_ptr = NULL; \
			CHECK_GOTO(lbl " auth", te4_renderer_legacy_fbo_companion_set_authoritative( \
				fbo_comp, &source_owner, TE4_RENDERER_TRUE, &err), done14); \
		} while (0)

		/* Helper macro to run a 1-pass post-effect chain source -> dst_owner. */
#define F14_RUN_POST1(dst_owner_ptr, dst_view, sh_h, sh_pay, lbl) \
		do { \
			memset(passes, 0, sizeof(passes)); \
			passes[0].target = (dst_view).target; \
			passes[0].target_extent.width = fbo_sz; passes[0].target_extent.height = fbo_sz; \
			passes[0].target_coordinate_width = fbo_szf; passes[0].target_coordinate_height = fbo_szf; \
			passes[0].source = src_view.color; passes[0].source.logical_unit = 0u; \
			passes[0].source_fbo_owner_identity = &source_owner; \
			passes[0].shader_program = (sh_h); passes[0].shader_payload = (sh_pay); \
			fill_legacy_quad(&passes[0].quad, 0.0f, 0.0f, fbo_szf, fbo_szf, 1,1,1,1, 0,1,1,0); \
			chain.passes = passes; chain.pass_count = 1u; \
			CHECK_GOTO(lbl " begin", te4_renderer_legacy_fbo_companion_begin( \
				fbo_comp, (dst_owner_ptr), &zero_clear, &err), done14); \
			open_owner_id = 1; open_owner_ptr = (dst_owner_ptr); \
			CHECK_GOTO(lbl " tgt", te4_renderer_legacy_state_set_target( \
				state, (dst_view).target, fbo_sz, fbo_sz, fbo_szf, fbo_szf), done14); \
			CHECK_GOTO(lbl " depth", te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_FALSE), done14); \
			CHECK_GOTO(lbl " scis", te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE, 0,0,0,0), done14); \
			CHECK_GOTO(lbl " ident", te4_renderer_legacy_state_load_identity(state), done14); \
			memset(&err, 0, sizeof(err)); \
			dres = te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(bridge, &chain, &err); \
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) { \
				fprintf(stderr, "DIFF FAIL [%s]: " lbl " submit=%d: %s\n", \
					tag, (int)dres, err.message[0] ? err.message : "(no message)"); \
				goto done14; \
			} \
			CHECK_GOTO(lbl " end", te4_renderer_legacy_fbo_companion_end( \
				fbo_comp, (dst_owner_ptr), NULL, &err), done14); \
			open_owner_id = 0; open_owner_ptr = NULL; \
			CHECK_GOTO(lbl " auth", te4_renderer_legacy_fbo_companion_set_authoritative( \
				fbo_comp, (dst_owner_ptr), TE4_RENDERER_TRUE, &err), done14); \
		} while (0)

		/* Helper macro to run a 2-pass post-effect chain source -> scratch -> dst. */
#define F14_RUN_POST2(dst_owner_ptr, dst_view, sh1_h, sh1_pay, sh2_h, sh2_pay, lbl) \
		do { \
			memset(passes, 0, sizeof(passes)); \
			passes[0].target = scratch_view.target; \
			passes[0].target_extent.width = fbo_sz; passes[0].target_extent.height = fbo_sz; \
			passes[0].target_coordinate_width = fbo_szf; passes[0].target_coordinate_height = fbo_szf; \
			passes[0].source = src_view.color; passes[0].source.logical_unit = 0u; \
			passes[0].source_fbo_owner_identity = &source_owner; \
			passes[0].shader_program = (sh1_h); passes[0].shader_payload = (sh1_pay); \
			fill_legacy_quad(&passes[0].quad, 0.0f, 0.0f, fbo_szf, fbo_szf, 1,1,1,1, 0,1,1,0); \
			passes[1].target = (dst_view).target; \
			passes[1].target_extent.width = fbo_sz; passes[1].target_extent.height = fbo_sz; \
			passes[1].target_coordinate_width = fbo_szf; passes[1].target_coordinate_height = fbo_szf; \
			passes[1].source = scratch_view.color; passes[1].source.logical_unit = 0u; \
			passes[1].source_fbo_owner_identity = &scratch_owner; \
			passes[1].shader_program = (sh2_h); passes[1].shader_payload = (sh2_pay); \
			fill_legacy_quad(&passes[1].quad, 0.0f, 0.0f, fbo_szf, fbo_szf, 1,1,1,1, 0,1,1,0); \
			chain.passes = passes; chain.pass_count = 2u; \
			CHECK_GOTO(lbl " begin", te4_renderer_legacy_fbo_companion_begin( \
				fbo_comp, (dst_owner_ptr), &zero_clear, &err), done14); \
			open_owner_id = 1; open_owner_ptr = (dst_owner_ptr); \
			CHECK_GOTO(lbl " tgt", te4_renderer_legacy_state_set_target( \
				state, (dst_view).target, fbo_sz, fbo_sz, fbo_szf, fbo_szf), done14); \
			CHECK_GOTO(lbl " depth", te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_FALSE), done14); \
			CHECK_GOTO(lbl " scis", te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE, 0,0,0,0), done14); \
			CHECK_GOTO(lbl " ident", te4_renderer_legacy_state_load_identity(state), done14); \
			memset(&err, 0, sizeof(err)); \
			dres = te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(bridge, &chain, &err); \
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) { \
				fprintf(stderr, "DIFF FAIL [%s]: " lbl " submit=%d: %s\n", \
					tag, (int)dres, err.message[0] ? err.message : "(no message)"); \
				goto done14; \
			} \
			CHECK_GOTO(lbl " end", te4_renderer_legacy_fbo_companion_end( \
				fbo_comp, (dst_owner_ptr), NULL, &err), done14); \
			open_owner_id = 0; open_owner_ptr = NULL; \
			CHECK_GOTO(lbl " auth", te4_renderer_legacy_fbo_companion_set_authoritative( \
				fbo_comp, (dst_owner_ptr), TE4_RENDERER_TRUE, &err), done14); \
		} while (0)

		/* Helper macro for direct fbo:toScreen(customShader or NULL) via submit_resolved_quad. */
#define F14_RUN_TOSCREEN(dst_owner_ptr, dst_view, sh_prog_ptr, lbl) \
		do { \
			CHECK_GOTO(lbl " begin", te4_renderer_legacy_fbo_companion_begin( \
				fbo_comp, (dst_owner_ptr), &zero_clear, &err), done14); \
			open_owner_id = 1; open_owner_ptr = (dst_owner_ptr); \
			CHECK_GOTO(lbl " tgt", te4_renderer_legacy_state_set_target( \
				state, (dst_view).target, fbo_sz, fbo_sz, fbo_szf, fbo_szf), done14); \
			CHECK_GOTO(lbl " depth", te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_FALSE), done14); \
			CHECK_GOTO(lbl " scis", te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE, 0,0,0,0), done14); \
			CHECK_GOTO(lbl " ident", te4_renderer_legacy_state_load_identity(state), done14); \
			CHECK_GOTO(lbl " bind0", te4_renderer_legacy_state_bind_texture(state, &src_view.color), done14); \
			if ((sh_prog_ptr) != NULL) { \
				CHECK_GOTO(lbl " sel", te4_renderer_legacy_shader_companion_select( \
					shader_comp, (sh_prog_ptr), &scope_h, &err), done14); \
				CHECK_GOTO(lbl " setsh", te4_renderer_legacy_state_set_shader_program(state, scope_h), done14); \
			} else { \
				te4_renderer_legacy_shader_companion_clear_selection(shader_comp); \
				CHECK_GOTO(lbl " clrsh", te4_renderer_legacy_state_set_shader_program(state, te4_renderer_null_handle()), done14); \
			} \
			memset(&rdesc, 0, sizeof(rdesc)); \
			rdesc.binding = src_view.color; rdesc.binding.logical_unit = 0u; \
			rdesc.blend_mode = TE4_RENDERER_BLEND_REPLACE; \
			rdesc.deferred_fbo_owner_identity = &source_owner; \
			fill_legacy_quad(&rdesc.quad, 0.0f, 0.0f, fbo_szf, fbo_szf, 1,1,1,1, 0,1,1,0); \
			memset(&err, 0, sizeof(err)); \
			dres = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge, &rdesc, &err); \
			te4_renderer_legacy_shader_companion_clear_selection(shader_comp); \
			(void)te4_renderer_legacy_state_set_shader_program(state, te4_renderer_null_handle()); \
			if (dres != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) { \
				fprintf(stderr, "DIFF FAIL [%s]: " lbl " submit=%d: %s\n", \
					tag, (int)dres, err.message[0] ? err.message : "(no message)"); \
				goto done14; \
			} \
			CHECK_GOTO(lbl " end", te4_renderer_legacy_fbo_companion_end( \
				fbo_comp, (dst_owner_ptr), NULL, &err), done14); \
			open_owner_id = 0; open_owner_ptr = NULL; \
			CHECK_GOTO(lbl " auth", te4_renderer_legacy_fbo_companion_set_authoritative( \
				fbo_comp, (dst_owner_ptr), TE4_RENDERER_TRUE, &err), done14); \
		} while (0)

		/* Sub-test 1: Normal FBO copy (no shader) & single-sampler gl_TexCoord */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f1 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_DRAW_SOURCE(220,30,30, 30,220,30, 30,30,220, 220,220,30, "f14 draw1");
		F14_RUN_TOSCREEN(&final_owner, final_view, NULL, "f14 copy");
		CHECK_GOTO("f14 f1 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb copy", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-copy-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-copy-tr", rb, fbo_sz, 21u, 7u, 30, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-copy-bl", rb, fbo_sz, 7u, 21u, 30, 30, 220, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-copy-br", rb, fbo_sz, 21u, 21u, 220, 220, 30, 255, 1);

		/* Sub-test 2: Single-sampler gl_TexCoord post-effect */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f2 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST1(&final_owner, final_view, prog_tc_h, pay_tc, "f14 post_tc");
		CHECK_GOTO("f14 f2 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb tc", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-tc-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tc-tr", rb, fbo_sz, 21u, 7u, 30, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tc-bl", rb, fbo_sz, 7u, 21u, 30, 30, 220, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tc-br", rb, fbo_sz, 21u, 21u, 220, 220, 30, 255, 1);

		/* Sub-test 3: Single-sampler gl_FragCoord.xy / texSize post-effect */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f3 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST1(&final_owner, final_view, prog_fc_h, pay_fc, "f14 post_fc");
		CHECK_GOTO("f14 f3 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb fc", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-fc-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-fc-tr", rb, fbo_sz, 21u, 7u, 30, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-fc-bl", rb, fbo_sz, 7u, 21u, 30, 30, 220, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-fc-br", rb, fbo_sz, 21u, 21u, 220, 220, 30, 255, 1);

		/* Sub-test 4: Real underwater.frag (saved into tile_uw_owner) */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f4 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST1(&tile_uw_owner, uw_view, prog_uw_h, pay_uw, "f14 post_uw");
		CHECK_GOTO("f14 f4 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb uw", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &tile_uw_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-uw-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-tr", rb, fbo_sz, 21u, 7u, 30, 220, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-bl", rb, fbo_sz, 7u, 21u, 30, 30, 220, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-br", rb, fbo_sz, 21u, 21u, 220, 220, 30, 255, 4);

		/* Sub-test 5: Real timestop.frag (playerPos=(7,7) -> TL red untouched,
		 * TR/BL/BR grayscale-tinted with distinct luminances) */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f5 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST1(&tile_ts_owner, ts_view, prog_ts_h, pay_ts, "f14 post_ts");
		CHECK_GOTO("f14 f5 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb ts", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &tile_ts_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-ts-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 3);
		rb_fail |= expect_px_w(tag, "c14-ts-tr", rb, fbo_sz, 21u, 7u, 138, 130, 148, 255, 3);
		rb_fail |= expect_px_w(tag, "c14-ts-bl", rb, fbo_sz, 7u, 21u, 54, 47, 64, 255, 3);
		rb_fail |= expect_px_w(tag, "c14-ts-br", rb, fbo_sz, 21u, 21u, 190, 182, 202, 255, 3);

		/* Sub-test 6: Chained underwater -> timestop AND timestop -> underwater */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f6a begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST2(&tile_chain_owner, chain_view, prog_uw_h, pay_uw, prog_ts_h, pay_ts, "f14 uw_ts");
		CHECK_GOTO("f14 f6a end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb uw_ts", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &tile_chain_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-uw-ts-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-ts-tr", rb, fbo_sz, 21u, 7u, 138, 130, 148, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-ts-bl", rb, fbo_sz, 7u, 21u, 54, 47, 64, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uw-ts-br", rb, fbo_sz, 21u, 21u, 190, 182, 202, 255, 4);

		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f6b begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_POST2(&final_owner, final_view, prog_ts_h, pay_ts, prog_uw_h, pay_uw, "f14 ts_uw");
		CHECK_GOTO("f14 f6b end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb ts_uw", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-ts-uw-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-ts-uw-tr", rb, fbo_sz, 21u, 7u, 138, 130, 148, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-ts-uw-bl", rb, fbo_sz, 7u, 21u, 54, 47, 64, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-ts-uw-br", rb, fbo_sz, 21u, 21u, 190, 182, 202, 255, 4);

		/* Sub-test 7: Direct fbo:toScreen(customShader) with gl_FragCoord */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f7 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_TOSCREEN(&final_owner, final_view, prog_fc, "f14 toscreen_fc");
		CHECK_GOTO("f14 f7 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb toscreen_fc", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-tsfc-tl", rb, fbo_sz, 7u, 7u, 220, 30, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsfc-tr", rb, fbo_sz, 21u, 7u, 30, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsfc-bl", rb, fbo_sz, 7u, 21u, 30, 30, 220, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsfc-br", rb, fbo_sz, 21u, 21u, 220, 220, 30, 255, 1);

		/* Sub-test 8: Multi-sampler FBO alias unregressed (tex * (0.5, 1.0, 0.5)) */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f8 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		CHECK_GOTO("f14 bind aux", te4_renderer_legacy_state_bind_texture(state, &aux_binding), done14);
		F14_RUN_POST1(&final_owner, final_view, prog_multi_h, pay_multi, "f14 post_multi");
		CHECK_GOTO("f14 unbind aux", te4_renderer_legacy_state_clear_texture_unit(state, 1u), done14);
		CHECK_GOTO("f14 f8 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb multi", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-multi-tl", rb, fbo_sz, 7u, 7u, 110, 30, 15, 255, 2);
		rb_fail |= expect_px_w(tag, "c14-multi-tr", rb, fbo_sz, 21u, 7u, 15, 220, 15, 255, 2);
		rb_fail |= expect_px_w(tag, "c14-multi-bl", rb, fbo_sz, 7u, 21u, 15, 30, 110, 255, 2);
		rb_fail |= expect_px_w(tag, "c14-multi-br", rb, fbo_sz, 21u, 21u, 110, 220, 15, 255, 2);

		/* Sub-test 9: Repeated FBO redraw / content mutation
		 * (TL=Yellow, TR=Blue, BL=Green, BR=Red) -- sampling alias generation
		 * MUST update and never read stale frame! */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f9 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_DRAW_SOURCE(220,220,30, 30,30,220, 30,220,30, 220,30,30, "f14 draw_mut");
		F14_RUN_POST1(&final_owner, final_view, prog_uw_h, pay_uw, "f14 post_uw_mut");
		F14_RUN_TOSCREEN(&tile_mut_owner, mut_view, prog_fc, "f14 toscreen_fc_mut");
		CHECK_GOTO("f14 f9 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb uw_mut", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-uwmut-tl", rb, fbo_sz, 7u, 7u, 220, 220, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uwmut-tr", rb, fbo_sz, 21u, 7u, 30, 30, 220, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uwmut-bl", rb, fbo_sz, 7u, 21u, 30, 220, 30, 255, 4);
		rb_fail |= expect_px_w(tag, "c14-uwmut-br", rb, fbo_sz, 21u, 21u, 220, 30, 30, 255, 4);
		CHECK_GOTO("f14 rb tsmut", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &tile_mut_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_px_w(tag, "c14-tsmut-tl", rb, fbo_sz, 7u, 7u, 220, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsmut-tr", rb, fbo_sz, 21u, 7u, 30, 30, 220, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsmut-bl", rb, fbo_sz, 7u, 21u, 30, 220, 30, 255, 1);
		rb_fail |= expect_px_w(tag, "c14-tsmut-br", rb, fbo_sz, 21u, 21u, 220, 30, 30, 255, 1);

		/* Sub-test 10: Real full_fbo.frag gamma=2.0 on mutated source FBO
		 * (pow(220/255, 0.5)*255 = 237, pow(30/255, 0.5)*255 = 87). */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 f10 begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		F14_RUN_TOSCREEN(&final_owner, final_view, prog_full, "f14 full_fbo_gamma");
		CHECK_GOTO("f14 f10 end", te4_renderer_context_end_frame(ctx, &err), done14);
		CHECK_GOTO("f14 rb full", te4_renderer_legacy_fbo_companion_readback_rgba8(
			fbo_comp, &final_owner, rb, fbo_sz * 4u, sizeof(rb), &err), done14);
		rb_fail |= expect_rgb_w(tag, "c14-full-tl", rb, fbo_sz, 7u, 7u, 237, 237, 87, 3);
		rb_fail |= expect_rgb_w(tag, "c14-full-tr", rb, fbo_sz, 21u, 7u, 87, 87, 237, 3);
		rb_fail |= expect_rgb_w(tag, "c14-full-bl", rb, fbo_sz, 7u, 21u, 87, 237, 87, 3);
		rb_fail |= expect_rgb_w(tag, "c14-full-br", rb, fbo_sz, 21u, 21u, 237, 87, 87, 3);

		/* Composite 4 representative 28x28 tiles onto the 64x64 diff window
		 * (keep y=63 clean bg). */
		fd = (te4_renderer_frame_desc){ seq++, TE4_RENDERER_FALSE };
		CHECK_GOTO("f14 win begin", te4_renderer_context_begin_frame(ctx, &fd, &err), done14);
		CHECK_GOTO("f14 win clear", te4_renderer_context_clear(ctx, &win_cd, &err), done14);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pwin;
		dd.vertices = q.vertices; dd.vertex_count = 4u;
		dd.indices = q.indices; dd.index_count = 6u;
		dd.texture_binding_count = 1u;
		CHECK_GOTO("f14 win state", te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state), done14);

		/* TL tile (2..30, 2..30): underwater */
		fill_quad(&q, 2.0f, 2.0f, 28.0f, 28.0f, 0.0f, 1,1,1,1, 0,0,1,1);
		set_nearest_binding(&dd.texture_bindings[0], 0u, uw_view.color.view.texture);
		CHECK_GOTO("f14 win uw", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14);
		/* TR tile (34..62, 2..30): timestop */
		fill_quad(&q, 34.0f, 2.0f, 28.0f, 28.0f, 0.0f, 1,1,1,1, 0,0,1,1);
		set_nearest_binding(&dd.texture_bindings[0], 0u, ts_view.color.view.texture);
		CHECK_GOTO("f14 win ts", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14);
		/* BL tile (2..30, 34..62): underwater -> timestop chain */
		fill_quad(&q, 2.0f, 34.0f, 28.0f, 28.0f, 0.0f, 1,1,1,1, 0,0,1,1);
		set_nearest_binding(&dd.texture_bindings[0], 0u, chain_view.color.view.texture);
		CHECK_GOTO("f14 win ch", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14);
		/* BR tile (34..62, 34..62): mutated direct fbo:toScreen(gl_FragCoord) */
		fill_quad(&q, 34.0f, 34.0f, 28.0f, 28.0f, 0.0f, 1,1,1,1, 0,0,1,1);
		set_nearest_binding(&dd.texture_bindings[0], 0u, mut_view.color.view.texture);
		CHECK_GOTO("f14 win mut", te4_renderer_context_draw_indexed(ctx, &dd, &err), done14);

		CHECK_GOTO("f14 win end", te4_renderer_context_end_frame(ctx, &err), done14);
		if (capture_current(tag, ctx, out->pixels[14]) == 0 && rb_fail == 0)
			f14_rc = 0;

#undef F14_DRAW_SOURCE
#undef F14_RUN_POST1
#undef F14_RUN_POST2
#undef F14_RUN_TOSCREEN

	done14:
		if (open_owner_id && fbo_comp && open_owner_ptr) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_legacy_fbo_companion_end(fbo_comp, open_owner_ptr, NULL, &err);
		}
		if (te4_renderer_context_is_frame_active(ctx)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_end_frame(ctx, &err);
		}
		if (scope && shader_comp)
			(void)te4_renderer_legacy_shader_companion_end_draw_scope(shader_comp, scope);
		te4_renderer_shader_draw_payload_release(pay_tc);
		te4_renderer_shader_draw_payload_release(pay_fc);
		te4_renderer_shader_draw_payload_release(pay_uw);
		te4_renderer_shader_draw_payload_release(pay_ts);
		te4_renderer_shader_draw_payload_release(pay_multi);
		te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
		te4_renderer_legacy_fbo_companion_destroy(fbo_comp);
		te4_renderer_legacy_shader_companion_destroy(shader_comp);
		te4_renderer_legacy_shader_program_release(prog_tc);
		te4_renderer_legacy_shader_program_release(prog_fc);
		te4_renderer_legacy_shader_program_release(prog_uw);
		te4_renderer_legacy_shader_program_release(prog_ts);
		te4_renderer_legacy_shader_program_release(prog_multi);
		te4_renderer_legacy_shader_program_release(prog_full);
		te4_renderer_legacy_state_adapter_destroy(state);
		te4_renderer_legacy_surface_mirror_destroy(mirror);
		if (!te4_renderer_handle_is_null(aux_tex)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_destroy_texture(ctx, aux_tex, &err);
		}
		if (!te4_renderer_handle_is_null(poff)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_destroy_pipeline(ctx, poff, &err);
		}
		if (!te4_renderer_handle_is_null(pwin)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_destroy_pipeline(ctx, pwin, &err);
		}
		free(uw_src);
		free(ts_src);
		free(full_src);
		if (f14_rc != 0) return 1;
	}

#undef CHECK_GOTO

	return 0;
}

#undef CHECK_OK

static int run_opengl(const SDL_Surface *text_surf, fixture_outputs *out)
{
	SDL_Window *win = NULL;
	SDL_GLContext gl = NULL;
	te4_renderer_context *ctx = NULL;
	te4_renderer_error err;
	te4_renderer_status st;
	int rc = 1;

	if (!SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 8) ||
		!SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 8) ||
		!SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 8) ||
		!SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 8) ||
		!SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24) ||
		!SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1)) {
		fprintf(stderr, "DIFF FAIL: SDL_GL_SetAttribute: %s\n", SDL_GetError());
		goto done;
	}

	win = SDL_CreateWindow("diff-gl", (int)DIFF_W, (int)DIFF_H,
		SDL_WINDOW_HIDDEN | SDL_WINDOW_OPENGL);
	if (!win) { fprintf(stderr, "DIFF FAIL: GL window: %s\n", SDL_GetError()); goto done; }
	gl = SDL_GL_CreateContext(win);
	if (!gl || !SDL_GL_MakeCurrent(win, gl)) {
		fprintf(stderr, "DIFF FAIL: GL context: %s\n", SDL_GetError());
		goto done;
	}
	if (glewInit() != GLEW_OK) {
		fprintf(stderr, "DIFF FAIL: glewInit\n");
		goto done;
	}
	{
		te4_renderer_context_desc cd = { "diff-opengl" };
		te4_renderer_backend_desc bd = te4_renderer_opengl_backend_desc(win);
		count_backend_passes(&bd);
		st = te4_renderer_context_create_for_backend(&cd, &bd, &ctx, &err);
		if (st != TE4_RENDERER_OK) { fail_st("opengl", "create", st, &err); goto done; }
	}
	rc = record_all_fixtures(ctx, text_surf, out);
done:
	if (ctx) te4_renderer_context_destroy(ctx);
	if (gl) SDL_GL_DestroyContext(gl);
	if (win) SDL_DestroyWindow(win);
	return rc;
}

static int run_sdl_gpu(const SDL_Surface *text_surf, fixture_outputs *out)
{
	SDL_Window *win = NULL;
	te4_renderer_context *ctx = NULL;
	te4_renderer_error err;
	te4_renderer_status st;
	int rc = 1;

	win = SDL_CreateWindow("diff-sdlgpu", (int)DIFF_W, (int)DIFF_H,
		SDL_WINDOW_HIDDEN);
	if (!win) { fprintf(stderr, "DIFF FAIL: SDL_GPU window: %s\n", SDL_GetError()); goto done; }
	{
		te4_renderer_context_desc cd = { "diff-sdl-gpu" };
		te4_renderer_backend_desc bd = te4_renderer_sdl_gpu_backend_desc(win);
		count_backend_passes(&bd);
		st = te4_renderer_context_create_for_backend(&cd, &bd, &ctx, &err);
		if (st != TE4_RENDERER_OK) { fail_st("sdl-gpu", "create", st, &err); goto done; }
	}
	rc = record_all_fixtures(ctx, text_surf, out);
done:
	if (ctx) te4_renderer_context_destroy(ctx);
	if (win) SDL_DestroyWindow(win);
	return rc;
}

static int expect_px_w(const char *tag, const char *label, const uint8_t *buf,
	uint32_t stride_w, uint32_t x, uint32_t y,
	int r, int g, int b, int a, int tol)
{
	const uint8_t *p = buf + ((size_t)y * stride_w + x) * 4u;
	int dr = abs((int)p[0] - r), dg = abs((int)p[1] - g);
	int db = abs((int)p[2] - b), da = abs((int)p[3] - a);
	if (dr > tol || dg > tol || db > tol || da > tol) {
		fprintf(stderr,
			"DIFF SEMANTIC FAIL [%s] %s at (%u,%u): got (%u,%u,%u,%u) "
			"expected (%d,%d,%d,%d) tol=%d\n",
			tag, label, x, y, p[0], p[1], p[2], p[3], r, g, b, a, tol);
		return 1;
	}
	return 0;
}

static int expect_px(const char *tag, const char *label, const uint8_t *buf,
	uint32_t x, uint32_t y, int r, int g, int b, int a, int tol)
{
	return expect_px_w(tag, label, buf, DIFF_W, x, y, r, g, b, a, tol);
}

static int verify_depth_format_optional(const char *tag,
	te4_renderer_context *ctx,
	const te4_renderer_target_signature *win_sig,
	uint64_t *seq_ptr,
	te4_renderer_format fmt,
	const char *label)
{
	te4_renderer_handle color_tex = te4_renderer_null_handle();
	te4_renderer_handle depth_tex = te4_renderer_null_handle();
	te4_renderer_handle rt = te4_renderer_null_handle();
	te4_renderer_handle poff = te4_renderer_null_handle();
	te4_renderer_handle pwin = te4_renderer_null_handle();
	te4_renderer_texture_desc td;
	te4_renderer_render_target_desc rtd;
	te4_renderer_render_target_info rti;
	te4_renderer_error err;
	te4_renderer_status st;
	int rc = 1;

	memset(&err, 0, sizeof(err));
	memset(&td, 0, sizeof(td));
	td.dimension = TE4_RENDERER_TEXTURE_2D;
	td.width = 8; td.height = 8; td.depth = 1;
	td.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	td.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	st = te4_renderer_context_create_texture(ctx, &td, "depth_fmt_color",
		&color_tex, &err);
	if (st == TE4_RENDERER_UNSUPPORTED) {
		printf("DIFF SKIP [%s] %s: color texture unsupported\n", tag, label);
		rc = 0;
		goto cleanup;
	}
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format color texture", st, &err);
		goto cleanup;
	}

	memset(&err, 0, sizeof(err));
	memset(&td, 0, sizeof(td));
	td.dimension = TE4_RENDERER_TEXTURE_2D;
	td.width = 8; td.height = 8; td.depth = 1;
	td.format = fmt;
	td.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
	st = te4_renderer_context_create_texture(ctx, &td, label, &depth_tex, &err);
	if (st == TE4_RENDERER_UNSUPPORTED) {
		printf("DIFF SKIP [%s] %s: depth format unsupported\n", tag, label);
		rc = 0;
		goto cleanup;
	}
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format depth texture", st, &err);
		goto cleanup;
	}

	memset(&err, 0, sizeof(err));
	memset(&rtd, 0, sizeof(rtd));
	rtd.color_texture = color_tex;
	rtd.depth_texture = depth_tex;
	st = te4_renderer_context_create_render_target(ctx, &rtd, label, &rt, &err);
	if (st == TE4_RENDERER_UNSUPPORTED) {
		printf("DIFF SKIP [%s] %s: render target unsupported\n", tag, label);
		rc = 0;
		goto cleanup;
	}
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format render target", st, &err);
		goto cleanup;
	}

	st = te4_renderer_context_render_target_info(ctx, rt, &rti);
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format render target info", st, &err);
		goto cleanup;
	}
	if (!rti.signature.has_depth || rti.signature.depth_format != fmt) {
		fprintf(stderr, "DIFF FAIL [%s] %s: unexpected depth signature format\n",
			tag, label);
		goto cleanup;
	}

	memset(&err, 0, sizeof(err));
	st = make_pipe(ctx, &rti.signature, TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
		TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_TRUE, TE4_RENDERER_TRUE,
		&poff, &err);
	if (st == TE4_RENDERER_UNSUPPORTED) {
		printf("DIFF SKIP [%s] %s: offscreen pipeline unsupported\n", tag, label);
		rc = 0;
		goto cleanup;
	}
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format offscreen pipeline", st, &err);
		goto cleanup;
	}

	memset(&err, 0, sizeof(err));
	st = make_pipe(ctx, win_sig, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
		TE4_RENDERER_BLEND_REPLACE, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
		&pwin, &err);
	if (st == TE4_RENDERER_UNSUPPORTED) {
		printf("DIFF SKIP [%s] %s: window pipeline unsupported\n", tag, label);
		rc = 0;
		goto cleanup;
	}
	if (st != TE4_RENDERER_OK) {
		fail_st(tag, "depth-format window pipeline", st, &err);
		goto cleanup;
	}

	{
		te4_renderer_frame_desc fd = { (*seq_ptr)++, TE4_RENDERER_FALSE };
		te4_renderer_pass_desc pd;
		te4_renderer_triangle_quad q;
		te4_renderer_draw_desc dd;
		uint8_t pixels[DIFF_BYTES];
		char lbl[160];
		int in_pass = 0;
		int in_frame = 0;

		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_begin_frame(ctx, &fd, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format begin_frame", st, &err);
			goto cleanup;
		}
		in_frame = 1;

		memset(&pd, 0, sizeof(pd));
		pd.target = rt; pd.extent.width = 8; pd.extent.height = 8;
		pd.color_load = TE4_RENDERER_CLEAR; pd.color_store = TE4_RENDERER_STORE;
		pd.clear_color.r = 0.0f; pd.clear_color.g = 0.0f;
		pd.clear_color.b = 0.0f; pd.clear_color.a = 1.0f;
		pd.depth_load = TE4_RENDERER_CLEAR; pd.depth_store = TE4_RENDERER_STORE;
		pd.clear_depth = 0.5f;
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_begin_pass(ctx, &pd, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format begin_pass", st, &err);
			goto frame_cleanup;
		}
		in_pass = 1;

		fill_quad(&q, 0, 0, 4, 8, 0.6f, 1, 0, 0, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.target = rt; dd.pipeline = poff;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		memset(&err, 0, sizeof(err));
		st = te4_renderer_draw_state_2d(8, 8, &dd.state);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw_state reject", st, &err);
			goto frame_cleanup;
		}
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_draw_indexed(ctx, &dd, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw reject", st, &err);
			goto frame_cleanup;
		}

		fill_quad(&q, 4, 0, 4, 8, 0.4f, 1, 0, 1, 1, 0, 0, 1, 1);
		memset(&err, 0, sizeof(err));
		st = te4_renderer_draw_state_2d(8, 8, &dd.state);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw_state accept", st, &err);
			goto frame_cleanup;
		}
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_draw_indexed(ctx, &dd, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw accept", st, &err);
			goto frame_cleanup;
		}

		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_end_pass(ctx, &err);
		in_pass = 0;
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format end_pass", st, &err);
			goto frame_cleanup;
		}

		fill_quad(&q, 0, 0, 64, 64, 0, 1, 1, 1, 1, 0, 0, 1, 1);
		memset(&dd, 0, sizeof(dd));
		dd.pipeline = pwin;
		dd.vertices = q.vertices; dd.vertex_count = 4;
		dd.indices = q.indices; dd.index_count = 6;
		memset(&err, 0, sizeof(err));
		st = te4_renderer_draw_state_2d(DIFF_W, DIFF_H, &dd.state);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw_state window", st, &err);
			goto frame_cleanup;
		}
		dd.texture_binding_count = 1;
		set_nearest_binding(&dd.texture_bindings[0], 0, color_tex);
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_draw_indexed(ctx, &dd, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format draw window", st, &err);
			goto frame_cleanup;
		}

		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_end_frame(ctx, &err);
		in_frame = 0;
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "depth-format end_frame", st, &err);
			goto cleanup;
		}

		if (capture_current(tag, ctx, pixels) != 0) goto cleanup;
		snprintf(lbl, sizeof(lbl), "%s-z0.6-rejected", label);
		if (expect_px(tag, lbl, pixels, 16, 32, 0, 0, 0, 255, 0) != 0)
			goto cleanup;
		snprintf(lbl, sizeof(lbl), "%s-z0.4-accepted", label);
		if (expect_px(tag, lbl, pixels, 48, 32, 255, 0, 255, 255, 0) != 0)
			goto cleanup;
		rc = 0;
		goto cleanup;

	frame_cleanup:
		if (in_pass) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_end_pass(ctx, &err);
		}
		if (in_frame && te4_renderer_context_is_frame_active(ctx)) {
			memset(&err, 0, sizeof(err));
			(void)te4_renderer_context_end_frame(ctx, &err);
		}
	}

cleanup:
	if (!te4_renderer_handle_is_null(rt)) {
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_destroy_render_target(ctx, rt, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "destroy depth-format render target", st, &err);
			rc = 1;
		}
	}
	if (!te4_renderer_handle_is_null(color_tex)) {
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_destroy_texture(ctx, color_tex, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "destroy depth-format color texture", st, &err);
			rc = 1;
		}
	}
	if (!te4_renderer_handle_is_null(depth_tex)) {
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_destroy_texture(ctx, depth_tex, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "destroy depth-format depth texture", st, &err);
			rc = 1;
		}
	}
	if (!te4_renderer_handle_is_null(poff)) {
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_destroy_pipeline(ctx, poff, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "destroy depth-format offscreen pipeline", st, &err);
			rc = 1;
		}
	}
	if (!te4_renderer_handle_is_null(pwin)) {
		memset(&err, 0, sizeof(err));
		st = te4_renderer_context_destroy_pipeline(ctx, pwin, &err);
		if (st != TE4_RENDERER_OK) {
			fail_st(tag, "destroy depth-format window pipeline", st, &err);
			rc = 1;
		}
	}
	return rc;
}

static int verify_semantics(const fixture_outputs *out,
	const SDL_Surface *text_surf)
{
	const char *tag = out->backend_name;
	int fail = 0;

	/* 0: clear */
	fail |= expect_px(tag, "clear(0,0)", out->pixels[0], 0, 0, 32, 96, 160, 224, 0);
	fail |= expect_px(tag, "clear(63,63)", out->pixels[0], 63, 63, 32, 96, 160, 224, 0);

	/* 1: quad_scissor_depth */
	fail |= expect_px(tag, "scissor-in", out->pixels[1], 15, 15, 255, 0, 0, 255, 0);
	fail |= expect_px(tag, "scissor-out", out->pixels[1], 5, 5, 0, 0, 0, 255, 0);
	fail |= expect_px(tag, "unscissored-green", out->pixels[1], 35, 15, 0, 255, 0, 255, 0);
	fail |= expect_px(tag, "depth-near-blue", out->pixels[1], 25, 40, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "depth-far-yellow", out->pixels[1], 35, 40, 255, 255, 0, 255, 0);

	/* 2: texture_2d_bgra_padded_uv */
	fail |= expect_px(tag, "tex-tl-red", out->pixels[2], 4, 4, 255, 0, 0, 255, 0);
	fail |= expect_px(tag, "tex-tr-green", out->pixels[2], 24, 4, 0, 255, 0, 255, 0);
	fail |= expect_px(tag, "tex-bl-blue", out->pixels[2], 4, 24, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "tex-br-white", out->pixels[2], 24, 24, 255, 255, 255, 255, 0);
	fail |= expect_px(tag, "tex-uv-cyan", out->pixels[2], 48, 16, 0, 255, 255, 255, 0);

	/* 3: blend_5_modes */
	fail |= expect_px(tag, "blend-bg", out->pixels[3], 60, 60, 100, 50, 25, 128, 1);
	fail |= expect_px(tag, "blend-replace", out->pixels[3], 4 * 12 + 6, 6, 200, 100, 60, 128, 1);
	{
		int distinct = 0;
		for (int i = 0; i < 5; ++i) {
			const uint8_t *pi = out->pixels[3] + ((size_t)6 * DIFF_W + (uint32_t)(i * 12 + 6)) * 4u;
			int d_bg = abs((int)pi[0] - 100) + abs((int)pi[1] - 50) +
				abs((int)pi[2] - 25) + abs((int)pi[3] - 128);
			if (d_bg < 10) {
				fprintf(stderr, "DIFF SEMANTIC FAIL [%s] blend strip %d unchanged from bg\n", tag, i);
				fail = 1;
			}
			int unique = 1;
			for (int j = 0; j < i; ++j) {
				const uint8_t *pj = out->pixels[3] + ((size_t)6 * DIFF_W + (uint32_t)(j * 12 + 6)) * 4u;
				if (abs((int)pi[0] - (int)pj[0]) <= 1 &&
					abs((int)pi[1] - (int)pj[1]) <= 1 &&
					abs((int)pi[2] - (int)pj[2]) <= 1 &&
					abs((int)pi[3] - (int)pj[3]) <= 1)
					unique = 0;
			}
			distinct += unique;
		}
		if (distinct < 3) {
			fprintf(stderr, "DIFF SEMANTIC FAIL [%s] blend distinct strips=%d (<3)\n", tag, distinct);
			fail = 1;
		}
	}

	/* 4: text_ttf */
	fail |= expect_px(tag, "text-bg", out->pixels[4], 60, 60, 26, 51, 77, 255, 2);
	{
		const uint8_t *bg = out->pixels[4] + ((size_t)60 * DIFF_W + 60) * 4u;
		size_t lit = 0, aa = 0;
		uint32_t max_x = (uint32_t)(4 + text_surf->w);
		uint32_t max_y = (uint32_t)(4 + text_surf->h);
		if (max_x > DIFF_W) max_x = DIFF_W;
		if (max_y > DIFF_H) max_y = DIFF_H;
		for (uint32_t y = 4; y < max_y; ++y) {
			for (uint32_t x = 4; x < max_x; ++x) {
				const uint8_t *p = out->pixels[4] + ((size_t)y * DIFF_W + x) * 4u;
				int dr = abs((int)p[0] - (int)bg[0]);
				int dg = abs((int)p[1] - (int)bg[1]);
				int db = abs((int)p[2] - (int)bg[2]);
				if (dr > 5 || dg > 5 || db > 5) {
					++lit;
					if (abs((int)p[0] - 230) > 5 || abs((int)p[1] - 204) > 5 ||
						abs((int)p[2] - 51) > 5)
						++aa;
				}
			}
		}
		if (lit < 20 || aa < 5) {
			fprintf(stderr, "DIFF SEMANTIC FAIL [%s] text lit=%zu aa=%zu\n", tag, lit, aa);
			fail = 1;
		}
	}

	/* 5: offscreen_render_to_sample (top-left red, rest blue -> verifies no Y-flip) */
	fail |= expect_px(tag, "rt-tl-red", out->pixels[5], 8, 8, 255, 0, 0, 255, 0);
	fail |= expect_px(tag, "rt-tr-blue", out->pixels[5], 48, 8, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "rt-bl-blue", out->pixels[5], 8, 48, 0, 0, 255, 255, 0);

	/* 6: custom_shader_uniform_tex2d */
	fail |= expect_px(tag, "c6-bg-outside-offset", out->pixels[6], 2, 2, 26, 26, 26, 255, 1);
	fail |= expect_px(tag, "c6-quad-tl", out->pixels[6], 12, 12, 15, 62, 214, 255, 2);
	fail |= expect_px(tag, "c6-quad-tr", out->pixels[6], 30, 12, 45, 182, 94, 255, 2);

	/* 7: custom_shader_fragcoord (legacy bottom-left on window + offscreen) */
	fail |= expect_px(tag, "c7-win-tl", out->pixels[7], 8, 8, 0, 255, 64, 255, 0);
	fail |= expect_px(tag, "c7-win-br", out->pixels[7], 56, 56, 255, 0, 64, 255, 0);
	fail |= expect_px(tag, "c7-rt-tl", out->pixels[7], 26, 26, 0, 255, 64, 255, 0);
	fail |= expect_px(tag, "c7-rt-br", out->pixels[7], 38, 38, 255, 0, 64, 255, 0);

	/* 8: custom_shader_multitex_3d */
	fail |= expect_px(tag, "c8-tex0-tl", out->pixels[8], 16, 16, 240, 30, 10, 255, 0);
	fail |= expect_px(tag, "c8-tex1-tr", out->pixels[8], 48, 16, 10, 230, 50, 255, 0);
	fail |= expect_px(tag, "c8-vol0-bl", out->pixels[8], 16, 48, 20, 40, 250, 255, 0);
	fail |= expect_px(tag, "c8-vol1-br", out->pixels[8], 48, 48, 220, 210, 30, 255, 0);

	/* 9: offscreen_depth_rt (near blue wins overlap across passes; Pass C CLEAR lets far green overwrite) */
	fail |= expect_px(tag, "drt-near-planet", out->pixels[9], 32, 16, 120, 0, 0, 255, 0);
	fail |= expect_px(tag, "drt-left-blue", out->pixels[9], 8, 32, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "drt-overlap-blue", out->pixels[9], 32, 32, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "drt-right-yellow", out->pixels[9], 56, 32, 255, 255, 0, 255, 0);
	fail |= expect_px(tag, "drt-clear-green", out->pixels[9], 32, 56, 0, 255, 0, 255, 0);
	/* Pass D clear_depth=0.5: z=0.6 rejected (keeps blue), z=0.4 accepted (magenta) */
	fail |= expect_px(tag, "drt-half-depth-reject", out->pixels[9], 8, 8, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "drt-half-depth-accept", out->pixels[9], 56, 8, 255, 0, 255, 255, 0);

	/* 10: compat_map_target_outline */
	fail |= expect_px(tag, "c10-bg", out->pixels[10], 60, 60, 0, 48, 0, 255, 0);
	/* Quadrant TL (4,4) 2x: 2-layer map composite */
	fail |= expect_px(tag, "c10-comp-red", out->pixels[10], 6, 6, 240, 20, 10, 255, 0);
	fail |= expect_px(tag, "c10-comp-blend", out->pixels[10], 8, 6, 120, 110, 25, 191, 2);
	fail |= expect_px(tag, "c10-comp-over", out->pixels[10], 12, 8, 0, 100, 20, 64, 2);
	fail |= expect_px(tag, "c10-comp-cyan", out->pixels[10], 16, 6, 0, 220, 240, 255, 0);
	fail |= expect_px(tag, "c10-comp-yellow", out->pixels[10], 6, 16, 240, 240, 0, 255, 0);
	fail |= expect_px(tag, "c10-comp-empty", out->pixels[10], 16, 16, 0, 0, 0, 0, 0);
	/* Quadrant TR (36,4) 2x: opaque blue outline (+2, +1) */
	fail |= expect_px(tag, "c10-op-fg", out->pixels[10], 38, 6, 255, 255, 255, 255, 0);
	fail |= expect_px(tag, "c10-op-shadow1", out->pixels[10], 42, 8, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "c10-op-shadow2", out->pixels[10], 44, 12, 0, 0, 255, 255, 0);
	fail |= expect_px(tag, "c10-op-gap", out->pixels[10], 40, 8, 0, 0, 0, 0, 0);
	/* Quadrant BL (4,36) 2x: semi-transparent magenta outline (+1, 0) */
	fail |= expect_px(tag, "c10-semi-fg", out->pixels[10], 6, 38, 255, 255, 255, 255, 0);
	fail |= expect_px(tag, "c10-semi-overlap-fg", out->pixels[10], 8, 42, 255, 255, 255, 255, 0);
	fail |= expect_px(tag, "c10-semi-shadow1", out->pixels[10], 8, 38, 128, 0, 128, 64, 2);
	fail |= expect_px(tag, "c10-semi-shadow2", out->pixels[10], 10, 42, 128, 0, 128, 64, 2);
	/* N23: alpha=128 source pixel (6,5) overlapped by (+1,0) shadow from (5,5) */
	fail |= expect_px(tag, "c10-semi-src-semi", out->pixels[10], 14, 46, 128, 128, 128, 64, 2);
	fail |= expect_px(tag, "c10-semi-overlap-semi", out->pixels[10], 16, 46, 32, 100, 82, 72, 2);

	/* 11: compat_texture_draw_bridge */
	fail |= expect_px(tag, "c11-bg", out->pixels[11], 2, 2, 16, 24, 40, 255, 0);
	fail |= expect_px(tag, "c11-bg-bottom", out->pixels[11], 32, 63, 16, 24, 40, 255, 0);
	/* A: vertex-color quad at (4..20, 4..20), coral a=128 over (16,24,40,255) */
	fail |= expect_px(tag, "c11-vc-quad", out->pixels[11], 12, 12, 116, 64, 40, 191, 2);
	/* B: TextureView sub-rect TR green (40,200,80) * (0.5,1,0.5) BLEND_NORMAL */
	fail |= expect_px(tag, "c11-tex-normal", out->pixels[11], 32, 12, 20, 200, 40, 255, 1);
	/* C: vertex UV sub-rect BL blue (20,80,220) * (1,0.5,0.5) + bg (16,24,40) */
	fail |= expect_px(tag, "c11-tex-add", out->pixels[11], 52, 12, 36, 64, 150, 255, 1);
	/* D: triangle batch transformed by translate(4,28)*scale(8,6) -> [4..36, 28..52] */
	fail |= expect_px(tag, "c11-tri-tl", out->pixels[11], 12, 34, 200, 40, 20, 255, 0);
	fail |= expect_px(tag, "c11-tri-tr", out->pixels[11], 28, 34, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c11-tri-bl", out->pixels[11], 12, 46, 20, 80, 220, 255, 0);
	fail |= expect_px(tag, "c11-tri-br", out->pixels[11], 28, 46, 240, 220, 40, 255, 0);
	/* E: scissored bridge draws clipped to [44, 52) x [32, 40) */
	fail |= expect_px(tag, "c11-scissor-quad-tl", out->pixels[11], 44, 32, 200, 0, 20, 255, 0);
	fail |= expect_px(tag, "c11-scissor-quad-mid", out->pixels[11], 48, 34, 200, 0, 20, 255, 0);
	fail |= expect_px(tag, "c11-scissor-quad-tr", out->pixels[11], 51, 35, 200, 0, 20, 255, 0);
	fail |= expect_px(tag, "c11-scissor-tri-tl", out->pixels[11], 44, 36, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c11-scissor-tri-mid", out->pixels[11], 48, 38, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c11-scissor-tri-br", out->pixels[11], 51, 39, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c11-scissor-out-left", out->pixels[11], 43, 34, 16, 24, 40, 255, 0);
	fail |= expect_px(tag, "c11-scissor-out-right", out->pixels[11], 52, 34, 16, 24, 40, 255, 0);
	fail |= expect_px(tag, "c11-scissor-out-top", out->pixels[11], 48, 31, 16, 24, 40, 255, 0);
	fail |= expect_px(tag, "c11-scissor-out-bottom", out->pixels[11], 48, 40, 16, 24, 40, 255, 0);
	fail |= expect_px(tag, "c11-scissor-out-bg", out->pixels[11], 56, 44, 16, 24, 40, 255, 0);

	/* 12: compat_fbo_shader_post_chain */
	fail |= expect_px(tag, "c12-bg", out->pixels[12], 4, 4, 12, 20, 12, 255, 0);
	fail |= expect_px(tag, "c12-bg-bottom", out->pixels[12], 32, 63, 12, 20, 12, 255, 0);
	/* Left half (0..32, 12..44): 2x nearest source FBO */
	fail |= expect_px(tag, "c12-planet", out->pixels[12], 16, 28, 120, 160, 200, 255, 1);
	fail |= expect_px(tag, "c12-planet-post", out->pixels[12], 48, 28, 140, 70, 130, 255, 2);
	fail |= expect_px(tag, "c12-src-tl", out->pixels[12], 8, 20, 200, 40, 80, 255, 1);
	fail |= expect_px(tag, "c12-src-tr", out->pixels[12], 24, 20, 40, 200, 160, 255, 1);
	fail |= expect_px(tag, "c12-src-bl", out->pixels[12], 8, 36, 160, 120, 20, 255, 1);
	fail |= expect_px(tag, "c12-src-br", out->pixels[12], 24, 36, 40, 80, 120, 255, 1);
	/* Right half (32..64, 12..44): 2x nearest final FBO after tint + RG swap + bias */
	fail |= expect_px(tag, "c12-final-tl", out->pixels[12], 40, 20, 50, 110, 70, 255, 2);
	fail |= expect_px(tag, "c12-final-tr", out->pixels[12], 56, 20, 170, 30, 110, 255, 2);
	fail |= expect_px(tag, "c12-final-bl", out->pixels[12], 40, 36, 110, 90, 40, 255, 2);
	fail |= expect_px(tag, "c12-final-br", out->pixels[12], 56, 36, 80, 30, 90, 255, 2);

	/* 13: compat_particle_sphere_fan */
	fail |= expect_px(tag, "c13-bg", out->pixels[13], 2, 2, 16, 16, 28, 255, 0);
	fail |= expect_px(tag, "c13-bg-gap", out->pixels[13], 32, 16, 16, 16, 28, 255, 0);
	fail |= expect_px(tag, "c13-bg-bottom", out->pixels[13], 32, 63, 16, 16, 28, 255, 0);
	/* A: vertex-color fan [6..22, 6..22] */
	fail |= expect_px(tag, "c13-vc-top", out->pixels[13], 14, 10, 191, 207, 143, 255, 2);
	fail |= expect_px(tag, "c13-vc-right", out->pixels[13], 18, 14, 112, 175, 191, 255, 2);
	fail |= expect_px(tag, "c13-vc-left", out->pixels[13], 10, 14, 255, 207, 143, 255, 2);
	/* B: resolved texture fan [36..60, 4..28] */
	fail |= expect_px(tag, "c13-tf-tl", out->pixels[13], 40, 8, 200, 40, 20, 255, 0);
	fail |= expect_px(tag, "c13-tf-tr", out->pixels[13], 54, 8, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c13-tf-bl", out->pixels[13], 40, 22, 20, 80, 220, 255, 0);
	fail |= expect_px(tag, "c13-tf-br", out->pixels[13], 54, 22, 240, 220, 40, 255, 0);
	/* C: particle batch (opaque + two semi-transparent quads over bg) */
	fail |= expect_px(tag, "c13-part0-crimson", out->pixels[13], 8, 38, 240, 40, 60, 255, 0);
	fail |= expect_px(tag, "c13-part1-cyan", out->pixels[13], 20, 38, 28, 118, 134, 191, 2);
	fail |= expect_px(tag, "c13-part2-lime", out->pixels[13], 14, 50, 64, 185, 37, 208, 2);
	fail |= expect_px(tag, "c13-part-bg", out->pixels[13], 6, 50, 16, 16, 28, 255, 0);
	/* C2 (N25): textured particle quad [24..36, 46..58] sampling 2x2 asymmetric atlas */
	fail |= expect_px(tag, "c13-part-atlas-tl", out->pixels[13], 26, 48, 200, 40, 20, 255, 0);
	fail |= expect_px(tag, "c13-part-atlas-tr", out->pixels[13], 33, 48, 40, 200, 80, 255, 0);
	fail |= expect_px(tag, "c13-part-atlas-bl", out->pixels[13], 26, 55, 20, 80, 220, 255, 0);
	fail |= expect_px(tag, "c13-part-atlas-br", out->pixels[13], 33, 55, 240, 220, 40, 255, 0);
	/* D: depth-tested sphere mesh at (48,46), front hemisphere (v>0.5) wins */
	fail |= expect_px(tag, "c13-sphere-left", out->pixels[13], 45, 44, 20, 80, 220, 255, 0);
	fail |= expect_px(tag, "c13-sphere-right", out->pixels[13], 50, 48, 240, 220, 40, 255, 0);
	fail |= expect_px(tag, "c13-sphere-out", out->pixels[13], 40, 38, 16, 16, 28, 255, 0);

	/* 14: compat_fbo_fragcoord_orient */
	fail |= expect_px(tag, "c14-bg", out->pixels[14], 0, 0, 10, 14, 22, 255, 0);
	fail |= expect_px(tag, "c14-bg-bottom", out->pixels[14], 32, 63, 10, 14, 22, 255, 0);
	/* TL tile (2..30, 2..30): real underwater.frag (TL=Red, TR=Green, BL=Blue, BR=Yellow) */
	fail |= expect_px(tag, "c14-win-uw-tl", out->pixels[14], 9, 9, 220, 30, 30, 255, 4);
	fail |= expect_px(tag, "c14-win-uw-tr", out->pixels[14], 23, 9, 30, 220, 30, 255, 4);
	fail |= expect_px(tag, "c14-win-uw-bl", out->pixels[14], 9, 23, 30, 30, 220, 255, 4);
	fail |= expect_px(tag, "c14-win-uw-br", out->pixels[14], 23, 23, 220, 220, 30, 255, 4);
	/* TR tile (34..62, 2..30): real timestop.frag (TL=Red circle, TR/BL/BR gray-tinted) */
	fail |= expect_px(tag, "c14-win-ts-tl", out->pixels[14], 41, 9, 220, 30, 30, 255, 3);
	fail |= expect_px(tag, "c14-win-ts-tr", out->pixels[14], 55, 9, 138, 130, 148, 255, 3);
	fail |= expect_px(tag, "c14-win-ts-bl", out->pixels[14], 41, 23, 54, 47, 64, 255, 3);
	fail |= expect_px(tag, "c14-win-ts-br", out->pixels[14], 55, 23, 190, 182, 202, 255, 3);
	/* BL tile (2..30, 34..62): chained underwater -> timestop */
	fail |= expect_px(tag, "c14-win-ch-tl", out->pixels[14], 9, 41, 220, 30, 30, 255, 4);
	fail |= expect_px(tag, "c14-win-ch-tr", out->pixels[14], 23, 41, 138, 130, 148, 255, 4);
	fail |= expect_px(tag, "c14-win-ch-bl", out->pixels[14], 9, 55, 54, 47, 64, 255, 4);
	fail |= expect_px(tag, "c14-win-ch-br", out->pixels[14], 23, 55, 190, 182, 202, 255, 4);
	/* BR tile (34..62, 34..62): mutated direct fbo:toScreen(gl_FragCoord) */
	fail |= expect_px(tag, "c14-win-mut-tl", out->pixels[14], 41, 41, 220, 220, 30, 255, 1);
	fail |= expect_px(tag, "c14-win-mut-tr", out->pixels[14], 55, 41, 30, 30, 220, 255, 1);
	fail |= expect_px(tag, "c14-win-mut-bl", out->pixels[14], 41, 55, 30, 220, 30, 255, 1);
	fail |= expect_px(tag, "c14-win-mut-br", out->pixels[14], 55, 55, 220, 30, 30, 255, 1);

	return fail;
}

int main(void)
{
	fixture_outputs *gl_out = NULL;
	fixture_outputs *gpu_out = NULL;
	SDL_Surface *text_surf = NULL;
	int rc = 1;
	int failures = 0;
	int ttf_inited = 0;

	if (!SDL_Init(SDL_INIT_VIDEO)) {
		fprintf(stderr, "DIFF FAIL: SDL_Init: %s\n", SDL_GetError());
		return 1;
	}
	if (!TTF_Init()) {
		fprintf(stderr, "DIFF FAIL: TTF_Init: %s\n", SDL_GetError());
		SDL_Quit();
		return 1;
	}
	ttf_inited = 1;
	{
		TTF_Font *font = TTF_OpenFont("game/engines/default/data/font/DroidSans.ttf", 20.0f);
		if (!font) {
			fprintf(stderr, "DIFF FAIL: TTF_OpenFont: %s\n", SDL_GetError());
			goto cleanup;
		}
		SDL_Color white = { 255, 255, 255, 255 };
		SDL_Surface *raw = TTF_RenderText_Blended(font, "Hi", 0, white);
		TTF_CloseFont(font);
		if (!raw) goto cleanup;
		text_surf = SDL_ConvertSurface(raw, SDL_PIXELFORMAT_RGBA32);
		SDL_DestroySurface(raw);
		if (!text_surf) goto cleanup;
	}
	gl_out = (fixture_outputs *)calloc(1, sizeof(*gl_out));
	gpu_out = (fixture_outputs *)calloc(1, sizeof(*gpu_out));
	if (!gl_out || !gpu_out) goto cleanup;

	if (run_opengl(text_surf, gl_out) != 0) goto cleanup;
	if (run_sdl_gpu(text_surf, gpu_out) != 0) goto cleanup;
	if (verify_semantics(gl_out, text_surf) != 0) goto cleanup;
	if (verify_semantics(gpu_out, text_surf) != 0) goto cleanup;

	printf("OpenGL  : %s (%s / %s)\n", gl_out->info.device, gl_out->info.api, gl_out->info.api_version);
	printf("SDL_GPU : %s (%s / %s / %s)\n", gpu_out->info.device, gpu_out->info.api, gpu_out->info.api_version, gpu_out->info.driver);

	for (int f = 0; f < NUM_FIXTURES; ++f) {
		const uint8_t *a = gl_out->pixels[f];
		const uint8_t *b = gpu_out->pixels[f];
		int max_diff = 0;
		int bg_max_diff = 0;
		size_t diff_pixels = 0;
		for (size_t i = 0; i < DIFF_W * DIFF_H; ++i) {
			int px_diff = 0;
			for (int c = 0; c < 4; ++c) {
				int dv = (int)a[i*4+c] - (int)b[i*4+c];
				if (dv < 0) dv = -dv;
				if (dv > px_diff) px_diff = dv;
			}
			if (px_diff > 0) ++diff_pixels;
			if (px_diff > max_diff) max_diff = px_diff;
			if (i / DIFF_W == DIFF_H - 1u && px_diff > bg_max_diff)
				bg_max_diff = px_diff;
		}
		uint64_t ha = fnv1a_64(a, DIFF_BYTES);
		uint64_t hb = fnv1a_64(b, DIFF_BYTES);
		int ok = (max_diff <= FIXTURE_TOLERANCE[f] &&
			diff_pixels <= FIXTURE_MAX_DIFF_PIXELS[f] &&
			bg_max_diff == 0);
		printf("diff %-26s: %s (max_diff=%d tol=%d diff_px=%zu/%zu bg_diff=%d gl=%016llx gpu=%016llx)\n",
			FIXTURE_NAMES[f], ok ? "OK" : "FAIL", max_diff, FIXTURE_TOLERANCE[f],
			diff_pixels, FIXTURE_MAX_DIFF_PIXELS[f], bg_max_diff,
			(unsigned long long)ha, (unsigned long long)hb);
		if (!ok) ++failures;
	}
	if (failures == 0) {
		printf("ALL DIFFERENTIAL FIXTURES PASSED (%d/%d)\n", NUM_FIXTURES, NUM_FIXTURES);
		rc = 0;
	}

cleanup:
	free(gl_out);
	free(gpu_out);
	if (text_surf) SDL_DestroySurface(text_surf);
	if (ttf_inited) TTF_Quit();
	SDL_Quit();
	return rc;
}
