#if 0
# Run from the repository root with bash web/tests/snapshot_host.c.
# The shared browser fixture can also run with the plain Lua copier.
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
${CC:-clang} -std=c11 -fPIC -shared -Wall -Wextra -Werror ${CFLAGS:-} \
    $(pkg-config --cflags lua5.1) "$0" web/save_clone.c -o "$d/snapshot.so"
lua5.1 tests/mobile_b156_snapshot_test.lua browser "$d/snapshot.so"
exit
#endif

#include <lua.h>
void te4_web_register_save_clone(lua_State *L);

int luaopen_snap(lua_State *L)
{
    lua_newtable(L);
    te4_web_register_save_clone(L);
    return 1;
}
