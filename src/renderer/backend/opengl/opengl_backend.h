#ifndef TE4_RENDERER_OPENGL_BACKEND_H
#define TE4_RENDERER_OPENGL_BACKEND_H

#include "renderer/renderer_backend.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Platform bootstrap passes the existing SDL window as an opaque pointer. */
te4_renderer_backend_desc te4_renderer_opengl_backend_desc(
	void *native_window);

/* Reset transitional tgl.h binding cache on OpenGL context destroy/recreate. */
void te4_renderer_opengl_legacy_cache_reset(void);

#ifdef __cplusplus
}
#endif

#endif
