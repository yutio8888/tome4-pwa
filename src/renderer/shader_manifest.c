#include "renderer/shader_manifest.h"

#include <ctype.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct te4_renderer_shader_manifest_stage_record {
	te4_renderer_bool present;
	char *source_name;
	char *source;
	size_t source_size;
	uint8_t *active_bytes;
} te4_renderer_shader_manifest_stage_record;

typedef struct te4_renderer_shader_manifest_uniform_record {
	te4_renderer_shader_manifest_uniform_info info;
	te4_renderer_shader_source_location locations[2];
	te4_renderer_bool has_location[2];
	te4_renderer_shader_manifest_uniform_target_info targets[2];
	te4_renderer_bool has_target[2];
} te4_renderer_shader_manifest_uniform_record;

typedef struct te4_renderer_shader_manifest_define_record {
	te4_renderer_shader_manifest_define_info info;
} te4_renderer_shader_manifest_define_record;

struct te4_renderer_shader_manifest {
	uint32_t ref_count;
	uint32_t version;
	uint32_t target_abi_version;
	te4_renderer_shader_profile profile;
	uint64_t abi_hash;
	uint64_t preprocessor_hash;
	te4_renderer_shader_manifest_stage_record stages[2];
	te4_renderer_shader_manifest_define_record *defines;
	size_t define_count;
	te4_renderer_shader_manifest_uniform_record *uniforms;
	size_t uniform_count;
	size_t uniform_capacity;
	uint32_t uniform_element_count;
	te4_renderer_shader_manifest_uniform_block_info uniform_blocks[2];
};

typedef struct te4_renderer_shader_macro {
	const char *name;
	size_t name_length;
	const char *replacement;
	size_t replacement_length;
	te4_renderer_bool function_like;
	te4_renderer_bool evaluating;
} te4_renderer_shader_macro;

typedef struct te4_renderer_shader_macro_environment {
	te4_renderer_shader_macro macros[TE4_RENDERER_SHADER_MANIFEST_MAX_MACROS];
	size_t count;
} te4_renderer_shader_macro_environment;

typedef struct te4_renderer_shader_conditional {
	te4_renderer_bool parent_active;
	te4_renderer_bool branch_taken;
	te4_renderer_bool active;
	te4_renderer_bool saw_else;
} te4_renderer_shader_conditional;

typedef enum te4_renderer_shader_token_kind {
	TE4_RENDERER_SHADER_TOKEN_EOF = 0,
	TE4_RENDERER_SHADER_TOKEN_IDENTIFIER,
	TE4_RENDERER_SHADER_TOKEN_INTEGER,
	TE4_RENDERER_SHADER_TOKEN_PUNCTUATION
} te4_renderer_shader_token_kind;

typedef struct te4_renderer_shader_token {
	te4_renderer_shader_token_kind kind;
	const char *bytes;
	size_t length;
	char punctuation;
	te4_renderer_shader_source_location location;
} te4_renderer_shader_token;

typedef struct te4_renderer_shader_lexer {
	const char *source;
	size_t source_size;
	size_t offset;
	uint32_t line;
	uint32_t column;
	te4_renderer_bool line_prefix_is_whitespace;
	te4_renderer_bool active;
	te4_renderer_shader_conditional conditionals[
		TE4_RENDERER_SHADER_MANIFEST_MAX_CONDITIONAL_DEPTH];
	size_t conditional_count;
	te4_renderer_shader_macro_environment *macros;
	te4_renderer_shader_stage stage;
	uint8_t *active_bytes;
	te4_renderer_shader_manifest_diagnostic *diagnostic;
} te4_renderer_shader_lexer;

static void te4_renderer_shader_lexer_mark_active(
	te4_renderer_shader_lexer *lexer,
	size_t start,
	size_t end)
{
	if (!lexer || !lexer->active_bytes || !lexer->active ||
		start >= lexer->source_size)
		return;
	if (end > lexer->source_size) end = lexer->source_size;
	if (end > start)
		memset(lexer->active_bytes + start, 1, end - start);
}

static size_t te4_renderer_shader_manifest_stage_index(
	te4_renderer_shader_stage stage)
{
	return stage == TE4_RENDERER_SHADER_STAGE_VERTEX ? 0u : 1u;
}

static void te4_renderer_shader_manifest_clear_diagnostic(
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	if (diagnostic) memset(diagnostic, 0, sizeof(*diagnostic));
}

static void te4_renderer_shader_manifest_set_diagnostic(
	te4_renderer_shader_manifest_diagnostic *diagnostic,
	te4_renderer_shader_manifest_diagnostic_code code,
	te4_renderer_shader_source_location location,
	const char *message)
{
	if (!diagnostic || diagnostic->code !=
		TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_NONE)
		return;
	diagnostic->code = code;
	diagnostic->location = location;
	if (message)
		snprintf(diagnostic->message, sizeof(diagnostic->message), "%s",
			message);
}

static void te4_renderer_shader_manifest_set_diagnostic_source(
	te4_renderer_shader_manifest_diagnostic *diagnostic,
	const char *source_name)
{
	if (!diagnostic) return;
	snprintf(diagnostic->source_name, sizeof(diagnostic->source_name), "%s",
		source_name && source_name[0] ? source_name : "shader-source");
}

static char *te4_renderer_shader_manifest_copy_source_name(
	const char *source_name)
{
	const char *value = source_name && source_name[0] ?
		source_name : "shader-stage";
	size_t length = strlen(value);
	char *copy;

	if (length == SIZE_MAX) return NULL;
	copy = (char *)malloc(length + 1u);
	if (!copy) return NULL;
	memcpy(copy, value, length + 1u);
	return copy;
}

static te4_renderer_shader_source_location
te4_renderer_shader_lexer_location(const te4_renderer_shader_lexer *lexer)
{
	te4_renderer_shader_source_location location;

	memset(&location, 0, sizeof(location));
	if (!lexer) return location;
	location.stage = lexer->stage;
	location.line = lexer->line;
	location.column = lexer->column;
	location.byte_offset = lexer->offset;
	return location;
}

/* CRLF is one logical line. Callers only advance at token/trivia boundaries,
 * so consuming both bytes here cannot split a token. */
static void te4_renderer_shader_lexer_advance(
	te4_renderer_shader_lexer *lexer)
{
	char byte;

	if (!lexer || lexer->offset >= lexer->source_size) return;
	byte = lexer->source[lexer->offset++];
	if (byte == '\r') {
		if (lexer->offset < lexer->source_size &&
			lexer->source[lexer->offset] == '\n')
			++lexer->offset;
		++lexer->line;
		lexer->column = 1;
		lexer->line_prefix_is_whitespace = TE4_RENDERER_TRUE;
	} else if (byte == '\n') {
		++lexer->line;
		lexer->column = 1;
		lexer->line_prefix_is_whitespace = TE4_RENDERER_TRUE;
	} else {
		++lexer->column;
		if (byte != ' ' && byte != '\t' && byte != '\v' && byte != '\f')
			lexer->line_prefix_is_whitespace = TE4_RENDERER_FALSE;
	}
}

static te4_renderer_bool te4_renderer_shader_token_equals(
	const te4_renderer_shader_token *token,
	const char *word)
{
	size_t length;

	if (!token || token->kind != TE4_RENDERER_SHADER_TOKEN_IDENTIFIER ||
		!word)
		return TE4_RENDERER_FALSE;
	length = strlen(word);
	return token->length == length &&
		memcmp(token->bytes, word, length) == 0;
}

static te4_renderer_bool te4_renderer_shader_word_equals(
	const char *bytes,
	size_t length,
	const char *word)
{
	size_t word_length = word ? strlen(word) : 0;
	return bytes && word && length == word_length &&
		memcmp(bytes, word, length) == 0;
}

static te4_renderer_shader_macro *te4_renderer_shader_macro_find(
	te4_renderer_shader_macro_environment *environment,
	const char *name,
	size_t name_length)
{
	size_t index;

	if (!environment || !name) return NULL;
	for (index = 0; index < environment->count; ++index) {
		te4_renderer_shader_macro *macro = &environment->macros[index];
		if (macro->name_length == name_length &&
			memcmp(macro->name, name, name_length) == 0)
			return macro;
	}
	return NULL;
}

