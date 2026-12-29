/*
	TE4 - T-Engine 4
	Copyright (C) 2009 - 2018 Nicolas Casalini

	This program is free software: you can redistribute it and/or modify
	it under the terms of the GNU General Public License as published by
	the Free Software Foundation, either version 3 of the License, or
	(at your option) any later version.

	This program is distributed in the hope that it will be useful,
	but WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
	GNU General Public License for more details.

	You should have received a copy of the GNU General Public License
	along with this program.  If not, see <http://www.gnu.org/licenses/>.

	Nicolas Casalini "DarkGod"
	darkgod@te4.org
*/
#ifndef _CORELUA_H_
#define _CORELUA_H_

#include <stdbool.h>
#include <stdint.h>
#include "tgl.h"
#include "renderer/renderer.h"

typedef struct
{
	GLuint fbo;
	GLuint *textures;
	GLenum *buffers;
	int nbt;
	int w, h;
	float coord_w, coord_h;
} lua_fbo;

typedef struct
{
	int nb, size;
	GLfloat *vertices;
	GLfloat *colors;
	GLfloat *textures;
} lua_vertexes;

struct SDL_Surface;
extern int luaopen_core(lua_State *L);
extern int init_blank_surface();
extern void make_texture_for_surface(struct SDL_Surface *s, int *fw, int *fh, bool clamp);
extern void copy_surface_to_texture(struct SDL_Surface *s);
extern void renderer_compat_legacy_texture_provenance_reset(void);
extern void renderer_compat_legacy_texture_unit_invalidate(uint32_t logical_unit);
extern void renderer_invalidate_legacy_native_texture_handle(te4_renderer_handle texture);

#endif
