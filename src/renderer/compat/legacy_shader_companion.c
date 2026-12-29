#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/shader_normalizer.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char te4_renderer_legacy_default_vertex_source[] =
	"void main(void) {\n"
	"\tgl_TexCoord[0] = gl_MultiTexCoord0;\n"
	"\tgl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
	"\tgl_FrontColor = gl_Color;\n"
	"}\n";

typedef struct te4_renderer_legacy_shader_shared_program
	te4_renderer_legacy_shader_shared_program;

struct te4_renderer_legacy_shader_shared_program {
	uint32_t ref_count;
	te4_renderer_shader_program_artifact *artifact;
	te4_renderer_legacy_shader_companion *bound_companion;
	te4_renderer_handle materialized_program;
	te4_renderer_bool materialization_attempted;
	te4_renderer_status materialization_status;
	te4_renderer_legacy_shader_shared_program *next_bound;
};

struct te4_renderer_legacy_shader_program {
	uint32_t ref_count;
	te4_renderer_legacy_shader_shared_program *shared;
	te4_renderer_shader_instance *instance;
};

struct te4_renderer_legacy_shader_draw_scope {
	te4_renderer_legacy_shader_companion *owner;
	te4_renderer_legacy_shader_program *program;
	te4_renderer_shader_draw_payload *payload;
	te4_renderer_handle materialized_program;
	te4_renderer_legacy_shader_draw_scope *previous;
};

struct te4_renderer_legacy_shader_companion {
	te4_renderer_context *context;
	te4_renderer_legacy_shader_shared_program *bound_programs;
	te4_renderer_legacy_shader_program *selected;
	te4_renderer_legacy_shader_draw_scope *draw_scope;
	te4_renderer_legacy_shader_draw_scope *scope_freelist;
	te4_renderer_shader_allocation_fault allocation_fault;
};

void te4_renderer_legacy_shader_companion_debug_fail_allocation(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_shader_allocation_fault fault)
{
	if (companion) companion->allocation_fault = fault;
}

static te4_renderer_status te4_renderer_legacy_shader_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy Shader companion failure");
	return status;
}

static void te4_renderer_legacy_shader_shared_retain(
	te4_renderer_legacy_shader_shared_program *shared)
{
	if (shared && shared->ref_count != UINT32_MAX) ++shared->ref_count;
}

static void te4_renderer_legacy_shader_unlink_shared(
	te4_renderer_legacy_shader_shared_program *shared)
{
	te4_renderer_legacy_shader_companion *companion;
	te4_renderer_legacy_shader_shared_program **cursor;

	if (!shared || !shared->bound_companion) return;
	companion = shared->bound_companion;
	cursor = &companion->bound_programs;
	while (*cursor) {
		if (*cursor == shared) {
			*cursor = shared->next_bound;
			break;
		}
		cursor = &(*cursor)->next_bound;
	}
	shared->bound_companion = NULL;
	shared->next_bound = NULL;
}

static void te4_renderer_legacy_shader_shared_release(
	te4_renderer_legacy_shader_shared_program *shared)
{
	te4_renderer_error ignored_error;

	if (!shared || --shared->ref_count != 0) return;
	if (shared->bound_companion &&
		!te4_renderer_handle_is_null(shared->materialized_program))
		(void)te4_renderer_context_destroy_shader_program(
			shared->bound_companion->context,
			shared->materialized_program, &ignored_error);
	te4_renderer_legacy_shader_unlink_shared(shared);
	te4_renderer_shader_program_artifact_release(shared->artifact);
	free(shared);
}

te4_renderer_status te4_renderer_legacy_shader_companion_create(
	te4_renderer_context *context,
	te4_renderer_legacy_shader_companion **out_companion,
	te4_renderer_error *error)
{
	te4_renderer_legacy_shader_companion *companion;

	if (error) error->message[0] = '\0';
	if (out_companion) *out_companion = NULL;
	if (!context || !out_companion)
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"RendererContext and Shader companion output are required");
	companion = (te4_renderer_legacy_shader_companion *)calloc(1,
		sizeof(*companion));
	if (!companion)
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy Shader companion");
	companion->context = context;
	*out_companion = companion;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_shader_companion_clear_selection(
	te4_renderer_legacy_shader_companion *companion)
{
	if (!companion || !companion->selected) return;
	te4_renderer_legacy_shader_program_release(companion->selected);
	companion->selected = NULL;
}

