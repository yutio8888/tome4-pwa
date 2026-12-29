#ifndef TE4_RENDERER_COMPAT_LEGACY_SHADER_COMPANION_H
#define TE4_RENDERER_COMPAT_LEGACY_SHADER_COMPANION_H

#include "renderer/shader.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_legacy_shader_companion
	te4_renderer_legacy_shader_companion;
typedef struct te4_renderer_legacy_shader_program
	te4_renderer_legacy_shader_program;
typedef struct te4_renderer_legacy_shader_draw_scope
	te4_renderer_legacy_shader_draw_scope;

/* One-shot, companion-local fault injection for renderer self-tests. */
typedef enum te4_renderer_shader_allocation_fault {
	TE4_SHADER_FAULT_NONE,
	TE4_SHADER_FAULT_SCOPE,
	TE4_SHADER_FAULT_PAYLOAD
} te4_renderer_shader_allocation_fault;

void te4_renderer_legacy_shader_companion_debug_fail_allocation(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_shader_allocation_fault fault);

typedef struct te4_renderer_legacy_shader_program_desc {
	const char *debug_label;
	const char *vertex_source_name;
	const char *vertex_source;
	size_t vertex_source_size;
	const char *fragment_source_name;
	const char *fragment_source;
	size_t fragment_source_size;
	/* Source-derived R12 ABI. Mutually exclusive with symbols/symbol_count.
	 * normalized_program, when present, must derive from this exact manifest. */
	const te4_renderer_shader_manifest *manifest;
	const te4_renderer_shader_normalized_program *normalized_program;
	const te4_renderer_shader_symbol_desc *symbols;
	size_t symbol_count;
} te4_renderer_legacy_shader_program_desc;

/*
 * Migration-only owner for per-RendererContext ShaderProgram materialization
 * and persistent Lua Shader selection. It is not part of Graphics Core and
 * never stores a native backend program identifier.
 */
te4_renderer_status te4_renderer_legacy_shader_companion_create(
	te4_renderer_context *context,
	te4_renderer_legacy_shader_companion **out_companion,
	te4_renderer_error *error);
void te4_renderer_legacy_shader_companion_destroy(
	te4_renderer_legacy_shader_companion *companion);

/*
 * A missing vertex source receives the versioned legacy fixed-function
 * compatibility vertex stage. Program objects remain CPU-owned and can be
 * rebound after their original RendererContext is destroyed and recreated.
 */
te4_renderer_status te4_renderer_legacy_shader_program_create(
	const te4_renderer_legacy_shader_program_desc *desc,
	te4_renderer_legacy_shader_program **out_program);
te4_renderer_status te4_renderer_legacy_shader_program_clone(
	const te4_renderer_legacy_shader_program *source,
	te4_renderer_legacy_shader_program **out_program);
te4_renderer_status te4_renderer_legacy_shader_program_retain(
	te4_renderer_legacy_shader_program *program);
void te4_renderer_legacy_shader_program_release(
	te4_renderer_legacy_shader_program *program);

/*
 * Materialization is synchronous and idempotent for one context generation.
 * Unsupported programs may use legacy fallback. Resource and backend
 * failures terminate this context. A later context may retry the artifact.
 */
te4_renderer_status te4_renderer_legacy_shader_program_materialize(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error);

/*
 * Persistent selection retains the ShaderInstance independently of Lua GC.
 * Draw-local useShader overrides do not call this API.
 */
te4_renderer_status te4_renderer_legacy_shader_companion_select(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error);
void te4_renderer_legacy_shader_companion_clear_selection(
	te4_renderer_legacy_shader_companion *companion);

/*
 * Draw-local overrides form a strict per-context LIFO stack. Each scope owns
 * an immutable payload built from current -> reset -> ordered builtin/draw
 * overrides without mutating the persistent selection or ShaderInstance.
 */
te4_renderer_status te4_renderer_legacy_shader_companion_begin_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	const te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	te4_renderer_legacy_shader_draw_scope **out_scope,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error);
/* Map-level default Shader binding historically reuses the program's current
 * uniforms without applying useShader() reset values or draw builtins.  Keep
 * that observable profile explicit instead of overloading the normal
 * current->reset->override scope. */
te4_renderer_status
te4_renderer_legacy_shader_companion_begin_current_only_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_legacy_shader_draw_scope **out_scope,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_shader_companion_end_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_draw_scope *scope);
te4_renderer_bool te4_renderer_legacy_shader_companion_has_draw_scope(
	const te4_renderer_legacy_shader_companion *companion);

/*
 * Snapshot the selected instance only when it matches the opaque program
 * saved by LegacyStateAdapter. No instance/artifact/context pointer enters the
 * resulting command-safe ShaderDrawPayload.
 */
te4_renderer_status te4_renderer_legacy_shader_companion_snapshot_selected(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	te4_renderer_bool apply_reset_layer,
	const te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	te4_renderer_shader_draw_payload **out_payload);

/* Prefer the innermost draw-local scope; otherwise snapshot persistent
 * selection with current values only. */
te4_renderer_status te4_renderer_legacy_shader_companion_snapshot_active(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	te4_renderer_shader_draw_payload **out_payload);

/*
 * Compatibility preflight may retain a command-safe payload after its
 * draw-local scope has ended.  This query proves that the payload still
 * belongs to the exact context-owned materialization named by the opaque
 * handle; it does not expose the ShaderInstance or backend program.
 */
te4_renderer_bool te4_renderer_legacy_shader_companion_payload_matches(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	const te4_renderer_shader_draw_payload *payload);

/*
 * Returns true when the materialized Shader program's normalized fragment
 * stage references legacy gl_FragCoord (tracked via the fragment
 * TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT builtin).
 */
te4_renderer_bool
te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program);

/* Logical-name compatibility setters. Unknown names and type mismatches are
 * legacy no-ops; allocation/state failures are returned to the caller. */
te4_renderer_status te4_renderer_legacy_shader_program_set_float_range(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type expected_type,
	uint32_t first_element,
	uint32_t element_count,
	const float *values,
	size_t value_count);
te4_renderer_status
te4_renderer_legacy_shader_program_set_texture_unit_range(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type expected_type,
	uint32_t first_element,
	uint32_t element_count,
	const uint32_t *logical_texture_units,
	size_t logical_texture_unit_count);
te4_renderer_status te4_renderer_legacy_shader_program_clear_layer(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer);

const te4_renderer_shader_program_artifact *
te4_renderer_legacy_shader_program_artifact(
	const te4_renderer_legacy_shader_program *program);

#ifdef __cplusplus
}
#endif

#endif
