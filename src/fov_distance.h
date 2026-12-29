/*
 * Pure-C FOV distance calculation shared by src/fov.c and unit tests so
 * internal C FOV callbacks avoid pushing temporary Lua stack values per tile.
 */
#ifndef TE4_FOV_DISTANCE_H
#define TE4_FOV_DISTANCE_H

#include <math.h>
#include <stdbool.h>
#include <stdlib.h>

#include "fov/fov.h"

static inline double te4_fov_distance_value_for_shape(
	fov_shape_type shape,
	double x1,
	double y1,
	double x2,
	double y2,
	bool ret_float)
{
	if (shape == FOV_SHAPE_HEX) {
		int dx1 = (x1 < 0.0f) ? -(int)(0.5f - x1) : (int)(0.5f + x1);
		int dy1 = (y1 < 0.0f) ? -(int)(0.5f - y1) : (int)(0.5f + y1);
		int dx2 = (x2 < 0.0f) ? -(int)(0.5f - x2) : (int)(0.5f + x2);
		int dy2 = (y2 < 0.0f) ? -(int)(0.5f - y2) : (int)(0.5f + y2);

		int dist = abs(dx2 - dx1);
		int dy = dy2 - dy1;
		int ady = abs(dy);
		ady -= (dist + (((dx1 & 1) + (dy < 0)) & 1)) / 2;
		if (ady > 0) {
			dist += ady;
		}
		return (double)dist;
	} else {
		double dx = fabs(x2 - x1);
		double dy = fabs(y2 - y1);
		double dist;

		switch (shape) {
		case FOV_SHAPE_CIRCLE_ROUND:
			dist = sqrt(dx * dx + dy * dy) + 0.5;
			break;
		case FOV_SHAPE_CIRCLE_FLOOR:
			dist = sqrt(dx * dx + dy * dy);
			break;
		case FOV_SHAPE_CIRCLE_CEIL:
			if (ret_float)
				dist = sqrt(dx * dx + dy * dy);
			else
				dist = ceil(sqrt(dx * dx + dy * dy));
			break;
		case FOV_SHAPE_CIRCLE_PLUS1:
			dist = sqrt(dx * dx + dy * dy);
			if (dist > 0.5) dist = dist + 1 - 1.0 / dist;
			break;
		case FOV_SHAPE_OCTAGON:
			dist = (dx > dy) ? (dx + 0.5 * dy) : (dy + 0.5 * dx);
			break;
		case FOV_SHAPE_DIAMOND:
			dist = dx + dy;
			break;
		case FOV_SHAPE_SQUARE:
			dist = (dx > dy) ? dx : dy;
			break;
		default:
			dist = sqrt(dx * dx + dy * dy) + 0.5;
			break;
		}

		if (ret_float)
			return dist;
		else
			return (double)(int)dist;
	}
}

#endif /* TE4_FOV_DISTANCE_H */
