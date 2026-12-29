#ifndef TE4_RENDERER_COMPAT_LEGACY_TEXTURE_DRAW_H
#define TE4_RENDERER_COMPAT_LEGACY_TEXTURE_DRAW_H

#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_surface_mirror.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_legacy_texture_draw_bridge
	te4_renderer_legacy_texture_draw_bridge;

/* Non-native frontend only. Cache the normal offscreen draw without a pass. */
te4_renderer_status te4_renderer_legacy_texture_draw_bridge_prewarm_shader(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle shader_program,
	te4_renderer_error *error);

size_t te4_renderer_legacy_texture_draw_bridge_pipeline_count(
	const te4_renderer_legacy_texture_draw_bridge *bridge);

/* Allow transient producers to omit a clipped draw before binding unit zero. */
te4_renderer_bool te4_renderer_legacy_texture_draw_bridge_clip_is_empty(
	const te4_renderer_legacy_texture_draw_bridge *bridge);

/* Report a stable diagnostic once on the legacy rendering thread. */
void te4_renderer_legacy_log_degraded(const char *cause);

typedef enum te4_renderer_legacy_draw_result {
	/* The legacy OpenGL implementation must execute the call unchanged. */
	TE4_RENDERER_LEGACY_DRAW_FALLBACK = 0,
	/* The compatibility bridge snapshotted, queued, and prefix-submitted it. */
	TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
	/* A supported bridge operation failed; do not issue a duplicate fallback. */
	TE4_RENDERER_LEGACY_DRAW_FAILED,
	/* Clipped draw or optional effect omitted before submission. No native twin. */
	TE4_RENDERER_LEGACY_DRAW_SKIPPED
} te4_renderer_legacy_draw_result;

typedef struct te4_renderer_legacy_texture_quad_desc {
	const void *owner_identity;
	te4_renderer_legacy_quad quad;
} te4_renderer_legacy_texture_quad_desc;

typedef struct te4_renderer_legacy_resolved_texture_quad_desc {
	te4_renderer_texture_binding binding;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_legacy_quad quad;
	/*
	 * Optional compatibility-only owner identity for a unit-zero FBO companion.
	 * When a custom shader samples additional texture units alongside a
	 * non-identity FBO view transform, the bridge lazily materializes the
	 * cached identity-UV sampling alias right before drawing so shared vertex
	 * UVs stay unmodified for the auxiliary samplers. Never enters Core.
	 */
	const void *deferred_fbo_owner_identity;
	/* Overlay masks have no meaningful plain sprite representation. */
	te4_renderer_bool require_custom_shader;
} te4_renderer_legacy_resolved_texture_quad_desc;

/*
 * One legacy textured triangle fan before topology lowering. The owner is
 * checked against logical unit zero before its content view is lowered to the
 * allocation-space view used by the historical client-array UVs.
 */
typedef struct te4_renderer_legacy_texture_fan_desc {
	const void *owner_identity;
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
} te4_renderer_legacy_texture_fan_desc;

/*
 * One legacy fan whose logical unit-zero TextureBinding has already been
 * resolved by the compatibility frontend. The binding must be the exact
 * identity allocation-space snapshot still visible to legacy native state.
 */
typedef struct te4_renderer_legacy_resolved_texture_fan_desc {
	te4_renderer_texture_binding binding;
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
} te4_renderer_legacy_resolved_texture_fan_desc;

/*
 * One legacy fan whose native white-texture multiplication is semantically
 * just vertex color. UVs remain in the snapshot for exact compatibility
 * evidence even though the portable vertex-color program does not sample.
 */
typedef struct te4_renderer_legacy_vertex_color_fan_desc {
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
} te4_renderer_legacy_vertex_color_fan_desc;

/*
 * One CPU-side legacy GL_QUADS batch whose private native white Texture makes
 * the resource contribution semantically constant. Every four vertices form
 * one independent quad. The draw-local translation is baked into the
 * immutable position snapshot before ordinary indexed triangle submission.
 */
typedef struct te4_renderer_legacy_vertex_color_quad_batch_desc {
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
	float translation_x;
	float translation_y;
} te4_renderer_legacy_vertex_color_quad_batch_desc;