static te4_renderer_bool te4_renderer_shader_macro_name_is_declaration_token(
	const char *name,
	size_t name_length)
{
	static const char *const declaration_tokens[] = {
		"uniform", "lowp", "mediump", "highp", "float", "vec2",
		"vec3", "vec4", "mat3", "mat4", "sampler2D", "sampler3D"
	};
	size_t index;

	for (index = 0;
		index < sizeof(declaration_tokens) / sizeof(declaration_tokens[0]);
		++index) {
		if (te4_renderer_shader_word_equals(name, name_length,
			declaration_tokens[index]))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_bool te4_renderer_shader_macro_name_is_reserved(
	const char *name,
	size_t name_length)
{
	size_t index;

	if (!name) return TE4_RENDERER_FALSE;
	if (te4_renderer_shader_word_equals(name, name_length, "defined"))
		return TE4_RENDERER_TRUE;
	if (name_length >= 3u && memcmp(name, "GL_", 3u) == 0)
		return TE4_RENDERER_TRUE;
	for (index = 1; index < name_length; ++index) {
		if (name[index - 1u] == '_' && name[index] == '_')
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

/* legacy-glsl-v1 deliberately models desktop compatibility preprocessing,
 * where GL_ES is absent. Other implementation-provided macros depend on the
 * compiler/profile/source line and require R12c's normalized preprocessing. */
static te4_renderer_bool
te4_renderer_shader_macro_reference_requires_normalizer(
	const char *name,
	size_t name_length)
{
	if (!te4_renderer_shader_macro_name_is_reserved(name, name_length))
		return TE4_RENDERER_FALSE;
	return !te4_renderer_shader_word_equals(name, name_length, "GL_ES");
}

static te4_renderer_status te4_renderer_shader_macro_set(
	te4_renderer_shader_macro_environment *environment,
	const char *name,
	size_t name_length,
	const char *replacement,
	size_t replacement_length,
	te4_renderer_bool function_like,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_shader_macro *macro;

	if (!environment || !name || name_length == 0 || !replacement)
		return TE4_RENDERER_INVALID_ARGUMENT;
	macro = te4_renderer_shader_macro_find(environment, name, name_length);
	if (macro) {
		if (macro->function_like == function_like &&
			macro->replacement_length == replacement_length &&
			memcmp(macro->replacement, replacement, replacement_length) == 0)
			return TE4_RENDERER_OK;
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location,
			"incompatible macro redefinition requires native preprocessing");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (environment->count >= TE4_RENDERER_SHADER_MANIFEST_MAX_MACROS) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
			location, "shader defines too many preprocessing macros");
		return TE4_RENDERER_UNSUPPORTED;
	}
	macro = &environment->macros[environment->count++];
	memset(macro, 0, sizeof(*macro));
	macro->name = name;
	macro->name_length = name_length;
	macro->replacement = replacement;
	macro->replacement_length = replacement_length;
	macro->function_like = function_like;
	macro->evaluating = TE4_RENDERER_FALSE;
	return TE4_RENDERER_OK;
}

static void te4_renderer_shader_macro_remove(
	te4_renderer_shader_macro_environment *environment,
	const char *name,
	size_t name_length)
{
	size_t index;

	if (!environment || !name) return;
	for (index = 0; index < environment->count; ++index) {
		te4_renderer_shader_macro *macro = &environment->macros[index];
		if (macro->name_length != name_length ||
			memcmp(macro->name, name, name_length) != 0)
			continue;
		if (index + 1u < environment->count)
			memmove(macro, macro + 1u,
				(environment->count - index - 1u) * sizeof(*macro));
		--environment->count;
		return;
	}
}

typedef enum te4_renderer_shader_expression_token_kind {
	TE4_RENDERER_SHADER_EXPRESSION_EOF = 0,
	TE4_RENDERER_SHADER_EXPRESSION_NUMBER,
	TE4_RENDERER_SHADER_EXPRESSION_IDENTIFIER,
	TE4_RENDERER_SHADER_EXPRESSION_LEFT_PAREN,
	TE4_RENDERER_SHADER_EXPRESSION_RIGHT_PAREN,
	TE4_RENDERER_SHADER_EXPRESSION_PLUS,
	TE4_RENDERER_SHADER_EXPRESSION_MINUS,
	TE4_RENDERER_SHADER_EXPRESSION_NOT,
	TE4_RENDERER_SHADER_EXPRESSION_COMPLEMENT,
	TE4_RENDERER_SHADER_EXPRESSION_MULTIPLY,
	TE4_RENDERER_SHADER_EXPRESSION_DIVIDE,
	TE4_RENDERER_SHADER_EXPRESSION_REMAINDER,
	TE4_RENDERER_SHADER_EXPRESSION_SHIFT_LEFT,
	TE4_RENDERER_SHADER_EXPRESSION_SHIFT_RIGHT,
	TE4_RENDERER_SHADER_EXPRESSION_LESS,
	TE4_RENDERER_SHADER_EXPRESSION_LESS_EQUAL,
	TE4_RENDERER_SHADER_EXPRESSION_GREATER,
	TE4_RENDERER_SHADER_EXPRESSION_GREATER_EQUAL,
	TE4_RENDERER_SHADER_EXPRESSION_EQUAL,
	TE4_RENDERER_SHADER_EXPRESSION_NOT_EQUAL,
	TE4_RENDERER_SHADER_EXPRESSION_BIT_AND,
	TE4_RENDERER_SHADER_EXPRESSION_BIT_XOR,
	TE4_RENDERER_SHADER_EXPRESSION_BIT_OR,
	TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_AND,
	TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_OR
} te4_renderer_shader_expression_token_kind;

typedef struct te4_renderer_shader_expression_token {
	te4_renderer_shader_expression_token_kind kind;
	const char *bytes;
	size_t length;
	uint64_t number;
} te4_renderer_shader_expression_token;

typedef struct te4_renderer_shader_expression_parser {
	const char *bytes;
	size_t length;
	size_t offset;
	te4_renderer_shader_expression_token token;
	te4_renderer_shader_macro_environment *macros;
	te4_renderer_shader_manifest_diagnostic *diagnostic;
	te4_renderer_shader_source_location location;
	te4_renderer_shader_manifest_diagnostic_code diagnostic_code;
	te4_renderer_bool undefined_is_zero;
	te4_renderer_bool failed;
	uint32_t recursion_depth;
	uint32_t *remaining_steps;
} te4_renderer_shader_expression_parser;

static void te4_renderer_shader_expression_fail(
	te4_renderer_shader_expression_parser *parser,
	const char *message)
{
	if (!parser || parser->failed) return;
	parser->failed = TE4_RENDERER_TRUE;
	te4_renderer_shader_manifest_set_diagnostic(parser->diagnostic,
		parser->diagnostic_code, parser->location, message);
}

static void te4_renderer_shader_expression_fail_resource_limit(
	te4_renderer_shader_expression_parser *parser,
	const char *message)
{
	if (!parser || parser->failed) return;
	parser->failed = TE4_RENDERER_TRUE;
	te4_renderer_shader_manifest_set_diagnostic(parser->diagnostic,
		TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
		parser->location, message);
}

static te4_renderer_bool te4_renderer_shader_slice_line_continuation(
	const char *bytes,
	size_t length,
	size_t offset,
	size_t *out_after)
{
	size_t cursor;

	if (out_after) *out_after = offset;
	if (!bytes || offset >= length || bytes[offset] != '\\')
		return TE4_RENDERER_FALSE;
	cursor = offset + 1u;
	if (cursor >= length ||
		(bytes[cursor] != '\r' && bytes[cursor] != '\n'))
		return TE4_RENDERER_FALSE;
	if (bytes[cursor] == '\r' && cursor + 1u < length &&
		bytes[cursor + 1u] == '\n')
		++cursor;
	if (out_after) *out_after = cursor + 1u;
	return TE4_RENDERER_TRUE;
}

static void te4_renderer_shader_expression_skip_trivia(
	te4_renderer_shader_expression_parser *parser)
{
	if (!parser) return;
	for (;;) {
		size_t after = parser->offset;
		if (parser->offset >= parser->length) return;
		if (isspace((unsigned char)parser->bytes[parser->offset])) {
			++parser->offset;
			continue;
		}
		if (te4_renderer_shader_slice_line_continuation(parser->bytes,
			parser->length, parser->offset, &after)) {
			parser->offset = after;
			continue;
		}
		if (parser->offset + 1u < parser->length &&
			parser->bytes[parser->offset] == '/' &&
			parser->bytes[parser->offset + 1u] == '/') {
			parser->offset += 2u;
			while (parser->offset < parser->length &&
				parser->bytes[parser->offset] != '\r' &&
				parser->bytes[parser->offset] != '\n')
				++parser->offset;
			continue;
		}
		if (parser->offset + 1u < parser->length &&
			parser->bytes[parser->offset] == '/' &&
			parser->bytes[parser->offset + 1u] == '*') {
			parser->offset += 2u;
			while (parser->offset + 1u < parser->length &&
				!(parser->bytes[parser->offset] == '*' &&
				  parser->bytes[parser->offset + 1u] == '/'))
				++parser->offset;
			if (parser->offset + 1u >= parser->length) {
				te4_renderer_shader_expression_fail(parser,
					"unterminated comment in preprocessing expression");
				return;
			}
			parser->offset += 2u;
			continue;
		}
		return;
	}
}

static te4_renderer_bool te4_renderer_shader_expression_hex_digit(
	char byte,
	uint32_t *out_digit)
{
	uint32_t digit;

	if (byte >= '0' && byte <= '9') digit = (uint32_t)(byte - '0');
	else if (byte >= 'a' && byte <= 'f')
		digit = (uint32_t)(byte - 'a') + 10u;
	else if (byte >= 'A' && byte <= 'F')
		digit = (uint32_t)(byte - 'A') + 10u;
	else return TE4_RENDERER_FALSE;
	if (out_digit) *out_digit = digit;
	return TE4_RENDERER_TRUE;
}

static void te4_renderer_shader_expression_next(
	te4_renderer_shader_expression_parser *parser)
{
	const char *bytes;
	size_t start;
	char byte;

	if (!parser) return;
	memset(&parser->token, 0, sizeof(parser->token));
	if (!parser->remaining_steps || *parser->remaining_steps == 0) {
		te4_renderer_shader_expression_fail_resource_limit(parser,
			"preprocessing expression exceeds the evaluation step limit");
		return;
	}
	--*parser->remaining_steps;
	te4_renderer_shader_expression_skip_trivia(parser);
	if (parser->failed) return;
	if (parser->offset >= parser->length) {
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_EOF;
		return;
	}
	bytes = parser->bytes;
	start = parser->offset;
	byte = bytes[parser->offset];
	parser->token.bytes = bytes + start;
	if (isalpha((unsigned char)byte) || byte == '_') {
		++parser->offset;
		while (parser->offset < parser->length &&
			(isalnum((unsigned char)bytes[parser->offset]) ||
			 bytes[parser->offset] == '_'))
			++parser->offset;
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_IDENTIFIER;
		parser->token.length = parser->offset - start;
		return;
	}
	if (isdigit((unsigned char)byte)) {
		uint32_t base = 10;
		uint64_t value = 0;
		te4_renderer_bool has_digit = TE4_RENDERER_FALSE;

		if (byte == '0' && parser->offset + 1u < parser->length &&
			(bytes[parser->offset + 1u] == 'x' ||
			 bytes[parser->offset + 1u] == 'X')) {
			base = 16;
			parser->offset += 2u;
		} else if (byte == '0') base = 8;
		while (parser->offset < parser->length) {
			uint32_t digit;
			char digit_byte = bytes[parser->offset];
			if (base == 16) {
				if (!te4_renderer_shader_expression_hex_digit(digit_byte,
					&digit))
					break;
			} else {
				if (digit_byte < '0' || digit_byte > '9') break;
				digit = (uint32_t)(digit_byte - '0');
			}
			if (digit >= base) {
				te4_renderer_shader_expression_fail(parser,
					"digit is invalid for the integer constant base");
				return;
			}
			if (value > (UINT64_MAX - digit) / base) {
				te4_renderer_shader_expression_fail(parser,
					"integer constant is out of 64-bit range");
				return;
			}
			value = value * base + digit;
			has_digit = TE4_RENDERER_TRUE;
			++parser->offset;
		}
		if (!has_digit) {
			te4_renderer_shader_expression_fail(parser,
				"invalid integer constant");
			return;
		}
		{
			size_t suffix_start = parser->offset;
			size_t suffix_length;
			te4_renderer_bool valid_suffix = TE4_RENDERER_TRUE;
			while (parser->offset < parser->length &&
				(bytes[parser->offset] == 'u' ||
				 bytes[parser->offset] == 'U' ||
				 bytes[parser->offset] == 'l' ||
				 bytes[parser->offset] == 'L'))
				++parser->offset;
			suffix_length = parser->offset - suffix_start;
			if (suffix_length == 1u)
				valid_suffix = bytes[suffix_start] == 'l' ||
					bytes[suffix_start] == 'L';
			else if (suffix_length == 2u)
				valid_suffix =
					(bytes[suffix_start] == 'l' &&
					 bytes[suffix_start + 1u] == 'l') ||
					(bytes[suffix_start] == 'L' &&
					 bytes[suffix_start + 1u] == 'L');
			else if (suffix_length > 2u)
				valid_suffix = TE4_RENDERER_FALSE;
			if (!valid_suffix) {
				te4_renderer_shader_expression_fail(parser,
					"integer suffix is outside the deterministic signed profile");
				return;
			}
		}
		if (value > (uint64_t)INT64_MAX) {
			te4_renderer_shader_expression_fail(parser,
				"integer constant is outside the deterministic signed range");
			return;
		}
		if (parser->offset < parser->length &&
			(isalnum((unsigned char)bytes[parser->offset]) ||
			 bytes[parser->offset] == '_' ||
			 bytes[parser->offset] == '.')) {
			te4_renderer_shader_expression_fail(parser,
				"preprocessing expression requires integer constants");
			return;
		}
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_NUMBER;
		parser->token.number = value;
		parser->token.length = parser->offset - start;
		return;
	}

	if (byte == '<' || byte == '>') {
		char next = parser->offset + 1u < parser->length ?
			bytes[parser->offset + 1u] : '\0';
		if (next == byte)
			parser->token.kind = byte == '<' ?
				TE4_RENDERER_SHADER_EXPRESSION_SHIFT_LEFT :
				TE4_RENDERER_SHADER_EXPRESSION_SHIFT_RIGHT;
		else if (next == '=')
			parser->token.kind = byte == '<' ?
				TE4_RENDERER_SHADER_EXPRESSION_LESS_EQUAL :
				TE4_RENDERER_SHADER_EXPRESSION_GREATER_EQUAL;
		else parser->token.kind = byte == '<' ?
			TE4_RENDERER_SHADER_EXPRESSION_LESS :
			TE4_RENDERER_SHADER_EXPRESSION_GREATER;
		parser->offset += (next == byte || next == '=') ? 2u : 1u;
		parser->token.length = parser->offset - start;
		return;
	}
	if (byte == '&' || byte == '|') {
		te4_renderer_bool doubled = parser->offset + 1u < parser->length &&
			bytes[parser->offset + 1u] == byte;
		if (byte == '&')
			parser->token.kind = doubled ?
				TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_AND :
				TE4_RENDERER_SHADER_EXPRESSION_BIT_AND;
		else parser->token.kind = doubled ?
			TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_OR :
			TE4_RENDERER_SHADER_EXPRESSION_BIT_OR;
		parser->offset += doubled ? 2u : 1u;
		parser->token.length = parser->offset - start;
		return;
	}
	if ((byte == '=' || byte == '!') &&
		parser->offset + 1u < parser->length &&
		bytes[parser->offset + 1u] == '=') {
		parser->token.kind = byte == '=' ?
			TE4_RENDERER_SHADER_EXPRESSION_EQUAL :
			TE4_RENDERER_SHADER_EXPRESSION_NOT_EQUAL;
		parser->offset += 2u;
		parser->token.length = 2u;
		return;
	}
	++parser->offset;
	parser->token.length = 1u;
	switch (byte) {
	case '(':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_LEFT_PAREN;
		break;
	case ')':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_RIGHT_PAREN;
		break;
	case '+':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_PLUS;
		break;
	case '-':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_MINUS;
		break;
	case '!':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_NOT;
		break;
	case '~':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_COMPLEMENT;
		break;
	case '*':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_MULTIPLY;
		break;
	case '/':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_DIVIDE;
		break;
	case '%':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_REMAINDER;
		break;
	case '^':
		parser->token.kind = TE4_RENDERER_SHADER_EXPRESSION_BIT_XOR;
		break;
	default:
		te4_renderer_shader_expression_fail(parser,
			"unsupported token in preprocessing expression");
		break;
	}
}

static int64_t te4_renderer_shader_expression_signed(uint64_t value)
{
	if (value <= (uint64_t)INT64_MAX) return (int64_t)value;
	return -1 - (int64_t)(UINT64_MAX - value);
}

static te4_renderer_bool te4_renderer_shader_expression_add_checked(
	uint64_t left,
	uint64_t right,
	uint64_t *out_value)
{
	int64_t signed_left = te4_renderer_shader_expression_signed(left);
	int64_t signed_right = te4_renderer_shader_expression_signed(right);

	if ((signed_right > 0 && signed_left > INT64_MAX - signed_right) ||
		(signed_right < 0 && signed_left < INT64_MIN - signed_right))
		return TE4_RENDERER_FALSE;
	*out_value = (uint64_t)(signed_left + signed_right);
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_shader_expression_subtract_checked(
	uint64_t left,
	uint64_t right,
	uint64_t *out_value)
{
	int64_t signed_left = te4_renderer_shader_expression_signed(left);
	int64_t signed_right = te4_renderer_shader_expression_signed(right);

	if ((signed_right > 0 && signed_left < INT64_MIN + signed_right) ||
		(signed_right < 0 && signed_left > INT64_MAX + signed_right))
		return TE4_RENDERER_FALSE;
	*out_value = (uint64_t)(signed_left - signed_right);
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_shader_expression_multiply_checked(
	uint64_t left,
	uint64_t right,
	uint64_t *out_value)
{
	int64_t signed_left = te4_renderer_shader_expression_signed(left);
	int64_t signed_right = te4_renderer_shader_expression_signed(right);

	if ((signed_left > 0 && signed_right > 0 &&
		 signed_left > INT64_MAX / signed_right) ||
		(signed_left > 0 && signed_right < 0 &&
		 signed_right < INT64_MIN / signed_left) ||
		(signed_left < 0 && signed_right > 0 &&
		 signed_left < INT64_MIN / signed_right) ||
		(signed_left < 0 && signed_right < 0 &&
		 signed_right < INT64_MAX / signed_left))
		return TE4_RENDERER_FALSE;
	*out_value = (uint64_t)(signed_left * signed_right);
	return TE4_RENDERER_TRUE;
}

static uint64_t te4_renderer_shader_expression_parse_conditional(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate);

static te4_renderer_status te4_renderer_shader_expression_evaluate(
	const char *bytes,
	size_t length,
	te4_renderer_shader_macro_environment *macros,
	te4_renderer_bool undefined_is_zero,
	te4_renderer_shader_manifest_diagnostic_code diagnostic_code,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic,
	te4_renderer_bool evaluate,
	uint32_t recursion_depth,
	uint32_t *remaining_steps,
	uint64_t *out_value);

static te4_renderer_bool te4_renderer_shader_expression_identifier_equals(
	const te4_renderer_shader_expression_token *token,
	const char *word)
{
	return token &&
		token->kind == TE4_RENDERER_SHADER_EXPRESSION_IDENTIFIER &&
		te4_renderer_shader_word_equals(token->bytes, token->length, word);
}

static uint64_t te4_renderer_shader_expression_parse_primary(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t value = 0;

	if (!parser || parser->failed) return 0;
	if (parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_NUMBER) {
		value = parser->token.number;
		te4_renderer_shader_expression_next(parser);
		return value;
	}
	if (te4_renderer_shader_expression_identifier_equals(&parser->token,
		"defined")) {
		te4_renderer_bool parenthesized = TE4_RENDERER_FALSE;
		te4_renderer_bool found;

		te4_renderer_shader_expression_next(parser);
		if (parser->token.kind ==
			TE4_RENDERER_SHADER_EXPRESSION_LEFT_PAREN) {
			parenthesized = TE4_RENDERER_TRUE;
			te4_renderer_shader_expression_next(parser);
		}
		if (parser->token.kind !=
			TE4_RENDERER_SHADER_EXPRESSION_IDENTIFIER) {
			te4_renderer_shader_expression_fail(parser,
				"defined requires a macro identifier");
			return 0;
		}
		if (te4_renderer_shader_macro_reference_requires_normalizer(
			parser->token.bytes, parser->token.length)) {
			te4_renderer_shader_expression_fail(parser,
				"implementation-provided macro requires normalized preprocessing");
			return 0;
		}
		found = te4_renderer_shader_macro_find(parser->macros,
			parser->token.bytes, parser->token.length) != NULL;
		te4_renderer_shader_expression_next(parser);
		if (parenthesized) {
			if (parser->token.kind !=
				TE4_RENDERER_SHADER_EXPRESSION_RIGHT_PAREN) {
				te4_renderer_shader_expression_fail(parser,
					"expected ')' after defined identifier");
				return 0;
			}
			te4_renderer_shader_expression_next(parser);
		}
		return evaluate && found ? UINT64_C(1) : UINT64_C(0);
	}
	if (parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_IDENTIFIER) {
		te4_renderer_shader_macro *macro = te4_renderer_shader_macro_find(
			parser->macros, parser->token.bytes, parser->token.length);
		te4_renderer_status status;
		te4_renderer_bool requires_normalizer =
			te4_renderer_shader_macro_reference_requires_normalizer(
				parser->token.bytes, parser->token.length);

		te4_renderer_shader_expression_next(parser);
		if (requires_normalizer) {
			te4_renderer_shader_expression_fail(parser,
				"implementation-provided macro requires normalized preprocessing");
			return 0;
		}
		if (!macro) {
			if (!parser->undefined_is_zero)
				te4_renderer_shader_expression_fail(parser,
					"uniform array expression references an undefined macro");
			return 0;
		}
		if (macro->function_like) {
			te4_renderer_shader_expression_fail(parser,
				"function-like macro cannot be evaluated as an integer object macro");
			return 0;
		}
		if (macro->evaluating) {
			te4_renderer_shader_expression_fail(parser,
				"recursive object-like macro in integer expression");
			return 0;
		}
		if (parser->recursion_depth >=
			TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_DEPTH) {
			te4_renderer_shader_expression_fail(parser,
				"object-like macro expansion nesting is too deep");
			return 0;
		}
		macro->evaluating = TE4_RENDERER_TRUE;
		status = te4_renderer_shader_expression_evaluate(macro->replacement,
			macro->replacement_length, parser->macros,
			parser->undefined_is_zero, parser->diagnostic_code,
			parser->location, parser->diagnostic, evaluate,
			parser->recursion_depth + 1u, parser->remaining_steps, &value);
		macro->evaluating = TE4_RENDERER_FALSE;
		if (status != TE4_RENDERER_OK) parser->failed = TE4_RENDERER_TRUE;
		return value;
	}
	if (parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_LEFT_PAREN) {
		if (parser->recursion_depth >=
			TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_DEPTH) {
			te4_renderer_shader_expression_fail(parser,
				"preprocessing expression nesting is too deep");
			return 0;
		}
		te4_renderer_shader_expression_next(parser);
		++parser->recursion_depth;
		value = te4_renderer_shader_expression_parse_conditional(parser,
			evaluate);
		--parser->recursion_depth;
		if (parser->token.kind !=
			TE4_RENDERER_SHADER_EXPRESSION_RIGHT_PAREN) {
			te4_renderer_shader_expression_fail(parser,
				"expected ')' in preprocessing expression");
			return 0;
		}
		te4_renderer_shader_expression_next(parser);
		return value;
	}
	te4_renderer_shader_expression_fail(parser,
		"expected an integer expression operand");
	return 0;
}

static uint64_t te4_renderer_shader_expression_parse_unary(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	te4_renderer_shader_expression_token_kind operation;
	uint64_t value;

	if (!parser || parser->failed) return 0;
	operation = parser->token.kind;
	if (operation != TE4_RENDERER_SHADER_EXPRESSION_PLUS &&
		operation != TE4_RENDERER_SHADER_EXPRESSION_MINUS &&
		operation != TE4_RENDERER_SHADER_EXPRESSION_NOT &&
		operation != TE4_RENDERER_SHADER_EXPRESSION_COMPLEMENT)
		return te4_renderer_shader_expression_parse_primary(parser, evaluate);
	if (parser->recursion_depth >=
		TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_DEPTH) {
		te4_renderer_shader_expression_fail(parser,
			"preprocessing unary expression nesting is too deep");
		return 0;
	}
	te4_renderer_shader_expression_next(parser);
	++parser->recursion_depth;
	value = te4_renderer_shader_expression_parse_unary(parser, evaluate);
	--parser->recursion_depth;
	if (!evaluate) return 0;
	if (operation == TE4_RENDERER_SHADER_EXPRESSION_MINUS) {
		if (te4_renderer_shader_expression_signed(value) == INT64_MIN) {
			te4_renderer_shader_expression_fail(parser,
				"signed overflow in preprocessing unary expression");
			return 0;
		}
		return (uint64_t)-te4_renderer_shader_expression_signed(value);
	}
	if (operation == TE4_RENDERER_SHADER_EXPRESSION_NOT)
		return value == 0 ? UINT64_C(1) : UINT64_C(0);
	if (operation == TE4_RENDERER_SHADER_EXPRESSION_COMPLEMENT) return ~value;
	return value;
}

static uint64_t te4_renderer_shader_expression_parse_multiplicative(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_unary(parser,
		evaluate);

	while (!parser->failed &&
		(parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_MULTIPLY ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_DIVIDE ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_REMAINDER)) {
		te4_renderer_shader_expression_token_kind operation =
			parser->token.kind;
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_unary(parser, evaluate);
		if (!evaluate) {
			left = 0;
			continue;
		}
		if (operation == TE4_RENDERER_SHADER_EXPRESSION_MULTIPLY) {
			if (!te4_renderer_shader_expression_multiply_checked(left, right,
				&left)) {
				te4_renderer_shader_expression_fail(parser,
					"signed overflow in preprocessing multiplication");
				return 0;
			}
			continue;
		}
		if (te4_renderer_shader_expression_signed(right) == 0) {
			te4_renderer_shader_expression_fail(parser,
				"division by zero in preprocessing expression");
			return 0;
		}
		{
			int64_t signed_left = te4_renderer_shader_expression_signed(left);
			int64_t signed_right = te4_renderer_shader_expression_signed(right);
			if (signed_left == INT64_MIN && signed_right == -1) {
				te4_renderer_shader_expression_fail(parser,
					"signed overflow in preprocessing division");
				return 0;
			} else if (operation == TE4_RENDERER_SHADER_EXPRESSION_DIVIDE) {
				left = (uint64_t)(signed_left / signed_right);
			} else left = (uint64_t)(signed_left % signed_right);
		}
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_additive(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_multiplicative(parser,
		evaluate);

	while (!parser->failed &&
		(parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_PLUS ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_MINUS)) {
		te4_renderer_shader_expression_token_kind operation =
			parser->token.kind;
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_multiplicative(parser,
			evaluate);
		if (!evaluate) {
			left = 0;
			continue;
		}
		if ((operation == TE4_RENDERER_SHADER_EXPRESSION_PLUS &&
			 !te4_renderer_shader_expression_add_checked(left, right, &left)) ||
			(operation == TE4_RENDERER_SHADER_EXPRESSION_MINUS &&
			 !te4_renderer_shader_expression_subtract_checked(left, right,
				&left))) {
			te4_renderer_shader_expression_fail(parser,
				"signed overflow in preprocessing addition or subtraction");
			return 0;
		}
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_shift(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_additive(parser,
		evaluate);

	while (!parser->failed &&
		(parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_SHIFT_LEFT ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_SHIFT_RIGHT)) {
		te4_renderer_shader_expression_token_kind operation =
			parser->token.kind;
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_additive(parser, evaluate);
		if (!evaluate) {
			left = 0;
			continue;
		}
		if (te4_renderer_shader_expression_signed(right) < 0 || right >= 64u) {
			te4_renderer_shader_expression_fail(parser,
				"shift count is outside the 64-bit expression width");
			return 0;
		}
		if (operation == TE4_RENDERER_SHADER_EXPRESSION_SHIFT_LEFT) {
			int64_t signed_left = te4_renderer_shader_expression_signed(left);
			if (signed_left < 0 ||
				((uint32_t)right != 0u &&
				 signed_left > (INT64_MAX >> (uint32_t)right))) {
				te4_renderer_shader_expression_fail(parser,
					"signed left shift is outside the deterministic range");
				return 0;
			}
			left = (uint64_t)(signed_left << (uint32_t)right);
		} else {
			int64_t signed_left = te4_renderer_shader_expression_signed(left);
			if (signed_left < 0) {
				te4_renderer_shader_expression_fail(parser,
					"negative right shift is host-dependent");
				return 0;
			}
			left = (uint64_t)(signed_left >> (uint32_t)right);
		}
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_relational(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_shift(parser,
		evaluate);

	while (!parser->failed &&
		(parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_LESS ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_LESS_EQUAL ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_GREATER ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_GREATER_EQUAL)) {
		te4_renderer_shader_expression_token_kind operation =
			parser->token.kind;
		uint64_t right;
		int64_t signed_left;
		int64_t signed_right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_shift(parser, evaluate);
		if (!evaluate) {
			left = 0;
			continue;
		}
		signed_left = te4_renderer_shader_expression_signed(left);
		signed_right = te4_renderer_shader_expression_signed(right);
		if (operation == TE4_RENDERER_SHADER_EXPRESSION_LESS)
			left = signed_left < signed_right;
		else if (operation == TE4_RENDERER_SHADER_EXPRESSION_LESS_EQUAL)
			left = signed_left <= signed_right;
		else if (operation == TE4_RENDERER_SHADER_EXPRESSION_GREATER)
			left = signed_left > signed_right;
		else left = signed_left >= signed_right;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_equality(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_relational(parser,
		evaluate);

	while (!parser->failed &&
		(parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_EQUAL ||
		 parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_NOT_EQUAL)) {
		te4_renderer_shader_expression_token_kind operation =
			parser->token.kind;
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_relational(parser,
			evaluate);
		if (evaluate)
			left = operation == TE4_RENDERER_SHADER_EXPRESSION_EQUAL ?
				left == right : left != right;
		else left = 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_bit_and(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_equality(parser,
		evaluate);
	while (!parser->failed &&
		parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_BIT_AND) {
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_equality(parser, evaluate);
		left = evaluate ? left & right : 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_bit_xor(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_bit_and(parser,
		evaluate);
	while (!parser->failed &&
		parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_BIT_XOR) {
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_bit_and(parser, evaluate);
		left = evaluate ? left ^ right : 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_bit_or(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_bit_xor(parser,
		evaluate);
	while (!parser->failed &&
		parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_BIT_OR) {
		uint64_t right;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_bit_xor(parser, evaluate);
		left = evaluate ? left | right : 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_logical_and(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_bit_or(parser,
		evaluate);
	while (!parser->failed &&
		parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_AND) {
		uint64_t right;
		te4_renderer_bool evaluate_right = evaluate && left != 0;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_bit_or(parser,
			evaluate_right);
		left = evaluate ? (left != 0 && right != 0) : 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_logical_or(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	uint64_t left = te4_renderer_shader_expression_parse_logical_and(parser,
		evaluate);
	while (!parser->failed &&
		parser->token.kind == TE4_RENDERER_SHADER_EXPRESSION_LOGICAL_OR) {
		uint64_t right;
		te4_renderer_bool evaluate_right = evaluate && left == 0;
		te4_renderer_shader_expression_next(parser);
		right = te4_renderer_shader_expression_parse_logical_and(parser,
			evaluate_right);
		left = evaluate ? (left != 0 || right != 0) : 0;
	}
	return left;
}

static uint64_t te4_renderer_shader_expression_parse_conditional(
	te4_renderer_shader_expression_parser *parser,
	te4_renderer_bool evaluate)
{
	return te4_renderer_shader_expression_parse_logical_or(parser, evaluate);
}

static te4_renderer_status te4_renderer_shader_expression_evaluate(
	const char *bytes,
	size_t length,
	te4_renderer_shader_macro_environment *macros,
	te4_renderer_bool undefined_is_zero,
	te4_renderer_shader_manifest_diagnostic_code diagnostic_code,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic,
	te4_renderer_bool evaluate,
	uint32_t recursion_depth,
	uint32_t *remaining_steps,
	uint64_t *out_value)
{
	te4_renderer_shader_expression_parser parser;
	uint32_t local_remaining_steps =
		TE4_RENDERER_SHADER_MANIFEST_MAX_EXPRESSION_STEPS;
	uint64_t value;

	if (out_value) *out_value = 0;
	if (!bytes || !macros || !out_value) return TE4_RENDERER_INVALID_ARGUMENT;
	memset(&parser, 0, sizeof(parser));
	parser.bytes = bytes;
	parser.length = length;
	parser.macros = macros;
	parser.diagnostic = diagnostic;
	parser.location = location;
	parser.diagnostic_code = diagnostic_code;
	parser.undefined_is_zero = undefined_is_zero;
	parser.recursion_depth = recursion_depth;
	parser.remaining_steps = remaining_steps ? remaining_steps :
		&local_remaining_steps;
	te4_renderer_shader_expression_next(&parser);
	value = te4_renderer_shader_expression_parse_conditional(&parser,
		evaluate);
	if (!parser.failed &&
		parser.token.kind != TE4_RENDERER_SHADER_EXPRESSION_EOF)
		te4_renderer_shader_expression_fail(&parser,
			"unexpected trailing token in preprocessing expression");
	if (parser.failed) return TE4_RENDERER_UNSUPPORTED;
	*out_value = evaluate ? value : 0;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_slice_skip_trivia(
	const char *bytes,
	size_t length,
	size_t *offset,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	if (!bytes || !offset) return TE4_RENDERER_INVALID_ARGUMENT;
	for (;;) {
		size_t after = *offset;
		if (*offset >= length) return TE4_RENDERER_OK;
		if (isspace((unsigned char)bytes[*offset])) {
			++*offset;
			continue;
		}
		if (te4_renderer_shader_slice_line_continuation(bytes, length,
			*offset, &after)) {
			*offset = after;
			continue;
		}
		if (*offset + 1u < length && bytes[*offset] == '/' &&
			bytes[*offset + 1u] == '/') {
			*offset = length;
			return TE4_RENDERER_OK;
		}
		if (*offset + 1u < length && bytes[*offset] == '/' &&
			bytes[*offset + 1u] == '*') {
			*offset += 2u;
			while (*offset + 1u < length &&
				!(bytes[*offset] == '*' && bytes[*offset + 1u] == '/'))
				++*offset;
			if (*offset + 1u >= length) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
					location, "unterminated comment in preprocessor directive");
				return TE4_RENDERER_UNSUPPORTED;
			}
			*offset += 2u;
			continue;
		}
		return TE4_RENDERER_OK;
	}
}

static te4_renderer_status te4_renderer_shader_slice_identifier(
	const char *bytes,
	size_t length,
	size_t *offset,
	const char **out_name,
	size_t *out_name_length,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	size_t start;
	te4_renderer_status status;

	if (out_name) *out_name = NULL;
	if (out_name_length) *out_name_length = 0;
	status = te4_renderer_shader_slice_skip_trivia(bytes, length, offset,
		location, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	if (*offset >= length ||
		(!isalpha((unsigned char)bytes[*offset]) && bytes[*offset] != '_')) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location, "preprocessor directive requires an identifier");
		return TE4_RENDERER_UNSUPPORTED;
	}
	start = *offset;
	++*offset;
	while (*offset < length &&
		(isalnum((unsigned char)bytes[*offset]) || bytes[*offset] == '_'))
		++*offset;
	if (*offset - start > TE4_RENDERER_SHADER_MANIFEST_MAX_IDENTIFIER_BYTES) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_IDENTIFIER_LIMIT,
			location, "preprocessor identifier is too long");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (out_name) *out_name = bytes + start;
	if (out_name_length) *out_name_length = *offset - start;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_slice_require_empty(
	const char *bytes,
	size_t length,
	size_t offset,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_status status = te4_renderer_shader_slice_skip_trivia(bytes,
		length, &offset, location, diagnostic);
	if (status != TE4_RENDERER_OK) return status;
	if (offset != length) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location, "unexpected tokens after preprocessor directive");
		return TE4_RENDERER_UNSUPPORTED;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_macro_replacement_is_safe(
	const char *bytes,
	size_t length,
	te4_renderer_shader_source_location location,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	size_t offset = 0;

	while (offset < length) {
		te4_renderer_status status = te4_renderer_shader_slice_skip_trivia(
			bytes, length, &offset, location, diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		if (offset >= length) break;
		if (isalpha((unsigned char)bytes[offset]) || bytes[offset] == '_') {
			size_t start = offset++;
			while (offset < length &&
				(isalnum((unsigned char)bytes[offset]) ||
				 bytes[offset] == '_'))
				++offset;
			if (te4_renderer_shader_word_equals(bytes + start, offset - start,
				"uniform")) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
					location,
					"macro-generated uniform declarations require the full normalizer");
				return TE4_RENDERER_UNSUPPORTED;
			}
			if (te4_renderer_shader_word_equals(bytes + start, offset - start,
				"defined")) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
					location,
					"the defined operator may not be produced by macro expansion");
				return TE4_RENDERER_UNSUPPORTED;
			}
			continue;
		}
		if (bytes[offset] == '{' || bytes[offset] == '}' ||
			bytes[offset] == ';' || bytes[offset] == '#') {
			te4_renderer_shader_manifest_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location,
				"structural or token-pasting macros require the full normalizer");
			return TE4_RENDERER_UNSUPPORTED;
		}
		++offset;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_lexer_collect_directive_body(
	te4_renderer_shader_lexer *lexer,
	const char **out_body,
	size_t *out_length)
{
	size_t start;
	size_t end;

	if (out_body) *out_body = NULL;
	if (out_length) *out_length = 0;
	if (!lexer || !out_body || !out_length)
		return TE4_RENDERER_INVALID_ARGUMENT;
	start = lexer->offset;
	end = start;
	while (lexer->offset < lexer->source_size) {
		char byte = lexer->source[lexer->offset];
		if (byte == '\r' || byte == '\n') {
			te4_renderer_bool continued = lexer->offset > start &&
				lexer->source[lexer->offset - 1u] == '\\';
			if (!continued) end = lexer->offset;
			te4_renderer_shader_lexer_advance(lexer);
			if (!continued) break;
			continue;
		}
		te4_renderer_shader_lexer_advance(lexer);
		end = lexer->offset;
	}
	*out_body = lexer->source + start;
	*out_length = end - start;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_lexer_push_conditional(
	te4_renderer_shader_lexer *lexer,
	te4_renderer_bool condition,
	te4_renderer_shader_source_location location)
{
	te4_renderer_shader_conditional *conditional;
	te4_renderer_bool parent_active;

	if (lexer->conditional_count >=
		TE4_RENDERER_SHADER_MANIFEST_MAX_CONDITIONAL_DEPTH) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location, "preprocessor conditional nesting is too deep");
		return TE4_RENDERER_UNSUPPORTED;
	}
	parent_active = lexer->active;
	conditional = &lexer->conditionals[lexer->conditional_count++];
	memset(conditional, 0, sizeof(*conditional));
	conditional->parent_active = parent_active;
	conditional->active = parent_active && condition;
	conditional->branch_taken = conditional->active;
	lexer->active = conditional->active;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_lexer_directive(
	te4_renderer_shader_lexer *lexer)
{
	te4_renderer_shader_source_location location =
		te4_renderer_shader_lexer_location(lexer);
	const char *word;
	const char *body;
	size_t word_length;
	size_t body_length;
	te4_renderer_status status;
	te4_renderer_bool directive_was_active = lexer->active;

	if (lexer->active_bytes && directive_was_active &&
		location.byte_offset < lexer->source_size)
		lexer->active_bytes[location.byte_offset] = 1;

	te4_renderer_shader_lexer_advance(lexer);
	while (lexer->offset < lexer->source_size &&
		(lexer->source[lexer->offset] == ' ' ||
		 lexer->source[lexer->offset] == '\t'))
		te4_renderer_shader_lexer_advance(lexer);
	word = lexer->source + lexer->offset;
	if (lexer->offset < lexer->source_size &&
		(isalpha((unsigned char)lexer->source[lexer->offset]) ||
		 lexer->source[lexer->offset] == '_')) {
		te4_renderer_shader_lexer_advance(lexer);
		while (lexer->offset < lexer->source_size &&
			(isalnum((unsigned char)lexer->source[lexer->offset]) ||
			 lexer->source[lexer->offset] == '_'))
			te4_renderer_shader_lexer_advance(lexer);
	}
	word_length = (size_t)((lexer->source + lexer->offset) - word);
	status = te4_renderer_shader_lexer_collect_directive_body(lexer, &body,
		&body_length);
	if (status != TE4_RENDERER_OK) return status;
	if (word_length == 0) {
		return te4_renderer_shader_slice_require_empty(body, body_length, 0,
			location, lexer->diagnostic);
	}

	if (te4_renderer_shader_word_equals(word, word_length, "if")) {
		uint64_t value = 0;
		if (lexer->active) {
			status = te4_renderer_shader_expression_evaluate(body, body_length,
				lexer->macros, TE4_RENDERER_TRUE,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, lexer->diagnostic, TE4_RENDERER_TRUE, 0, NULL,
				&value);
			if (status != TE4_RENDERER_OK) return status;
		}
		return te4_renderer_shader_lexer_push_conditional(lexer,
			value != 0, location);
	}
	if (te4_renderer_shader_word_equals(word, word_length, "ifdef") ||
		te4_renderer_shader_word_equals(word, word_length, "ifndef")) {
		const char *name;
		size_t name_length;
		size_t offset = 0;
		te4_renderer_bool defined;
		status = te4_renderer_shader_slice_identifier(body, body_length,
			&offset, &name, &name_length, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		status = te4_renderer_shader_slice_require_empty(body, body_length,
			offset, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		if (lexer->active &&
			te4_renderer_shader_macro_reference_requires_normalizer(name,
				name_length)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location,
				"implementation-provided macro requires normalized preprocessing");
			return TE4_RENDERER_UNSUPPORTED;
		}
		defined = te4_renderer_shader_macro_find(lexer->macros, name,
			name_length) != NULL;
		if (te4_renderer_shader_word_equals(word, word_length, "ifndef"))
			defined = !defined;
		return te4_renderer_shader_lexer_push_conditional(lexer,
			defined, location);
	}
	if (te4_renderer_shader_word_equals(word, word_length, "elif")) {
		te4_renderer_shader_conditional *conditional;
		uint64_t value = 0;
		if (lexer->conditional_count == 0) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "preprocessor #elif has no matching conditional");
			return TE4_RENDERER_UNSUPPORTED;
		}
		conditional = &lexer->conditionals[lexer->conditional_count - 1u];
		if (conditional->saw_else) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "preprocessor #elif follows #else");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (conditional->parent_active && !conditional->branch_taken) {
			status = te4_renderer_shader_expression_evaluate(body, body_length,
				lexer->macros, TE4_RENDERER_TRUE,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, lexer->diagnostic, TE4_RENDERER_TRUE, 0, NULL,
				&value);
			if (status != TE4_RENDERER_OK) return status;
		}
		conditional->active = conditional->parent_active &&
			!conditional->branch_taken && value != 0;
		if (conditional->active)
			conditional->branch_taken = TE4_RENDERER_TRUE;
		lexer->active = conditional->active;
		return TE4_RENDERER_OK;
	}
	if (te4_renderer_shader_word_equals(word, word_length, "else")) {
		te4_renderer_shader_conditional *conditional;
		if (lexer->conditional_count == 0) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "preprocessor #else has no matching conditional");
			return TE4_RENDERER_UNSUPPORTED;
		}
		status = te4_renderer_shader_slice_require_empty(body, body_length, 0,
			location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		conditional = &lexer->conditionals[lexer->conditional_count - 1u];
		if (conditional->saw_else) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "preprocessor conditional has more than one #else");
			return TE4_RENDERER_UNSUPPORTED;
		}
		conditional->saw_else = TE4_RENDERER_TRUE;
		conditional->active = conditional->parent_active &&
			!conditional->branch_taken;
		if (conditional->active)
			conditional->branch_taken = TE4_RENDERER_TRUE;
		lexer->active = conditional->active;
		return TE4_RENDERER_OK;
	}
	if (te4_renderer_shader_word_equals(word, word_length, "endif")) {
		te4_renderer_shader_conditional conditional;
		if (lexer->conditional_count == 0) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "preprocessor #endif has no matching conditional");
			return TE4_RENDERER_UNSUPPORTED;
		}
		status = te4_renderer_shader_slice_require_empty(body, body_length, 0,
			location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		conditional = lexer->conditionals[--lexer->conditional_count];
		lexer->active = conditional.parent_active;
		return TE4_RENDERER_OK;
	}

	/* Only conditional directives are processed inside an inactive branch. */
	if (!lexer->active) return TE4_RENDERER_OK;
	if (te4_renderer_shader_word_equals(word, word_length, "define")) {
		const char *name;
		const char *replacement;
		const char *parameter_names[
			TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_PARAMETERS];
		size_t parameter_lengths[
			TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_PARAMETERS];
		size_t parameter_count = 0;
		size_t name_length;
		size_t replacement_length;
		size_t offset = 0;
		size_t immediate_after_name;
		te4_renderer_bool function_like = TE4_RENDERER_FALSE;
		status = te4_renderer_shader_slice_identifier(body, body_length,
			&offset, &name, &name_length, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		immediate_after_name = offset;
		if (immediate_after_name < body_length &&
			body[immediate_after_name] == '(') {
			function_like = TE4_RENDERER_TRUE;
			offset = immediate_after_name + 1u;
			for (;;) {
				const char *parameter_name;
				size_t parameter_length;
				size_t parameter_index;
				status = te4_renderer_shader_slice_skip_trivia(body,
					body_length, &offset, location, lexer->diagnostic);
				if (status != TE4_RENDERER_OK) return status;
				if (offset >= body_length) {
					te4_renderer_shader_manifest_set_diagnostic(
						lexer->diagnostic,
						TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
						location, "unterminated function-like macro parameters");
					return TE4_RENDERER_UNSUPPORTED;
				}
				if (body[offset] == ')' && parameter_count == 0) {
					++offset;
					break;
				}
				if ((!isalpha((unsigned char)body[offset]) &&
					 body[offset] != '_')) {
					te4_renderer_shader_manifest_set_diagnostic(
						lexer->diagnostic,
						TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
						location,
						"unsupported function-like macro parameter list");
					return TE4_RENDERER_UNSUPPORTED;
				}
				if (parameter_count >=
					TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_PARAMETERS) {
					te4_renderer_shader_manifest_set_diagnostic(
						lexer->diagnostic,
						TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
						location,
						"function-like macro has too many parameters");
					return TE4_RENDERER_UNSUPPORTED;
				}
				parameter_name = body + offset++;
				while (offset < body_length &&
					(isalnum((unsigned char)body[offset]) ||
					 body[offset] == '_'))
					++offset;
				parameter_length = (size_t)((body + offset) - parameter_name);
				for (parameter_index = 0; parameter_index < parameter_count;
					++parameter_index) {
					if (parameter_lengths[parameter_index] == parameter_length &&
						memcmp(parameter_names[parameter_index], parameter_name,
							parameter_length) == 0) {
						te4_renderer_shader_manifest_set_diagnostic(
							lexer->diagnostic,
							TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
							location,
							"function-like macro repeats a parameter name");
						return TE4_RENDERER_UNSUPPORTED;
					}
				}
				parameter_names[parameter_count] = parameter_name;
				parameter_lengths[parameter_count++] = parameter_length;
				status = te4_renderer_shader_slice_skip_trivia(body,
					body_length, &offset, location, lexer->diagnostic);
				if (status != TE4_RENDERER_OK) return status;
				if (offset < body_length && body[offset] == ',') {
					++offset;
					continue;
				}
				if (offset < body_length && body[offset] == ')') {
					++offset;
					break;
				}
				te4_renderer_shader_manifest_set_diagnostic(
					lexer->diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
					location,
					"unsupported function-like macro parameter separator");
				return TE4_RENDERER_UNSUPPORTED;
			}
		}
		if (te4_renderer_shader_macro_name_is_declaration_token(name,
			name_length)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location, "macro may not replace a uniform declaration token");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (name_length >= 6u && memcmp(name, "_tome_", 6u) == 0) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER,
				location,
				"macro name uses the reserved _tome_ namespace");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (te4_renderer_shader_macro_name_is_reserved(name, name_length)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location,
				"macro name is reserved by the GLSL implementation");
			return TE4_RENDERER_UNSUPPORTED;
		}
		replacement = body + (function_like ? offset : immediate_after_name);
		replacement_length = body_length -
			(function_like ? offset : immediate_after_name);
		if (replacement_length >
			TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_REPLACEMENT_BYTES) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
				location, "macro replacement exceeds the manifest limit");
			return TE4_RENDERER_UNSUPPORTED;
		}
		status = te4_renderer_shader_macro_replacement_is_safe(replacement,
			replacement_length, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		if (!function_like) offset = immediate_after_name;
		status = te4_renderer_shader_slice_skip_trivia(body, body_length,
			&offset, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		replacement = body + offset;
		replacement_length = body_length - offset;
		return te4_renderer_shader_macro_set(lexer->macros, name, name_length,
			replacement, replacement_length, function_like, location,
			lexer->diagnostic);
	}
	if (te4_renderer_shader_word_equals(word, word_length, "undef")) {
		const char *name;
		size_t name_length;
		size_t offset = 0;
		status = te4_renderer_shader_slice_identifier(body, body_length,
			&offset, &name, &name_length, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		status = te4_renderer_shader_slice_require_empty(body, body_length,
			offset, location, lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		if (te4_renderer_shader_macro_name_is_reserved(name, name_length)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				location,
				"reserved GLSL implementation macros may not be undefined");
			return TE4_RENDERER_UNSUPPORTED;
		}
		te4_renderer_shader_macro_remove(lexer->macros, name, name_length);
		return TE4_RENDERER_OK;
	}
	if (te4_renderer_shader_word_equals(word, word_length, "include")) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location, "#include requires the full legacy normalizer");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_shader_word_equals(word, word_length, "error")) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			location, "active #error directive rejects the shader profile");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_shader_word_equals(word, word_length, "version") ||
		te4_renderer_shader_word_equals(word, word_length, "extension") ||
		te4_renderer_shader_word_equals(word, word_length, "line") ||
		te4_renderer_shader_word_equals(word, word_length, "pragma"))
		return TE4_RENDERER_OK;
	te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
		TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		location, "unsupported preprocessor directive");
	return TE4_RENDERER_UNSUPPORTED;
}

static te4_renderer_status te4_renderer_shader_lexer_next(
	te4_renderer_shader_lexer *lexer,
	te4_renderer_shader_token *token)
{
	if (!lexer || !token) return TE4_RENDERER_INVALID_ARGUMENT;
	memset(token, 0, sizeof(*token));

	for (;;) {
		char byte;

		if (lexer->offset >= lexer->source_size) {
			token->kind = TE4_RENDERER_SHADER_TOKEN_EOF;
			token->location = te4_renderer_shader_lexer_location(lexer);
			return TE4_RENDERER_OK;
		}
		byte = lexer->source[lexer->offset];
		if (byte == ' ' || byte == '\t' || byte == '\v' || byte == '\f' ||
			byte == '\r' || byte == '\n') {
			te4_renderer_shader_lexer_advance(lexer);
			continue;
		}
		if (byte == '#' && lexer->line_prefix_is_whitespace) {
			te4_renderer_status status =
				te4_renderer_shader_lexer_directive(lexer);
			if (status != TE4_RENDERER_OK) return status;
			continue;
		}
		if (byte == '/' && lexer->offset + 1u < lexer->source_size &&
			lexer->source[lexer->offset + 1u] == '/') {
			te4_renderer_shader_lexer_advance(lexer);
			te4_renderer_shader_lexer_advance(lexer);
			while (lexer->offset < lexer->source_size &&
				lexer->source[lexer->offset] != '\r' &&
				lexer->source[lexer->offset] != '\n')
				te4_renderer_shader_lexer_advance(lexer);
			continue;
		}
		if (byte == '/' && lexer->offset + 1u < lexer->source_size &&
			lexer->source[lexer->offset + 1u] == '*') {
			te4_renderer_shader_source_location location =
				te4_renderer_shader_lexer_location(lexer);
			te4_renderer_bool prefix_was_whitespace =
				lexer->line_prefix_is_whitespace;
			te4_renderer_bool crossed_line = TE4_RENDERER_FALSE;
			te4_renderer_shader_lexer_advance(lexer);
			te4_renderer_shader_lexer_advance(lexer);
			while (lexer->offset + 1u < lexer->source_size &&
				!(lexer->source[lexer->offset] == '*' &&
				  lexer->source[lexer->offset + 1u] == '/')) {
				if (lexer->source[lexer->offset] == '\r' ||
					lexer->source[lexer->offset] == '\n')
					crossed_line = TE4_RENDERER_TRUE;
				te4_renderer_shader_lexer_advance(lexer);
			}
			if (lexer->offset + 1u >= lexer->source_size) {
				te4_renderer_shader_manifest_set_diagnostic(
					lexer->diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNTERMINATED_COMMENT,
					location, "unterminated block comment");
				return TE4_RENDERER_UNSUPPORTED;
			}
			te4_renderer_shader_lexer_advance(lexer);
			te4_renderer_shader_lexer_advance(lexer);
			lexer->line_prefix_is_whitespace = crossed_line ?
				TE4_RENDERER_TRUE : prefix_was_whitespace;
			continue;
		}
		if (byte == '\\' &&
			te4_renderer_shader_slice_line_continuation(lexer->source,
				lexer->source_size, lexer->offset, NULL)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				te4_renderer_shader_lexer_location(lexer),
				"continued shader tokens require the full legacy normalizer");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (!lexer->active) {
			te4_renderer_shader_lexer_advance(lexer);
			continue;
		}
		break;
	}

	token->location = te4_renderer_shader_lexer_location(lexer);
	token->bytes = lexer->source + lexer->offset;
	if (isalpha((unsigned char)lexer->source[lexer->offset]) ||
		lexer->source[lexer->offset] == '_') {
		size_t start = lexer->offset;
		token->kind = TE4_RENDERER_SHADER_TOKEN_IDENTIFIER;
		while (lexer->offset < lexer->source_size &&
			(isalnum((unsigned char)lexer->source[lexer->offset]) ||
			 lexer->source[lexer->offset] == '_'))
			te4_renderer_shader_lexer_advance(lexer);
		token->length = (size_t)((lexer->source + lexer->offset) -
			token->bytes);
		te4_renderer_shader_lexer_mark_active(lexer, start, lexer->offset);
		return TE4_RENDERER_OK;
	}
	if (isdigit((unsigned char)lexer->source[lexer->offset])) {
		size_t start = lexer->offset;
		token->kind = TE4_RENDERER_SHADER_TOKEN_INTEGER;
		while (lexer->offset < lexer->source_size &&
			isdigit((unsigned char)lexer->source[lexer->offset]))
			te4_renderer_shader_lexer_advance(lexer);
		token->length = (size_t)((lexer->source + lexer->offset) -
			token->bytes);
		te4_renderer_shader_lexer_mark_active(lexer, start, lexer->offset);
		return TE4_RENDERER_OK;
	}
	token->kind = TE4_RENDERER_SHADER_TOKEN_PUNCTUATION;
	token->punctuation = lexer->source[lexer->offset];
	token->length = 1;
	{
		size_t start = lexer->offset;
		te4_renderer_shader_lexer_advance(lexer);
		te4_renderer_shader_lexer_mark_active(lexer, start, lexer->offset);
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_shader_manifest_value_type(
	const te4_renderer_shader_token *token,
	te4_renderer_shader_value_type *out_type)
{
	struct te4_renderer_shader_type_name {
		const char *name;
		te4_renderer_shader_value_type type;
	};
	static const struct te4_renderer_shader_type_name types[] = {
		{ "float", TE4_RENDERER_SHADER_VALUE_FLOAT },
		{ "vec2", TE4_RENDERER_SHADER_VALUE_VEC2 },
		{ "vec3", TE4_RENDERER_SHADER_VALUE_VEC3 },
		{ "vec4", TE4_RENDERER_SHADER_VALUE_VEC4 },
		{ "mat3", TE4_RENDERER_SHADER_VALUE_MAT3 },
		{ "mat4", TE4_RENDERER_SHADER_VALUE_MAT4 },
		{ "sampler2D", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D },
		{ "sampler3D", TE4_RENDERER_SHADER_VALUE_SAMPLER_3D }
	};
	size_t index;

	if (out_type) *out_type = 0;
	if (!token || token->kind != TE4_RENDERER_SHADER_TOKEN_IDENTIFIER ||
		!out_type)
		return TE4_RENDERER_FALSE;
	for (index = 0; index < sizeof(types) / sizeof(types[0]); ++index) {
		if (te4_renderer_shader_token_equals(token, types[index].name)) {
			*out_type = types[index].type;
			return TE4_RENDERER_TRUE;
		}
	}
	return TE4_RENDERER_FALSE;
}

static char *te4_renderer_shader_manifest_copy_token(
	const te4_renderer_shader_token *token)
{
	char *copy;

	if (!token || token->length == SIZE_MAX) return NULL;
	copy = (char *)malloc(token->length + 1u);
	if (!copy) return NULL;
	memcpy(copy, token->bytes, token->length);
	copy[token->length] = '\0';
	return copy;
}

static te4_renderer_status te4_renderer_shader_manifest_add_uniform(
	te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_token *name,
	te4_renderer_shader_value_type type,
	uint32_t array_length,
	te4_renderer_bool is_array,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_shader_stage_mask stage_mask =
		te4_renderer_shader_stage_mask_for(stage);
	size_t stage_index = te4_renderer_shader_manifest_stage_index(stage);
	size_t index;

	for (index = 0; index < manifest->uniform_count; ++index) {
		te4_renderer_shader_manifest_uniform_record *record =
			&manifest->uniforms[index];
		if (strlen(record->info.name) != name->length ||
			memcmp(record->info.name, name->bytes, name->length) != 0)
			continue;
		if ((record->info.stages & stage_mask) != 0) {
			te4_renderer_shader_manifest_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_DUPLICATE_UNIFORM,
				name->location, "uniform is declared more than once in one stage");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (record->info.type != type ||
			record->info.array_length != array_length ||
			record->info.is_array != is_array) {
			te4_renderer_shader_manifest_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_CROSS_STAGE_MISMATCH,
				name->location,
				"uniform type or array length differs between stages");
			return TE4_RENDERER_UNSUPPORTED;
		}
		record->info.stages |= stage_mask;
		record->locations[stage_index] = name->location;
		record->has_location[stage_index] = TE4_RENDERER_TRUE;
		return TE4_RENDERER_OK;
	}

	if (manifest->uniform_count >=
		TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORMS) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
			name->location, "shader declares too many uniforms");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (array_length >
		TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_ELEMENTS -
			manifest->uniform_element_count) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
			name->location,
			"shader uniform elements exceed the manifest limit");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (manifest->uniform_count == manifest->uniform_capacity) {
		size_t capacity = manifest->uniform_capacity ?
			manifest->uniform_capacity * 2u : 16u;
		te4_renderer_shader_manifest_uniform_record *uniforms;

		if (capacity > TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORMS)
			capacity = TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORMS;
		uniforms = (te4_renderer_shader_manifest_uniform_record *)realloc(
			manifest->uniforms, capacity * sizeof(*uniforms));
		if (!uniforms) return TE4_RENDERER_OUT_OF_MEMORY;
		memset(uniforms + manifest->uniform_capacity, 0,
			(capacity - manifest->uniform_capacity) * sizeof(*uniforms));
		manifest->uniforms = uniforms;
		manifest->uniform_capacity = capacity;
	}
	{
		te4_renderer_shader_manifest_uniform_record *record =
			&manifest->uniforms[manifest->uniform_count];
		char *copy = te4_renderer_shader_manifest_copy_token(name);
		if (!copy) return TE4_RENDERER_OUT_OF_MEMORY;
		record->info.name = copy;
		record->info.type = type;
		record->info.array_length = array_length;
		record->info.is_array = is_array;
		record->info.stages = stage_mask;
		record->locations[stage_index] = name->location;
		record->has_location[stage_index] = TE4_RENDERER_TRUE;
		++manifest->uniform_count;
		manifest->uniform_element_count += array_length;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_manifest_array_length(
	te4_renderer_shader_lexer *lexer,
	const char *bytes,
	size_t length,
	te4_renderer_shader_source_location location,
	uint32_t *out_length)
{
	uint64_t value = 0;
	te4_renderer_status status;

	if (out_length) *out_length = 0;
	if (!lexer || !bytes || !out_length)
		return TE4_RENDERER_INVALID_ARGUMENT;
	status = te4_renderer_shader_expression_evaluate(bytes, length,
		lexer->macros, TE4_RENDERER_FALSE,
		TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
		location, lexer->diagnostic, TE4_RENDERER_TRUE, 0, NULL, &value);
	if (status != TE4_RENDERER_OK) return status;
	if (value == 0 || value > UINT32_MAX) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
			location, value == 0 ?
				"uniform array length must be positive" :
				"uniform array length is out of range");
		return TE4_RENDERER_UNSUPPORTED;
	}
	*out_length = (uint32_t)value;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_manifest_parse_uniform(
	te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_lexer *lexer)
{
	te4_renderer_shader_token token;
	te4_renderer_shader_value_type type;
	te4_renderer_status status;

	status = te4_renderer_shader_lexer_next(lexer, &token);
	if (status != TE4_RENDERER_OK) return status;
	if (token.kind == TE4_RENDERER_SHADER_TOKEN_IDENTIFIER &&
		(te4_renderer_shader_token_equals(&token, "lowp") ||
		 te4_renderer_shader_token_equals(&token, "mediump") ||
		 te4_renderer_shader_token_equals(&token, "highp"))) {
		status = te4_renderer_shader_lexer_next(lexer, &token);
		if (status != TE4_RENDERER_OK) return status;
	}
	if (token.kind != TE4_RENDERER_SHADER_TOKEN_IDENTIFIER) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_TYPE,
			token.location, "expected a uniform value type");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (te4_renderer_shader_macro_find(lexer->macros, token.bytes,
		token.length)) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			token.location,
			"macro-expanded uniform types require the full legacy normalizer");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!te4_renderer_shader_manifest_value_type(&token, &type)) {
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_TYPE,
			token.location,
			"uniform type is outside legacy manifest v2");
		return TE4_RENDERER_UNSUPPORTED;
	}

	for (;;) {
		te4_renderer_shader_token name;
		uint32_t array_length = 1;
		te4_renderer_bool is_array = TE4_RENDERER_FALSE;

		status = te4_renderer_shader_lexer_next(lexer, &name);
		if (status != TE4_RENDERER_OK) return status;
		if (name.kind != TE4_RENDERER_SHADER_TOKEN_IDENTIFIER) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_NAME,
				name.location, "expected a uniform name");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (te4_renderer_shader_macro_find(lexer->macros, name.bytes,
			name.length)) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
				name.location,
				"macro-expanded uniform names require the full legacy normalizer");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (name.length > TE4_RENDERER_SHADER_MANIFEST_MAX_IDENTIFIER_BYTES) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_IDENTIFIER_LIMIT,
				name.location, "uniform name is too long");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (name.length >= 6u &&
			memcmp(name.bytes, "_tome_", 6u) == 0) {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER,
				name.location,
				"uniform name uses the reserved _tome_ namespace");
			return TE4_RENDERER_UNSUPPORTED;
		}
		status = te4_renderer_shader_lexer_next(lexer, &token);
		if (status != TE4_RENDERER_OK) return status;
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == '[') {
			te4_renderer_shader_source_location expression_location =
				te4_renderer_shader_lexer_location(lexer);
			size_t expression_offset = lexer->offset;
			size_t expression_end;

			is_array = TE4_RENDERER_TRUE;
			for (;;) {
				status = te4_renderer_shader_lexer_next(lexer, &token);
				if (status != TE4_RENDERER_OK) return status;
				if (token.kind == TE4_RENDERER_SHADER_TOKEN_EOF) {
					te4_renderer_shader_manifest_set_diagnostic(
						lexer->diagnostic,
						TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
						token.location,
						"unterminated uniform array declaration");
					return TE4_RENDERER_UNSUPPORTED;
				}
				if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
					token.punctuation == ']') {
					expression_end = token.location.byte_offset;
					break;
				}
				if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
					token.punctuation == '[') {
					te4_renderer_shader_manifest_set_diagnostic(
						lexer->diagnostic,
						TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
						token.location,
						"nested array expressions are outside the Shader profile");
					return TE4_RENDERER_UNSUPPORTED;
				}
			}
			status = te4_renderer_shader_manifest_array_length(lexer,
				lexer->source + expression_offset,
				expression_end - expression_offset, expression_location,
				&array_length);
			if (status != TE4_RENDERER_OK) return status;
			status = te4_renderer_shader_lexer_next(lexer, &token);
			if (status != TE4_RENDERER_OK) return status;
		}
		status = te4_renderer_shader_manifest_add_uniform(manifest, &name,
			type, array_length, is_array, lexer->stage,
			lexer->diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == '=') {
			te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_INITIALIZER,
				token.location,
				"uniform source initializers are not represented by manifest v2");
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == ';')
			return TE4_RENDERER_OK;
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == ',')
			continue;
		te4_renderer_shader_manifest_set_diagnostic(lexer->diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_SEPARATOR,
			token.location, "expected ',', ';', or an unsupported initializer");
		return TE4_RENDERER_UNSUPPORTED;
	}
}

