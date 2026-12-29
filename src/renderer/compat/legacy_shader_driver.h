#ifndef TE4_RENDERER_COMPAT_LEGACY_SHADER_DRIVER_H
#define TE4_RENDERER_COMPAT_LEGACY_SHADER_DRIVER_H

#include <stdint.h>

#include "renderer/shader.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Temporary migration adapter for the existing driver-compiled Lua Shader
 * facade. The compatibility frontend treats native reflection values as
 * opaque integer tokens; only the current OpenGL backend interprets them.
 * R12a uses source declarations for supported programs. These entry points
 * remain only for the native-only fallback of sources that the current
 * versioned profile rejects; later R12 phases shrink that fallback set.
 */
te4_renderer_bool te4_renderer_legacy_shader_driver_value_type(
	uint32_t native_type_token,
	te4_renderer_shader_value_type *out_type);
int te4_renderer_legacy_shader_driver_active_uniform_name_capacity(
	uint32_t native_program_token);
int te4_renderer_legacy_shader_driver_uniform_location(
	uint32_t native_program_token,
	const char *logical_name);
void te4_renderer_legacy_shader_driver_set_sampler_unit(
	int native_location_token,
	int logical_texture_unit);

#ifdef __cplusplus
}
#endif

#endif
