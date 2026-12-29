#ifndef TE4_LUA_SERIAL_FORMAT_H
#define TE4_LUA_SERIAL_FORMAT_H

#include <stddef.h>

typedef enum te4_serial_format_result {
	TE4_SERIAL_FORMAT_OK = 0,
	TE4_SERIAL_FORMAT_LEGACY_FORMAT,
	TE4_SERIAL_FORMAT_INVALID_HEADER,
	TE4_SERIAL_FORMAT_UNSUPPORTED_FORMAT,
	TE4_SERIAL_FORMAT_INCOMPATIBLE_VM
} te4_serial_format_result;

const char *te4_serial_format_header(void);
size_t te4_serial_format_header_length(void);
te4_serial_format_result te4_serial_format_validate(const char *data,
	size_t length, const char **code, const char **message);

#endif
