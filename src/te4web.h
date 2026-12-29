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
#ifndef _TE4_TE4WEB_H_
#define _TE4_TE4WEB_H_

struct te4_renderer_context;

extern void te4_web_load();
extern void te4_web_init(lua_State *L);
extern void te4_web_update(lua_State *L);
extern void te4_web_terminate();
extern void te4_web_renderer_context_will_destroy(
	struct te4_renderer_context *context);
extern int browsers_count;

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
extern void *te4_web_renderer_selftest_create_frame(int width, int height);
extern void te4_web_renderer_selftest_update_frame(void *frame, int width,
	int height, const void *pixels);
extern int te4_web_renderer_selftest_draw_frame(void *frame, float x, float y,
	float width, float height);
extern void te4_web_renderer_selftest_close_frame(void *frame);
extern void te4_web_renderer_selftest_shutdown_frames(void);
#endif

#endif
