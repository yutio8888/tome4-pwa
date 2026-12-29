#include "renderer/geometry.h"

#include <string.h>

void te4_renderer_legacy_quad_to_triangles(
	const te4_renderer_legacy_quad *source,
	te4_renderer_triangle_quad *destination)
{
	static const uint16_t indices[6] = { 0, 1, 2, 0, 2, 3 };
	uint32_t vertex_index;

	if (!source || !destination) return;
	for (vertex_index = 0; vertex_index < 4; ++vertex_index) {
		memcpy(destination->vertices[vertex_index].position,
			source->position[vertex_index],
			sizeof(destination->vertices[vertex_index].position));
		memcpy(destination->vertices[vertex_index].color,
			source->color[vertex_index],
			sizeof(destination->vertices[vertex_index].color));
		memcpy(destination->vertices[vertex_index].uv,
			source->uv[vertex_index],
			sizeof(destination->vertices[vertex_index].uv));
	}
	memcpy(destination->indices, indices, sizeof(indices));
}
