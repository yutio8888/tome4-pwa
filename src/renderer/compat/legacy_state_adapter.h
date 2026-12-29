#ifndef TE4_RENDERER_COMPAT_LEGACY_STATE_ADAPTER_H
#define TE4_RENDERER_COMPAT_LEGACY_STATE_ADAPTER_H

#include <stdint.h>

#include "renderer/renderer_draw.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_RENDERER_LEGACY_MATRIX_STACK_DEPTH 32u

typedef struct te4_renderer_legacy_state_adapter
	te4_renderer_legacy_state_adapter;

typedef struct te4_renderer_legacy_scissor_state {
	te4_renderer_bool enabled;
	float x;
	float y;
	float width;
	float height;
	te4_renderer_bool has_pixel_rect;
	te4_renderer_rect_2d pixel_rect;
	te4_renderer_bool target_bound;
	te4_renderer_handle target;
	te4_renderer_extent_2d target_pixel_extent;
	float target_coordinate_width;
	float target_coordinate_height;
} te4_renderer_legacy_scissor_state;

typedef enum te4_renderer_legacy_texture_unit_status {
	TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND = 0,
	TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
	TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY
} te4_renderer_legacy_texture_unit_status;

typedef struct te4_renderer_legacy_texture_unit_state {
	te4_renderer_legacy_texture_unit_status status;
	te4_renderer_texture_binding binding;
} te4_renderer_legacy_texture_unit_state;

typedef enum te4_renderer_legacy_shader_mode {
	TE4_RENDERER_LEGACY_SHADER_DEFAULT = 0,
	TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM,
	TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM
} te4_renderer_legacy_shader_mode;

typedef struct te4_renderer_legacy_shader_state {
	te4_renderer_legacy_shader_mode mode;
	te4_renderer_handle program;
} te4_renderer_legacy_shader_state;

typedef enum te4_renderer_legacy_target_status {
	TE4_RENDERER_LEGACY_TARGET_UNSET = 0,
	TE4_RENDERER_LEGACY_TARGET_RESOLVED,
	TE4_RENDERER_LEGACY_TARGET_LEGACY_ONLY
} te4_renderer_legacy_target_status;

typedef struct te4_renderer_legacy_target_state {
	te4_renderer_legacy_target_status status;
	te4_renderer_handle target;
	te4_renderer_extent_2d pixel_extent;
	float coordinate_width;
	float coordinate_height;
	te4_renderer_rect_2d viewport;
} te4_renderer_legacy_target_state;

/*
 * Immutable compatibility snapshot taken at a legacy draw call. It contains
 * only backend-neutral observable state; target- and shader-specific lowering
 * remains the responsibility of later resolvers and the PassPlanner.
 */
typedef struct te4_renderer_legacy_state_snapshot {
	te4_renderer_matrix4 model_matrix;
	float color[4];
	te4_renderer_bool depth_test;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_legacy_scissor_state scissor;
	te4_renderer_legacy_shader_state shader;
	te4_renderer_legacy_target_state target;
	te4_renderer_legacy_texture_unit_state
		texture_units[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	uint32_t matrix_stack_depth;
} te4_renderer_legacy_state_snapshot;

te4_renderer_status te4_renderer_legacy_state_adapter_create(
	te4_renderer_context *owner_context,
	te4_renderer_legacy_state_adapter **out_adapter,
	te4_renderer_error *error);
void te4_renderer_legacy_state_adapter_destroy(
	te4_renderer_legacy_state_adapter *adapter);
void te4_renderer_legacy_state_adapter_reset(
	te4_renderer_legacy_state_adapter *adapter);

te4_renderer_status te4_renderer_legacy_state_push_matrix(
	te4_renderer_legacy_state_adapter *adapter);
te4_renderer_status te4_renderer_legacy_state_pop_matrix(
	te4_renderer_legacy_state_adapter *adapter);
te4_renderer_status te4_renderer_legacy_state_load_identity(
	te4_renderer_legacy_state_adapter *adapter);
te4_renderer_status te4_renderer_legacy_state_translate(
	te4_renderer_legacy_state_adapter *adapter,
	float x,
	float y,
	float z);
te4_renderer_status te4_renderer_legacy_state_scale(
	te4_renderer_legacy_state_adapter *adapter,
	float x,
	float y,
	float z);
te4_renderer_status te4_renderer_legacy_state_rotate(
	te4_renderer_legacy_state_adapter *adapter,
	float degrees,
	float x,
	float y,
	float z);

te4_renderer_status te4_renderer_legacy_state_set_color(
	te4_renderer_legacy_state_adapter *adapter,
	float red,
	float green,
	float blue,
	float alpha);
te4_renderer_status te4_renderer_legacy_state_set_depth_test(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled);
te4_renderer_status te4_renderer_legacy_state_set_blend_mode(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_blend_mode blend_mode);
te4_renderer_bool te4_renderer_legacy_scissor_resolve_pixels(
	double x,
	double y,
	double width,
	double height,
	uint32_t target_pixel_width,
	uint32_t target_pixel_height,
	float coordinate_width,
	float coordinate_height,
	te4_renderer_rect_2d *out_pixel_rect);
te4_renderer_status te4_renderer_legacy_state_set_scissor(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled,
	float x,
	float y,
	float width,
	float height);
te4_renderer_status te4_renderer_legacy_state_set_scissor_precise(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled,
	double x,
	double y,
	double width,
	double height);
te4_renderer_status te4_renderer_legacy_state_set_target(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle target,
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height);
te4_renderer_status te4_renderer_legacy_state_mark_target_legacy_only(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height);
te4_renderer_status te4_renderer_legacy_state_set_viewport(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t x,
	uint32_t y,
	uint32_t width,
	uint32_t height);
te4_renderer_status te4_renderer_legacy_state_set_shader_program(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle shader_program);
te4_renderer_status te4_renderer_legacy_state_mark_shader_legacy_only(
	te4_renderer_legacy_state_adapter *adapter);
te4_renderer_status te4_renderer_legacy_state_bind_texture(
	te4_renderer_legacy_state_adapter *adapter,
	const te4_renderer_texture_binding *binding);
te4_renderer_status te4_renderer_legacy_state_mark_texture_unit_legacy_only(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t logical_unit);
te4_renderer_status te4_renderer_legacy_state_clear_texture_unit(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t logical_unit);
te4_renderer_status te4_renderer_legacy_state_clear_texture(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle texture);

te4_renderer_status te4_renderer_legacy_state_snapshot_current(
	const te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_legacy_state_snapshot *out_snapshot);
uint64_t te4_renderer_legacy_state_draw_generation(
	const te4_renderer_legacy_state_adapter *adapter);
te4_renderer_bool te4_renderer_legacy_state_get_shader(
	const te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_legacy_shader_mode *out_mode,
	te4_renderer_handle *out_program);

#ifdef __cplusplus
}
#endif

#endif
