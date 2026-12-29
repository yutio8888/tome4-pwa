#ifndef TE4_RENDERER_SDL_GPU_SPIRV_H
#define TE4_RENDERER_SDL_GPU_SPIRV_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/renderer.h"
#include "renderer/shader.h"

/*
 * Private helper for sdl_gpu_backend.c only.
 * Compiles normalized Vulkan 1.0 GLSL 450 source into SPIR-V words without
 * leaking shaderc or GPU backend headers outside backend/sdl_gpu/.
 */
typedef struct te4_sdl_gpu_spirv_compiler te4_sdl_gpu_spirv_compiler;

te4_sdl_gpu_spirv_compiler *te4_sdl_gpu_spirv_compiler_create(
	te4_renderer_error *error);
void te4_sdl_gpu_spirv_compiler_destroy(
	te4_sdl_gpu_spirv_compiler *compiler);

/*
 * On success, allocates *out_words via malloc (caller must free) and sets
 * *out_byte_size (a non-zero multiple of 4 with valid SPIR-V magic).
 */
te4_renderer_status te4_sdl_gpu_spirv_compile(
	te4_sdl_gpu_spirv_compiler *compiler,
	te4_renderer_shader_stage stage,
	const char *source_name,
	const char *entrypoint,
	const char *source,
	size_t source_size,
	uint32_t **out_words,
	size_t *out_byte_size,
	te4_renderer_error *error);

#endif
