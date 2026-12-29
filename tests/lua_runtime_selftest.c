#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"
#include "lua_runtime.h"
#include "map_z_dispatch.h"
#include "lua_serial_format.h"
#include "physfs.h"

static int failures = 0;

static void check(int condition, const char *description)
{
	if (condition) return;
	fprintf(stderr, "SELFTEST FAIL: %s\n", description);
	++failures;
}

/* Exercise the production stack contract without a window or GPU. */
static void run_z_dispatch_checks(lua_State *L)
{
	int top = lua_gettop(L);
	lua_settop(L, 6);
	lua_newtable(L);
	check(map_empty_z_prefix(L, 3) == 0, "legacy seven arguments");
	lua_pushlightuserdata(L, &map_z_hint_key);
	if (luaL_loadstring(L, "local z,k,f=...; assert(k==4); return f") != 0) {
		check(0, "load z callback");
		lua_settop(L, top);
		return;
	}
	lua_pushnumber(L, 1.5);
	check(map_empty_z_prefix(L, 3) == 0, "fractional hint");
	lua_pop(L, 1);
	lua_pushinteger(L, 3);
	check(map_empty_z_prefix(L, 2) == 0, "out of range hint");
	int prefix = map_empty_z_prefix(L, 3);
	lua_pushvalue(L, 9);
	check(prefix == 3 && !map_dispatch_z(L, &prefix, 0, 4) &&
		lua_gettop(L) == 11 && lua_isboolean(L, -1) && lua_toboolean(L, -1),
		"skipped layer returns stock true");
	lua_settop(L, 10);
	luaL_loadstring(L, "error('replacement')");
	check(map_dispatch_z(L, &prefix, 1, 4) && !prefix && lua_gettop(L) == 11,
		"replacement error disables prefix and leaves one error");
	lua_settop(L, 10);
	lua_pushvalue(L, 9);
	check(!map_dispatch_z(L, &prefix, 2, 4) && lua_gettop(L) == 11 &&
		lua_rawequal(L, 7, -1), "later layer receives original previous FBO");
	lua_settop(L, top);
}

static int write_archive(const char *pathname)
{
	/* A deterministic, stored ZIP containing archive_module.lua. */
	static const unsigned char archive_data[] = {
		0x50,0x4b,0x03,0x04,0x0a,0x00,0x00,0x00,0x00,0x00,0xa5,0x34,
		0x0b,0x5d,0x0a,0x7e,0x5c,0x25,0x2a,0x00,0x00,0x00,0x2a,0x00,
		0x00,0x00,0x12,0x00,0x00,0x00,0x61,0x72,0x63,0x68,0x69,0x76,
		0x65,0x5f,0x6d,0x6f,0x64,0x75,0x6c,0x65,0x2e,0x6c,0x75,0x61,
		0x72,0x65,0x74,0x75,0x72,0x6e,0x20,0x7b,0x20,0x73,0x6f,0x75,
		0x72,0x63,0x65,0x20,0x3d,0x20,0x22,0x61,0x72,0x63,0x68,0x69,
		0x76,0x65,0x22,0x2c,0x20,0x76,0x61,0x6c,0x75,0x65,0x20,0x3d,
		0x20,0x38,0x34,0x20,0x7d,0x0a,0x50,0x4b,0x01,0x02,0x1e,0x03,
		0x0a,0x00,0x00,0x00,0x00,0x00,0xa5,0x34,0x0b,0x5d,0x0a,0x7e,
		0x5c,0x25,0x2a,0x00,0x00,0x00,0x2a,0x00,0x00,0x00,0x12,0x00,
		0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,0xa4,
		0x81,0x00,0x00,0x00,0x00,0x61,0x72,0x63,0x68,0x69,0x76,0x65,
		0x5f,0x6d,0x6f,0x64,0x75,0x6c,0x65,0x2e,0x6c,0x75,0x61,0x50,
		0x4b,0x05,0x06,0x00,0x00,0x00,0x00,0x01,0x00,0x01,0x00,0x40,
		0x00,0x00,0x00,0x5a,0x00,0x00,0x00,0x00,0x00
	};
	FILE *archive = fopen(pathname, "wb");
	size_t written;
	if (!archive) return 0;
	written = fwrite(archive_data, 1, sizeof(archive_data), archive);
	if (fclose(archive) != 0) return 0;
	return written == sizeof(archive_data);
}

