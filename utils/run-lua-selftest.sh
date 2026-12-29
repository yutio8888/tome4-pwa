#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
CONFIG=${1:-release}

case "$CONFIG" in
	debug) BUILD_DIR=Debug ;;
	release) BUILD_DIR=Release ;;
	*) printf 'usage: %s [debug|release]\n' "$0" >&2; exit 2 ;;
esac

WORK_ROOT=$(mktemp -d /tmp/te4-lua-selftest.XXXXXX)
ASAN_OPTIONS=${ASAN_OPTIONS:-detect_leaks=0}
export ASAN_OPTIONS
cleanup()
{
	case "$WORK_ROOT" in
		/tmp/te4-lua-selftest.*) rm -rf -- "$WORK_ROOT" ;;
		*) printf 'refusing to clean unexpected path: %s\n' "$WORK_ROOT" >&2 ;;
	esac
}
trap cleanup EXIT HUP INT TERM

exec "$REPO_ROOT/bin/$BUILD_DIR/te4-lua-selftest" \
	"$REPO_ROOT/tests/lua_runtime/data" "$WORK_ROOT"
