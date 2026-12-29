#ifndef TE4_TSDL_H
#define TE4_TSDL_H

#include <SDL3/SDL.h>
#include <SDL3_ttf/SDL_ttf.h>
#include <SDL3_image/SDL_image.h>

/* The PWA supplies a single unmodified Micro Hei collection. Keep input boxes
 * and the terminal on its mono face at both logical and high DPI sizes. */
static inline TTF_Font *te4_open_font_io(const char *name, SDL_IOStream *src, float size)
{
#ifdef __EMSCRIPTEN__
    if (SDL_strcmp(name, "/data/font/zh_hans/WenQuanYiMicroHeiMono.ttf") == 0 ||
        SDL_strcmp(name, "/data/font/DroidSansMono.ttf") == 0 ||
        SDL_strcmp(name, "/data/font/Salsa-Mono.ttf") == 0 ||
        SDL_strcmp(name, "/data/font/VeraMono.ttf") == 0 ||
        SDL_strcmp(name, "/data/font/VeraMoBd.ttf") == 0) {
        SDL_PropertiesID props = SDL_CreateProperties();
        if (!props ||
            !SDL_SetPointerProperty(props, TTF_PROP_FONT_CREATE_IOSTREAM_POINTER, src) ||
            !SDL_SetBooleanProperty(props, TTF_PROP_FONT_CREATE_IOSTREAM_AUTOCLOSE_BOOLEAN, true) ||
            !SDL_SetFloatProperty(props, TTF_PROP_FONT_CREATE_SIZE_FLOAT, size) ||
            !SDL_SetNumberProperty(props, TTF_PROP_FONT_CREATE_FACE_NUMBER, 1)) {
            if (props) SDL_DestroyProperties(props);
            SDL_CloseIO(src);
            return NULL;
        }
        TTF_Font *result = TTF_OpenFontWithProperties(props);
        SDL_DestroyProperties(props);
        return result;
    }
#else
    (void)name;
#endif
    return TTF_OpenFontIO(src, true, size);
}

#endif
