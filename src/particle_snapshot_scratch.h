#ifndef TE4_PARTICLE_SNAPSHOT_SCRATCH_H
#define TE4_PARTICLE_SNAPSHOT_SCRATCH_H

#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/*
 * Main-thread-exclusive reusable scratch pool for immutable particle draw
 * snapshots (vertices / colors / texcoords).
 *
 * Design invariants:
 * - Zero GL / SDL / Lua dependencies so it stays strictly backend-agnostic and
 *   directly testable in standalone C unit tests.
 * - Pre-sized / grown outside ps->lock so no malloc/free ever occurs while
 *   holding a particle emitter mutex.
 * - Supports bounded reentrancy (2 scratch slots) and seamlessly falls back to
 *   heap allocation when nested deeper than 2 levels.
 * - High-watermark shrink releases oversized scratch allocations (> 4096 quads)
 *   upon release so a single extreme burst cannot pin multi-megabyte buffers.
 */

#define TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS 2u
#define TE4_PARTICLE_SNAPSHOT_INITIAL_VERTS 256u
#define TE4_PARTICLE_SNAPSHOT_SHRINK_THRESHOLD_VERTS (4096u * 4u)

typedef struct te4_particle_snapshot_slot {
	float *vertices;
	float *colors;
	int16_t *texcoords;
	size_t vertex_cap;
	bool in_use;
} te4_particle_snapshot_slot;

typedef struct te4_particle_snapshot_pool {
	te4_particle_snapshot_slot slots[TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS];
	uint64_t scratch_hits;
	uint64_t heap_fallbacks;
	uint64_t realloc_count;
	uint64_t shrink_count;
} te4_particle_snapshot_pool;

typedef struct te4_particle_snapshot_alloc {
	float *vertices;
	float *colors;
	int16_t *texcoords;
	size_t vertex_cap;
	int scratch_slot;
	bool from_scratch;
} te4_particle_snapshot_alloc;

/* Return codes for acquire / ensure */
#define TE4_PARTICLE_SNAPSHOT_OK 0
#define TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW (-1)
#define TE4_PARTICLE_SNAPSHOT_ERR_OOM (-2)

static inline bool te4_particle_snapshot_check_vertex_count(
	size_t vertex_count,
	size_t *out_pos_bytes,
	size_t *out_col_bytes,
	size_t *out_tex_bytes)
{
	if (vertex_count == 0u || vertex_count > (size_t)INT_MAX) {
		return false;
	}
	if (vertex_count > SIZE_MAX / (2u * sizeof(float)) ||
		vertex_count > SIZE_MAX / (4u * sizeof(float)) ||
		vertex_count > SIZE_MAX / (2u * sizeof(int16_t))) {
		return false;
	}
	if (out_pos_bytes) *out_pos_bytes = vertex_count * 2u * sizeof(float);
	if (out_col_bytes) *out_col_bytes = vertex_count * 4u * sizeof(float);
	if (out_tex_bytes) *out_tex_bytes = vertex_count * 2u * sizeof(int16_t);
	return true;
}

static inline size_t te4_particle_snapshot_next_capacity(
	size_t current_cap,
	size_t min_verts)
{
	size_t cap = current_cap > 0u ? current_cap : TE4_PARTICLE_SNAPSHOT_INITIAL_VERTS;
	while (cap < min_verts) {
		if (cap > (size_t)INT_MAX / 2u ||
			cap > SIZE_MAX / (8u * sizeof(float))) {
			cap = min_verts;
			break;
		}
		cap *= 2u;
	}
	return cap;
}

static inline int te4_particle_snapshot_alloc_triple(
	size_t vertex_count,
	float **out_vertices,
	float **out_colors,
	int16_t **out_texcoords)
{
	size_t pos_bytes = 0u;
	size_t col_bytes = 0u;
	size_t tex_bytes = 0u;
	float *v = NULL;
	float *c = NULL;
	int16_t *t = NULL;

	if (!te4_particle_snapshot_check_vertex_count(
		vertex_count, &pos_bytes, &col_bytes, &tex_bytes)) {
		return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	}
	v = (float *)malloc(pos_bytes);
	c = (float *)malloc(col_bytes);
	t = (int16_t *)malloc(tex_bytes);
	if (!v || !c || !t) {
		free(v);
		free(c);
		free(t);
		return TE4_PARTICLE_SNAPSHOT_ERR_OOM;
	}
	*out_vertices = v;
	*out_colors = c;
	*out_texcoords = t;
	return TE4_PARTICLE_SNAPSHOT_OK;
}

