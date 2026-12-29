#include "renderer/compat/legacy_state_adapter.h"

#include <float.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct te4_renderer_legacy_state_adapter {
	te4_renderer_context *owner_context;
	te4_renderer_matrix4
		matrix_stack[TE4_RENDERER_LEGACY_MATRIX_STACK_DEPTH];
	uint32_t matrix_stack_depth;
	float color[4];
	te4_renderer_bool depth_test;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_legacy_scissor_state scissor;
	te4_renderer_legacy_shader_state shader;
	te4_renderer_legacy_target_state target;
	te4_renderer_legacy_texture_unit_state
		texture_units[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	uint64_t draw_state_generation;
};

static void te4_renderer_legacy_state_bump_draw_generation(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (++adapter->draw_state_generation == 0u)
		adapter->draw_state_generation = 1u;
}

static te4_renderer_status te4_renderer_legacy_state_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy state adapter failure");
	return status;
}

static te4_renderer_bool te4_renderer_legacy_state_finite3(
	float x,
	float y,
	float z)
{
	return isfinite(x) && isfinite(y) && isfinite(z);
}

static void te4_renderer_legacy_matrix_multiply(
	const te4_renderer_matrix4 *left,
	const te4_renderer_matrix4 *right,
	te4_renderer_matrix4 *out_matrix)
{
	te4_renderer_matrix4 result;
	uint32_t column;
	uint32_t row;
	uint32_t component;

	for (column = 0; column < 4; ++column) {
		for (row = 0; row < 4; ++row) {
			float value = 0.0f;
			for (component = 0; component < 4; ++component) {
				value += left->elements[component * 4u + row] *
					right->elements[column * 4u + component];
			}
			result.elements[column * 4u + row] = value;
		}
	}
	*out_matrix = result;
}

static te4_renderer_matrix4 *te4_renderer_legacy_current_matrix(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (!adapter || adapter->matrix_stack_depth == 0)
		return NULL;
	return &adapter->matrix_stack[adapter->matrix_stack_depth - 1u];
}

