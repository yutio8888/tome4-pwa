#include "lua_serial_format.h"

#include <string.h>

#define TE4_STRINGIFY_INNER(value) #value
#define TE4_STRINGIFY(value) TE4_STRINGIFY_INNER(value)

#ifdef TE4_USE_LUAJIT
#ifndef TE4_LUAJIT_UPSTREAM_COMMIT
#error TE4_LUAJIT_UPSTREAM_COMMIT must identify the staged LuaJIT source
#endif
#ifndef TE4_LUAJIT_UPSTREAM_SHORT
#error TE4_LUAJIT_UPSTREAM_SHORT must identify the staged LuaJIT source
#endif
#define TE4_SERIAL_VM "luajit-2.1"
#define TE4_SERIAL_GC64 "1"
#define TE4_SERIAL_UPSTREAM TE4_STRINGIFY(TE4_LUAJIT_UPSTREAM_SHORT)
#else
#define TE4_SERIAL_VM "lua-5.1"
#define TE4_SERIAL_GC64 "0"
#define TE4_SERIAL_UPSTREAM "none"
#endif

static const char te4_serial_header[] =
	"--TE4SER:2;vm=" TE4_SERIAL_VM ";gc64=" TE4_SERIAL_GC64
	";upstream=" TE4_SERIAL_UPSTREAM "\n";

static te4_serial_format_result te4_serial_result(
	te4_serial_format_result result, const char **code, const char **message,
	const char *result_code, const char *result_message)
{
	if (code) *code = result_code;
	if (message) *message = result_message;
	return result;
}

static int te4_has_prefix(const char *cursor, const char *last,
	const char *prefix)
{
	size_t length = strlen(prefix);
	return (size_t)(last - cursor) >= length &&
		memcmp(cursor, prefix, length) == 0;
}

static const char *te4_find_byte(const char *cursor, const char *last,
	char wanted)
{
	while (cursor < last) {
		if (*cursor == wanted) return cursor;
		++cursor;
	}
	return NULL;
}

const char *te4_serial_format_header(void)
{
	return te4_serial_header;
}

size_t te4_serial_format_header_length(void)
{
	return sizeof(te4_serial_header) - 1;
}

te4_serial_format_result te4_serial_format_validate(const char *data,
	size_t length, const char **code, const char **message)
{
	static const char marker[] = "--TE4SER:";
	const char *cursor;
	const char *line_end;
	const char *field_end;
	const char *vm_start;
	const char *gc64_start;
	const char *upstream_start;
	size_t value_length;

	if (!data || length < sizeof(marker) - 1 ||
		memcmp(data, marker, sizeof(marker) - 1) != 0) {
		if (data && length >= 8 && memcmp(data, "--TE4SER", 8) == 0)
			return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
				message, "invalid_header", "malformed TE4SER header");
			return te4_serial_result(TE4_SERIAL_FORMAT_LEGACY_FORMAT, code,
				message, "legacy_format",
				"legacy serialized data is not supported");
	}

	line_end = te4_find_byte(data, data + length, '\n');
	if (!line_end)
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "truncated TE4SER header");
	cursor = data + sizeof(marker) - 1;
	if (!te4_has_prefix(cursor, line_end, "2;"))
		return te4_serial_result(TE4_SERIAL_FORMAT_UNSUPPORTED_FORMAT, code,
			message, "unsupported_format", "unsupported TE4SER format version");
	cursor += 2;

	if (!te4_has_prefix(cursor, line_end, "vm="))
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER vm field is missing");
	vm_start = cursor + 3;
	field_end = te4_find_byte(vm_start, line_end, ';');
	if (!field_end)
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER vm field is truncated");
	value_length = (size_t)(field_end - vm_start);
	if (value_length != sizeof(TE4_SERIAL_VM) - 1 ||
		memcmp(vm_start, TE4_SERIAL_VM, value_length) != 0)
		return te4_serial_result(TE4_SERIAL_FORMAT_INCOMPATIBLE_VM, code,
			message, "incompatible_vm", "serialized data was written by a different Lua VM");
	cursor = field_end + 1;

	if (!te4_has_prefix(cursor, line_end, "gc64="))
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER gc64 field is missing");
	gc64_start = cursor + 5;
	field_end = te4_find_byte(gc64_start, line_end, ';');
	if (!field_end)
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER gc64 field is truncated");
	value_length = (size_t)(field_end - gc64_start);
	if (value_length != sizeof(TE4_SERIAL_GC64) - 1 ||
		memcmp(gc64_start, TE4_SERIAL_GC64, value_length) != 0)
		return te4_serial_result(TE4_SERIAL_FORMAT_INCOMPATIBLE_VM, code,
			message, "incompatible_vm", "serialized data has an incompatible GC64 mode");
	cursor = field_end + 1;

	if (!te4_has_prefix(cursor, line_end, "upstream="))
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER upstream field is missing");
	upstream_start = cursor + 9;
	if (upstream_start == line_end || te4_find_byte(upstream_start, line_end, ';'))
		return te4_serial_result(TE4_SERIAL_FORMAT_INVALID_HEADER, code,
			message, "invalid_header", "TE4SER upstream field is invalid");

	return te4_serial_result(TE4_SERIAL_FORMAT_OK, code, message,
		"ok", "compatible TE4SER data");
}
