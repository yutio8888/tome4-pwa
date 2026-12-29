#!/usr/bin/env bash
set -euo pipefail

# Install the debug APK and stream bootstrap/ (+ game/) into the app's
# internal storage directory via `adb shell run-as org.te4.tome4`.
#
# Usage:
#   ./utils/deploy-android-assets.sh [--bootstrap-only] [--skip-install] [--skip-assets] [--launch] [--logcat]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PKG="org.te4.tome4"
APK="${APK:-${REPO_ROOT}/android/app/build/outputs/apk/debug/app-debug.apk}"

BOOTSTRAP_ONLY=0
SKIP_INSTALL=0
SKIP_ASSETS=0
LAUNCH=0
LOGCAT=0

for arg in "$@"; do
	case "${arg}" in
		--bootstrap-only) BOOTSTRAP_ONLY=1 ;;
		--skip-install) SKIP_INSTALL=1 ;;
		--skip-assets) SKIP_ASSETS=1 ;;
		--launch) LAUNCH=1 ;;
		--logcat) LOGCAT=1 ;;
		*) echo "unknown option: ${arg}" >&2; exit 2 ;;
	esac
done

if ! adb get-state >/dev/null 2>&1; then
	echo "error: no connected adb device/emulator" >&2
	exit 1
fi

if [[ "${SKIP_INSTALL}" != "1" ]]; then
	if [[ ! -f "${APK}" ]]; then
		echo "error: APK not found at ${APK} (run ./gradlew assembleDebug first)" >&2
		exit 1
	fi
	echo "[deploy] installing ${APK}"
	adb install -r "${APK}"
fi

if [[ "${SKIP_ASSETS}" != "1" ]]; then
	STAMP_DIR="$(mktemp -d)"
	trap 'rm -rf "${STAMP_DIR}"' EXIT
	DEPLOY_ID="$(date -u +%Y%m%dT%H%M%SZ)-$$-${RANDOM}"
	printf '%s\n' "${DEPLOY_ID}" > "${STAMP_DIR}/.te4-deploy-stamp"
	adb shell "run-as ${PKG} mkdir -p files && run-as ${PKG} rm -f files/.te4-deploy-stamp"
	if [[ "${BOOTSTRAP_ONLY}" == "1" ]]; then
		echo "[deploy] streaming bootstrap/ -> /data/data/${PKG}/files/"
		tar -C "${REPO_ROOT}" -cf - bootstrap -C "${STAMP_DIR}" .te4-deploy-stamp \
			| adb exec-in "run-as ${PKG} tar -xf - -C files"
		adb shell "run-as ${PKG} sh -c 'test -f files/bootstrap/boot.lua && test \"\$(cat files/.te4-deploy-stamp)\" = \"${DEPLOY_ID}\"'"
	else
		echo "[deploy] streaming bootstrap/ and game/ -> /data/data/${PKG}/files/"
		tar -C "${REPO_ROOT}" -cf - bootstrap game -C "${STAMP_DIR}" .te4-deploy-stamp \
			| adb exec-in "run-as ${PKG} tar -xf - -C files"
		adb shell "run-as ${PKG} sh -c 'test -f files/bootstrap/boot.lua && test -f files/game/loader/init.lua && test -d files/game/modules/tome && test \"\$(cat files/.te4-deploy-stamp)\" = \"${DEPLOY_ID}\"'"
	fi
	rm -rf "${STAMP_DIR}"
	trap - EXIT
fi

if [[ "${LAUNCH}" == "1" ]]; then
	echo "[deploy] launching ${PKG}/.TE4Activity"
	adb shell am force-stop "${PKG}"
	adb shell am start -n "${PKG}/.TE4Activity"
fi

if [[ "${LOGCAT}" == "1" ]]; then
	echo "[deploy] tailing logcat (Ctrl-C to stop)"
	exec adb logcat -s TE4:V SDL:V SDL/APP:V AndroidRuntime:E
fi
