#include "renderer/resource.h"

#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/renderer_internal.h"

typedef enum te4_renderer_resource_state {
	TE4_RENDERER_RESOURCE_SLOT_FREE = 0,
	TE4_RENDERER_RESOURCE_SLOT_LIVE,
	TE4_RENDERER_RESOURCE_SLOT_RETIRED
} te4_renderer_resource_state;

typedef struct te4_renderer_resource_slot {
	uint32_t generation;
	uint32_t ref_count;
	uint32_t next_free;
	te4_renderer_resource_kind kind;
	te4_renderer_resource_state state;
	te4_renderer_bool owner_reference_live;
	uint64_t retire_after_completion;
	char *debug_label;
	void *metadata;
	size_t metadata_size;
} te4_renderer_resource_slot;

struct te4_renderer_resource_table {
	te4_renderer_resource_slot *slots;
	size_t slot_count;
	size_t slot_capacity;
	uint32_t free_head;
	size_t pending_count;
	te4_renderer_resource_retire_fn retire;
	void *user_data;
};

static char *te4_renderer_resource_copy_label(const char *label)
{
	const char *source = label && label[0] ? label : "resource";
	size_t length = strlen(source);
	char *copy = (char *)malloc(length + 1);

	if (!copy) return NULL;
	memcpy(copy, source, length + 1);
	return copy;
}

static te4_renderer_status te4_renderer_resource_reserve(
	te4_renderer_resource_table *table,
	size_t required)
{
	te4_renderer_resource_slot *slots;
	size_t capacity;

	if (required <= table->slot_capacity) return TE4_RENDERER_OK;
	capacity = table->slot_capacity ? table->slot_capacity : 16;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > UINT32_MAX || capacity > SIZE_MAX / sizeof(*slots))
		return TE4_RENDERER_OUT_OF_MEMORY;
	slots = (te4_renderer_resource_slot *)realloc(table->slots,
		capacity * sizeof(*slots));
	if (!slots) return TE4_RENDERER_OUT_OF_MEMORY;
	table->slots = slots;
	table->slot_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_resource_slot *te4_renderer_resource_find_live(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	uint32_t slot_index;
	te4_renderer_resource_slot *slot;

	if (!table || te4_renderer_handle_is_null(handle)) return NULL;
	slot_index = te4_renderer_handle_slot(handle);
	if (slot_index == UINT32_MAX || slot_index >= table->slot_count)
		return NULL;
	slot = &table->slots[slot_index];
	if (slot->state != TE4_RENDERER_RESOURCE_SLOT_LIVE ||
		slot->generation != te4_renderer_handle_generation(handle))
		return NULL;
	return slot;
}

static void te4_renderer_resource_retire_slot(
	te4_renderer_resource_table *table,
	uint32_t slot_index)
{
	te4_renderer_resource_slot *slot = &table->slots[slot_index];
	te4_renderer_handle handle = te4_renderer_handle_from_parts(slot_index,
		slot->generation);

	if (table->retire)
		table->retire(handle, slot->kind, slot->debug_label,
			table->user_data);
	free(slot->debug_label);
	free(slot->metadata);
	slot->debug_label = NULL;
	slot->metadata = NULL;
	slot->metadata_size = 0;
	slot->ref_count = 0;
	slot->kind = 0;
	slot->state = TE4_RENDERER_RESOURCE_SLOT_FREE;
	slot->owner_reference_live = TE4_RENDERER_FALSE;
	slot->retire_after_completion = 0;
	++slot->generation;
	if (slot->generation == 0) slot->generation = 1;
	slot->next_free = table->free_head;
	table->free_head = slot_index;
}

te4_renderer_status te4_renderer_resource_table_create(
	te4_renderer_resource_retire_fn retire,
	void *user_data,
	te4_renderer_resource_table **out_table)
{
	te4_renderer_resource_table *table;

	if (!out_table) return TE4_RENDERER_INVALID_ARGUMENT;
	*out_table = NULL;
	table = (te4_renderer_resource_table *)calloc(1, sizeof(*table));
	if (!table) return TE4_RENDERER_OUT_OF_MEMORY;
	table->free_head = UINT32_MAX;
	table->retire = retire;
	table->user_data = user_data;
	*out_table = table;
	return TE4_RENDERER_OK;
}

void te4_renderer_resource_table_destroy(
	te4_renderer_resource_table *table)
{
	size_t index;

	if (!table) return;
	/*
	 * Context shutdown is forced, but dependency order still matters.  The
	 * command streams have already released their references before this
	 * function is called.  Retire the two resource kinds that own other
	 * table resources first so their callbacks can release those strong
	 * references while the dependencies are still live.
	 */
	for (index = 0; index < table->slot_count; ++index) {
		te4_renderer_resource_slot *slot = &table->slots[index];
		if (slot->state != TE4_RENDERER_RESOURCE_SLOT_FREE &&
			slot->kind == TE4_RENDERER_RESOURCE_PIPELINE)
			te4_renderer_resource_retire_slot(table, (uint32_t)index);
	}
	for (index = 0; index < table->slot_count; ++index) {
		te4_renderer_resource_slot *slot = &table->slots[index];
		if (slot->state != TE4_RENDERER_RESOURCE_SLOT_FREE &&
			slot->kind == TE4_RENDERER_RESOURCE_RENDER_TARGET)
			te4_renderer_resource_retire_slot(table, (uint32_t)index);
	}
	for (index = 0; index < table->slot_count; ++index) {
		te4_renderer_resource_slot *slot = &table->slots[index];
		if (slot->state == TE4_RENDERER_RESOURCE_SLOT_FREE) continue;
		te4_renderer_resource_retire_slot(table, (uint32_t)index);
	}
	free(table->slots);
	free(table);
}

