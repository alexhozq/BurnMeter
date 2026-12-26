#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cd "${PROJECT_DIR}"

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_USR_LIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

if [[ "${DEV_DIR}" == "/Library/Developer/CommandLineTools" && -d "${CLT_FRAMEWORKS}" ]]; then
    exec swift test \
        -Xswiftc -F -Xswiftc "${CLT_FRAMEWORKS}" \
        -Xlinker -F -Xlinker "${CLT_FRAMEWORKS}" \
        -Xlinker -rpath -Xlinker "${CLT_FRAMEWORKS}" \
        -Xlinker -rpath -Xlinker "${CLT_USR_LIB}" \
        "$@"
else
    exec swift test "$@"
fi
