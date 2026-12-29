#ifndef TE4_RENDERER_SDL_GPU_BACKEND_H
#define TE4_RENDERER_SDL_GPU_BACKEND_H

#include "renderer/renderer_backend.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Platform bootstrap passes an SDL_Window created WITHOUT SDL_WINDOW_OPENGL
 * (and on Vulkan platforms optionally with SDL_WINDOW_VULKAN) as an opaque
 * pointer. No SDL_GPU types or headers are exposed here.
 */
te4_renderer_backend_desc te4_renderer_sdl_gpu_backend_desc(
	void *native_window);

#ifdef __cplusplus
}
#endif

#endif