static te4_renderer_status te4_renderer_shader_manifest_parse_source(
	te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_manifest_source_desc *source,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_shader_lexer lexer;
	te4_renderer_shader_macro_environment macros;
	te4_renderer_shader_token token;
	uint32_t brace_depth = 0;
	size_t define_index;
	te4_renderer_status status;

	memset(&lexer, 0, sizeof(lexer));
	memset(&macros, 0, sizeof(macros));
	lexer.source = source->source;
	lexer.source_size = source->source_size;
	lexer.line = 1;
	lexer.column = 1;
	lexer.line_prefix_is_whitespace = TE4_RENDERER_TRUE;
	lexer.active = TE4_RENDERER_TRUE;
	lexer.macros = &macros;
	lexer.stage = source->stage;
	lexer.active_bytes = manifest->stages[
		te4_renderer_shader_manifest_stage_index(source->stage)].active_bytes;
	lexer.diagnostic = diagnostic;
	for (define_index = 0; define_index < manifest->define_count;
		++define_index) {
		const te4_renderer_shader_manifest_define_info *define =
			&manifest->defines[define_index].info;
		te4_renderer_shader_source_location location =
			te4_renderer_shader_lexer_location(&lexer);
		status = te4_renderer_shader_macro_set(&macros, define->name,
			strlen(define->name), define->replacement,
			strlen(define->replacement), TE4_RENDERER_FALSE, location,
			diagnostic);
		if (status != TE4_RENDERER_OK) return status;
	}
	for (;;) {
		status = te4_renderer_shader_lexer_next(&lexer, &token);
		if (status != TE4_RENDERER_OK) return status;
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_EOF) break;
		if (brace_depth == 0 &&
			token.kind == TE4_RENDERER_SHADER_TOKEN_IDENTIFIER) {
			te4_renderer_shader_macro *macro =
				te4_renderer_shader_macro_find(&macros, token.bytes,
					token.length);
			if (macro && macro->function_like) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
					token.location,
					"function-like macro expansion at global scope could change the declaration ABI");
				return TE4_RENDERER_UNSUPPORTED;
			}
		}
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == '{') {
			if (brace_depth == UINT32_MAX) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNBALANCED_SCOPE,
					token.location, "shader scope nesting is too deep");
				return TE4_RENDERER_UNSUPPORTED;
			}
			++brace_depth;
			continue;
		}
		if (token.kind == TE4_RENDERER_SHADER_TOKEN_PUNCTUATION &&
			token.punctuation == '}') {
			if (brace_depth == 0) {
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNBALANCED_SCOPE,
					token.location, "shader scope closes without an opener");
				return TE4_RENDERER_UNSUPPORTED;
			}
			--brace_depth;
			continue;
		}
		if (brace_depth == 0 &&
			te4_renderer_shader_token_equals(&token, "uniform")) {
			status = te4_renderer_shader_manifest_parse_uniform(manifest,
				&lexer);
			if (status != TE4_RENDERER_OK) return status;
		}
	}
	if (lexer.conditional_count != 0) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
			te4_renderer_shader_lexer_location(&lexer),
			"unterminated preprocessor conditional");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (brace_depth != 0) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNBALANCED_SCOPE,
			te4_renderer_shader_lexer_location(&lexer),
			"unterminated shader scope");
		return TE4_RENDERER_UNSUPPORTED;
	}
	return TE4_RENDERER_OK;
}

