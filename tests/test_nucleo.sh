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
  -D NUVEX_PRUEBAS "$ROOT/Nuvex/Sources/Nuvex/EntornoNuvex.swift" "$ROOT/Nuvex/Sources/Nuvex/AlmacenSecretos.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Modelos.swift" "$ROOT/Nuvex/Sources/Nuvex/Soporte.swift" "$ROOT/Nuvex/Sources/Nuvex/Preferencias.swift" "$ROOT/Nuvex/Sources/Nuvex/Migraciones.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/VerificacionActualizacion.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/TextoHTMLSeguro.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Proceso.swift" "$ROOT/Nuvex/Sources/Nuvex/ArchivoGestionado.swift" \
  "$ROOT/Nuvex/Tests/NucleoChecks.swift" \
  -o "$tmp/nucleo-checks"
"$tmp/nucleo-checks"
