#include "renderer/renderer_draw.h"

#include <math.h>
#include <string.h>

void te4_renderer_matrix4_identity(te4_renderer_matrix4 *matrix)
{
	if (!matrix) return;
	memset(matrix, 0, sizeof(*matrix));
	matrix->elements[0] = 1.0f;
	matrix->elements[5] = 1.0f;
	matrix->elements[10] = 1.0f;
	matrix->elements[15] = 1.0f;
}

static void te4_renderer_matrix4_multiply(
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

te4_renderer_status te4_renderer_draw_state_2d_logical(
	uint32_t target_width,
	uint32_t target_height,
	float logical_width,
	float logical_height,
	const te4_renderer_matrix4 *model_matrix,
	te4_renderer_draw_state *out_state)
{
	te4_renderer_matrix4 projection;
	te4_renderer_matrix4 identity;
	const te4_renderer_matrix4 *model = model_matrix;
	uint32_t component;

	if (out_state) memset(out_state, 0, sizeof(*out_state));
	if (!out_state || target_width == 0 || target_height == 0 ||
		!isfinite(logical_width) || !isfinite(logical_height) ||
		logical_width <= 0.0f || logical_height <= 0.0f)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!model) {
		te4_renderer_matrix4_identity(&identity);
		model = &identity;
	}
	for (component = 0; component < 16; ++component) {
		if (!isfinite(model->elements[component]))
			return TE4_RENDERER_INVALID_ARGUMENT;
	}
	te4_renderer_matrix4_identity(&projection);
	projection.elements[0] = 2.0f / logical_width;
	projection.elements[5] = -2.0f / logical_height;
	projection.elements[12] = -1.0f;
	projection.elements[13] = 1.0f;

	out_state->target_extent.width = target_width;
	out_state->target_extent.height = target_height;
	out_state->viewport.width = target_width;
	out_state->viewport.height = target_height;
	out_state->min_depth = 0.0f;
	out_state->max_depth = 1.0f;
	te4_renderer_matrix4_multiply(&projection, model, &out_state->mvp);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_draw_state_2d(
	uint32_t target_width,
	uint32_t target_height,
	te4_renderer_draw_state *out_state)
{
	return te4_renderer_draw_state_2d_logical(target_width, target_height,
		(float)target_width, (float)target_height, NULL, out_state);
}
