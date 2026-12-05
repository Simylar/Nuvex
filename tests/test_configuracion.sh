#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
fi
CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/.build-cache/clang}"
export SDKROOT CLANG_MODULE_CACHE_PATH
mkdir -p "$CLANG_MODULE_CACHE_PATH"
temporal="$(mktemp -d)"
trap 'rm -rf "$temporal"' EXIT
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  -D NUVEX_PRUEBAS "$ROOT/Nuvex/Sources/Nuvex/EntornoNuvex.swift" "$ROOT/Nuvex/Sources/Nuvex/AlmacenSecretos.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Modelos.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/BorradorBienvenida.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/VerificacionServidor.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Diseno.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/GeometriaVentanaCodigo.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Preferencias.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/Soporte.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/GuardadoConfiguracion.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/EstadoCapacidades.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/AccesoLlavero.swift" \
  "$ROOT/Nuvex/Sources/Nuvex/ProblemaGmail.swift" \
  "$ROOT/Nuvex/Tests/ConfiguracionChecks.swift" -o "$temporal/configuracion-checks"
"$temporal/configuracion-checks"
