/*
 * Elapsed-time 30 Hz keyframe accumulator for frame-rate independent animation
 * stepping across desktop, high-refresh (90/120/240 FPS), load frame drops,
 * and Android adaptive foreground throttling (10/15 FPS).
 */
#ifndef TE4_KEYFRAME_CLOCK_H
#define TE4_KEYFRAME_CLOCK_H

#include <math.h>
#include <stdbool.h>
#include <stdint.h>

#define TE4_KEYFRAMES_PER_SECOND 30.0
#define TE4_KEYFRAME_MAX_DT_SEC 1.0

static inline int te4_advance_keyframe_clock(
	uint64_t now_ns,
	uint64_t *last_ns,
	double *accum,
	bool reset_clock)
{
	double dt_sec;
	int keyframes;

	if (!last_ns || !accum) {
		return 0;
	}
	if (reset_clock) {
		*last_ns = now_ns;
		*accum = 0.0;
		return 0;
	}
	if (*last_ns == 0u || now_ns < *last_ns) {
		*last_ns = now_ns;
		*accum = 0.0;
		return 1;
	}

	dt_sec = (double)(now_ns - *last_ns) / 1000000000.0;
	if (!isfinite(dt_sec) || dt_sec < 0.0) {
		dt_sec = 0.0;
	} else if (dt_sec > TE4_KEYFRAME_MAX_DT_SEC) {
		dt_sec = TE4_KEYFRAME_MAX_DT_SEC;
	}
	*last_ns = now_ns;

	if (!isfinite(*accum) || *accum < 0.0) {
		*accum = 0.0;
	}
	*accum += dt_sec * TE4_KEYFRAMES_PER_SECOND;
	keyframes = (int)floor(*accum);
	if (keyframes < 0) {
		keyframes = 0;
	}
	*accum -= (double)keyframes;
	if (!isfinite(*accum) || *accum < 0.0) {
		*accum = 0.0;
	}
	return keyframes;
}

#endif /* TE4_KEYFRAME_CLOCK_H */
