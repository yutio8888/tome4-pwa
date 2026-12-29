/*
 * Unit test for Batch 73 main-thread particle snapshot scratch pool
 * (src/particle_snapshot_scratch.h and src/particles.c contract).
 *
 * Covers:
 * 1. Steady-state zero malloc/free after warm-up across 10,000 draws.
 * 2. Lock-free grow + retry semantics when emitter batch_nb increases concurrently.
 * 3. Reentrant 2-slot scratch stack + seamless heap fallback at depth >= 3 without
 *    corrupting outer snapshot data.
 * 4. High-watermark shrink (> 4096 quads / 16384 verts) upon release.
 * 5. size_t multiplication / INT_MAX overflow rejection.
 * 6. Clean teardown freeing all scratch slots.
 * 7. Source contract verifying src/particles.c never allocates inside ps->lock.
 */
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "particle_snapshot_scratch.h"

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

typedef struct retry_probe_ctx {
	int call_count;
	int grow_steps;
	size_t step_sizes[12];
	bool force_overflow;
	float expected_val;
} retry_probe_ctx;

static int retry_probe_try_copy(
	void *opaque,
	te4_particle_snapshot_alloc *alloc,
	size_t *out_needed_verts)
{
	retry_probe_ctx *ctx = (retry_probe_ctx *)opaque;
	int idx = ctx->call_count++;
	if (ctx->force_overflow) {
		return TE4_PARTICLE_SNAPSHOT_TRY_OVERFLOW;
	}
	if (idx < ctx->grow_steps) {
		size_t want = ctx->step_sizes[idx];
		if (want > alloc->vertex_cap) {
			*out_needed_verts = want;
			return TE4_PARTICLE_SNAPSHOT_TRY_NEEDS_GROW;
		}
	}
	/* Final check fits: copy deterministic sentinel into alloc */
	alloc->vertices[0] = ctx->expected_val;
	alloc->colors[0] = 0.75f;
	alloc->texcoords[0] = 1;
	return TE4_PARTICLE_SNAPSHOT_TRY_COPIED;
}

