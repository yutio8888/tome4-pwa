/*
 * Lua VM integration owned by T-Engine.
 *
 * Keep all PhysFS loading and compatibility policy here. In particular, do
 * not patch the vendored LuaJIT sources: the staged LuaJIT archive must stay
 * byte-for-byte reproducible from the pinned upstream commit.
 */
#include "lua_runtime.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "lualib.h"
#include "physfs.h"

#define TE4_STRINGIFY_INNER(value) #value
#define TE4_STRINGIFY(value) TE4_STRINGIFY_INNER(value)

#ifdef TE4_USE_LUAJIT
#include "luajit.h"
#ifndef TE4_LUAJIT_UPSTREAM_COMMIT
#error TE4_LUAJIT_UPSTREAM_COMMIT must identify the staged LuaJIT source
#endif
#define TE4_VM_NAME "luajit"
#define TE4_VM_VERSION "2.1"
#define TE4_VM_UPSTREAM TE4_STRINGIFY(TE4_LUAJIT_UPSTREAM_COMMIT)
#else
#define TE4_VM_NAME "lua"
#define TE4_VM_VERSION "5.1"
#define TE4_VM_UPSTREAM "none"
#endif

typedef struct te4_physfs_reader {
	PHYSFS_File *file;
	char buffer[LUAL_BUFFERSIZE];
	char error[256];
} te4_physfs_reader;

static const char *te4_lua_role_name(te4_lua_state_role role)
{
	switch (role) {
	case TE4_LUA_STATE_MAIN: return "main";
	case TE4_LUA_STATE_PROFILE: return "profile";
	case TE4_LUA_STATE_PARTICLE: return "particle";
	case TE4_LUA_STATE_RUNNER: return "runner";
	case TE4_LUA_STATE_SELFTEST: return "selftest";
	default: return "unknown";
	}
}

static const char *te4_physfs_read(lua_State *L, void *opaque, size_t *size)
{
	te4_physfs_reader *reader = (te4_physfs_reader *)opaque;
	PHYSFS_sint64 count;
	(void)L;

	if (reader->error[0] != '\0' || PHYSFS_eof(reader->file)) {
		*size = 0;
		return NULL;
	}
	count = PHYSFS_read(reader->file, reader->buffer, 1,
		(PHYSFS_uint32)sizeof(reader->buffer));
	if (count < 0) {
		const char *reason = PHYSFS_getLastError();
		snprintf(reader->error, sizeof(reader->error), "%s",
			reason ? reason : "unknown PhysFS error");
		*size = 0;
		return NULL;
	}
	*size = (size_t)count;
	return count > 0 ? reader->buffer : NULL;
}

int te4_lua_loadfilex(lua_State *L, const char *pathname, const char *mode)
{
	te4_physfs_reader reader;
	int chunkname_index;
	int status;
	const char *reason;

	if (!pathname) {
		lua_pushliteral(L, "cannot load from stdin: T-Engine only loads Lua files through PhysFS");
		return LUA_ERRFILE;
	}

	memset(&reader, 0, sizeof(reader));
	reader.file = PHYSFS_openRead(pathname);
	if (!reader.file) {
		reason = PHYSFS_getLastError();
		lua_pushfstring(L, "cannot open %s: %s", pathname,
			reason ? reason : "unknown PhysFS error");
		return LUA_ERRFILE;
	}

	chunkname_index = lua_gettop(L) + 1;
	lua_pushfstring(L, "@%s", pathname);
#ifdef TE4_USE_LUAJIT
	status = lua_loadx(L, te4_physfs_read, &reader,
		lua_tostring(L, chunkname_index), mode);
#else
	(void)mode;
	status = lua_load(L, te4_physfs_read, &reader,
		lua_tostring(L, chunkname_index));
#endif
	PHYSFS_close(reader.file);

	if (reader.error[0] != '\0') {
		lua_settop(L, chunkname_index - 1);
		lua_pushfstring(L, "cannot read %s: %s", pathname, reader.error);
		return LUA_ERRFILE;
	}
	lua_remove(L, chunkname_index);
	return status;
}