static int te4_renderer_shader_manifest_compare_uniforms(
	const void *left,
	const void *right)
{
	const te4_renderer_shader_manifest_uniform_record *left_uniform =
		(const te4_renderer_shader_manifest_uniform_record *)left;
	const te4_renderer_shader_manifest_uniform_record *right_uniform =
		(const te4_renderer_shader_manifest_uniform_record *)right;
	return strcmp(left_uniform->info.name, right_uniform->info.name);
}

static int te4_renderer_shader_manifest_compare_defines(
	const void *left,
	const void *right)
{
	const te4_renderer_shader_manifest_define_record *left_define =
		(const te4_renderer_shader_manifest_define_record *)left;
	const te4_renderer_shader_manifest_define_record *right_define =
		(const te4_renderer_shader_manifest_define_record *)right;
	return strcmp(left_define->info.name, right_define->info.name);
}

static char *te4_renderer_shader_manifest_copy_bytes(
	const char *bytes,
	size_t length)
{
	char *copy;

	if (!bytes || length == SIZE_MAX) return NULL;
	copy = (char *)malloc(length + 1u);
	if (!copy) return NULL;
	memcpy(copy, bytes, length);
	copy[length] = '\0';
	return copy;
}

static te4_renderer_status te4_renderer_shader_manifest_prepare_defines(
	te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_manifest_desc *desc,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_shader_source_location location;
	size_t index;

	memset(&location, 0, sizeof(location));
	location.stage = desc->sources[0].stage;
	if (desc->define_count == 0) return TE4_RENDERER_OK;
	if (!desc->defines ||
		desc->define_count > TE4_RENDERER_SHADER_MANIFEST_MAX_DEFINES) {
		te4_renderer_shader_manifest_set_diagnostic(diagnostic,
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
			location, "external define count exceeds the manifest limit");
		return desc->defines ? TE4_RENDERER_UNSUPPORTED :
			TE4_RENDERER_INVALID_ARGUMENT;
	}
	manifest->defines = (te4_renderer_shader_manifest_define_record *)calloc(
		desc->define_count, sizeof(*manifest->defines));
	if (!manifest->defines) return TE4_RENDERER_OUT_OF_MEMORY;
	manifest->define_count = desc->define_count;
	for (index = 0; index < desc->define_count; ++index) {
		const te4_renderer_shader_manifest_define_desc *input =
			&desc->defines[index];
		size_t name_length;
		size_t replacement_length;
		size_t cursor;
		te4_renderer_status status;

		if (!input->name || !input->replacement)
			return TE4_RENDERER_INVALID_ARGUMENT;
		name_length = strlen(input->name);
		replacement_length = strlen(input->replacement);
		if (name_length == 0 || name_length >
			TE4_RENDERER_SHADER_MANIFEST_MAX_IDENTIFIER_BYTES ||
			(!isalpha((unsigned char)input->name[0]) &&
			 input->name[0] != '_'))
			return TE4_RENDERER_INVALID_ARGUMENT;
		for (cursor = 1; cursor < name_length; ++cursor) {
			if (!isalnum((unsigned char)input->name[cursor]) &&
				input->name[cursor] != '_')
				return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (replacement_length >
			TE4_RENDERER_SHADER_MANIFEST_MAX_MACRO_REPLACEMENT_BYTES ||
			memchr(input->replacement, '\r', replacement_length) ||
			memchr(input->replacement, '\n', replacement_length))
			return TE4_RENDERER_INVALID_ARGUMENT;
		if (te4_renderer_shader_macro_name_is_declaration_token(input->name,
			name_length))
			return TE4_RENDERER_INVALID_ARGUMENT;
		if (te4_renderer_shader_macro_name_is_reserved(input->name,
			name_length))
			return TE4_RENDERER_INVALID_ARGUMENT;
		if (name_length >= 6u &&
			memcmp(input->name, "_tome_", 6u) == 0)
			return TE4_RENDERER_INVALID_ARGUMENT;
		status = te4_renderer_shader_macro_replacement_is_safe(
			input->replacement, replacement_length, location, diagnostic);
		if (status != TE4_RENDERER_OK) return status;
		manifest->defines[index].info.name =
			te4_renderer_shader_manifest_copy_bytes(input->name, name_length);
		manifest->defines[index].info.replacement =
			te4_renderer_shader_manifest_copy_bytes(input->replacement,
				replacement_length);
		if (!manifest->defines[index].info.name ||
			!manifest->defines[index].info.replacement)
			return TE4_RENDERER_OUT_OF_MEMORY;
	}
	if (manifest->define_count > 1)
		qsort(manifest->defines, manifest->define_count,
			sizeof(*manifest->defines),
			te4_renderer_shader_manifest_compare_defines);
	for (index = 1; index < manifest->define_count; ++index) {
		if (strcmp(manifest->defines[index - 1u].info.name,
			manifest->defines[index].info.name) == 0)
			return TE4_RENDERER_INVALID_ARGUMENT;
	}
	return TE4_RENDERER_OK;
}

static uint64_t te4_renderer_shader_manifest_hash_bytes(uint64_t hash,
	const void *bytes,
	size_t byte_count)
{
	const uint8_t *data = (const uint8_t *)bytes;
	size_t index;

	for (index = 0; index < byte_count; ++index) {
		hash ^= data[index];
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static uint64_t te4_renderer_shader_manifest_hash_u64(uint64_t hash,
	uint64_t value)
{
	uint32_t shift;
	for (shift = 0; shift < 64; shift += 8) {
		uint8_t byte = (uint8_t)((value >> shift) & UINT64_C(0xff));
		hash = te4_renderer_shader_manifest_hash_bytes(hash, &byte, 1);
	}
	return hash;
}

static uint64_t te4_renderer_shader_manifest_compute_preprocessor_hash(
	const te4_renderer_shader_manifest *manifest)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	hash = te4_renderer_shader_manifest_hash_u64(hash,
		manifest->define_count);
	for (index = 0; index < manifest->define_count; ++index) {
		const te4_renderer_shader_manifest_define_info *define =
			&manifest->defines[index].info;
		size_t name_length = strlen(define->name);
		size_t replacement_length = strlen(define->replacement);
		hash = te4_renderer_shader_manifest_hash_u64(hash, name_length);
		hash = te4_renderer_shader_manifest_hash_bytes(hash, define->name,
			name_length);
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			replacement_length);
		hash = te4_renderer_shader_manifest_hash_bytes(hash,
			define->replacement, replacement_length);
	}
	return hash ? hash : UINT64_C(1);
}

static te4_renderer_bool te4_renderer_shader_manifest_is_sampler(
	te4_renderer_shader_value_type type)
{
	return type == TE4_RENDERER_SHADER_VALUE_SAMPLER_2D ||
		type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
}

static uint32_t te4_renderer_shader_manifest_align_up(uint32_t value,
	uint32_t alignment)
{
	uint32_t remainder = value % alignment;
	return remainder == 0 ? value : value + (alignment - remainder);
}

static te4_renderer_status te4_renderer_shader_manifest_std140_shape(
	const te4_renderer_shader_manifest_uniform_info *uniform,
	uint32_t *out_alignment,
	uint32_t *out_size,
	uint32_t *out_array_stride,
	uint32_t *out_matrix_stride)
{
	uint32_t alignment;
	uint32_t size;
	uint32_t matrix_stride = 0;
	uint32_t array_stride = 0;
	uint64_t total_size;

	if (out_alignment) *out_alignment = 0;
	if (out_size) *out_size = 0;
	if (out_array_stride) *out_array_stride = 0;
	if (out_matrix_stride) *out_matrix_stride = 0;
	if (!uniform || !out_alignment || !out_size || !out_array_stride ||
		!out_matrix_stride || te4_renderer_shader_manifest_is_sampler(
			uniform->type))
		return TE4_RENDERER_INVALID_ARGUMENT;
	switch (uniform->type) {
	case TE4_RENDERER_SHADER_VALUE_FLOAT:
		alignment = 4;
		size = 4;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC2:
		alignment = 8;
		size = 8;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC3:
		alignment = 16;
		size = 12;
		break;
	case TE4_RENDERER_SHADER_VALUE_VEC4:
		alignment = 16;
		size = 16;
		break;
	case TE4_RENDERER_SHADER_VALUE_MAT3:
		alignment = 16;
		matrix_stride = 16;
		size = 48;
		break;
	case TE4_RENDERER_SHADER_VALUE_MAT4:
		alignment = 16;
		matrix_stride = 16;
		size = 64;
		break;
	default:
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (uniform->is_array) {
		alignment = te4_renderer_shader_manifest_align_up(alignment, 16);
		array_stride = te4_renderer_shader_manifest_align_up(size, 16);
		total_size = (uint64_t)array_stride * uniform->array_length;
		if (total_size > UINT32_MAX) return TE4_RENDERER_UNSUPPORTED;
		size = (uint32_t)total_size;
	}
	*out_alignment = alignment;
	*out_size = size;
	*out_array_stride = array_stride;
	*out_matrix_stride = matrix_stride;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_shader_manifest_build_target_layout(
	te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	size_t stage_index;

	for (stage_index = 0; stage_index < 2; ++stage_index) {
		te4_renderer_shader_stage stage = stage_index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		te4_renderer_shader_stage_mask stage_mask =
			te4_renderer_shader_stage_mask_for(stage);
		te4_renderer_shader_manifest_uniform_block_info *block =
			&manifest->uniform_blocks[stage_index];
		uint32_t offset = 0;
		size_t uniform_index;

		memset(block, 0, sizeof(*block));
		block->stage = stage;
		block->uniform_slot = TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
		block->base_alignment = 16;
		for (uniform_index = 0; uniform_index < manifest->uniform_count;
			++uniform_index) {
			te4_renderer_shader_manifest_uniform_record *record =
				&manifest->uniforms[uniform_index];
			te4_renderer_shader_manifest_uniform_target_info *target =
				&record->targets[stage_index];
			uint32_t alignment;
			uint32_t size;
			uint32_t array_stride;
			uint32_t matrix_stride;
			te4_renderer_status status;

			if ((record->info.stages & stage_mask) == 0 ||
				te4_renderer_shader_manifest_is_sampler(record->info.type))
				continue;
			status = te4_renderer_shader_manifest_std140_shape(&record->info,
				&alignment, &size, &array_stride, &matrix_stride);
			if (status != TE4_RENDERER_OK ||
				offset > UINT32_MAX - (alignment - 1u)) {
				te4_renderer_shader_manifest_set_diagnostic_source(diagnostic,
					manifest->stages[stage_index].source_name);
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_TARGET_LAYOUT,
					record->locations[stage_index],
					"std140 member layout exceeds the target ABI range");
				return TE4_RENDERER_UNSUPPORTED;
			}
			offset = te4_renderer_shader_manifest_align_up(offset, alignment);
			if (size > TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES ||
				offset > TE4_RENDERER_SHADER_MANIFEST_MAX_UNIFORM_BLOCK_BYTES -
					size) {
				te4_renderer_shader_manifest_set_diagnostic_source(diagnostic,
					manifest->stages[stage_index].source_name);
				te4_renderer_shader_manifest_set_diagnostic(diagnostic,
					TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
					record->locations[stage_index],
					"per-stage std140 uniform block exceeds the manifest limit");
				return TE4_RENDERER_UNSUPPORTED;
			}
			memset(target, 0, sizeof(*target));
			target->stage = stage;
			target->uniform_slot = TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT;
			target->offset = offset;
			target->size = size;
			target->base_alignment = alignment;
			target->array_stride = array_stride;
			target->matrix_stride = matrix_stride;
			record->has_target[stage_index] = TE4_RENDERER_TRUE;
			offset += size;
		}
		if (offset != 0)
			offset = te4_renderer_shader_manifest_align_up(offset, 16);
		block->size = offset;
	}
	return TE4_RENDERER_OK;
}

static uint64_t te4_renderer_shader_manifest_compute_abi_hash(
	const te4_renderer_shader_manifest *manifest)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	hash = te4_renderer_shader_manifest_hash_u64(hash, manifest->version);
	hash = te4_renderer_shader_manifest_hash_u64(hash,
		manifest->target_abi_version);
	hash = te4_renderer_shader_manifest_hash_u64(hash, manifest->profile);
	hash = te4_renderer_shader_manifest_hash_u64(hash,
		manifest->preprocessor_hash);
	hash = te4_renderer_shader_manifest_hash_u64(hash,
		TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT);
	for (index = 0; index < 2; ++index) {
		const te4_renderer_shader_manifest_uniform_block_info *block =
			&manifest->uniform_blocks[index];
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			manifest->stages[index].present);
		hash = te4_renderer_shader_manifest_hash_u64(hash, block->stage);
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			block->uniform_slot);
		hash = te4_renderer_shader_manifest_hash_u64(hash, block->size);
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			block->base_alignment);
	}
	hash = te4_renderer_shader_manifest_hash_u64(hash,
		manifest->uniform_count);
	for (index = 0; index < manifest->uniform_count; ++index) {
		const te4_renderer_shader_manifest_uniform_info *uniform =
			&manifest->uniforms[index].info;
		size_t name_length = strlen(uniform->name);
		hash = te4_renderer_shader_manifest_hash_u64(hash, name_length);
		hash = te4_renderer_shader_manifest_hash_bytes(hash, uniform->name,
			name_length);
		hash = te4_renderer_shader_manifest_hash_u64(hash, uniform->type);
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			uniform->array_length);
		hash = te4_renderer_shader_manifest_hash_u64(hash,
			uniform->is_array);
		hash = te4_renderer_shader_manifest_hash_u64(hash, uniform->stages);
		{
			size_t stage_index;
			for (stage_index = 0; stage_index < 2; ++stage_index) {
				const te4_renderer_shader_manifest_uniform_target_info *target =
					&manifest->uniforms[index].targets[stage_index];
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					manifest->uniforms[index].has_target[stage_index]);
				if (!manifest->uniforms[index].has_target[stage_index])
					continue;
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->stage);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->uniform_slot);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->offset);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->size);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->base_alignment);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->array_stride);
				hash = te4_renderer_shader_manifest_hash_u64(hash,
					target->matrix_stride);
			}
		}
	}
	return hash ? hash : UINT64_C(1);
}