void te4_renderer_legacy_shader_companion_destroy(
	te4_renderer_legacy_shader_companion *companion)
{
	te4_renderer_legacy_shader_shared_program *shared;
	te4_renderer_error ignored_error;

	if (!companion) return;
	while (companion->draw_scope)
		(void)te4_renderer_legacy_shader_companion_end_draw_scope(companion,
			companion->draw_scope);
	te4_renderer_legacy_shader_companion_clear_selection(companion);
	while (companion->bound_programs) {
		shared = companion->bound_programs;
		companion->bound_programs = shared->next_bound;
		if (!te4_renderer_handle_is_null(shared->materialized_program))
			(void)te4_renderer_context_destroy_shader_program(
				companion->context, shared->materialized_program,
				&ignored_error);
		shared->bound_companion = NULL;
		shared->materialized_program = te4_renderer_null_handle();
		shared->materialization_attempted = TE4_RENDERER_FALSE;
		shared->next_bound = NULL;
	}
	while (companion->scope_freelist) {
		te4_renderer_legacy_shader_draw_scope *scope =
			companion->scope_freelist;
		companion->scope_freelist = scope->previous;
		free(scope);
	}
	free(companion);
}

te4_renderer_status te4_renderer_legacy_shader_program_create(
	const te4_renderer_legacy_shader_program_desc *desc,
	te4_renderer_legacy_shader_program **out_program)
{
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_legacy_shader_shared_program *shared = NULL;
	te4_renderer_legacy_shader_program *program = NULL;
	const char *vertex_source;
	size_t vertex_source_size;
	te4_renderer_status status;

	if (out_program) *out_program = NULL;
	if (!desc || !out_program || !desc->fragment_source ||
		desc->fragment_source_size == 0 ||
		(desc->manifest && (desc->symbols || desc->symbol_count != 0)) ||
		(desc->normalized_program && !desc->manifest) ||
		(!desc->manifest && desc->symbol_count != 0 && !desc->symbols))
		return TE4_RENDERER_INVALID_ARGUMENT;
	vertex_source = desc->vertex_source;
	vertex_source_size = desc->vertex_source_size;
	if (!vertex_source || vertex_source_size == 0) {
		vertex_source = te4_renderer_legacy_default_vertex_source;
		vertex_source_size =
			sizeof(te4_renderer_legacy_default_vertex_source) - 1u;
	}
	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = desc->vertex_source_name ?
		desc->vertex_source_name : "legacy-default.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = vertex_source_size;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex);
	if (status != TE4_RENDERER_OK) goto cleanup;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = desc->fragment_source_name ?
		desc->fragment_source_name : "legacy-inline.frag";
	stage_desc.source = desc->fragment_source;
	stage_desc.source_size = desc->fragment_source_size;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc,
		&fragment);
	if (status != TE4_RENDERER_OK) goto cleanup;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = desc->debug_label;
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.manifest = desc->manifest;
	program_desc.normalized_program = desc->normalized_program;
	program_desc.symbols = desc->symbols;
	program_desc.symbol_count = desc->symbol_count;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&artifact);
	if (status != TE4_RENDERER_OK) goto cleanup;
	status = te4_renderer_shader_instance_create(artifact, &instance);
	if (status != TE4_RENDERER_OK) goto cleanup;
	shared = (te4_renderer_legacy_shader_shared_program *)calloc(1,
		sizeof(*shared));
	program = (te4_renderer_legacy_shader_program *)calloc(1,
		sizeof(*program));
	if (!shared || !program) {
		status = TE4_RENDERER_OUT_OF_MEMORY;
		goto cleanup;
	}
	shared->ref_count = 1;
	shared->artifact = artifact;
	shared->materialized_program = te4_renderer_null_handle();
	program->ref_count = 1;
	program->shared = shared;
	program->instance = instance;
	artifact = NULL;
	instance = NULL;
	*out_program = program;
	program = NULL;
	shared = NULL;
	status = TE4_RENDERER_OK;