int main(void)
{
	te4_particle_snapshot_pool pool;
	te4_particle_snapshot_pool_init(&pool);

	/* 1. Warm-up + steady-state zero realloc/fallback across 10,000 draws */
	{
		te4_particle_snapshot_alloc a;
		int rc = te4_particle_snapshot_pool_acquire(&pool, 1024u, &a);
		check(rc == TE4_PARTICLE_SNAPSHOT_OK && a.from_scratch && a.scratch_slot == 0 && a.vertex_cap >= 1024u,
			"warm-up acquire uses scratch slot 0 with >= 1024 verts");
		te4_particle_snapshot_pool_release(&pool, &a);

		uint64_t reallocs_before = pool.realloc_count;
		uint64_t fallbacks_before = pool.heap_fallbacks;
		bool all_ok = true;
		for (int i = 0; i < 10000; ++i) {
			size_t want = (size_t)(64 + (i % 960));
			rc = te4_particle_snapshot_pool_acquire(&pool, want, &a);
			if (rc != TE4_PARTICLE_SNAPSHOT_OK || !a.from_scratch || a.vertex_cap < want) {
				all_ok = false;
				break;
			}
			a.vertices[0] = (float)i;
			a.colors[0] = 1.0f;
			a.texcoords[0] = 1;
			te4_particle_snapshot_pool_release(&pool, &a);
		}
		check(all_ok && pool.realloc_count == reallocs_before && pool.heap_fallbacks == fallbacks_before,
			"10,000 steady-state snapshots perform 0 reallocs and 0 heap fallbacks");
	}

	/* 2. Concurrent growth retry simulation via pool_ensure */
	{
		te4_particle_snapshot_alloc a;
		int rc = te4_particle_snapshot_pool_acquire(&pool, 256u, &a);
		check(rc == TE4_PARTICLE_SNAPSHOT_OK && a.from_scratch, "initial acquire for retry test");
		uint64_t reallocs_before = pool.realloc_count;
		/* Simulate emitter growing to 4096 vertices concurrently */
		rc = te4_particle_snapshot_pool_ensure(&pool, &a, 4096u);
		check(rc == TE4_PARTICLE_SNAPSHOT_OK && a.vertex_cap >= 4096u && pool.realloc_count == reallocs_before + 1u,
			"ensure grows scratch slot cleanly outside mutex");
		/* Write full range to verify valid backing memory */
		a.vertices[4096u * 2u - 1u] = 42.0f;
		a.colors[4096u * 4u - 1u] = 0.5f;
		a.texcoords[4096u * 2u - 1u] = 1;
		te4_particle_snapshot_pool_release(&pool, &a);
	}

	/* 3. Nested reentrancy: 2 scratch slots + depth-3 heap fallback without clobbering outer */
	{
		te4_particle_snapshot_alloc a0, a1, a2;
		int rc0 = te4_particle_snapshot_pool_acquire(&pool, 128u, &a0);
		int rc1 = te4_particle_snapshot_pool_acquire(&pool, 256u, &a1);
		int rc2 = te4_particle_snapshot_pool_acquire(&pool, 512u, &a2);
		check(rc0 == TE4_PARTICLE_SNAPSHOT_OK && a0.from_scratch && a0.scratch_slot == 0,
			"reentrant depth 1 uses scratch slot 0");
		check(rc1 == TE4_PARTICLE_SNAPSHOT_OK && a1.from_scratch && a1.scratch_slot == 1,
			"reentrant depth 2 uses scratch slot 1");
		check(rc2 == TE4_PARTICLE_SNAPSHOT_OK && !a2.from_scratch && a2.scratch_slot == -1 && pool.heap_fallbacks == 1u,
			"reentrant depth 3 falls back cleanly to heap allocation");

		/* Fill distinct patterns in all 3 concurrent snapshots */
		a0.vertices[0] = 11.0f; a0.colors[0] = 0.1f; a0.texcoords[0] = 1;
		a1.vertices[0] = 22.0f; a1.colors[0] = 0.2f; a1.texcoords[0] = 2;
		a2.vertices[0] = 33.0f; a2.colors[0] = 0.3f; a2.texcoords[0] = 3;

		/* Grow depth-3 heap fallback geometrically and confirm outer slots remain untouched */
		int rc2g = te4_particle_snapshot_pool_ensure(&pool, &a2, 600u);
		check(rc2g == TE4_PARTICLE_SNAPSHOT_OK && !a2.from_scratch && a2.vertex_cap >= 1024u,
			"depth-3 heap fallback grows geometrically (512 -> >=1024) via ensure");
		check(a0.vertices[0] == 11.0f && a1.vertices[0] == 22.0f,
			"nested snapshots never clobber outer scratch buffers");

		te4_particle_snapshot_pool_release(&pool, &a2);
		te4_particle_snapshot_pool_release(&pool, &a1);
		te4_particle_snapshot_pool_release(&pool, &a0);
		check(!pool.slots[0].in_use && !pool.slots[1].in_use,
			"releasing nested snapshots frees both scratch slots");
	}

	/* 4. High-watermark shrink (> 4096 quads / 16384 vertices) on release */
	{
		te4_particle_snapshot_alloc big;
		uint64_t shrinks_before = pool.shrink_count;
		size_t huge_verts = TE4_PARTICLE_SNAPSHOT_SHRINK_THRESHOLD_VERTS + 64u;
		int rc = te4_particle_snapshot_pool_acquire(&pool, huge_verts, &big);
		check(rc == TE4_PARTICLE_SNAPSHOT_OK && big.from_scratch && big.vertex_cap >= huge_verts,
			"acquire handles burst above shrink threshold");
		te4_particle_snapshot_pool_release(&pool, &big);
		check(pool.shrink_count == shrinks_before + 1u &&
			pool.slots[0].vertex_cap == 0u &&
			pool.slots[0].vertices == NULL &&
			pool.slots[0].colors == NULL &&
			pool.slots[0].texcoords == NULL,
			"oversized scratch slot shrinks/releases cleanly on return");
	}

	/* 5. Overflow & zero-vertex guards */
	{
		te4_particle_snapshot_alloc bad;
		size_t pb = 0, cb = 0, tb = 0;
		check(!te4_particle_snapshot_check_vertex_count(0u, &pb, &cb, &tb),
			"0 vertex count rejected");
		check(!te4_particle_snapshot_check_vertex_count((size_t)INT_MAX + 1u, &pb, &cb, &tb),
			"INT_MAX + 1 vertex count rejected");
		check(!te4_particle_snapshot_check_vertex_count(SIZE_MAX / sizeof(float), &pb, &cb, &tb),
			"size_t multiplication overflow rejected");
		int rc = te4_particle_snapshot_pool_acquire(&pool, SIZE_MAX, &bad);
		check(rc == TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW && bad.vertices == NULL,
			"acquire returns ERR_OVERFLOW on size_t overflow");
	}

	/* 6. Clean teardown releases all retained slots */
	{
		te4_particle_snapshot_alloc a;
		(void)te4_particle_snapshot_pool_acquire(&pool, 512u, &a);
		te4_particle_snapshot_pool_release(&pool, &a);
		te4_particle_snapshot_pool_destroy(&pool);
		bool all_freed = true;
		for (size_t i = 0u; i < TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS; ++i) {
			if (pool.slots[i].vertices || pool.slots[i].colors ||
				pool.slots[i].texcoords || pool.slots[i].vertex_cap != 0u ||
				pool.slots[i].in_use) {
				all_freed = false;
			}
		}
		check(all_freed, "pool destroy frees and zeroes all scratch slots");
	}

	/* 6b. Production capture driver: 8 grows + final 9th lock check succeeds;
	 * 9+ consecutive grows safely skip frame (returns 0, never -1) with 0 leaks;
	 * real overflow returns ERR_OVERFLOW (<0) with 0 leaks. */
	{
		te4_particle_snapshot_pool_destroy(&pool);
		te4_particle_snapshot_alloc cap_alloc;
		retry_probe_ctx ctx;
		memset(&ctx, 0, sizeof(ctx));
		ctx.grow_steps = TE4_PARTICLE_SNAPSHOT_MAX_GROWS; /* 8 grows, 9th call copies */
		/* Each step strictly exceeds geometric cap from previous grow */
		size_t sz = 300u;
		for (int i = 0; i < TE4_PARTICLE_SNAPSHOT_MAX_GROWS; ++i) {
			ctx.step_sizes[i] = sz;
			sz = sz * 2u + 64u;
		}
		ctx.expected_val = 99.5f;

		int rc_ok = te4_particle_snapshot_capture(
			&pool, &cap_alloc, retry_probe_try_copy, &ctx, TE4_PARTICLE_SNAPSHOT_MAX_GROWS);
		check(rc_ok == 1 && ctx.call_count == TE4_PARTICLE_SNAPSHOT_MAX_GROWS + 1 &&
			cap_alloc.vertices != NULL && cap_alloc.vertices[0] == 99.5f,
			"capture performs final lock-and-copy after 8th grow and succeeds (rc==1)");
		te4_particle_snapshot_pool_release(&pool, &cap_alloc);
		check(!pool.slots[0].in_use, "capture release frees scratch slot 0");

		/* Unbounded concurrent growth exceeding max_grows -> returns 0 (frame skip, NOT -1) */
		te4_particle_snapshot_pool_destroy(&pool);
		memset(&ctx, 0, sizeof(ctx));
		ctx.grow_steps = TE4_PARTICLE_SNAPSHOT_MAX_GROWS + 2;
		sz = 300u;
		for (int i = 0; i < TE4_PARTICLE_SNAPSHOT_MAX_GROWS + 2; ++i) {
			ctx.step_sizes[i] = sz;
			sz = sz * 2u + 64u;
		}
		int rc_skip = te4_particle_snapshot_capture(
			&pool, &cap_alloc, retry_probe_try_copy, &ctx, TE4_PARTICLE_SNAPSHOT_MAX_GROWS);
		check(rc_skip == 0 && ctx.call_count == TE4_PARTICLE_SNAPSHOT_MAX_GROWS + 1 &&
			!pool.slots[0].in_use && cap_alloc.vertices == NULL,
			"capture returns 0 (safe frame skip, not -1) and releases slot when retry budget exhausted");

		/* Real overflow returns ERR_OVERFLOW (<0) and releases slot cleanly */
		memset(&ctx, 0, sizeof(ctx));
		ctx.force_overflow = true;
		int rc_ovf = te4_particle_snapshot_capture(
			&pool, &cap_alloc, retry_probe_try_copy, &ctx, TE4_PARTICLE_SNAPSHOT_MAX_GROWS);
		check(rc_ovf == TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW && !pool.slots[0].in_use && cap_alloc.vertices == NULL,
			"capture returns ERR_OVERFLOW (<0) on true overflow and releases slot");
		te4_particle_snapshot_pool_destroy(&pool);
	}

	/* 7. Source contract check on src/particles.c */
	{
		FILE *f = fopen("src/particles.c", "rb");
		check(f != NULL, "open src/particles.c for contract check");
		if (f) {
			fseek(f, 0, SEEK_END);
			long sz = ftell(f);
			fseek(f, 0, SEEK_SET);
			char *buf = (char *)malloc((size_t)sz + 1);
			if (buf) {
				size_t nr = fread(buf, 1, (size_t)sz, f);
				buf[nr] = '\0';
				const char *p_fn = strstr(buf, "static int particles_take_draw_snapshot(");
				const char *p_end = strstr(buf, "static te4_renderer_blend_mode particles_renderer_blend_mode(");
				check(p_fn && p_end && p_fn < p_end, "found particles_take_draw_snapshot body");
				if (p_fn && p_end) {
					size_t len = (size_t)(p_end - p_fn);
					char *slice = (char *)malloc(len + 1);
					memcpy(slice, p_fn, len);
					slice[len] = '\0';
					check(strstr(slice, "malloc(") == NULL &&
						strstr(slice, "te4_particle_snapshot_capture(") != NULL,
						"particles_take_draw_snapshot uses lock-free te4_particle_snapshot_capture with zero raw malloc");
					free(slice);
				}
				const char *p_free = strstr(buf, "void free_particles_thread()");
				check(p_free && strstr(p_free, "te4_particle_snapshot_pool_destroy(") != NULL,
					"free_particles_thread destroys particle snapshot scratch pool");
				free(buf);
			}
			fclose(f);
		}
	}

	printf("particle_snapshot_73_test: %d passed, %d failed\n", g_passed, g_failed);
	return g_failed > 0 ? 1 : 0;
}