static inline int te4_particle_snapshot_slot_grow(
	te4_particle_snapshot_pool *pool,
	te4_particle_snapshot_slot *slot,
	size_t min_verts)
{
	size_t new_cap;
	float *v = NULL;
	float *c = NULL;
	int16_t *t = NULL;
	int rc;

	if (slot->vertex_cap >= min_verts &&
		slot->vertices && slot->colors && slot->texcoords) {
		return TE4_PARTICLE_SNAPSHOT_OK;
	}
	if (!te4_particle_snapshot_check_vertex_count(min_verts, NULL, NULL, NULL)) {
		return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	}
	new_cap = te4_particle_snapshot_next_capacity(slot->vertex_cap, min_verts);
	rc = te4_particle_snapshot_alloc_triple(new_cap, &v, &c, &t);
	if (rc != TE4_PARTICLE_SNAPSHOT_OK && new_cap > min_verts) {
		/* Fallback to exact requested size if geometric growth hit OOM */
		new_cap = min_verts;
		rc = te4_particle_snapshot_alloc_triple(new_cap, &v, &c, &t);
	}
	if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
		return rc;
	}
	free(slot->vertices);
	free(slot->colors);
	free(slot->texcoords);
	slot->vertices = v;
	slot->colors = c;
	slot->texcoords = t;
	slot->vertex_cap = new_cap;
	if (pool) pool->realloc_count++;
	return TE4_PARTICLE_SNAPSHOT_OK;
}

static inline void te4_particle_snapshot_pool_init(te4_particle_snapshot_pool *pool)
{
	if (!pool) return;
	memset(pool, 0, sizeof(*pool));
}

static inline int te4_particle_snapshot_pool_acquire(
	te4_particle_snapshot_pool *pool,
	size_t min_verts,
	te4_particle_snapshot_alloc *out_alloc)
{
	size_t i;
	int rc;

	if (!out_alloc) return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	memset(out_alloc, 0, sizeof(*out_alloc));
	out_alloc->scratch_slot = -1;

	if (!te4_particle_snapshot_check_vertex_count(min_verts, NULL, NULL, NULL)) {
		return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	}

	if (pool) {
		for (i = 0u; i < TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS; ++i) {
			te4_particle_snapshot_slot *slot = &pool->slots[i];
			if (!slot->in_use) {
				rc = te4_particle_snapshot_slot_grow(pool, slot, min_verts);
				if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
					return rc;
				}
				slot->in_use = true;
				pool->scratch_hits++;
				out_alloc->vertices = slot->vertices;
				out_alloc->colors = slot->colors;
				out_alloc->texcoords = slot->texcoords;
				out_alloc->vertex_cap = slot->vertex_cap;
				out_alloc->scratch_slot = (int)i;
				out_alloc->from_scratch = true;
				return TE4_PARTICLE_SNAPSHOT_OK;
			}
		}
	}

	/* Nested deeper than scratch slot count: fall back to owned heap buffers. */
	rc = te4_particle_snapshot_alloc_triple(
		min_verts,
		&out_alloc->vertices,
		&out_alloc->colors,
		&out_alloc->texcoords);
	if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
		memset(out_alloc, 0, sizeof(*out_alloc));
		out_alloc->scratch_slot = -1;
		return rc;
	}
	out_alloc->vertex_cap = min_verts;
	out_alloc->scratch_slot = -1;
	out_alloc->from_scratch = false;
	if (pool) pool->heap_fallbacks++;
	return TE4_PARTICLE_SNAPSHOT_OK;
}

static inline int te4_particle_snapshot_pool_ensure(
	te4_particle_snapshot_pool *pool,
	te4_particle_snapshot_alloc *alloc,
	size_t min_verts)
{
	int rc;

	if (!alloc) return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	if (!te4_particle_snapshot_check_vertex_count(min_verts, NULL, NULL, NULL)) {
		return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	}
	if (alloc->vertex_cap >= min_verts &&
		alloc->vertices && alloc->colors && alloc->texcoords) {
		return TE4_PARTICLE_SNAPSHOT_OK;
	}

	if (alloc->from_scratch && pool &&
		alloc->scratch_slot >= 0 &&
		(size_t)alloc->scratch_slot < TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS) {
		te4_particle_snapshot_slot *slot = &pool->slots[alloc->scratch_slot];
		rc = te4_particle_snapshot_slot_grow(pool, slot, min_verts);
		if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
			return rc;
		}
		alloc->vertices = slot->vertices;
		alloc->colors = slot->colors;
		alloc->texcoords = slot->texcoords;
		alloc->vertex_cap = slot->vertex_cap;
		return TE4_PARTICLE_SNAPSHOT_OK;
	}

	/* Heap-fallback allocation geometric growth (transactional on OOM). */
	{
		size_t new_cap = te4_particle_snapshot_next_capacity(alloc->vertex_cap, min_verts);
		float *v = NULL;
		float *c = NULL;
		int16_t *t = NULL;
		rc = te4_particle_snapshot_alloc_triple(new_cap, &v, &c, &t);
		if (rc != TE4_PARTICLE_SNAPSHOT_OK && new_cap > min_verts) {
			new_cap = min_verts;
			rc = te4_particle_snapshot_alloc_triple(new_cap, &v, &c, &t);
		}
		if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
			return rc;
		}
		free(alloc->vertices);
		free(alloc->colors);
		free(alloc->texcoords);
		alloc->vertices = v;
		alloc->colors = c;
		alloc->texcoords = t;
		alloc->vertex_cap = new_cap;
		return TE4_PARTICLE_SNAPSHOT_OK;
	}
}