te4_renderer_status te4_renderer_resource_create(
	te4_renderer_resource_table *table,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	te4_renderer_handle *out_handle)
{
	return te4_renderer_resource_create_with_metadata(table, kind,
		debug_label, NULL, 0, out_handle);
}

te4_renderer_status te4_renderer_resource_create_with_metadata(
	te4_renderer_resource_table *table,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	const void *metadata,
	size_t metadata_size,
	te4_renderer_handle *out_handle)
{
	te4_renderer_resource_slot *slot;
	uint32_t slot_index;
	char *label;
	void *metadata_copy = NULL;
	te4_renderer_status status;

	if (out_handle) *out_handle = te4_renderer_null_handle();
	if (!table || !out_handle || kind < TE4_RENDERER_RESOURCE_TEXTURE ||
		kind > TE4_RENDERER_RESOURCE_RENDER_TARGET ||
		(metadata_size != 0 && !metadata))
		return TE4_RENDERER_INVALID_ARGUMENT;
	label = te4_renderer_resource_copy_label(debug_label);
	if (!label) return TE4_RENDERER_OUT_OF_MEMORY;
	if (metadata_size != 0) {
		metadata_copy = malloc(metadata_size);
		if (!metadata_copy) {
			free(label);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		memcpy(metadata_copy, metadata, metadata_size);
	}

	if (table->free_head != UINT32_MAX) {
		slot_index = table->free_head;
		slot = &table->slots[slot_index];
		table->free_head = slot->next_free;
	} else {
		if (table->slot_count >= UINT32_MAX) {
			free(label);
			free(metadata_copy);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		status = te4_renderer_resource_reserve(table,
			table->slot_count + 1);
		if (status != TE4_RENDERER_OK) {
			free(label);
			free(metadata_copy);
			return status;
		}
		slot_index = (uint32_t)table->slot_count++;
		slot = &table->slots[slot_index];
		memset(slot, 0, sizeof(*slot));
		slot->generation = 1;
	}

	slot->ref_count = 1;
	slot->kind = kind;
	slot->state = TE4_RENDERER_RESOURCE_SLOT_LIVE;
	slot->owner_reference_live = TE4_RENDERER_TRUE;
	slot->retire_after_completion = 0;
	slot->debug_label = label;
	slot->metadata = metadata_copy;
	slot->metadata_size = metadata_size;
	slot->next_free = UINT32_MAX;
	*out_handle = te4_renderer_handle_from_parts(slot_index,
		slot->generation);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_resource_cancel_create(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);
	uint32_t slot_index;

	if (!slot || slot->ref_count != 1) return TE4_RENDERER_INVALID_HANDLE;
	slot_index = te4_renderer_handle_slot(handle);
	free(slot->debug_label);
	free(slot->metadata);
	slot->debug_label = NULL;
	slot->metadata = NULL;
	slot->metadata_size = 0;
	slot->ref_count = 0;
	slot->kind = 0;
	slot->state = TE4_RENDERER_RESOURCE_SLOT_FREE;
	slot->owner_reference_live = TE4_RENDERER_FALSE;
	slot->retire_after_completion = 0;
	++slot->generation;
	if (slot->generation == 0) slot->generation = 1;
	slot->next_free = table->free_head;
	table->free_head = slot_index;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_resource_retain(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);

	if (!slot) return TE4_RENDERER_INVALID_HANDLE;
	if (slot->ref_count == UINT32_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	++slot->ref_count;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_resource_release(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	uint64_t retire_after_completion)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);

	if (!slot) return TE4_RENDERER_INVALID_HANDLE;
	if (--slot->ref_count != 0) return TE4_RENDERER_OK;
	slot->state = TE4_RENDERER_RESOURCE_SLOT_RETIRED;
	slot->retire_after_completion = retire_after_completion;
	++table->pending_count;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_resource_release_owner(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	uint64_t retire_after_completion)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);

	if (!slot || !slot->owner_reference_live)
		return TE4_RENDERER_INVALID_HANDLE;
	slot->owner_reference_live = TE4_RENDERER_FALSE;
	return te4_renderer_resource_release(table, handle,
		retire_after_completion);
}

size_t te4_renderer_resource_collect(
	te4_renderer_resource_table *table,
	uint64_t completed_serial)
{
	size_t collected = 0;
	size_t index;

	if (!table) return 0;
	for (index = 0; index < table->slot_count; ++index) {
		te4_renderer_resource_slot *slot = &table->slots[index];
		if (slot->state != TE4_RENDERER_RESOURCE_SLOT_RETIRED ||
			slot->retire_after_completion > completed_serial)
			continue;
		te4_renderer_resource_retire_slot(table, (uint32_t)index);
		--table->pending_count;
		++collected;
	}
	return collected;
}

size_t te4_renderer_resource_pending_count(
	const te4_renderer_resource_table *table)
{
	return table ? table->pending_count : 0;
}

te4_renderer_bool te4_renderer_resource_is_live(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	return te4_renderer_resource_find_live(table, handle) != NULL;
}

te4_renderer_resource_kind te4_renderer_resource_kind_of(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);
	/* A released producer handle is no longer valid for new public work. */
	return slot && slot->owner_reference_live ? slot->kind : 0;
}

uint32_t te4_renderer_resource_ref_count(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);
	return slot ? slot->ref_count : 0;
}

const char *te4_renderer_resource_debug_label(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);
	return slot ? slot->debug_label : NULL;
}

const void *te4_renderer_resource_metadata(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	size_t *out_size)
{
	te4_renderer_resource_slot *slot =
		te4_renderer_resource_find_live(table, handle);
	if (out_size) *out_size = slot ? slot->metadata_size : 0;
	return slot ? slot->metadata : NULL;
}