static void te4_open_library(lua_State *L, const char *name,
	lua_CFunction open_function)
{
	lua_pushcfunction(L, open_function);
	lua_pushstring(L, name);
	lua_call(L, 1, 0);
}

void te4_lua_open_libraries(lua_State *L, bool allow_generic_io)
{
	te4_open_library(L, "", luaopen_base);
	te4_open_library(L, LUA_LOADLIBNAME, luaopen_package);
	te4_open_library(L, LUA_TABLIBNAME, luaopen_table);
	if (allow_generic_io) te4_open_library(L, LUA_IOLIBNAME, luaopen_io);
	te4_open_library(L, LUA_OSLIBNAME, luaopen_os);
	te4_open_library(L, LUA_STRLIBNAME, luaopen_string);
	te4_open_library(L, LUA_MATHLIBNAME, luaopen_math);
	te4_open_library(L, LUA_DBLIBNAME, luaopen_debug);

#ifdef TE4_USE_LUAJIT
	te4_open_library(L, LUA_BITLIBNAME, luaopen_bit);
	te4_open_library(L, LUA_JITLIBNAME, luaopen_jit);

	/* Match upstream luaL_openlibs(): FFI is available through require(). */
	luaL_findtable(L, LUA_REGISTRYINDEX, "_PRELOAD", 1);
	lua_pushcfunction(L, luaopen_ffi);
	lua_setfield(L, -2, LUA_FFILIBNAME);
	lua_pop(L, 1);
#endif

	if (!allow_generic_io) {
		lua_pushnil(L);
		lua_setglobal(L, LUA_IOLIBNAME);
		lua_getfield(L, LUA_REGISTRYINDEX, "_LOADED");
		if (lua_istable(L, -1)) {
			lua_pushnil(L);
			lua_setfield(L, -2, LUA_IOLIBNAME);
		}
		lua_pop(L, 1);
	}
}

static int te4_lua_global_loadfile(lua_State *L)
{
	const char *pathname = luaL_checkstring(L, 1);
	const char *mode = luaL_optstring(L, 2, NULL);
	int status;

	lua_settop(L, 2);
	status = te4_lua_loadfilex(L, pathname, mode);
	if (status == 0) return 1;
	lua_pushnil(L);
	lua_insert(L, -2);
	return 2;
}

static int te4_lua_global_dofile(lua_State *L)
{
	const char *pathname = luaL_checkstring(L, 1);
	int status;

	lua_settop(L, 1);
	status = te4_lua_loadfilex(L, pathname, NULL);
	if (status != 0) return lua_error(L);
	lua_remove(L, 1);
	lua_call(L, 0, LUA_MULTRET);
	return lua_gettop(L);
}

static char *te4_module_name(const char *name)
{
	size_t length = strlen(name);
	size_t index;
	char *converted = (char *)malloc(length + 1);
	if (!converted) return NULL;
	for (index = 0; index < length; ++index)
		converted[index] = name[index] == '.' ? '/' : name[index];
	converted[length] = '\0';
	return converted;
}

static char *te4_expand_template(const char *first, const char *last,
	const char *module)
{
	size_t template_length = (size_t)(last - first);
	size_t module_length = strlen(module);
	size_t marks = 0;
	size_t index;
	size_t length;
	char *result;
	char *output;

	for (index = 0; index < template_length; ++index)
		if (first[index] == '?') ++marks;
	if (marks != 0 && module_length > ((size_t)-1 - template_length) / marks)
		return NULL;
	length = template_length + marks * module_length;
	if (length < marks) return NULL;
	length -= marks;
	result = (char *)malloc(length + 1);
	if (!result) return NULL;

	output = result;
	for (index = 0; index < template_length; ++index) {
		if (first[index] == '?') {
			memcpy(output, module, module_length);
			output += module_length;
		} else {
			*output++ = first[index];
		}
	}
	*output = '\0';
	return result;
}

