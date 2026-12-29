#include "renderer/backend/sdl_gpu/sdl_gpu_spirv.h"

#include <shaderc/shaderc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/renderer_backend.h"

#define TE4_SDL_GPU_MAX_SPIRV_BYTES (16u * 1024u * 1024u)
#define TE4_SDL_GPU_SPIRV_MAGIC UINT32_C(0x07230203)

struct te4_sdl_gpu_spirv_compiler {
	shaderc_compiler_t handle;
	shaderc_compile_options_t options;
};

te4_sdl_gpu_spirv_compiler *te4_sdl_gpu_spirv_compiler_create(
	te4_renderer_error *error)
{
	te4_sdl_gpu_spirv_compiler *compiler;

	compiler = (te4_sdl_gpu_spirv_compiler *)calloc(1, sizeof(*compiler));
	if (!compiler) {
		te4_renderer_error_set(error,
			"out of memory allocating SDL_GPU SPIR-V compiler");
		return NULL;
	}
	compiler->handle = shaderc_compiler_initialize();
	if (!compiler->handle) {
		free(compiler);
		te4_renderer_error_set(error,
			"failed to initialize libshaderc compiler");
		return NULL;
	}
	compiler->options = shaderc_compile_options_initialize();
	if (!compiler->options) {
		shaderc_compiler_release(compiler->handle);
		free(compiler);
		te4_renderer_error_set(error,
			"failed to initialize libshaderc compile options");
		return NULL;
	}
	shaderc_compile_options_set_source_language(
		compiler->options, shaderc_source_language_glsl);
	shaderc_compile_options_set_target_env(
		compiler->options, shaderc_target_env_vulkan,
		shaderc_env_version_vulkan_1_0);
	shaderc_compile_options_set_optimization_level(
		compiler->options, shaderc_optimization_level_zero);
	return compiler;
}

void te4_sdl_gpu_spirv_compiler_destroy(
	te4_sdl_gpu_spirv_compiler *compiler)
{
	if (!compiler) return;
	if (compiler->options) shaderc_compile_options_release(compiler->options);
	if (compiler->handle) shaderc_compiler_release(compiler->handle);
	free(compiler);
}

te4_renderer_status te4_sdl_gpu_spirv_compile(
	te4_sdl_gpu_spirv_compiler *compiler,
	te4_renderer_shader_stage stage,
	const char *source_name,
	const char *entrypoint,
	const char *source,
	size_t source_size,
	uint32_t **out_words,
	size_t *out_byte_size,
	te4_renderer_error *error)
{
	shaderc_shader_kind kind;
	shaderc_compilation_result_t result;
	shaderc_compilation_status status;
	const char *bytes;
	size_t length;
	uint32_t magic;
	uint32_t *words;

	if (out_words) *out_words = NULL;
	if (out_byte_size) *out_byte_size = 0;
	if (!compiler || !compiler->handle || !compiler->options ||
		!source || source_size == 0 || !entrypoint || !entrypoint[0] ||
		!out_words || !out_byte_size) {
		te4_renderer_error_set(error,
			"invalid arguments to SDL_GPU SPIR-V compiler");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (stage == TE4_RENDERER_SHADER_STAGE_VERTEX) {
		kind = shaderc_glsl_vertex_shader;
	} else if (stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT) {
		kind = shaderc_glsl_fragment_shader;
	} else {
		te4_renderer_error_set(error,
			"unsupported shader stage for SDL_GPU SPIR-V compilation");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!source_name || !source_name[0]) {
		source_name = stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			"normalized.vert" : "normalized.frag";
	}
	result = shaderc_compile_into_spv(
		compiler->handle, source, source_size, kind, source_name,
		entrypoint, compiler->options);
	if (!result) {
		te4_renderer_error_set(error,
			"libshaderc returned null compilation result");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	status = shaderc_result_get_compilation_status(result);
	if (status != shaderc_compilation_status_success) {
		const char *msg = shaderc_result_get_error_message(result);
		char buf[TE4_RENDERER_ERROR_CAPACITY];
		snprintf(buf, sizeof(buf), "SPIR-V compile failed (%s): %s",
			source_name, (msg && msg[0]) ? msg : "unknown error");
		te4_renderer_error_set(error, buf);
		shaderc_result_release(result);
		/* A source diagnostic is local to this program. Compiler and
		 * infrastructure faults must still fail the device context. */
		if (status == shaderc_compilation_status_compilation_error ||
			status == shaderc_compilation_status_validation_error)
			return TE4_RENDERER_UNSUPPORTED;
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	bytes = shaderc_result_get_bytes(result);
	length = shaderc_result_get_length(result);
	if (!bytes || length < 20u || length > TE4_SDL_GPU_MAX_SPIRV_BYTES ||
		(length % 4u) != 0u) {
		shaderc_result_release(result);
		te4_renderer_error_set(error,
			"libshaderc emitted malformed or oversized SPIR-V");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	memcpy(&magic, bytes, sizeof(magic));
	if (magic != TE4_SDL_GPU_SPIRV_MAGIC) {
		shaderc_result_release(result);
		te4_renderer_error_set(error,
			"libshaderc emitted invalid SPIR-V magic word");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	words = (uint32_t *)malloc(length);
	if (!words) {
		shaderc_result_release(result);
		te4_renderer_error_set(error,
			"out of memory copying compiled SPIR-V bytecode");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	memcpy(words, bytes, length);
	shaderc_result_release(result);
	*out_words = words;
	*out_byte_size = length;
	return TE4_RENDERER_OK;
}