/*
 * One private-white GL_QUADS batch rendered by an active compatibility Shader.
 * The compatibility bridge supplies its own ordinary opaque-white Texture for
 * sampler2D unit zero; the native white texture and its backend identifier never
 * cross this entry. Every four vertices still form one independent quad.
 */
typedef struct te4_renderer_legacy_custom_white_quad_batch_desc {
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
	float translation_x;
	float translation_y;
} te4_renderer_legacy_custom_white_quad_batch_desc;

/*
 * One explicit mirrored-Texture GL_QUADS batch. The owner identity is used
 * only by the compatibility frontend to prove the exact content binding and
 * resolve its allocation-space TextureBinding. It never enters Renderer Core.
 */
typedef struct te4_renderer_legacy_texture_quad_batch_desc {
	const void *owner_identity;
	/*
	 * True only when the compatibility producer has independently proven that
	 * every resolved ambient texture-unit snapshot still matches native state.
	 * The bridge still selects and validates only payload-used units.
	 */
	te4_renderer_bool use_resolved_ambient_texture_units;
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
	float translation_x;
	float translation_y;
} te4_renderer_legacy_texture_quad_batch_desc;

/*
 * One keep-current GL_QUADS batch whose identity unit-zero binding has already
 * been proven against native provenance by the compatibility producer.
 */
typedef struct te4_renderer_legacy_resolved_texture_quad_batch_desc {
	te4_renderer_texture_binding binding;
	/* Same producer-side native-provenance gate as the explicit batch. */
	te4_renderer_bool use_resolved_ambient_texture_units;
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
	float translation_x;
	float translation_y;
} te4_renderer_legacy_resolved_texture_quad_batch_desc;

/*
 * Expanded triangle batches are used by legacy producers such as Map which
 * already own CPU-side position/color/UV arrays.  The producer supplies the
 * immutable bindings currently visible to that batch; the compatibility
 * bridge selects only the logical units referenced by the active Shader.
 * This deliberately does not expose a backend vertex buffer or texture slot.
 */
typedef struct te4_renderer_legacy_triangle_batch_desc {
	const float *positions;
	const float *colors;
	const float *uvs;
	uint32_t vertex_count;
	/*
	 * Optional explicit triangle-list indices. A null pointer with zero count
	 * keeps the historical sequential expanded-vertex path.
	 */
	const uint16_t *indices;
	uint32_t index_count;
	te4_renderer_blend_mode blend_mode;
	uint32_t available_texture_binding_count;
	te4_renderer_texture_binding available_texture_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	/* Overlay masks have no meaningful plain sprite representation. */
	te4_renderer_bool require_custom_shader;
} te4_renderer_legacy_triangle_batch_desc;

/*
 * CPU-only compatibility geometry for the fixed GLU sphere profile used by
 * core.display.newQuadratic(). Positions and UVs reproduce the historical
 * textured GLU quad strips after deterministic triangle expansion. Smooth
 * normals are retained even though the first built-in Renderer profile does
 * not consume them, so a later normal-capable layout cannot silently change
 * the legacy mesh contract.
 */
typedef struct te4_renderer_legacy_sphere_mesh {
	float *positions;
	float *normals;
	float *uvs;
	uint32_t vertex_count;
} te4_renderer_legacy_sphere_mesh;

/*
 * Particle workers retain the historical four-vertex quad layout and signed
 * 16-bit 0/1 UV storage.  The compatibility frontend converts those UVs to
 * float and expands each quad to triangles before crossing into Renderer
 * Core. legacy_chunk_vertex_count records the old glDrawArrays chunk size so
 * translucent quads retain their historical back-to-front chunk order.
 */
