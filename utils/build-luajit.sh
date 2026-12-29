#!/bin/sh

set -eu

UPSTREAM_COMMIT=1edc3e52b67eaf6ce5f809be8e17d6862594b8bc
ARCHIVE_TREE=64c574bf526be1270683a620e0a82d70620d8c48
TARGET=
CONFIG=release
DEPLOYMENT_TARGET=11.0
ANDROID_NDK=${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}
ANDROID_API=28
RUNTIME_MODE=none

usage()
{
	printf '%s\n' "usage: $0 --target <linux-x64|linux-arm64|macos-x64|macos-arm64|android-arm64> [--config <debug|release>] [--deployment-target <version>] [--android-ndk <path>] [--android-api <level>] [--sync-runtime|--verify-runtime]"
}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--target)
			[ "$#" -ge 2 ] || { usage >&2; exit 2; }
			TARGET=$2
			shift 2
			;;
		--config)
			[ "$#" -ge 2 ] || { usage >&2; exit 2; }
			CONFIG=$2
			shift 2
			;;
		--deployment-target)
			[ "$#" -ge 2 ] || { usage >&2; exit 2; }
			DEPLOYMENT_TARGET=$2
			shift 2
			;;
		--android-ndk)
			[ "$#" -ge 2 ] || { usage >&2; exit 2; }
			ANDROID_NDK=$2
			shift 2
			;;
		--android-api)
			[ "$#" -ge 2 ] || { usage >&2; exit 2; }
			ANDROID_API=$2
			shift 2
			;;
		--sync-runtime)
			RUNTIME_MODE=sync
			shift
			;;
		--verify-runtime)
			RUNTIME_MODE=verify
			shift
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			printf 'unknown option: %s\n' "$1" >&2
			usage >&2
			exit 2
			;;
	esac
done

case "$CONFIG" in
	debug|release) ;;
	*) printf 'unsupported configuration: %s\n' "$CONFIG" >&2; exit 2 ;;
esac

case "$TARGET" in
	macos-*)
		[ "$DEPLOYMENT_TARGET" = 11.0 ] || {
			printf 'the pinned macOS deployment target is 11.0 (got %s)\n' "$DEPLOYMENT_TARGET" >&2
			exit 2
		}
		;;
esac

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
SOURCE_DIR=$REPO_ROOT/src/luajit2
METADATA=$REPO_ROOT/src/luajit2.UPSTREAM
STAGE=$REPO_ROOT/build/deps/luajit/$TARGET/$CONFIG
RUNTIME_DIR=$REPO_ROOT/game/thirdparty/jit

[ -n "$TARGET" ] || { usage >&2; exit 2; }
[ -f "$SOURCE_DIR/Makefile" ] || { printf 'LuaJIT source tree is missing\n' >&2; exit 1; }
[ -f "$METADATA" ] || { printf 'LuaJIT upstream metadata is missing\n' >&2; exit 1; }
grep -q "^commit=$UPSTREAM_COMMIT$" "$METADATA" || {
	printf 'LuaJIT metadata does not match %s\n' "$UPSTREAM_COMMIT" >&2
	exit 1
}

VERIFY_ROOT=$(mktemp -d /tmp/te4-luajit-verify.XXXXXX)
verify_cleanup()
{
	case "$VERIFY_ROOT" in
		/tmp/te4-luajit-verify.*) rm -rf -- "$VERIFY_ROOT" ;;
		*) printf 'refusing to clean unexpected path: %s\n' "$VERIFY_ROOT" >&2 ;;
	esac
}
trap verify_cleanup EXIT HUP INT TERM
cp -R "$SOURCE_DIR"/. "$VERIFY_ROOT"/
git -C "$VERIFY_ROOT" init -q
git -C "$VERIFY_ROOT" add -f .
ACTUAL_TREE=$(git -C "$VERIFY_ROOT" write-tree)
[ "$ACTUAL_TREE" = "$ARCHIVE_TREE" ] || {
	printf 'LuaJIT vendor tree differs from pinned archive: expected %s, got %s\n' \
		"$ARCHIVE_TREE" "$ACTUAL_TREE" >&2
	exit 1
}
verify_cleanup
trap - EXIT HUP INT TERM

