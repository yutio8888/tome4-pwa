/*
 * Standalone C regression test for Batch 71r elapsed-time 30 Hz keyframe clock
 * (src/keyframe_clock.h).
 *
 * Compile and run:
 *   clang -std=gnu11 -Wall -Wextra -Werror -Isrc tests/keyframe_clock_test.c -lm -o /tmp/te4-kf-test && /tmp/te4-kf-test
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>
#include <math.h>

#include "keyframe_clock.h"

static int g_passed = 0;
static int g_failed = 0;

static void check(bool cond, const char *msg)
{
	if (cond) {
		g_passed++;
	} else {
		g_failed++;
		fprintf(stderr, "FAIL: %s\n", msg);
	}
}

static int simulate_seconds(
	int fps,
	int seconds,
	uint64_t *now_ns,
	uint64_t *last_ns,
	double *accum,
	int *out_min_frame_kf,
	int *out_max_frame_kf)
{
	uint64_t step_ns = 1000000000ULL / (uint64_t)fps;
	int total = 0;
	int total_frames = fps * seconds;
	int min_k = 1000000;
	int max_k = -1;

	for (int i = 0; i < total_frames; ++i) {
		*now_ns += step_ns;
		int k = te4_advance_keyframe_clock(*now_ns, last_ns, accum, false);
		total += k;
		if (k < min_k) min_k = k;
		if (k > max_k) max_k = k;
	}
	if (out_min_frame_kf) *out_min_frame_kf = min_k;
	if (out_max_frame_kf) *out_max_frame_kf = max_k;
	return total;
}

int main(void)
{
	/* 1. Steady-state 30, 60, 90, 120, 240 FPS all produce 30 keyframes/sec */
	const int steady_rates[] = { 30, 60, 90, 120, 240 };
	for (size_t i = 0; i < sizeof(steady_rates) / sizeof(steady_rates[0]); ++i) {
		int fps = steady_rates[i];
		uint64_t now_ns = 1000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		int init_k = te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);
		check(init_k == 1, "initial frame returns 1 keyframe");

		int min_k = 0, max_k = 0;
		int total_10s = simulate_seconds(fps, 10, &now_ns, &last_ns, &accum, &min_k, &max_k);
		check(total_10s >= 299 && total_10s <= 301,
			"steady FPS produces ~300 keyframes over 10 seconds");
		check(min_k >= 0 && max_k <= 1,
			"steady >=30 FPS never produces >1 keyframe on a single frame");
	}

	/* 2. Android adaptive dialog throttle: 120 -> 10 -> 120 FPS */
	{
		uint64_t now_ns = 5000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		(void)te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);

		int k_before = simulate_seconds(120, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		check(k_before >= 29 && k_before <= 30, "120 FPS pre-throttle yields ~30 keyframes/s");

		/* Very first 10 FPS frame advances by 3 keyframes immediately (no 8.3% slowdown) */
		now_ns += 100000000ULL;
		int k_first_10 = te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);
		check(k_first_10 >= 2 && k_first_10 <= 3,
			"first 10 FPS frame advances immediately without 1s lag");

		int k_rest_10 = 0;
		for (int i = 0; i < 9; ++i) {
			now_ns += 100000000ULL;
			k_rest_10 += te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);
		}
		check(k_first_10 + k_rest_10 == 30,
			"10 FPS throttled second yields exact 30 keyframes");

		/* Immediate wake back to 120 FPS: zero 12x animation spike! */
		int min_wake = 0, max_wake = 0;
		int k_wake_120 = simulate_seconds(120, 1, &now_ns, &last_ns, &accum, &min_wake, &max_wake);
		check(k_wake_120 >= 29 && k_wake_120 <= 31,
			"120 FPS wake after 10 FPS yields ~30 keyframes/s (no 360-keyframe burst)");
		check(max_wake <= 1,
			"120 FPS wake frames each emit at most 1 keyframe");
	}

	/* 3. Android adaptive map throttle: 120 -> 15 -> 120 FPS */
	{
		uint64_t now_ns = 10000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		(void)te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);

		(void)simulate_seconds(120, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		int k_15 = simulate_seconds(15, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		check(k_15 >= 29 && k_15 <= 31,
			"15 FPS static map throttle yields ~30 keyframes/s");
		int max_wake = 0;
		int k_wake = simulate_seconds(120, 1, &now_ns, &last_ns, &accum, NULL, &max_wake);
		check(k_wake >= 29 && k_wake <= 31 && max_wake <= 1,
			"120 FPS wake after 15 FPS yields ~30 keyframes/s cleanly");
	}

	/* 4. Load drop: requested 120 FPS running at actual 60 FPS and 40 FPS */
	{
		uint64_t now_ns = 20000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		(void)te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);

		(void)simulate_seconds(120, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		int k_load60 = simulate_seconds(60, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		check(k_load60 >= 29 && k_load60 <= 31,
			"load drop 120->60 FPS maintains ~30 keyframes/s (no 50% slowdown)");
		int k_load40 = simulate_seconds(40, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		check(k_load40 >= 29 && k_load40 <= 31,
			"load drop 60->40 FPS maintains ~30 keyframes/s");
		int k_rec120 = simulate_seconds(120, 1, &now_ns, &last_ns, &accum, NULL, NULL);
		check(k_rec120 >= 29 && k_rec120 <= 31,
			"recovery 40->120 FPS maintains ~30 keyframes/s");
	}

	/* 5. is_waiting() reset discards elapsed wait time (no catch-up) */
	{
		uint64_t now_ns = 30000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		(void)te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);

		/* Enter waiting: reset with 0u so any silent wait interval won't catch up */
		int k_wait = te4_advance_keyframe_clock(0u, &last_ns, &accum, true);
		check(k_wait == 0 && last_ns == 0u && accum == 0.0,
			"reset_clock clears last_ns and accum and returns 0");

		/* 5 seconds pass during waiting */
		now_ns += 5000000000ULL;
		int k_post_wait = te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);
		check(k_post_wait == 1,
			"first normal frame after 5s wait returns 1 keyframe (no catch-up jump)");
	}

	/* 6. Long stall clamp (dt > 1.0s clamps to 1.0s => 30 keyframes) */
	{
		uint64_t now_ns = 40000000000ULL;
		uint64_t last_ns = 0u;
		double accum = 0.0;
		(void)te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);

		now_ns += 10000000000ULL; /* 10 second stall */
		int k_stall = te4_advance_keyframe_clock(now_ns, &last_ns, &accum, false);
		check(k_stall == 30,
			"10s stall clamps dt to 1.0s and emits at most 30 keyframes");
	}

	/* 7. Monotonic regression, zero-delta, and NULL guard */
	{
		uint64_t last_ns = 50000000000ULL;
		double accum = 0.75;
		int k_back = te4_advance_keyframe_clock(49000000000ULL, &last_ns, &accum, false);
		check(k_back == 1 && last_ns == 49000000000ULL && accum == 0.0,
			"backward timestamp resets accumulator and returns 1");

		int k_zero = te4_advance_keyframe_clock(49000000000ULL, &last_ns, &accum, false);
		check(k_zero == 0, "zero-delta frame returns 0 keyframes");

		check(te4_advance_keyframe_clock(100u, NULL, &accum, false) == 0,
			"NULL last_ns safely returns 0");
		check(te4_advance_keyframe_clock(100u, &last_ns, NULL, false) == 0,
			"NULL accum safely returns 0");
	}

	printf("keyframe_clock_test: %d passed, %d failed\n", g_passed, g_failed);
	return g_failed > 0 ? 1 : 0;
}