static int te4_lua_physfs_searcher(lua_State *L)
{
	const char *name = luaL_checkstring(L, 1);
	const char *path_value;
	const char *cursor;
	char *module;
	luaL_Buffer errors;

	module = te4_module_name(name);
	if (!module) return luaL_error(L, "out of memory while resolving module '%s'", name);

	lua_getglobal(L, "package");
	lua_getfield(L, -1, "path");
	path_value = lua_tostring(L, -1);
	if (!path_value) {
		free(module);
		return luaL_error(L, "package.path must be a string");
	}
	/* Keep the package path alive while its string pointer is in use. */
	luaL_buffinit(L, &errors);
	cursor = path_value;
	for (;;) {
		const char *separator = strchr(cursor, ';');
		const char *last = separator ? separator : cursor + strlen(cursor);
		char *filename = te4_expand_template(cursor, last, module);
		const char *physfs_name;
		if (!filename) {
			free(module);
			return luaL_error(L, "out of memory while resolving module '%s'", name);
		}
		physfs_name = (filename[0] == '.' && filename[1] == '/') ? filename + 2 : filename;
		if (PHYSFS_exists(physfs_name) && !PHYSFS_isDirectory(physfs_name)) {
			int status = te4_lua_loadfilex(L, physfs_name, NULL);
			if (status != 0) {
				const char *load_error = lua_tostring(L, -1);
				free(filename);
				free(module);
				return luaL_error(L, "error loading module '%s': %s", name,
					load_error ? load_error : "unknown error");
			}
			free(filename);
			free(module);
			return 1;
		}
		lua_pushfstring(L, "\n\tno PhysFS file '%s'", physfs_name);
		luaL_addvalue(&errors);
		free(filename);
		if (!separator) break;
		cursor = separator + 1;
	}
	free(module);
	luaL_pushresult(&errors);
	return 1;
}

static int te4_install_package_loaders(lua_State *L)
{
	int package_index;
	int old_loaders_index;
	int preload_index;

	lua_getglobal(L, "package");
	if (!lua_istable(L, -1)) {
		lua_pop(L, 1);
		lua_pushliteral(L, "package library was not initialized");
		return LUA_ERRRUN;
	}
	package_index = lua_gettop(L);
	lua_getfield(L, package_index, "loaders");
	old_loaders_index = lua_gettop(L);
	if (!lua_istable(L, old_loaders_index)) {
		lua_settop(L, package_index - 1);
		lua_pushliteral(L, "package.loaders was not initialized");
		return LUA_ERRRUN;
	}
	lua_rawgeti(L, old_loaders_index, 1);
	preload_index = lua_gettop(L);
	if (!lua_isfunction(L, preload_index)) {
		lua_settop(L, package_index - 1);
		lua_pushliteral(L, "package preload loader is missing");
		return LUA_ERRRUN;
	}

	lua_createtable(L, 2, 0);
	lua_pushvalue(L, preload_index);
	lua_rawseti(L, -2, 1);
	lua_pushcfunction(L, te4_lua_physfs_searcher);
	lua_rawseti(L, -2, 2);
	lua_setfield(L, package_index, "loaders");
	lua_settop(L, package_index - 1);
	return 0;
}

int te4_lua_install_runtime_compat(lua_State *L)
{
	static const char table_sort_compat[] =
		"local native_sort = table.sort\n"
		"table.sort = function(list, comparator)\n"
		"  if type(comparator) == 'string' then\n"
		"    local field = comparator\n"
		"    return native_sort(list, function(a, b) return a[field] < b[field] end)\n"
		"  end\n"
		"  return native_sort(list, comparator)\n"
		"end\n";
	int status;

	lua_pushcfunction(L, te4_lua_global_loadfile);
	lua_setglobal(L, "loadfile");
	lua_pushcfunction(L, te4_lua_global_dofile);
	lua_setglobal(L, "dofile");

	status = te4_install_package_loaders(L);
	if (status != 0) return status;
	status = luaL_loadbuffer(L, table_sort_compat,
		sizeof(table_sort_compat) - 1, "=te4-table-sort-compat");
	if (status != 0) return status;
	return lua_pcall(L, 0, 0, 0);
}

