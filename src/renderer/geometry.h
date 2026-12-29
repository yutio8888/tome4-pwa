#ifndef TE4_RENDERER_GEOMETRY_H
#define TE4_RENDERER_GEOMETRY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_vertex_2d {
	float position[3];
	float color[4];
	float uv[2];
} te4_renderer_vertex_2d;

typedef struct te4_renderer_legacy_quad {
	float position[4][3];
	float color[4][4];
	float uv[4][2];
} te4_renderer_legacy_quad;

typedef struct te4_renderer_triangle_quad {
	te4_renderer_vertex_2d vertices[4];
	uint16_t indices[6];
} te4_renderer_triangle_quad;

void te4_renderer_legacy_quad_to_triangles(
	const te4_renderer_legacy_quad *source,
	te4_renderer_triangle_quad *destination);

#ifdef __cplusplus
}
#endif

#endif