HOST_OS=$(uname -s)
HOST_ARCH=$(uname -m)
TARGET_FLAGS=
case "$TARGET" in
	linux-x64)
		[ "$HOST_OS" = Linux ] && { [ "$HOST_ARCH" = x86_64 ] || [ "$HOST_ARCH" = amd64 ]; } || {
			printf 'linux-x64 must be built natively on Linux x86_64\n' >&2; exit 1;
		}
		;;
	linux-arm64)
		[ "$HOST_OS" = Linux ] && { [ "$HOST_ARCH" = aarch64 ] || [ "$HOST_ARCH" = arm64 ]; } || {
			printf 'linux-arm64 must be built natively on Linux ARM64\n' >&2; exit 1;
		}
		;;
	macos-x64)
		[ "$HOST_OS" = Darwin ] || { printf 'macOS targets require macOS/Xcode\n' >&2; exit 1; }
		TARGET_FLAGS='-arch x86_64'
		;;
	macos-arm64)
		[ "$HOST_OS" = Darwin ] || { printf 'macOS targets require macOS/Xcode\n' >&2; exit 1; }
		TARGET_FLAGS='-arch arm64'
		;;
	android-arm64)
		[ "$HOST_OS" = Linux ] && { [ "$HOST_ARCH" = x86_64 ] || [ "$HOST_ARCH" = amd64 ]; } || {
			printf 'android-arm64 currently requires a Linux x86_64 host\n' >&2; exit 1;
		}
		[ -n "$ANDROID_NDK" ] || {
			printf 'android-arm64 requires --android-ndk or ANDROID_NDK_HOME\n' >&2; exit 2;
		}
		case "$ANDROID_API" in
			''|*[!0-9]*) printf 'invalid --android-api: %s\n' "$ANDROID_API" >&2; exit 2 ;;
		esac
		[ "$ANDROID_API" -ge 21 ] || {
			printf 'android-arm64 requires API level >= 21 (got %s)\n' "$ANDROID_API" >&2; exit 2;
		}
		NDK_BIN=$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
		NDK_CC=$NDK_BIN/aarch64-linux-android${ANDROID_API}-clang
		[ -x "$NDK_CC" ] || {
			printf 'Android NDK compiler not found: %s\n' "$NDK_CC" >&2; exit 1;
		}
		NDK_REVISION=unknown
		if [ -f "$ANDROID_NDK/source.properties" ]; then
			NDK_REVISION=$(sed -n 's/^Pkg\.Revision[[:space:]]*=[[:space:]]*//p' "$ANDROID_NDK/source.properties" | head -n 1)
		fi
		;;
	*)
		printf 'unsupported target: %s\n' "$TARGET" >&2
		exit 2
		;;
esac

WORK_ROOT=$(mktemp -d /tmp/te4-luajit-build.XXXXXX)
cleanup()
{
	case "$WORK_ROOT" in
		/tmp/te4-luajit-build.*) rm -rf -- "$WORK_ROOT" ;;
		*) printf 'refusing to clean unexpected path: %s\n' "$WORK_ROOT" >&2 ;;
	esac
}
trap cleanup EXIT HUP INT TERM

cp -R "$SOURCE_DIR" "$WORK_ROOT/luajit"
make -C "$WORK_ROOT/luajit" clean >/dev/null 2>&1 || true

EXTRA_XCFLAGS=
if [ "$CONFIG" = debug ]; then EXTRA_XCFLAGS=-DLUA_USE_ASSERT; fi