bool te4_lua_is_gc64(lua_State *L)
{
#ifdef TE4_USE_LUAJIT
	int top = lua_gettop(L);
	bool enabled = FALSE;
	lua_getglobal(L, "require");
	lua_pushliteral(L, "ffi");
	if (lua_pcall(L, 1, 1, 0) == 0 && lua_istable(L, -1)) {
		lua_getfield(L, -1, "abi");
		lua_pushliteral(L, "gc64");
		if (lua_pcall(L, 1, 1, 0) == 0) enabled = lua_toboolean(L, -1) != 0;
	}
	lua_settop(L, top);
	return enabled;
#else
	(void)L;
	return FALSE;
#endif
}

static bool te4_lua_jit_enabled(lua_State *L)
{
#ifdef TE4_USE_LUAJIT
	int top = lua_gettop(L);
	bool enabled = FALSE;
	lua_getglobal(L, "jit");
	if (lua_istable(L, -1)) {
		lua_getfield(L, -1, "status");
		if (lua_pcall(L, 0, 1, 0) == 0) enabled = lua_toboolean(L, -1) != 0;
	}
	lua_settop(L, top);
	return enabled;
#else
	(void)L;
	return FALSE;
#endif
}

static void te4_lua_log_runtime(lua_State *L, te4_lua_state_role role)
{
#ifdef TE4_USE_LUAJIT
	int top = lua_gettop(L);
	const char *version = LUAJIT_VERSION;
	const char *arch = "unknown";
	lua_getglobal(L, "jit");
	if (lua_istable(L, -1)) {
		lua_getfield(L, -1, "version");
		if (lua_isstring(L, -1)) version = lua_tostring(L, -1);
		lua_pop(L, 1);
		lua_getfield(L, -1, "arch");
		if (lua_isstring(L, -1)) arch = lua_tostring(L, -1);
	}
	printf("Lua runtime [%s]: %s; upstream=%s; arch=%s; gc64=%s; jit=%s\n",
		te4_lua_role_name(role), version, TE4_VM_UPSTREAM, arch,
		te4_lua_is_gc64(L) ? "yes" : "no",
		te4_lua_jit_enabled(L) ? "on" : "off");
	lua_settop(L, top);
#else
	printf("Lua runtime [%s]: %s; gc64=no; jit=unavailable\n",
		te4_lua_role_name(role), LUA_VERSION);
#endif
}

static bool te4_lua_disable_jit_flag = FALSE;

void te4_lua_set_disable_jit(bool disable)
{
	te4_lua_disable_jit_flag = disable ? TRUE : FALSE;
}

bool te4_lua_is_disable_jit(void)
{
	if (te4_lua_disable_jit_flag) return TRUE;
	const char *env = getenv("TE4_DISABLE_JIT");
	return (env && strcmp(env, "1") == 0) ? TRUE : FALSE;
}

lua_State *te4_lua_new_state(te4_lua_state_role role)
{
	lua_State *L = luaL_newstate();
	int status;
	bool allow_generic_io = FALSE;
	bool disable_jit = te4_lua_is_disable_jit();
	if (!L) return NULL;
#ifdef TE4_LUA_ALLOW_GENERIC_IO
	allow_generic_io = TRUE;
#endif
	te4_lua_open_libraries(L, allow_generic_io);
	if (disable_jit) {
		lua_pushboolean(L, 1);
		lua_setglobal(L, "__TE4_DISABLE_JIT");
#ifdef TE4_USE_LUAJIT
		luaJIT_setmode(L, 0, LUAJIT_MODE_ENGINE | LUAJIT_MODE_OFF);
#endif
		printf("[LUAJIT] Safe mode: JIT disabled by native flag [%s]\n",
			te4_lua_role_name(role));
	}
	status = te4_lua_install_runtime_compat(L);
	if (status != 0) {
		fprintf(stderr, "failed to initialize Lua runtime [%s]: %s\n",
			te4_lua_role_name(role), lua_tostring(L, -1));
		lua_close(L);
		return NULL;
	}
	te4_lua_log_runtime(L, role);
	return L;
}

const char *te4_lua_vm_name(void)
{
	return TE4_VM_NAME;
}

const char *te4_lua_vm_version(void)
{
	return TE4_VM_VERSION;
}

const char *te4_lua_upstream_commit(void)
{
	return TE4_VM_UPSTREAM;
}