static void te4_renderer_shader_manifest_free(
	te4_renderer_shader_manifest *manifest)
{
	size_t index;

	if (!manifest) return;
	for (index = 0; index < manifest->uniform_count; ++index)
		free((char *)manifest->uniforms[index].info.name);
	for (index = 0; index < manifest->define_count; ++index) {
		free((char *)manifest->defines[index].info.name);
		free((char *)manifest->defines[index].info.replacement);
	}
	free(manifest->defines);
	free(manifest->uniforms);
	free(manifest->stages[0].source_name);
	free(manifest->stages[1].source_name);
	free(manifest->stages[0].source);
	free(manifest->stages[1].source);
	free(manifest->stages[0].active_bytes);
	free(manifest->stages[1].active_bytes);
	free(manifest);
}

te4_renderer_status te4_renderer_shader_manifest_create(
	const te4_renderer_shader_manifest_desc *desc,
	te4_renderer_shader_manifest **out_manifest,
	te4_renderer_shader_manifest_diagnostic *diagnostic)
{
	te4_renderer_shader_manifest *manifest;
	te4_renderer_bool seen_stage[2] = {
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE
	};
	size_t source_index;
	te4_renderer_status status;

	if (out_manifest) *out_manifest = NULL;
	te4_renderer_shader_manifest_clear_diagnostic(diagnostic);
	if (!desc || !out_manifest || !desc->sources ||
		desc->source_count == 0 || desc->source_count > 2 ||
		(desc->define_count != 0 && !desc->defines) ||
		desc->profile != TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1)
		return TE4_RENDERER_INVALID_ARGUMENT;
	for (source_index = 0; source_index < desc->source_count;
		++source_index) {
		const te4_renderer_shader_manifest_source_desc *source =
			&desc->sources[source_index];
		size_t stage_index;
		te4_renderer_shader_source_location location;

		memset(&location, 0, sizeof(location));
		location.stage = source->stage;
		location.line = 1;
		location.column = 1;
		if (!te4_renderer_shader_stage_is_valid(source->stage) ||
			!source->source || source->source_size == 0 ||
			source->source_size == SIZE_MAX ||
			memchr(source->source, '\0', source->source_size) != NULL)
			return TE4_RENDERER_INVALID_ARGUMENT;
		if (source->source_size >
			TE4_RENDERER_SHADER_MANIFEST_MAX_SOURCE_BYTES) {
			te4_renderer_shader_manifest_set_diagnostic_source(diagnostic,
				source->source_name);
			te4_renderer_shader_manifest_set_diagnostic(diagnostic,
				TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_SOURCE_LIMIT,
				location, "shader source exceeds manifest v2 size limit");
			return TE4_RENDERER_UNSUPPORTED;
		}
		stage_index = te4_renderer_shader_manifest_stage_index(source->stage);
		if (seen_stage[stage_index]) return TE4_RENDERER_INVALID_ARGUMENT;
		seen_stage[stage_index] = TE4_RENDERER_TRUE;
	}

	manifest = (te4_renderer_shader_manifest *)calloc(1, sizeof(*manifest));
	if (!manifest) return TE4_RENDERER_OUT_OF_MEMORY;
	manifest->ref_count = 1;
	manifest->version = TE4_RENDERER_SHADER_ABI_MANIFEST_VERSION;
	manifest->target_abi_version = TE4_RENDERER_SHADER_TARGET_ABI_VERSION;
	manifest->profile = desc->profile;
	te4_renderer_shader_manifest_set_diagnostic_source(diagnostic,
		"manifest-defines");
	status = te4_renderer_shader_manifest_prepare_defines(manifest, desc,
		diagnostic);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_shader_manifest_free(manifest);
		return status;
	}
	for (source_index = 0; source_index < desc->source_count;
		++source_index) {
		const te4_renderer_shader_manifest_source_desc *source =
			&desc->sources[source_index];
		size_t stage_index =
			te4_renderer_shader_manifest_stage_index(source->stage);
		te4_renderer_shader_manifest_stage_record *stage =
			&manifest->stages[stage_index];

		stage->source_name =
			te4_renderer_shader_manifest_copy_source_name(source->source_name);
		stage->source = (char *)malloc(source->source_size + 1u);
		stage->active_bytes = (uint8_t *)calloc(source->source_size, 1u);
		if (!stage->source_name || !stage->source || !stage->active_bytes) {
			te4_renderer_shader_manifest_free(manifest);
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
		memcpy(stage->source, source->source, source->source_size);
		stage->source[source->source_size] = '\0';
		stage->source_size = source->source_size;
		stage->present = TE4_RENDERER_TRUE;
		te4_renderer_shader_manifest_set_diagnostic_source(diagnostic,
			source->source_name);
		status = te4_renderer_shader_manifest_parse_source(manifest, source,
			diagnostic);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_manifest_free(manifest);
			return status;
		}
	}
	if (manifest->uniform_count > 1)
		qsort(manifest->uniforms, manifest->uniform_count,
			sizeof(*manifest->uniforms),
			te4_renderer_shader_manifest_compare_uniforms);
	manifest->preprocessor_hash =
		te4_renderer_shader_manifest_compute_preprocessor_hash(manifest);
	status = te4_renderer_shader_manifest_build_target_layout(manifest,
		diagnostic);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_shader_manifest_free(manifest);
		return status;
	}
	manifest->abi_hash =
		te4_renderer_shader_manifest_compute_abi_hash(manifest);
	*out_manifest = manifest;
	te4_renderer_shader_manifest_clear_diagnostic(diagnostic);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_shader_manifest_retain(
	te4_renderer_shader_manifest *manifest)
{
	if (!manifest) return TE4_RENDERER_INVALID_ARGUMENT;
	if (manifest->ref_count == UINT32_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	++manifest->ref_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_shader_manifest_release(
	te4_renderer_shader_manifest *manifest)
{
	if (!manifest) return;
	if (--manifest->ref_count != 0) return;
	te4_renderer_shader_manifest_free(manifest);
}

void te4_renderer_shader_manifest_destroy(
	te4_renderer_shader_manifest *manifest)
{
	te4_renderer_shader_manifest_release(manifest);
}

uint32_t te4_renderer_shader_manifest_ref_count(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->ref_count : 0;
}

uint32_t te4_renderer_shader_manifest_version(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->version : 0;
}

te4_renderer_shader_profile te4_renderer_shader_manifest_profile(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->profile : 0;
}

uint64_t te4_renderer_shader_manifest_abi_hash(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->abi_hash : 0;
}

uint64_t te4_renderer_shader_manifest_preprocessor_hash(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->preprocessor_hash : 0;
}

uint32_t te4_renderer_shader_manifest_target_abi_version(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->target_abi_version : 0;
}

size_t te4_renderer_shader_manifest_define_count(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->define_count : 0;
}

const te4_renderer_shader_manifest_define_info *
te4_renderer_shader_manifest_define_at(
	const te4_renderer_shader_manifest *manifest,
	size_t index)
{
	return manifest && index < manifest->define_count ?
		&manifest->defines[index].info : NULL;
}

size_t te4_renderer_shader_manifest_uniform_count(
	const te4_renderer_shader_manifest *manifest)
{
	return manifest ? manifest->uniform_count : 0;
}

const te4_renderer_shader_manifest_uniform_info *
te4_renderer_shader_manifest_uniform_at(
	const te4_renderer_shader_manifest *manifest,
	size_t index)
{
	return manifest && index < manifest->uniform_count ?
		&manifest->uniforms[index].info : NULL;
}

te4_renderer_bool te4_renderer_shader_manifest_find_uniform(
	const te4_renderer_shader_manifest *manifest,
	const char *name,
	size_t *out_index)
{
	size_t low = 0;
	size_t high;

	if (out_index) *out_index = SIZE_MAX;
	if (!manifest || !name) return TE4_RENDERER_FALSE;
	high = manifest->uniform_count;
	while (low < high) {
		size_t middle = low + (high - low) / 2u;
		int comparison = strcmp(name, manifest->uniforms[middle].info.name);
		if (comparison == 0) {
			if (out_index) *out_index = middle;
			return TE4_RENDERER_TRUE;
		}
		if (comparison < 0) high = middle;
		else low = middle + 1u;
	}
	return TE4_RENDERER_FALSE;
}

te4_renderer_bool te4_renderer_shader_manifest_uniform_location(
	const te4_renderer_shader_manifest *manifest,
	size_t uniform_index,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_source_location *out_location)
{
	size_t stage_index;
	const te4_renderer_shader_manifest_uniform_record *uniform;

	if (out_location) memset(out_location, 0, sizeof(*out_location));
	if (!manifest || uniform_index >= manifest->uniform_count ||
		!te4_renderer_shader_stage_is_valid(stage) || !out_location)
		return TE4_RENDERER_FALSE;
	stage_index = te4_renderer_shader_manifest_stage_index(stage);
	uniform = &manifest->uniforms[uniform_index];
	if (!uniform->has_location[stage_index]) return TE4_RENDERER_FALSE;
	*out_location = uniform->locations[stage_index];
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool te4_renderer_shader_manifest_uniform_target(
	const te4_renderer_shader_manifest *manifest,
	size_t uniform_index,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_manifest_uniform_target_info *out_target)
{
	size_t stage_index;
	const te4_renderer_shader_manifest_uniform_record *uniform;

	if (out_target) memset(out_target, 0, sizeof(*out_target));
	if (!manifest || uniform_index >= manifest->uniform_count ||
		!te4_renderer_shader_stage_is_valid(stage) || !out_target)
		return TE4_RENDERER_FALSE;
	stage_index = te4_renderer_shader_manifest_stage_index(stage);
	uniform = &manifest->uniforms[uniform_index];
	if (!uniform->has_target[stage_index]) return TE4_RENDERER_FALSE;
	*out_target = uniform->targets[stage_index];
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool te4_renderer_shader_manifest_uniform_block(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_manifest_uniform_block_info *out_block)
{
	size_t stage_index;

	if (out_block) memset(out_block, 0, sizeof(*out_block));
	if (!manifest || !te4_renderer_shader_stage_is_valid(stage) ||
		!out_block)
		return TE4_RENDERER_FALSE;
	stage_index = te4_renderer_shader_manifest_stage_index(stage);
	if (!manifest->stages[stage_index].present) return TE4_RENDERER_FALSE;
	*out_block = manifest->uniform_blocks[stage_index];
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool te4_renderer_shader_manifest_contains_stage(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage)
{
	if (!manifest || !te4_renderer_shader_stage_is_valid(stage))
		return TE4_RENDERER_FALSE;
	return manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].present;
}

const char *te4_renderer_shader_manifest_stage_source_name(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage)
{
	if (!manifest || !te4_renderer_shader_stage_is_valid(stage)) return NULL;
	if (!manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].present)
		return NULL;
	return manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].source_name;
}

const char *te4_renderer_shader_manifest_stage_source(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage)
{
	if (!manifest || !te4_renderer_shader_stage_is_valid(stage)) return NULL;
	if (!manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].present)
		return NULL;
	return manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].source;
}