cleanup:
	free(program);
	free(shared);
	te4_renderer_shader_instance_destroy(instance);
	te4_renderer_shader_program_artifact_release(artifact);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
	return status;
}

te4_renderer_status te4_renderer_legacy_shader_program_clone(
	const te4_renderer_legacy_shader_program *source,
	te4_renderer_legacy_shader_program **out_program)
{
	te4_renderer_legacy_shader_program *clone;
	te4_renderer_status status;

	if (out_program) *out_program = NULL;
	if (!source || !source->shared || !source->instance || !out_program)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (source->shared->ref_count == UINT32_MAX)
		return TE4_RENDERER_OUT_OF_MEMORY;
	clone = (te4_renderer_legacy_shader_program *)calloc(1,
		sizeof(*clone));
	if (!clone) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_shader_instance_clone(source->instance,
		&clone->instance);
	if (status != TE4_RENDERER_OK) {
		free(clone);
		return status;
	}
	te4_renderer_legacy_shader_shared_retain(source->shared);
	clone->shared = source->shared;
	clone->ref_count = 1;
	*out_program = clone;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_shader_program_retain(
	te4_renderer_legacy_shader_program *program)
{
	if (!program) return TE4_RENDERER_INVALID_ARGUMENT;
	if (program->ref_count == UINT32_MAX)
		return TE4_RENDERER_OUT_OF_MEMORY;
	++program->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_shader_program_release(
	te4_renderer_legacy_shader_program *program)
{
	if (!program || --program->ref_count != 0) return;
	te4_renderer_shader_instance_destroy(program->instance);
	te4_renderer_legacy_shader_shared_release(program->shared);
	free(program);
}

te4_renderer_status te4_renderer_legacy_shader_program_materialize(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error)
{
	te4_renderer_legacy_shader_shared_program *shared;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (out_handle) *out_handle = te4_renderer_null_handle();
	if (!companion || !program || !program->shared || !out_handle)
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"Shader companion, program, and output handle are required");
	shared = program->shared;
	if (shared->bound_companion && shared->bound_companion != companion)
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy Shader artifact is still bound to another context");
	if (!shared->bound_companion) {
		shared->bound_companion = companion;
		shared->next_bound = companion->bound_programs;
		companion->bound_programs = shared;
	}
	if (te4_renderer_context_is_failed(companion->context))
		return te4_renderer_legacy_shader_error(error,
			shared->materialization_attempted &&
			(shared->materialization_status == TE4_RENDERER_DEVICE_LOST ||
			 shared->materialization_status == TE4_RENDERER_BACKEND_FAILURE ||
			 shared->materialization_status == TE4_RENDERER_OUT_OF_MEMORY) ?
				shared->materialization_status : TE4_RENDERER_INVALID_STATE,
			"cannot materialize a Shader on a failed context");
	if (!shared->materialization_attempted) {
		shared->materialization_attempted = TE4_RENDERER_TRUE;
		status = te4_renderer_context_create_shader_program(
			companion->context, shared->artifact,
			te4_renderer_shader_program_artifact_debug_label(
				shared->artifact), &shared->materialized_program, error);
		shared->materialization_status = status;
		if (status != TE4_RENDERER_OK) return status;
	}
	if (te4_renderer_handle_is_null(shared->materialized_program))
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy Shader could not be materialized for this context");
	*out_handle = shared->materialized_program;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_shader_companion_select(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error)
{
	te4_renderer_handle handle;
	te4_renderer_status status;

	if (out_handle) *out_handle = te4_renderer_null_handle();
	if (!companion || !program || !out_handle)
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"Shader companion, program, and selection output are required");
	status = te4_renderer_legacy_shader_program_materialize(companion,
		program, &handle, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_legacy_shader_companion_clear_selection(companion);
		return status;
	}
	status = te4_renderer_legacy_shader_program_retain(program);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_context_record_failure(companion->context, status);
	te4_renderer_legacy_shader_companion_clear_selection(companion);
	companion->selected = program;
	*out_handle = handle;
	return TE4_RENDERER_OK;
}

static te4_renderer_status
te4_renderer_legacy_shader_companion_begin_draw_scope_internal(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_bool apply_reset_layer,
	const te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	te4_renderer_legacy_shader_draw_scope **out_scope,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error)
{
	te4_renderer_legacy_shader_draw_scope *scope = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_handle handle;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (out_scope) *out_scope = NULL;
	if (out_handle) *out_handle = te4_renderer_null_handle();
	if (!companion || !program || !program->instance || !out_scope ||
		!out_handle || (override_count != 0 && !overrides))
		return te4_renderer_legacy_shader_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"Shader companion, program, scope, and handle are required");
	if (companion->scope_freelist) {
		scope = companion->scope_freelist;
		companion->scope_freelist = scope->previous;
		memset(scope, 0, sizeof(*scope));
	} else {
		if (companion->allocation_fault == TE4_SHADER_FAULT_SCOPE)
			companion->allocation_fault = TE4_SHADER_FAULT_NONE;
		else
			scope = (te4_renderer_legacy_shader_draw_scope *)calloc(1,
				sizeof(*scope));
		if (!scope)
			return te4_renderer_context_record_failure(companion->context,
				te4_renderer_legacy_shader_error(error, TE4_RENDERER_OUT_OF_MEMORY,
					"unable to allocate legacy Shader draw scope"));
	}
	status = te4_renderer_legacy_shader_program_materialize(companion,
		program, &handle, error);
	if (status != TE4_RENDERER_OK) goto cleanup;
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = program->instance;
	payload_desc.apply_reset_layer = apply_reset_layer;
	payload_desc.overrides = overrides;
	payload_desc.override_count = override_count;
	if (companion->allocation_fault == TE4_SHADER_FAULT_PAYLOAD) {
		companion->allocation_fault = TE4_SHADER_FAULT_NONE;
		status = TE4_RENDERER_OUT_OF_MEMORY;
		goto cleanup;
	}
	status = te4_renderer_shader_draw_payload_create(&payload_desc,
		&scope->payload);
	if (status != TE4_RENDERER_OK) goto cleanup;
	status = te4_renderer_legacy_shader_program_retain(program);
	if (status != TE4_RENDERER_OK) goto cleanup;
	scope->owner = companion;
	scope->program = program;
	scope->materialized_program = handle;
	scope->previous = companion->draw_scope;
	companion->draw_scope = scope;
	*out_scope = scope;
	*out_handle = handle;
	return TE4_RENDERER_OK;

cleanup:
	te4_renderer_shader_draw_payload_release(scope->payload);
	scope->payload = NULL;
	scope->program = NULL;
	scope->owner = NULL;
	scope->previous = companion->scope_freelist;
	companion->scope_freelist = scope;
	return te4_renderer_context_record_failure(companion->context, status);
}