static inline void te4_particle_snapshot_pool_release(
	te4_particle_snapshot_pool *pool,
	te4_particle_snapshot_alloc *alloc)
{
	if (!alloc) return;
	if (alloc->from_scratch && pool &&
		alloc->scratch_slot >= 0 &&
		(size_t)alloc->scratch_slot < TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS) {
		te4_particle_snapshot_slot *slot = &pool->slots[alloc->scratch_slot];
		slot->in_use = false;
		if (slot->vertex_cap > TE4_PARTICLE_SNAPSHOT_SHRINK_THRESHOLD_VERTS) {
			free(slot->vertices);
			free(slot->colors);
			free(slot->texcoords);
			slot->vertices = NULL;
			slot->colors = NULL;
			slot->texcoords = NULL;
			slot->vertex_cap = 0u;
			pool->shrink_count++;
		}
	} else {
		free(alloc->vertices);
		free(alloc->colors);
		free(alloc->texcoords);
	}
	memset(alloc, 0, sizeof(*alloc));
	alloc->scratch_slot = -1;
}

static inline void te4_particle_snapshot_pool_destroy(
	te4_particle_snapshot_pool *pool)
{
	size_t i;
	if (!pool) return;
	for (i = 0u; i < TE4_PARTICLE_SNAPSHOT_SCRATCH_SLOTS; ++i) {
		free(pool->slots[i].vertices);
		free(pool->slots[i].colors);
		free(pool->slots[i].texcoords);
		pool->slots[i].vertices = NULL;
		pool->slots[i].colors = NULL;
		pool->slots[i].texcoords = NULL;
		pool->slots[i].vertex_cap = 0u;
		pool->slots[i].in_use = false;
	}
}

/* Callback return codes for te4_particle_snapshot_capture */
#define TE4_PARTICLE_SNAPSHOT_TRY_EMPTY 0
#define TE4_PARTICLE_SNAPSHOT_TRY_COPIED 1
#define TE4_PARTICLE_SNAPSHOT_TRY_NEEDS_GROW 2
#define TE4_PARTICLE_SNAPSHOT_TRY_OVERFLOW (-1)

#define TE4_PARTICLE_SNAPSHOT_MAX_GROWS 8

typedef int (*te4_particle_snapshot_try_copy_fn)(
	void *ctx,
	te4_particle_snapshot_alloc *alloc,
	size_t *out_needed_verts);

/*
 * Lock-free acquire + bounded grow/retry capture driver.
 * Performs up to max_grows lock-free grows and ALWAYS runs one final try_copy
 * check after the last grow.
 *
 * Returns:
 *   1                                : snapshot copied cleanly (caller owns alloc)
 *   0                                : nothing to draw OR concurrent growth exceeded
 *                                      max_grows (alloc already released; caller skips frame)
 *   TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW (<0) : arithmetic overflow (alloc released)
 *   TE4_PARTICLE_SNAPSHOT_ERR_OOM      (<0) : allocation failure (alloc released)
 */
static inline int te4_particle_snapshot_capture(
	te4_particle_snapshot_pool *pool,
	te4_particle_snapshot_alloc *out_alloc,
	te4_particle_snapshot_try_copy_fn try_copy_fn,
	void *ctx,
	int max_grows)
{
	int rc;
	int grow_attempt;

	if (!out_alloc || !try_copy_fn) return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
	if (max_grows < 0) max_grows = 0;

	rc = te4_particle_snapshot_pool_acquire(
		pool, TE4_PARTICLE_SNAPSHOT_INITIAL_VERTS, out_alloc);
	if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
		return rc;
	}

	for (grow_attempt = 0; ; ++grow_attempt) {
		size_t needed_verts = 0u;
		int try_rc = try_copy_fn(ctx, out_alloc, &needed_verts);

		if (try_rc == TE4_PARTICLE_SNAPSHOT_TRY_COPIED) {
			return 1;
		}
		if (try_rc == TE4_PARTICLE_SNAPSHOT_TRY_EMPTY) {
			te4_particle_snapshot_pool_release(pool, out_alloc);
			return 0;
		}
		if (try_rc == TE4_PARTICLE_SNAPSHOT_TRY_OVERFLOW) {
			te4_particle_snapshot_pool_release(pool, out_alloc);
			return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
		}
		if (try_rc != TE4_PARTICLE_SNAPSHOT_TRY_NEEDS_GROW) {
			te4_particle_snapshot_pool_release(pool, out_alloc);
			return TE4_PARTICLE_SNAPSHOT_ERR_OVERFLOW;
		}

		/* Exhausted retry budget after max_grows + final lock check:
		 * release scratch cleanly and skip this emitter draw for the frame. */
		if (grow_attempt >= max_grows) {
			te4_particle_snapshot_pool_release(pool, out_alloc);
			return 0;
		}

		rc = te4_particle_snapshot_pool_ensure(pool, out_alloc, needed_verts);
		if (rc != TE4_PARTICLE_SNAPSHOT_OK) {
			te4_particle_snapshot_pool_release(pool, out_alloc);
			return rc;
		}
	}
}

#endif /* TE4_PARTICLE_SNAPSHOT_SCRATCH_H */