typedef struct te4_renderer_legacy_particle_batch_desc {
	const float *positions;
	const float *colors;
	const int16_t *integer_uvs;
	uint32_t vertex_count;
	uint32_t legacy_chunk_vertex_count;
	float translation[2];
	float uniform_scale;
	float rotation_degrees;
	te4_renderer_blend_mode blend_mode;
	uint32_t available_texture_binding_count;
	te4_renderer_texture_binding available_texture_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	/*
	 * Particle producers may opt in to resolving otherwise-missing sampler
	 * units from the same backend-neutral LegacyStateAdapter snapshot used for
	 * target, Shader, and draw state. Only units referenced by the immutable
	 * payload are selected; explicit producer bindings and the deferred FBO
	 * source retain priority. Renderer Core never observes this policy flag.
	 */
	te4_renderer_bool use_resolved_ambient_texture_units;
	/*
	 * Optional compatibility-only source for the legacy main-FBO sampler.
	 * It is resolved lazily only if the active immutable Shader payload
	 * references this logical unit. Renderer Core receives only the resulting
	 * identity TextureBinding, never this owner identity or an FBO object.
	 */
	const void *deferred_fbo_owner_identity;
	uint32_t deferred_fbo_logical_unit;
} te4_renderer_legacy_particle_batch_desc;

/*
 * One legacy post-effect step samples the previous color result and clears
 * then replaces one explicit RenderTarget.  The compatibility frontend has
 * already snapshotted the draw-local Shader scope.  Source TextureView
 * lowering remains local to this bridge; Renderer Core receives an identity
 * binding and ordinary triangle geometry.
 */
typedef struct te4_renderer_legacy_post_effect_pass_desc {
	te4_renderer_handle target;
	te4_renderer_extent_2d target_extent;
	float target_coordinate_width;
	float target_coordinate_height;
	te4_renderer_texture_binding source;
	/*
	 * Optional compatibility-only owner identity for the source FBO companion.
	 * When a post-effect shader samples auxiliary texture units alongside a
	 * non-identity source view transform, the bridge materializes the cached
	 * identity-UV sampling alias right before the pass so shared vertex UVs
	 * remain unmodified for the auxiliary samplers. Never enters Core.
	 */
	const void *source_fbo_owner_identity;
	te4_renderer_handle shader_program;
	te4_renderer_shader_draw_payload *shader_payload;
	te4_renderer_legacy_quad quad;
} te4_renderer_legacy_post_effect_pass_desc;

typedef struct te4_renderer_legacy_post_effect_chain_desc {
	const te4_renderer_legacy_post_effect_pass_desc *passes;
	uint32_t pass_count;
} te4_renderer_legacy_post_effect_chain_desc;

/*
 * This object belongs only to the legacy compatibility frontend. It owns a
 * narrow built-in Pipeline cache and one explicitly prepared ordinary
 * opaque-white Texture. It does not own the context, mirror, state
 * adapter, Shader companion, or FBO companion passed at creation.
 */
te4_renderer_status te4_renderer_legacy_texture_draw_bridge_create(
	te4_renderer_context *context,
	te4_renderer_legacy_surface_mirror *surface_mirror,
	te4_renderer_legacy_state_adapter *state_adapter,
	te4_renderer_legacy_shader_companion *shader_companion,
	te4_renderer_legacy_fbo_companion *fbo_companion,
	te4_renderer_legacy_texture_draw_bridge **out_bridge,
	te4_renderer_error *error);
void te4_renderer_legacy_texture_draw_bridge_destroy(
	te4_renderer_legacy_texture_draw_bridge *bridge);

/*
 * Controls whether default-shader bridge paths accept non-empty logical
 * texture units >= 1 without consuming or clearing them. Defaults to false so
 * native OpenGL coexistence stays conservative; non-GL backends enable it
 * because built-in default shaders only sample unit zero while subsequent
 * custom shaders still rely on the preserved logical bindings.
 */
void te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool ignore);

/*
 * Controls whether custom-shader bridge draws substitute a lazily prepared
 * opaque-black (0, 0, 0, 255) 2D or 3D placeholder texture for auxiliary
 * sampler units (unit >= 1) that are unbound or bound to a different texture
 * dimension in ambient legacy state (matching OpenGL's per-target default
 * sampling semantics). Defaults to false so hybrid OpenGL stays conservative;
 * pure non-GL backends enable it so missing secondary textures (e.g. legacy
 * entities omitting _3DNoise) render cleanly instead of invalidating the
 * active FBO companion. Unit 0, deferred FBO units, and LEGACY_ONLY units
 * never use this fallback.
 */