static te4_renderer_status te4_renderer_legacy_apply_transform(
	te4_renderer_legacy_state_adapter *adapter,
	const te4_renderer_matrix4 *transform)
{
	te4_renderer_matrix4 *current =
		te4_renderer_legacy_current_matrix(adapter);

	if (!current || !transform) return TE4_RENDERER_INVALID_ARGUMENT;
	te4_renderer_legacy_matrix_multiply(current, transform, current);
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_adapter_create(
	te4_renderer_context *owner_context,
	te4_renderer_legacy_state_adapter **out_adapter,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_adapter *adapter;

	if (error) error->message[0] = '\0';
	if (!owner_context || !out_adapter)
		return te4_renderer_legacy_state_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"RendererContext and state adapter output are required");
	*out_adapter = NULL;
	adapter = (te4_renderer_legacy_state_adapter *)calloc(1,
		sizeof(*adapter));
	if (!adapter)
		return te4_renderer_legacy_state_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate LegacyStateAdapter");
	adapter->owner_context = owner_context;
	te4_renderer_legacy_state_adapter_reset(adapter);
	*out_adapter = adapter;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_state_adapter_destroy(
	te4_renderer_legacy_state_adapter *adapter)
{
	free(adapter);
}

void te4_renderer_legacy_state_adapter_reset(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (!adapter) return;
	memset(adapter->matrix_stack, 0, sizeof(adapter->matrix_stack));
	adapter->matrix_stack_depth = 1;
	te4_renderer_matrix4_identity(&adapter->matrix_stack[0]);
	adapter->color[0] = 1.0f;
	adapter->color[1] = 1.0f;
	adapter->color[2] = 1.0f;
	adapter->color[3] = 1.0f;
	adapter->depth_test = TE4_RENDERER_FALSE;
	adapter->blend_mode = TE4_RENDERER_BLEND_NORMAL;
	memset(&adapter->scissor, 0, sizeof(adapter->scissor));
	memset(&adapter->shader, 0, sizeof(adapter->shader));
	adapter->shader.mode = TE4_RENDERER_LEGACY_SHADER_DEFAULT;
	memset(&adapter->target, 0, sizeof(adapter->target));
	adapter->target.status = TE4_RENDERER_LEGACY_TARGET_UNSET;
	memset(adapter->texture_units, 0, sizeof(adapter->texture_units));
	te4_renderer_legacy_state_bump_draw_generation(adapter);
}

te4_renderer_status te4_renderer_legacy_state_push_matrix(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (!adapter) return TE4_RENDERER_INVALID_ARGUMENT;
	if (adapter->matrix_stack_depth >=
		TE4_RENDERER_LEGACY_MATRIX_STACK_DEPTH)
		return TE4_RENDERER_INVALID_STATE;
	adapter->matrix_stack[adapter->matrix_stack_depth] =
		adapter->matrix_stack[adapter->matrix_stack_depth - 1u];
	++adapter->matrix_stack_depth;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_pop_matrix(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (!adapter) return TE4_RENDERER_INVALID_ARGUMENT;
	if (adapter->matrix_stack_depth <= 1u)
		return TE4_RENDERER_INVALID_STATE;
	--adapter->matrix_stack_depth;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_load_identity(
	te4_renderer_legacy_state_adapter *adapter)
{
	te4_renderer_matrix4 *current =
		te4_renderer_legacy_current_matrix(adapter);

	if (!current) return TE4_RENDERER_INVALID_ARGUMENT;
	te4_renderer_matrix4_identity(current);
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_translate(
	te4_renderer_legacy_state_adapter *adapter,
	float x,
	float y,
	float z)
{
	te4_renderer_matrix4 transform;

	if (!adapter || !te4_renderer_legacy_state_finite3(x, y, z))
		return TE4_RENDERER_INVALID_ARGUMENT;
	te4_renderer_matrix4_identity(&transform);
	transform.elements[12] = x;
	transform.elements[13] = y;
	transform.elements[14] = z;
	return te4_renderer_legacy_apply_transform(adapter, &transform);
}

te4_renderer_status te4_renderer_legacy_state_scale(
	te4_renderer_legacy_state_adapter *adapter,
	float x,
	float y,
	float z)
{
	te4_renderer_matrix4 transform;

	if (!adapter || !te4_renderer_legacy_state_finite3(x, y, z))
		return TE4_RENDERER_INVALID_ARGUMENT;
	te4_renderer_matrix4_identity(&transform);
	transform.elements[0] = x;
	transform.elements[5] = y;
	transform.elements[10] = z;
	return te4_renderer_legacy_apply_transform(adapter, &transform);
}

te4_renderer_status te4_renderer_legacy_state_rotate(
	te4_renderer_legacy_state_adapter *adapter,
	float degrees,
	float x,
	float y,
	float z)
{
	static const float degrees_to_radians =
		0.01745329251994329576923690768489f;
	te4_renderer_matrix4 transform;
	float length;
	float cosine;
	float sine;
	float one_minus_cosine;

	if (!adapter || !isfinite(degrees) ||
		!te4_renderer_legacy_state_finite3(x, y, z))
		return TE4_RENDERER_INVALID_ARGUMENT;
	length = sqrtf(x * x + y * y + z * z);
	if (!isfinite(length) || length <= 0.0f)
		return TE4_RENDERER_INVALID_ARGUMENT;
	x /= length;
	y /= length;
	z /= length;
	cosine = cosf(degrees * degrees_to_radians);
	sine = sinf(degrees * degrees_to_radians);
	one_minus_cosine = 1.0f - cosine;
	te4_renderer_matrix4_identity(&transform);
	transform.elements[0] = x * x * one_minus_cosine + cosine;
	transform.elements[1] = y * x * one_minus_cosine + z * sine;
	transform.elements[2] = x * z * one_minus_cosine - y * sine;
	transform.elements[4] = x * y * one_minus_cosine - z * sine;
	transform.elements[5] = y * y * one_minus_cosine + cosine;
	transform.elements[6] = y * z * one_minus_cosine + x * sine;
	transform.elements[8] = x * z * one_minus_cosine + y * sine;
	transform.elements[9] = y * z * one_minus_cosine - x * sine;
	transform.elements[10] = z * z * one_minus_cosine + cosine;
	return te4_renderer_legacy_apply_transform(adapter, &transform);
}

te4_renderer_status te4_renderer_legacy_state_set_color(
	te4_renderer_legacy_state_adapter *adapter,
	float red,
	float green,
	float blue,
	float alpha)
{
	if (!adapter || !isfinite(red) || !isfinite(green) ||
		!isfinite(blue) || !isfinite(alpha))
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->color[0] = red;
	adapter->color[1] = green;
	adapter->color[2] = blue;
	adapter->color[3] = alpha;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_set_depth_test(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled)
{
	if (!adapter || (enabled != TE4_RENDERER_FALSE &&
		enabled != TE4_RENDERER_TRUE))
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->depth_test = enabled;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_set_blend_mode(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_blend_mode blend_mode)
{
	if (!adapter || blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		blend_mode > TE4_RENDERER_BLEND_REPLACE)
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->blend_mode = blend_mode;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_legacy_scissor_resolve_pixels(
	double x,
	double y,
	double width,
	double height,
	uint32_t target_pixel_width,
	uint32_t target_pixel_height,
	float coordinate_width,
	float coordinate_height,
	te4_renderer_rect_2d *out_pixel_rect)
{
	double max_w;
	double max_h;
	double sx;
	double sy;
	double dx0;
	double dx1;
	double dy0;
	double dy1;
	double rx0;
	double rx1;
	double ry0;
	double ry1;
	uint32_t sc_x;
	uint32_t sc_right;
	uint32_t sc_y;
	uint32_t sc_bottom;

	if (out_pixel_rect)
		memset(out_pixel_rect, 0, sizeof(*out_pixel_rect));
	if (!out_pixel_rect || target_pixel_width == 0u ||
		target_pixel_height == 0u ||
		target_pixel_width > (uint32_t)INT_MAX ||
		target_pixel_height > (uint32_t)INT_MAX ||
		!isfinite(coordinate_width) || !isfinite(coordinate_height) ||
		coordinate_width <= 0.0f || coordinate_height <= 0.0f ||
		!isfinite(x) || !isfinite(y) ||
		!isfinite(width) || !isfinite(height) ||
		width < 0.0 || height < 0.0)
		return TE4_RENDERER_FALSE;
	max_w = (double)target_pixel_width;
	max_h = (double)target_pixel_height;
	sx = max_w / (double)coordinate_width;
	sy = max_h / (double)coordinate_height;
	if (!isfinite(sx) || !isfinite(sy) || sx <= 0.0 || sy <= 0.0)
		return TE4_RENDERER_FALSE;
	if (width == 0.0 || height == 0.0)
		return TE4_RENDERER_TRUE;
	dx0 = x * sx;
	dx1 = (x + width) * sx;
	dy0 = y * sy;
	dy1 = (y + height) * sy;
	if (!isfinite(dx0) || !isfinite(dx1) || !isfinite(dy0) || !isfinite(dy1))
		return TE4_RENDERER_FALSE;
	rx0 = floor(dx0 + 0.5);
	rx1 = floor(dx1 + 0.5);
	ry0 = floor(dy0 + 0.5);
	ry1 = floor(dy1 + 0.5);
	if (rx0 < 0.0) rx0 = 0.0;
	else if (rx0 > max_w) rx0 = max_w;
	if (rx1 < 0.0) rx1 = 0.0;
	else if (rx1 > max_w) rx1 = max_w;
	if (ry0 < 0.0) ry0 = 0.0;
	else if (ry0 > max_h) ry0 = max_h;
	if (ry1 < 0.0) ry1 = 0.0;
	else if (ry1 > max_h) ry1 = max_h;
	sc_x = (uint32_t)rx0;
	sc_right = (uint32_t)rx1;
	sc_y = (uint32_t)ry0;
	sc_bottom = (uint32_t)ry1;
	if (sc_right > sc_x && sc_bottom > sc_y) {
		out_pixel_rect->x = sc_x;
		out_pixel_rect->y = sc_y;
		out_pixel_rect->width = sc_right - sc_x;
		out_pixel_rect->height = sc_bottom - sc_y;
	}
	return TE4_RENDERER_TRUE;
}

te4_renderer_status te4_renderer_legacy_state_set_scissor_precise(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled,
	double x,
	double y,
	double width,
	double height)
{
	if (!adapter || (enabled != TE4_RENDERER_FALSE &&
		enabled != TE4_RENDERER_TRUE))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (enabled && (!isfinite(x) || !isfinite(y) || !isfinite(width) ||
		!isfinite(height) || width < 0.0 || height < 0.0))
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->scissor.enabled = enabled;
	adapter->scissor.has_pixel_rect = TE4_RENDERER_FALSE;
	adapter->scissor.target_bound = TE4_RENDERER_FALSE;
	memset(&adapter->scissor.pixel_rect, 0,
		sizeof(adapter->scissor.pixel_rect));
	adapter->scissor.target = te4_renderer_null_handle();
	memset(&adapter->scissor.target_pixel_extent, 0,
		sizeof(adapter->scissor.target_pixel_extent));
	adapter->scissor.target_coordinate_width = 0.0f;
	adapter->scissor.target_coordinate_height = 0.0f;
	if (enabled) {
		const double limit = (double)FLT_MAX;
		double cx = x < -limit ? -limit : (x > limit ? limit : x);
		double cy = y < -limit ? -limit : (y > limit ? limit : y);
		double cw = width > limit ? limit : width;
		double ch = height > limit ? limit : height;
		adapter->scissor.x = (float)cx;
		adapter->scissor.y = (float)cy;
		adapter->scissor.width = (float)cw;
		adapter->scissor.height = (float)ch;
		if (adapter->target.status == TE4_RENDERER_LEGACY_TARGET_RESOLVED) {
			adapter->scissor.target_bound = TE4_RENDERER_TRUE;
			adapter->scissor.target = adapter->target.target;
			adapter->scissor.target_pixel_extent =
				adapter->target.pixel_extent;
			adapter->scissor.target_coordinate_width =
				adapter->target.coordinate_width;
			adapter->scissor.target_coordinate_height =
				adapter->target.coordinate_height;
			adapter->scissor.has_pixel_rect =
				te4_renderer_legacy_scissor_resolve_pixels(x, y, width,
					height, adapter->target.pixel_extent.width,
					adapter->target.pixel_extent.height,
					adapter->target.coordinate_width,
					adapter->target.coordinate_height,
					&adapter->scissor.pixel_rect);
		}
	}
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_set_scissor(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_bool enabled,
	float x,
	float y,
	float width,
	float height)
{
	return te4_renderer_legacy_state_set_scissor_precise(adapter, enabled,
		(double)x, (double)y, (double)width, (double)height);
}

static te4_renderer_bool te4_renderer_legacy_target_extent_is_valid(
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height)
{
	return pixel_width != 0 && pixel_height != 0 &&
		isfinite(coordinate_width) && isfinite(coordinate_height) &&
		coordinate_width > 0.0f && coordinate_height > 0.0f;
}

static te4_renderer_status te4_renderer_legacy_state_assign_target(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_legacy_target_status target_status,
	te4_renderer_handle target,
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height)
{
	if (!adapter ||
		(target_status != TE4_RENDERER_LEGACY_TARGET_RESOLVED &&
			target_status != TE4_RENDERER_LEGACY_TARGET_LEGACY_ONLY) ||
		!te4_renderer_legacy_target_extent_is_valid(pixel_width,
			pixel_height, coordinate_width, coordinate_height))
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(&adapter->target, 0, sizeof(adapter->target));
	adapter->target.status = target_status;
	adapter->target.target = target;
	adapter->target.pixel_extent.width = pixel_width;
	adapter->target.pixel_extent.height = pixel_height;
	adapter->target.coordinate_width = coordinate_width;
	adapter->target.coordinate_height = coordinate_height;
	adapter->target.viewport.width = pixel_width;
	adapter->target.viewport.height = pixel_height;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_set_target(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle target,
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height)
{
	return te4_renderer_legacy_state_assign_target(adapter,
		TE4_RENDERER_LEGACY_TARGET_RESOLVED, target, pixel_width,
		pixel_height, coordinate_width, coordinate_height);
}

te4_renderer_status te4_renderer_legacy_state_mark_target_legacy_only(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t pixel_width,
	uint32_t pixel_height,
	float coordinate_width,
	float coordinate_height)
{
	return te4_renderer_legacy_state_assign_target(adapter,
		TE4_RENDERER_LEGACY_TARGET_LEGACY_ONLY,
		te4_renderer_null_handle(), pixel_width, pixel_height,
		coordinate_width, coordinate_height);
}

te4_renderer_status te4_renderer_legacy_state_set_viewport(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t x,
	uint32_t y,
	uint32_t width,
	uint32_t height)
{
	if (!adapter || adapter->target.status ==
			TE4_RENDERER_LEGACY_TARGET_UNSET || width == 0 || height == 0 ||
		x > adapter->target.pixel_extent.width ||
		y > adapter->target.pixel_extent.height ||
		width > adapter->target.pixel_extent.width - x ||
		height > adapter->target.pixel_extent.height - y)
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->target.viewport.x = x;
	adapter->target.viewport.y = y;
	adapter->target.viewport.width = width;
	adapter->target.viewport.height = height;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_set_shader_program(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle shader_program)
{
	if (!adapter) return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->shader.mode = te4_renderer_handle_is_null(shader_program) ?
		TE4_RENDERER_LEGACY_SHADER_DEFAULT :
		TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM;
	adapter->shader.program = shader_program;
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_mark_shader_legacy_only(
	te4_renderer_legacy_state_adapter *adapter)
{
	if (!adapter) return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->shader.mode = TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM;
	adapter->shader.program = te4_renderer_null_handle();
	te4_renderer_legacy_state_bump_draw_generation(adapter);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_bind_texture(
	te4_renderer_legacy_state_adapter *adapter,
	const te4_renderer_texture_binding *binding)
{
	if (!adapter || !te4_renderer_texture_binding_validate(binding))
		return TE4_RENDERER_INVALID_ARGUMENT;
	adapter->texture_units[binding->logical_unit].status =
		TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED;
	adapter->texture_units[binding->logical_unit].binding = *binding;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_mark_texture_unit_legacy_only(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t logical_unit)
{
	if (!adapter || logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(&adapter->texture_units[logical_unit], 0,
		sizeof(adapter->texture_units[logical_unit]));
	adapter->texture_units[logical_unit].status =
		TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_clear_texture_unit(
	te4_renderer_legacy_state_adapter *adapter,
	uint32_t logical_unit)
{
	if (!adapter || logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(&adapter->texture_units[logical_unit], 0,
		sizeof(adapter->texture_units[logical_unit]));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_clear_texture(
	te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_handle texture)
{
	uint32_t logical_unit;

	if (!adapter || te4_renderer_handle_is_null(texture))
		return TE4_RENDERER_INVALID_ARGUMENT;
	for (logical_unit = 0;
		logical_unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS;
		++logical_unit) {
		te4_renderer_legacy_texture_unit_state *unit =
			&adapter->texture_units[logical_unit];
		if (unit->status == TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
			te4_renderer_handle_equal(unit->binding.view.texture, texture))
			memset(unit, 0, sizeof(*unit));
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_state_snapshot_current(
	const te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_legacy_state_snapshot *out_snapshot)
{
	if (!adapter || !adapter->owner_context || !out_snapshot ||
		adapter->matrix_stack_depth == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(out_snapshot, 0, sizeof(*out_snapshot));
	out_snapshot->model_matrix =
		adapter->matrix_stack[adapter->matrix_stack_depth - 1u];
	memcpy(out_snapshot->color, adapter->color,
		sizeof(out_snapshot->color));
	out_snapshot->depth_test = adapter->depth_test;
	out_snapshot->blend_mode = adapter->blend_mode;
	out_snapshot->scissor = adapter->scissor;
	out_snapshot->shader = adapter->shader;
	out_snapshot->target = adapter->target;
	memcpy(out_snapshot->texture_units, adapter->texture_units,
		sizeof(out_snapshot->texture_units));
	out_snapshot->matrix_stack_depth = adapter->matrix_stack_depth;
	return TE4_RENDERER_OK;
}

uint64_t te4_renderer_legacy_state_draw_generation(
	const te4_renderer_legacy_state_adapter *adapter)
{
	return adapter ? adapter->draw_state_generation : 0u;
}

te4_renderer_bool te4_renderer_legacy_state_get_shader(
	const te4_renderer_legacy_state_adapter *adapter,
	te4_renderer_legacy_shader_mode *out_mode,
	te4_renderer_handle *out_program)
{
	if (!adapter || !adapter->owner_context || adapter->matrix_stack_depth == 0)
		return TE4_RENDERER_FALSE;
	if (out_mode) *out_mode = adapter->shader.mode;
	if (out_program) *out_program = adapter->shader.program;
	return TE4_RENDERER_TRUE;
}