te4_renderer_status te4_renderer_legacy_shader_companion_begin_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	const te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	te4_renderer_legacy_shader_draw_scope **out_scope,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_shader_companion_begin_draw_scope_internal(
		companion, program, TE4_RENDERER_TRUE, overrides, override_count,
		out_scope, out_handle, error);
}

te4_renderer_status
te4_renderer_legacy_shader_companion_begin_current_only_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_program *program,
	te4_renderer_legacy_shader_draw_scope **out_scope,
	te4_renderer_handle *out_handle,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_shader_companion_begin_draw_scope_internal(
		companion, program, TE4_RENDERER_FALSE, NULL, 0, out_scope,
		out_handle, error);
}

te4_renderer_status te4_renderer_legacy_shader_companion_end_draw_scope(
	te4_renderer_legacy_shader_companion *companion,
	te4_renderer_legacy_shader_draw_scope *scope)
{
	if (!companion || !scope || scope->owner != companion)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (companion->draw_scope != scope)
		return TE4_RENDERER_INVALID_STATE;
	companion->draw_scope = scope->previous;
	scope->owner = NULL;
	scope->previous = NULL;
	te4_renderer_shader_draw_payload_release(scope->payload);
	te4_renderer_legacy_shader_program_release(scope->program);
	scope->payload = NULL;
	scope->program = NULL;
	scope->previous = companion->scope_freelist;
	companion->scope_freelist = scope;
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_legacy_shader_companion_has_draw_scope(
	const te4_renderer_legacy_shader_companion *companion)
{
	return companion && companion->draw_scope ? TE4_RENDERER_TRUE :
		TE4_RENDERER_FALSE;
}

te4_renderer_status te4_renderer_legacy_shader_companion_snapshot_selected(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	te4_renderer_bool apply_reset_layer,
	const te4_renderer_shader_draw_override *overrides,
	size_t override_count,
	te4_renderer_shader_draw_payload **out_payload)
{
	const te4_renderer_legacy_shader_program *selected;
	te4_renderer_shader_draw_payload_desc desc;

	if (out_payload) *out_payload = NULL;
	if (!companion || !out_payload ||
		te4_renderer_handle_is_null(expected_program) ||
		(apply_reset_layer != TE4_RENDERER_FALSE &&
			apply_reset_layer != TE4_RENDERER_TRUE) ||
		(override_count != 0 && !overrides))
		return TE4_RENDERER_INVALID_ARGUMENT;
	selected = companion->selected;
	if (!selected || !selected->shared || !selected->instance ||
		selected->shared->bound_companion != companion ||
		!te4_renderer_handle_equal(
			selected->shared->materialized_program, expected_program))
		return TE4_RENDERER_UNSUPPORTED;
	memset(&desc, 0, sizeof(desc));
	desc.instance = selected->instance;
	desc.apply_reset_layer = apply_reset_layer;
	desc.overrides = overrides;
	desc.override_count = override_count;
	return te4_renderer_context_record_failure(companion->context,
		te4_renderer_shader_draw_payload_create(&desc, out_payload));
}

te4_renderer_status te4_renderer_legacy_shader_companion_snapshot_active(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	te4_renderer_shader_draw_payload **out_payload)
{
	const te4_renderer_legacy_shader_draw_scope *scope;
	te4_renderer_status status;

	if (out_payload) *out_payload = NULL;
	if (!companion || !out_payload ||
		te4_renderer_handle_is_null(expected_program))
		return TE4_RENDERER_INVALID_ARGUMENT;
	scope = companion->draw_scope;
	if (!scope)
		return te4_renderer_legacy_shader_companion_snapshot_selected(
			companion, expected_program, TE4_RENDERER_FALSE, NULL, 0,
			out_payload);
	if (!scope->payload || !te4_renderer_handle_equal(
		scope->materialized_program, expected_program))
		return TE4_RENDERER_UNSUPPORTED;
	status = te4_renderer_shader_draw_payload_retain(scope->payload);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_context_record_failure(companion->context, status);
	*out_payload = scope->payload;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool
te4_renderer_legacy_shader_artifact_uses_legacy_fragcoord(
	const te4_renderer_shader_program_artifact *artifact)
{
	const te4_renderer_shader_normalized_program *normalized;
	size_t count;
	size_t index;

	if (!artifact) return TE4_RENDERER_FALSE;
	normalized = te4_renderer_shader_program_artifact_normalized_program(
		artifact);
	if (!normalized) return TE4_RENDERER_FALSE;
	count = te4_renderer_shader_normalized_program_builtin_target_count(
		normalized);
	for (index = 0; index < count; ++index) {
		const te4_renderer_shader_builtin_target_info *builtin =
			te4_renderer_shader_normalized_program_builtin_target_at(
				normalized, index);

		if (builtin && builtin->kind ==
				TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT &&
			builtin->stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

te4_renderer_bool te4_renderer_legacy_shader_companion_payload_matches(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program,
	const te4_renderer_shader_draw_payload *payload)
{
	const te4_renderer_legacy_shader_shared_program *shared;

	if (!companion || te4_renderer_handle_is_null(expected_program) ||
		!payload)
		return TE4_RENDERER_FALSE;
	for (shared = companion->bound_programs; shared;
		shared = shared->next_bound) {
		if (!te4_renderer_handle_equal(shared->materialized_program,
			expected_program))
			continue;
		return shared->artifact &&
			te4_renderer_shader_draw_payload_program_identity(payload) ==
				te4_renderer_shader_program_artifact_identity(
					shared->artifact) &&
			te4_renderer_shader_draw_payload_value_count(payload) ==
				te4_renderer_shader_program_artifact_symbol_count(
					shared->artifact);
	}
	return TE4_RENDERER_FALSE;
}

te4_renderer_bool
te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
	const te4_renderer_legacy_shader_companion *companion,
	te4_renderer_handle expected_program)
{
	const te4_renderer_legacy_shader_shared_program *shared;

	if (!companion || te4_renderer_handle_is_null(expected_program))
		return TE4_RENDERER_FALSE;
	for (shared = companion->bound_programs; shared;
		shared = shared->next_bound) {
		if (!te4_renderer_handle_equal(shared->materialized_program,
			expected_program))
			continue;
		return te4_renderer_legacy_shader_artifact_uses_legacy_fragcoord(
			shared->artifact);
	}
	return TE4_RENDERER_FALSE;
}

static const te4_renderer_shader_symbol_info *
te4_renderer_legacy_shader_find_symbol(
	const te4_renderer_legacy_shader_program *program,
	const char *name,
	size_t *out_index)
{
	const te4_renderer_shader_program_artifact *artifact;
	size_t index;

	if (!program || !program->shared || !program->instance || !name)
		return NULL;
	artifact = program->shared->artifact;
	if (!te4_renderer_shader_program_artifact_find_symbol(artifact, name,
		&index))
		return NULL;
	if (out_index) *out_index = index;
	return te4_renderer_shader_program_artifact_symbol_at(artifact, index);
}

te4_renderer_status te4_renderer_legacy_shader_program_set_float_range(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type expected_type,
	uint32_t first_element,
	uint32_t element_count,
	const float *values,
	size_t value_count)
{
	const te4_renderer_shader_symbol_info *symbol;
	size_t symbol_index;
	size_t components;

	if (!program || !name || !values || element_count == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	symbol = te4_renderer_legacy_shader_find_symbol(program, name,
		&symbol_index);
	/* Legacy glGetUniformLocation/type errors are observable no-ops. */
	if (!symbol || symbol->type != expected_type ||
		te4_renderer_shader_value_type_is_sampler(expected_type))
		return TE4_RENDERER_OK;
	components = te4_renderer_shader_value_component_count(expected_type);
	if (components == 0 || first_element > symbol->array_length ||
		element_count > symbol->array_length - first_element ||
		element_count > SIZE_MAX / components ||
		value_count != (size_t)element_count * components)
		return TE4_RENDERER_OK;
	return te4_renderer_shader_instance_set_float_range(program->instance,
		layer, symbol_index, first_element, element_count, values,
		value_count);
}

te4_renderer_status
te4_renderer_legacy_shader_program_set_texture_unit_range(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer,
	const char *name,
	te4_renderer_shader_value_type expected_type,
	uint32_t first_element,
	uint32_t element_count,
	const uint32_t *logical_texture_units,
	size_t logical_texture_unit_count)
{
	const te4_renderer_shader_symbol_info *symbol;
	size_t symbol_index;

	if (!program || !name || !logical_texture_units || element_count == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	symbol = te4_renderer_legacy_shader_find_symbol(program, name,
		&symbol_index);
	if (!symbol || symbol->type != expected_type ||
		!te4_renderer_shader_value_type_is_sampler(expected_type))
		return TE4_RENDERER_OK;
	if (first_element > symbol->array_length ||
		element_count > symbol->array_length - first_element ||
		logical_texture_unit_count != element_count)
		return TE4_RENDERER_OK;
	return te4_renderer_shader_instance_set_texture_unit_range(
		program->instance, layer, symbol_index, first_element,
		element_count, logical_texture_units, logical_texture_unit_count);
}

te4_renderer_status te4_renderer_legacy_shader_program_clear_layer(
	te4_renderer_legacy_shader_program *program,
	te4_renderer_shader_value_layer layer)
{
	if (!program || !program->instance)
		return TE4_RENDERER_INVALID_ARGUMENT;
	return te4_renderer_shader_instance_clear_layer(program->instance,
		layer);
}

const te4_renderer_shader_program_artifact *
te4_renderer_legacy_shader_program_artifact(
	const te4_renderer_legacy_shader_program *program)
{
	return program && program->shared ? program->shared->artifact : NULL;
}