void te4_renderer_legacy_texture_draw_bridge_set_fallback_unbound_auxiliary_textures(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool enable);

/*
 * Controls whether submitted bridge draws skip the per-draw
 * te4_renderer_context_flush() call. Defaults to false so hybrid OpenGL
 * preserves immediate draw ordering against raw GL calls; pure non-GL backends
 * enable it so the PassPlanner coalesces consecutive same-target draws into one
 * GPU pass. Ordering barriers still hold when enabled: FBO scope end, readbacks,
 * explicit flushes, and end_frame flush immediately, while mid-pass texture
 * uploads suspend the active pass and flush queued commands before uploading.
 */
void te4_renderer_legacy_texture_draw_bridge_set_defer_flush(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool defer_flush);

/*
 * Idempotently creates and uploads the compatibility-only 4x4 opaque-white
 * sampled Texture used by private-white custom Shader producers. This is a
 * lifecycle operation, not a draw: callers prepare it outside producer
 * transactions, and an unavailable resource leaves those producers on their
 * unchanged native fallback.
 */
te4_renderer_status
te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_error *error);

/*
 * Only the currently proven default-state subset is submitted. Unsupported
 * legacy state returns FALLBACK without mutating the Renderer command stream.
 * A submitted draw is flushed immediately so a following direct-GL call
 * cannot overtake it during the mixed-backend migration.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_quad_desc *desc,
	te4_renderer_error *error);

/*
 * Draws an already resolved compatibility binding such as an authoritative
 * legacy FBO attachment. Unlike the Surface entry point, default draws retain
 * the TextureView transform. A custom draw may lower a non-identity unit-zero
 * view into geometry only when it is the sole distinct sampler binding; Core
 * still receives identity custom bindings. The current logical unit zero must
 * contain the exact same immutable TextureView and SamplerKey snapshot, not
 * merely the same Texture handle. Normal/Replace remains draw-local.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_desc *desc,
	te4_renderer_error *error);

/*
 * Performs the same state, resource, Pipeline, payload, and projection checks
 * as submit_resolved_quad without appending or flushing a DrawCommand.
 * SUBMITTED means the immutable input can be submitted; FALLBACK and FAILED
 * retain their normal meanings. This lets producers queue an Upload only after
 * the corresponding draw has passed the complete compatibility profile.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_desc *desc,
	te4_renderer_error *error);

/*
 * Prefix-submits one already expanded triangle list.  Target, transform,
 * depth, scissor, blend, and the active logical Shader are snapshotted at the
 * call boundary.  All UVs must already be in allocation space, so every
 * supplied TextureView must be identity.  Unsupported state returns FALLBACK
 * before a DrawCommand is appended.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_triangle_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers one textured fan to an indexed triangle list. The first profile is
 * deliberately window-only, default-Shader, Normal blend, depth off (optional
 * top-left scissor is lowered to the target's pixel rectangle; empty or
 * out-of-bounds clips fall back), and exact mirrored owner on logical unit
 * zero. Unsupported state returns FALLBACK before a Pipeline or DrawCommand is
 * recorded.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_fan_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers one fan from an already resolved identity unit-zero binding. This
 * entry remains default-window only and independently revalidates the exact
 * LegacyStateAdapter binding before recording any Pipeline or DrawCommand.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_fan_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers a native-white textured fan to a zero-texture vertex-color triangle
 * list. Accepts both the resolved window target and resolved offscreen FBO
 * targets whose extent matches the active state snapshot; requires unit zero to
 * be explicitly marked legacy-only by the compatibility caller that bound the
 * private native white texture.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_vertex_color_fan_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers an entire private-white GL_QUADS batch to one zero-texture indexed
 * vertex-color draw. Shares the fan entry's resolved-target (window or FBO)
 * state contract and requires a non-empty multiple of four vertices within
 * the portable 16-bit index range. Unsupported geometry or state returns
 * FALLBACK before a Pipeline or DrawCommand is recorded.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_vertex_color_quad_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers the tracked custom-Shader/private-white VO profile. The active payload
 * may contain no samplers, or sampler2D elements all mapped to logical unit
 * zero. The bridge-owned white Texture must already have been prepared; this
 * entry never creates or uploads a resource inside a draw transaction.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_custom_white_quad_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers an explicit mirrored-Texture GL_QUADS batch after proving that the
 * owner content binding is still current. Historical 0..1 client UVs sample
 * the full native allocation, so the command receives the corresponding
 * identity allocation-space binding. The default-Shader profile remains
 * current-window only; a resolved custom Shader may also use an accepted
 * candidate target. The immutable payload selects the actually used producer
 * binding and any resolved identity ambient bindings from the same snapshot,
 * but ambient reuse is enabled only after the producer proves exact native
 * provenance. Unsupported state returns FALLBACK before a Pipeline or
 * DrawCommand is recorded.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_quad_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Lowers a keep-current GL_QUADS batch from an already resolved identity
 * binding. The producer must first prove exact native binding provenance; this
 * entry independently revalidates the adapter snapshot. The default-Shader
 * profile remains current-window only, while a resolved custom Shader may also
 * use an accepted candidate target and payload-used resolved identity ambient
 * bindings after the same producer-side native-provenance gate. Unsupported
 * state returns FALLBACK before a Pipeline or DrawCommand is recorded.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Builds the GLU_FILL + GLU_SMOOTH + GLU_OUTSIDE + textured sphere contract.
 * The mesh owns all returned arrays and must be destroyed by the caller.
 * This is compatibility-front-end data only; Renderer Core receives ordinary
 * position/color/UV triangle geometry.
 */
