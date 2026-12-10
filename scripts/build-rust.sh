#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE_DIR="${ROOT_DIR}/core"
APP_DIR="${ROOT_DIR}/app"
PROFILE="${1:-debug}"

if [[ "${PROFILE}" != "debug" && "${PROFILE}" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

CARGO_FLAGS=()
if [[ "${PROFILE}" == "release" ]]; then
  CARGO_FLAGS+=(--release)
fi

echo "==> [1/3] Building question-tools-core (${PROFILE})..."
(cd "${CORE_DIR}" && MACOSX_DEPLOYMENT_TARGET=14.0 cargo build -p question-tools-core "${CARGO_FLAGS[@]}")

TARGET_DIR="${CORE_DIR}/target/${PROFILE}"
DYLIB_PATH="${TARGET_DIR}/libquestion_tools_core.dylib"
STATICLIB_PATH="${TARGET_DIR}/libquestion_tools_core.a"

TMP_OUT="$(mktemp -d)"
trap 'rm -rf "${TMP_OUT}"' EXIT

echo "==> [2/3] Generating Swift UniFFI bindings..."
(cd "${CORE_DIR}" && cargo run -p uniffi-bindgen -- generate \
  --library "${DYLIB_PATH}" \
  --language swift \
  --out-dir "${TMP_OUT}")

echo "==> [3/3] Syncing generated bindings and static library to app/..."
GEN_SWIFT_DIR="${APP_DIR}/Sources/QuestionToolsCore/Generated"
FFI_INCLUDE_DIR="${APP_DIR}/Sources/QuestionToolsCoreFFI/include"
VENDOR_LIB_DIR="${APP_DIR}/Vendor/lib"

mkdir -p "${GEN_SWIFT_DIR}" "${FFI_INCLUDE_DIR}" "${VENDOR_LIB_DIR}"

cp "${TMP_OUT}/question_tools_core.swift" "${GEN_SWIFT_DIR}/question_tools_core.swift"
cp "${TMP_OUT}/question_tools_coreFFI.h" "${FFI_INCLUDE_DIR}/question_tools_coreFFI.h"
cp "${TMP_OUT}/question_tools_coreFFI.modulemap" "${FFI_INCLUDE_DIR}/module.modulemap"
cp "${STATICLIB_PATH}" "${VENDOR_LIB_DIR}/libquestion_tools_core.a"

echo "==> Done! Generated Swift bindings and static library synced."