size_t te4_renderer_shader_manifest_stage_source_size(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage)
{
	if (!manifest || !te4_renderer_shader_stage_is_valid(stage)) return 0;
	if (!manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].present)
		return 0;
	return manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)].source_size;
}

te4_renderer_bool te4_renderer_shader_manifest_stage_byte_is_active(
	const te4_renderer_shader_manifest *manifest,
	te4_renderer_shader_stage stage,
	size_t byte_offset)
{
	const te4_renderer_shader_manifest_stage_record *record;

	if (!manifest || !te4_renderer_shader_stage_is_valid(stage))
		return TE4_RENDERER_FALSE;
	record = &manifest->stages[
		te4_renderer_shader_manifest_stage_index(stage)];
	return record->present && record->active_bytes &&
		byte_offset < record->source_size && record->active_bytes[byte_offset] ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

te4_renderer_bool te4_renderer_shader_manifest_matches_stage_artifact(
	const te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_stage_artifact *artifact)
{
	const te4_renderer_shader_manifest_stage_record *stage;
	te4_renderer_shader_stage artifact_stage;

	if (!manifest || !artifact ||
		te4_renderer_shader_stage_artifact_profile(artifact) !=
			manifest->profile)
		return TE4_RENDERER_FALSE;
	artifact_stage = te4_renderer_shader_stage_artifact_stage(artifact);
	if (!te4_renderer_shader_stage_is_valid(artifact_stage))
		return TE4_RENDERER_FALSE;
	stage = &manifest->stages[
		te4_renderer_shader_manifest_stage_index(artifact_stage)];
	return stage->present &&
		strcmp(stage->source_name,
			te4_renderer_shader_stage_artifact_source_name(artifact)) == 0 &&
		stage->source_size ==
			te4_renderer_shader_stage_artifact_source_size(artifact) &&
		memcmp(stage->source,
			te4_renderer_shader_stage_artifact_source(artifact),
			stage->source_size) == 0;
}