static int run_lua_checks(lua_State *L)
{
	static const char checks[] =
		"package.path = '/?.lua;/archive/?.lua'\n"
		"local direct = assert(loadfile('/fixture.lua'))()\n"
		"assert(direct.source == 'directory' and direct.value == 42)\n"
		"local module = require('fixture_module')\n"
		"assert(module.loaded_by == 'physfs' and module.value == 21)\n"
		"local archived = require('archive_module')\n"
		"assert(archived.source == 'archive' and archived.value == 84)\n"
		"assert(type(package.loaders[1]) == 'function')\n"
		"assert(type(package.loaders[2]) == 'function')\n"
		"assert(package.loaders[3] == nil and package.loaders[4] == nil)\n"
		"assert(type(package.loadlib) == 'function')\n"
		"assert((io ~= nil) == __SELFTEST_EXPECT_IO)\n"
		"local plain = {3, 1, 2}; table.sort(plain)\n"
		"assert(table.concat(plain, ',') == '1,2,3')\n"
		"local reverse = {1, 3, 2}; table.sort(reverse, function(a,b) return a>b end)\n"
		"assert(table.concat(reverse, ',') == '3,2,1')\n"
		"local records = {{rank=3}, {rank=1}, {rank=2}}; table.sort(records, 'rank')\n"
		"assert(records[1].rank == 1 and records[3].rank == 3)\n"
		"if __SELFTEST_EXPECT_JIT then\n"
		"  local ffi = require('ffi')\n"
		"  assert(ffi.abi('gc64'))\n"
		"  local values = ffi.new('int[2]', {20, 22})\n"
		"  assert(values[0] + values[1] == 42)\n"
		"  assert(jit.version:match('^LuaJIT 2%.1'))\n"
		"  jit.on(); jit.flush(); require('jit.opt').start('hotloop=1', 'hotexit=1')\n"
		"  local traces = 0\n"
		"  local observe = function(event) if event == 'stop' then traces = traces + 1 end end\n"
		"  jit.attach(observe, 'trace')\n"
		"  local function hot(n) local sum=0; for i=1,n do sum=sum+i end; return sum end\n"
		"  local answer=0; for i=1,100 do answer=hot(1000) end\n"
		"  jit.attach(observe)\n"
		"  assert(answer == 500500 and traces > 0, 'no JIT trace was generated')\n"
		"end\n";
	int status = luaL_loadbuffer(L, checks, sizeof(checks) - 1,
		"=te4-lua-selftest");
	if (status == 0) status = lua_pcall(L, 0, 0, 0);
	if (status != 0) {
		fprintf(stderr, "SELFTEST FAIL: Lua checks: %s\n",
			lua_tostring(L, -1));
		lua_pop(L, 1);
		++failures;
		return 0;
	}
	return 1;
}

static void run_serial_format_checks(lua_State *L)
{
	const char *code;
	const char *message;
	const char *header = te4_serial_format_header();
	size_t header_length = te4_serial_format_header_length();
	char alternate[256];
	char incompatible[256];
	char current_source[512];
	static const char legacy[] = "return {legacy=true}";
	static const char corrupt[] = "--TE4SER;2;vm=broken\nreturn {}";
	static const char truncated[] = "--TE4SER:2;vm=luajit-2.1";
	static const char bytecode[] = "\033LJ\002\000broken";
	char *tagged_bytecode;
	int status;

	check(te4_serial_format_validate(header, header_length, &code, &message) ==
		TE4_SERIAL_FORMAT_OK, "current serialization header is accepted");
	check(header_length + sizeof("return {answer=42,binary='a\\000b'}\n") <
		sizeof(current_source), "current serialization fixture fits buffer");
	memcpy(current_source, header, header_length);
	memcpy(current_source + header_length,
		"return {answer=42,binary='a\\000b'}\n",
		sizeof("return {answer=42,binary='a\\000b'}\n"));
	status = luaL_loadbuffer(L, current_source,
		header_length + sizeof("return {answer=42,binary='a\\000b'}\n") - 1,
		"=current-serialization-round-trip");
	if (status == 0) status = lua_pcall(L, 0, 1, 0);
	check(status == 0 && lua_istable(L, -1),
		"current serialized source loads and returns a table");
	if (status == 0 && lua_istable(L, -1)) {
		size_t binary_length = 0;
		lua_getfield(L, -1, "answer");
		check(lua_tointeger(L, -1) == 42, "serialized number round-trips");
		lua_pop(L, 1);
		lua_getfield(L, -1, "binary");
		lua_tolstring(L, -1, &binary_length);
		check(binary_length == 3, "serialized binary string round-trips");
		lua_pop(L, 2);
	} else if (status != 0) {
		fprintf(stderr, "SELFTEST DETAIL: serialized round-trip: %s\n",
			lua_tostring(L, -1));
		lua_pop(L, 1);
	}

#ifdef TE4_USE_LUAJIT
	snprintf(alternate, sizeof(alternate),
		"--TE4SER:2;vm=luajit-2.1;gc64=1;upstream=deadbeef\nreturn {}\n");
	snprintf(incompatible, sizeof(incompatible),
		"--TE4SER:2;vm=lua-5.1;gc64=0;upstream=none\nreturn {}\n");
#else
	snprintf(alternate, sizeof(alternate),
		"--TE4SER:2;vm=lua-5.1;gc64=0;upstream=another-build\nreturn {}\n");
	snprintf(incompatible, sizeof(incompatible),
		"--TE4SER:2;vm=luajit-2.1;gc64=1;upstream=deadbeef\nreturn {}\n");
#endif
	check(te4_serial_format_validate(alternate, strlen(alternate), &code,
		&message) == TE4_SERIAL_FORMAT_OK,
		"a different commit in the same VM series is accepted");
	check(te4_serial_format_validate(incompatible, strlen(incompatible), &code,
		&message) == TE4_SERIAL_FORMAT_INCOMPATIBLE_VM,
		"a different VM is rejected");
	check(te4_serial_format_validate(legacy, sizeof(legacy) - 1, &code,
		&message) == TE4_SERIAL_FORMAT_LEGACY_FORMAT &&
		strcmp(code, "legacy_format") == 0 &&
		strcmp(message, "legacy serialized data is not supported") == 0,
		"unmarked legacy data is rejected with legacy_format");
	check(te4_serial_format_validate(corrupt, sizeof(corrupt) - 1, &code,
		&message) == TE4_SERIAL_FORMAT_INVALID_HEADER,
		"a malformed marker is rejected");
	check(te4_serial_format_validate(truncated, sizeof(truncated) - 1, &code,
		&message) == TE4_SERIAL_FORMAT_INVALID_HEADER,
		"a truncated header is rejected");

	tagged_bytecode = (char *)malloc(header_length + sizeof(bytecode) - 1);
	if (!tagged_bytecode) {
		check(0, "allocate tagged bytecode test");
		return;
	}
	memcpy(tagged_bytecode, header, header_length);
	memcpy(tagged_bytecode + header_length, bytecode, sizeof(bytecode) - 1);
	status = luaL_loadbuffer(L, tagged_bytecode,
		header_length + sizeof(bytecode) - 1, "=truncated-bytecode");
	check(status != 0, "truncated bytecode is not compiled as serialized data");
	if (status != 0) lua_pop(L, 1);
	free(tagged_bytecode);
}