JOBS=$(nproc 2>/dev/null || echo 2)
case "$TARGET" in
	macos-*)
		MACOSX_DEPLOYMENT_TARGET=$DEPLOYMENT_TARGET \
			export MACOSX_DEPLOYMENT_TARGET
		make -C "$WORK_ROOT/luajit" -j"$JOBS" BUILDMODE=static \
			"TARGET_FLAGS=$TARGET_FLAGS" "XCFLAGS=$EXTRA_XCFLAGS"
		;;
	android-arm64)
		make -C "$WORK_ROOT/luajit/src" -j"$JOBS" BUILDMODE=static \
			HOST_CC="${HOST_CC:-gcc} -O2" \
			TARGET_SYS=Linux \
			STATIC_CC="$NDK_CC -fPIC" \
			DYNAMIC_CC="$NDK_CC -fPIC" \
			TARGET_LD="$NDK_CC" \
			TARGET_AR="$NDK_BIN/llvm-ar rcus" \
			TARGET_STRIP="$NDK_BIN/llvm-strip" \
			"XCFLAGS=$EXTRA_XCFLAGS" \
			libluajit.a luajit jit/vmdef.lua
		;;
	*)
		make -C "$WORK_ROOT/luajit" -j"$JOBS" BUILDMODE=static \
			"XCFLAGS=$EXTRA_XCFLAGS"
		;;
esac

command -v file >/dev/null 2>&1 || {
	printf 'the file utility is required to verify the LuaJIT target architecture\n' >&2
	exit 1
}
BUILT_INFO=$(file "$WORK_ROOT/luajit/src/luajit")
case "$TARGET:$BUILT_INFO" in
	linux-x64:*"ELF 64-bit"*"x86-64"*|linux-arm64:*"ELF 64-bit"*"ARM aarch64"*|\
	android-arm64:*"ELF 64-bit"*"ARM aarch64"*|\
	macos-x64:*"Mach-O 64-bit"*"x86_64"*|macos-arm64:*"Mach-O 64-bit"*"arm64"*) ;;
	*)
		printf 'built LuaJIT architecture does not match %s: %s\n' "$TARGET" "$BUILT_INFO" >&2
		exit 1
		;;
esac

VERIFY_NATIVE=0
case "$TARGET:$HOST_ARCH" in
	linux-x64:x86_64|linux-x64:amd64|linux-arm64:aarch64|linux-arm64:arm64|\
	macos-x64:x86_64|macos-x64:amd64|macos-arm64:aarch64|macos-arm64:arm64)
		VERIFY_NATIVE=1
		;;
esac
if [ "$VERIFY_NATIVE" = 1 ]; then
	LUA_INIT= LUA_PATH= LUA_CPATH= \
		"$WORK_ROOT/luajit/src/luajit" -E -e \
		'local ffi=require("ffi"); assert(jit.version:match("^LuaJIT 2%.1") and jit.status() and ffi.abi("gc64"))'
elif [ "$TARGET" = android-arm64 ]; then
	OBJ_CHECK=$WORK_ROOT/obj-check
	mkdir -p "$OBJ_CHECK"
	(cd "$OBJ_CHECK" && "$NDK_BIN/llvm-ar" x "$WORK_ROOT/luajit/src/libluajit.a" lj_state.o lj_vm.o)
	for obj in "$OBJ_CHECK"/lj_state.o "$OBJ_CHECK"/lj_vm.o; do
		OBJ_INFO=$(file "$obj")
		case "$OBJ_INFO" in
			*"ELF 64-bit"*"relocatable"*"ARM aarch64"*) ;;
			*) printf 'unexpected archive object format in %s: %s\n' "$obj" "$OBJ_INFO" >&2; exit 1 ;;
		esac
	done
fi

NEW_STAGE=$WORK_ROOT/stage
mkdir -p "$NEW_STAGE/include" "$NEW_STAGE/lib" "$NEW_STAGE/share/jit"
for header in lua.h lauxlib.h lualib.h luaconf.h luajit.h lua.hpp; do
	cp "$WORK_ROOT/luajit/src/$header" "$NEW_STAGE/include/$header"
