#!/usr/bin/env bash
# Almacén cifrado de secretos: en el entorno aislado, con el Llavero en memoria
# y archivos temporales. No toca el Llavero ni los secretos reales.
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
APP="$ROOT/Nuvex/Sources/Nuvex"
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -D NUVEX_PRUEBAS "$APP/EntornoNuvex.swift" "$APP/AlmacenSecretos.swift" \
  "$APP/Modelos.swift" "$APP/Soporte.swift" "$APP/Preferencias.swift" \
  "$APP/Proceso.swift" "$APP/AccesoLlavero.swift" \
  "$ROOT/Nuvex/Tests/AlmacenChecks.swift" \
  -o "$tmp/almacen-checks"
"$tmp/almacen-checks"