te4_renderer_status te4_renderer_legacy_sphere_mesh_build(
	float radius,
	uint32_t slices,
	uint32_t stacks,
	te4_renderer_legacy_sphere_mesh *out_mesh,
	te4_renderer_error *error);
void te4_renderer_legacy_sphere_mesh_destroy(
	te4_renderer_legacy_sphere_mesh *mesh);

/*
 * Submits to a depth-bearing window or resolved single-sample FBO.
 * Color-only FBOs ignore depth testing and writes as in GL. Requires a
 * full viewport, default Shader, normal blend, depth test enabled, and one
 * identity sampled 2D binding on logical unit zero. Unsupported state returns
 * FALLBACK before a command is appended, allowing the unchanged GLU call.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_sphere_mesh *mesh,
	te4_renderer_error *error);

/*
 * Snapshots a complete legacy Particle quad array as one immutable triangle
 * command. The function either validates and submits the whole array or
 * returns FALLBACK or SKIPPED before appending a command. A rejected custom
 * program may instead submit the full batch with the plain texture pipeline.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_particle_batch_desc *desc,
	te4_renderer_error *error);

/*
 * Atomically preflights a complete ping-pong chain before its first pass
 * command.  The last destination must already be the active compatibility
 * target: the bridge restarts it with CLEAR and leaves it active for the
 * surrounding FBO scope.  Earlier destinations are nested CLEAR/STORE passes.
 * Unsupported inputs return FALLBACK with zero appended commands; once pass
 * recording starts, any failure is terminal and must not execute a fallback.
 */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_post_effect_chain_desc *desc,
	te4_renderer_error *error);

/* Includes the final copy when optional shaders were omitted. */
te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain_counted(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_post_effect_chain_desc *desc,
	uint32_t *submitted_count,
	te4_renderer_error *error);

typedef struct te4_renderer_legacy_texture_draw_scratch_stats {
	size_t particle_vertex_capacity;
	size_t quad_positions_vertex_capacity;
	size_t quad_indices_quad_capacity;
	uint64_t particle_alloc_count;
	uint64_t quad_positions_alloc_count;
	uint64_t quad_indices_alloc_count;
} te4_renderer_legacy_texture_draw_scratch_stats;

te4_renderer_bool
te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(
	const te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_legacy_texture_draw_scratch_stats *out_stats);

#ifdef __cplusplus
}
#endif

#endif