done
cp "$WORK_ROOT/luajit/src/libluajit.a" "$NEW_STAGE/lib/libluajit.a"
if [ "$TARGET" = android-arm64 ]; then
	mkdir -p "$NEW_STAGE/bin"
	cp "$WORK_ROOT/luajit/src/luajit" "$NEW_STAGE/bin/luajit"
fi
for script in "$WORK_ROOT"/luajit/src/jit/*.lua; do
	cp "$script" "$NEW_STAGE/share/jit/$(basename "$script")"
done

if [ "$TARGET" = android-arm64 ]; then
	cat >"$NEW_STAGE/manifest.json" <<EOF
{
  "upstream_commit": "$UPSTREAM_COMMIT",
  "archive_tree": "$ARCHIVE_TREE",
  "target": "$TARGET",
  "android_abi": "arm64-v8a",
  "android_api": $ANDROID_API,
  "ndk_revision": "$NDK_REVISION",
  "configuration": "$CONFIG",
  "build_mode": "static",
  "pic": true,
  "gc64": true,
  "lua52_compat": false,
  "native_verified": false
}
EOF
else
	cat >"$NEW_STAGE/manifest.json" <<EOF
{
  "upstream_commit": "$UPSTREAM_COMMIT",
  "archive_tree": "$ARCHIVE_TREE",
  "target": "$TARGET",
  "configuration": "$CONFIG",
  "build_mode": "static",
  "gc64": true,
  "lua52_compat": false,
  "native_verified": $([ "$VERIFY_NATIVE" = 1 ] && echo true || echo false),
  "macos_deployment_target": "$DEPLOYMENT_TARGET"
}
EOF
fi

case "$STAGE" in
	"$REPO_ROOT"/build/deps/luajit/*/*) ;;
	*) printf 'refusing to replace unexpected stage path: %s\n' "$STAGE" >&2; exit 1 ;;
esac
if [ -e "$STAGE" ]; then
	[ ! -L "$STAGE" ] || { printf 'refusing to replace symlink stage: %s\n' "$STAGE" >&2; exit 1; }
	rm -rf -- "$STAGE"
fi
mkdir -p "$(dirname "$STAGE")"
mv "$NEW_STAGE" "$STAGE"

sync_runtime()
{
	[ "$RUNTIME_DIR" = "$REPO_ROOT/game/thirdparty/jit" ] || exit 1
	find "$RUNTIME_DIR" -maxdepth 1 -type f -name '*.lua' -delete
	for script in "$STAGE"/share/jit/*.lua; do
		cp "$script" "$RUNTIME_DIR/$(basename "$script")"
	done
}

verify_runtime()
{
	stage_list=$WORK_ROOT/stage-list
	runtime_list=$WORK_ROOT/runtime-list
	(
		cd "$STAGE/share/jit"
		find . -maxdepth 1 -type f -name '*.lua' -print | LC_ALL=C sort
	) >"$stage_list"
	(
		cd "$RUNTIME_DIR"
		find . -maxdepth 1 -type f -name '*.lua' -print | LC_ALL=C sort
	) >"$runtime_list"
	cmp "$stage_list" "$runtime_list" >/dev/null || {
		printf 'runtime JIT script list is out of sync; run with --sync-runtime\n' >&2
		return 1
	}
	while IFS= read -r script; do
		cmp "$STAGE/share/jit/$script" "$RUNTIME_DIR/$script" >/dev/null || {
			printf 'runtime JIT script differs: %s\n' "$script" >&2
			return 1
		}
	done <"$stage_list"
}

if [ "$RUNTIME_MODE" = sync ]; then sync_runtime; fi
if [ "$RUNTIME_MODE" != none ]; then verify_runtime; fi

printf 'LuaJIT %s staged at %s\n' "$UPSTREAM_COMMIT" "$STAGE"
