/*
 * Exercise both production FOV bindings in the same LuaJIT state and compare
 * ordered callback traces, actor records, distance maps and partial failures.
 * Run from the repository root:
 *
 * d=$(mktemp -d)
 * git show b821c6a448:src/fov.c > "$d/reference.c"
 * flags="-Isrc $(pkg-config --cflags luajit)"
 * clang $flags -Isrc/physfs -Isrc/zlib -Dluaopen_fov=open_reference -c "$d/reference.c" -o "$d/reference.o"
 * clang $flags tests/fov_128b_test.c "$d/reference.o" src/fov.c src/fov/fov.c src/auxiliar.c $(pkg-config --libs luajit) -lm -o "$d/test"
 * "$d/test"
 */
#include <stdio.h>
#include "lua.h"
#include "lualib.h"
#include "lauxlib.h"
#include "fov.h"

extern int open_reference(lua_State *L);

static const char checks[] =
"local fov = core.fov\n"
"local function trap() error('unexpected metamethod') end\n"
"local raw = {__index=trap, __newindex=trap}\n"
"local function run(calc, seed)\n"
"  local w, h = 7 + seed%9, 8 + seed%7\n"
"  local x, y = seed%2*(w-1), math.floor(seed/2)%2*(h-1)\n"
"  if seed%5 < 3 then x, y = seed%w, (seed*3)%h end\n"
"  local origin, radius = x+y*w, seed%13\n"
"  local cache, map = fov.newCache(w,h), setmetatable({},raw)\n"
"  local actors, dist, dm = setmetatable({},raw), setmetatable({},raw), setmetatable({},raw)\n"
"  local trace, who, failure = {}, {}, {}\n"
"  local function record(...) trace[#trace+1] = table.concat({...}, ',') end\n"
"  local function seen(a, source)\n"
"    assert(source == who)\n"
"    record('seen',a.id)\n"
"    if source == a and seed%17 == 1 then error(failure) end\n"
"  end\n"
"  local function update(a, source, d)\n"
"    assert(source == who and actors[a].sqdist == d and a.__sqdist == d and dist[#dist] == a)\n"
"    record('update',a.id,d)\n"
"    if a == who and seed%17 == 2 then error(failure) end\n"
"    if a.id%7 == 0 then rawset(a,'seen_by',function(...) record('override') seen(...) end) end\n"
"  end\n"
"  local function lookup(a,k)\n"
"    record('get',a.id,k)\n"
"    if k=='dead' then return a ~= who and a.id%11 == 0 end\n"
"    if k=='updateFOV' then return update end\n"
"    assert(k=='seen_by')\n"
"    if a==who or a.id%4~=0 then return seen end\n"
"  end\n"
"  local mt = {__index=lookup, __newindex=trap}\n"
"  for i=0,w*h-1 do\n"
"    local id = (i*29 + seed*17)%997\n"
"    if i~=origin and id%6==0 then cache:set(i%w,math.floor(i/w),true) end\n"
"    if i==origin or id%3~=0 then\n"
"      local a = i==origin and who or {}\n"
"      a.id = id\n"
"      rawset(map,i,setmetatable({[3]=setmetatable(a,mt)},raw))\n"
"    elseif i%2==1 then rawset(map,i,setmetatable({},raw)) end\n"
"  end\n"
"  local nested = false\n"
"  local function apply(px,py,dx,dy,d)\n"
"    record('apply',px,py,dx,dy,d)\n"
"    if seed%17==3 then error(failure) end\n"
"    if seed%5==0 and not nested then\n"
"      nested=true\n"
"      local obj = {updateFOV=function() record('nested') end}\n"
"      calc(x,y,1,nil,cache,{},{},{[origin]={[3]=obj}},w,h,3,nil,0,obj)\n"
"    end\n"
"  end\n"
"  local ok, err = pcall(calc,x,y,radius,'block_sight',cache,actors,dist,map,w,h,3,\n"
"    seed%2==0 and dm or nil,seed+0.5,who,seed%3~=0 and apply or nil)\n"
"  assert(ok or err==failure, tostring(err))\n"
"  assert(ok == (seed%17~=1 and seed%17~=2 and (seed%17~=3 or seed%3==0)))\n"
"  record(ok and 'ok' or 'error')\n"
"  for i=1,#dist do\n"
"    local a = dist[i]\n"
"    local t = actors[a]\n"
"    record(a.id,t.x,t.y,t.dx,t.dy,t.sqdist)\n"
"  end\n"
"  for i=0,w*h-1 do if rawget(dm,i) then record(i,dm[i]) end end\n"
"  return table.concat(trace,'|')\n"
"end\n"
"for seed=1,600 do\n"
"  fov.set_vision_shape_base(seed%8)\n"
"  fov.set_algorithm_base(math.floor(seed/8)%2)\n"
"  local expected = run(reference,seed)\n"
"  assert(run(fov.calc_default_fov,seed)==expected,'mismatch at case '..seed)\n"
"end\n"
/* Radius zero exercises only the origin. Keep the opacity cache small. */
"fov.set_vision_shape_base(7)\n"
"fov.set_algorithm_base(0)\n"
"local cache, marker = fov.newCache(2,3), {}\n"
"local function origin(calc, width, dm, apply)\n"
"  return pcall(calc,1,2,0,nil,cache,{},{},{},width,3,3,dm,42,{},apply)\n"
"end\n"
"for _, calc in ipairs{reference, fov.calc_default_fov} do\n"
"  local ok, err = origin(calc,1073741824,nil,function() error(marker) end)\n"
"  assert(not ok and err==marker)\n"
"end\n"
"local applied = false\n"
"local ok, err = origin(fov.calc_default_fov,1073741824,nil,function() applied=true end)\n"
"assert(applied and not ok and err:find('FOV map index out of range',1,true))\n"
"local dm = {}\n"
"ok, err = origin(fov.calc_default_fov,1073741824,dm,nil)\n"
"assert(not ok and err:find('FOV map index out of range',1,true) and next(dm)==nil)\n"
"assert(origin(fov.calc_default_fov,1073741823,dm,function() assert(dm[2147483647]==42) end))\n"
"assert(dm[2147483647]==42)\n";

int main(void)
{
	lua_State *L = luaL_newstate();
	if (!L) return 1;
	luaL_openlibs(L);
	open_reference(L);
	lua_getglobal(L, "core");
	lua_getfield(L, -1, "fov");
	lua_getfield(L, -1, "calc_default_fov");
	lua_setglobal(L, "reference");
	lua_pop(L, 2);
	luaopen_fov(L);
	int status = luaL_dostring(L, checks);
	if (status) fprintf(stderr, "%s\n", lua_tostring(L, -1));
	else if (lua_gettop(L) != 0) status = 1;
	lua_close(L);
	if (status) return 1;
	puts("Native FOV differential: 600/600 passed, index boundaries: 4/4 passed");
	return 0;
}
