#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
fi
CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/.build-cache/clang}"
export SDKROOT CLANG_MODULE_CACHE_PATH
mkdir -p "$CLANG_MODULE_CACHE_PATH"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -D NUVEX_PRUEBAS "$ROOT/Nuvex/Sources/Nuvex/EntornoNuvex.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/AlmacenSecretos.swift" "$ROOT/Nuvex/Sources/Nuvex/SeguimientoCaidas.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/ResolucionIntento.swift" \
  "$ROOT/Nuvex/Tests/DominioChecks.swift" \
  -o "$tmp/dominio-checks"
"$tmp/dominio-checks"