int main(int argc, char **argv)
{
	lua_State *states[4];
	char *archive_path;
	size_t archive_path_length;
	int index;
	if (argc != 3) {
		fprintf(stderr, "usage: %s <fixture-directory> <temporary-directory>\n", argv[0]);
		return 2;
	}
	if (!PHYSFS_init(argv[0])) {
		fprintf(stderr, "SELFTEST FAIL: PHYSFS_init: %s\n", PHYSFS_getLastError());
		return 1;
	}
	archive_path_length = strlen(argv[2]) + sizeof("/fixture.zip");
	archive_path = (char *)malloc(archive_path_length);
	if (!archive_path) {
		PHYSFS_deinit();
		return 1;
	}
	snprintf(archive_path, archive_path_length, "%s/fixture.zip", argv[2]);
	if (!write_archive(archive_path)) {
		fprintf(stderr, "SELFTEST FAIL: could not create test archive %s\n",
			archive_path);
		free(archive_path);
		PHYSFS_deinit();
		return 1;
	}
	check(PHYSFS_mount(argv[1], "/", 1) != 0, "mount fixture directory");
	if (!PHYSFS_mount(archive_path, "/archive", 1)) {
		fprintf(stderr, "SELFTEST DETAIL: archive mount: %s\n",
			PHYSFS_getLastError());
		check(0, "mount fixture archive");
	}
	free(archive_path);

	memset(states, 0, sizeof(states));
	for (index = 0; index < 4; ++index) {
		states[index] = te4_lua_new_state(TE4_LUA_STATE_SELFTEST);
		check(states[index] != NULL, "create Lua state");
	}
	if (states[0]) {
#ifdef TE4_LUA_ALLOW_GENERIC_IO
		lua_pushboolean(states[0], 1);
#else
		lua_pushboolean(states[0], 0);
#endif
		lua_setglobal(states[0], "__SELFTEST_EXPECT_IO");
#ifdef TE4_USE_LUAJIT
		lua_pushboolean(states[0], 1);
#else
		lua_pushboolean(states[0], 0);
#endif
		lua_setglobal(states[0], "__SELFTEST_EXPECT_JIT");
		run_lua_checks(states[0]);
		run_z_dispatch_checks(states[0]);
		run_serial_format_checks(states[0]);
	}
	for (index = 0; index < 4; ++index)
		if (states[index]) lua_close(states[index]);
	PHYSFS_deinit();

	if (failures != 0) {
		fprintf(stderr, "{\"ok\":false,\"failures\":%d}\n", failures);
		return 1;
	}
	printf("{\"ok\":true,\"vm\":\"%s\",\"version\":\"%s\","
		"\"gc64\":%s,\"upstream\":\"%s\"}\n",
		te4_lua_vm_name(), te4_lua_vm_version(),
#ifdef TE4_USE_LUAJIT
		"true",
#else
		"false",
#endif
		te4_lua_upstream_commit());
	return 0;
}
