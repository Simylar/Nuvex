#!/usr/bin/env bash
# Lectura de la dirección pegada, interpretación del sondeo y espera de
# Conectar, con un sondeo ficticio en el entorno aislado.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${SDKROOT:-}" ]; then
  SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
fi
CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$ROOT/.build-cache/clang}"
export SDKROOT CLANG_MODULE_CACHE_PATH
mkdir -p "$CLANG_MODULE_CACHE_PATH"
tmp="$(mktemp -d /private/tmp/nvx-verificacion-XXXXXX)"
SERVIDORES=()
limpiar() {
  local pid
  for pid in "${SERVIDORES[@]:-}"; do
    [ -z "$pid" ] || { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
  done
  rm -rf "$tmp"
}
trap limpiar EXIT

# Sondeo real y dos servidores HTTPS de 127.0.0.1: un FortiGate simulado con
# un certificado de una autoridad de prueba y uno que nunca responde.
OPENSSL_PREFIX="$(brew --prefix openssl@3)"
O="$OPENSSL_PREFIX/bin/openssl"
cc -O2 -Wall -Werror -I"$OPENSSL_PREFIX/include" "$ROOT/Nuvex/Sondeo/nuvex-sondeo.c" \
  -L"$OPENSSL_PREFIX/lib" -lssl -lcrypto -o "$tmp/nuvex-sondeo"
(cd "$tmp"
 "$O" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout raiz.key -out raiz.pem \
   -subj "/CN=Nuvex prueba raiz" -days 2 -addext "basicConstraints=critical,CA:TRUE" \
   -addext "keyUsage=critical,keyCertSign" 2>/dev/null
 "$O" req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout srv.key -out srv.csr -subj "/CN=localhost" 2>/dev/null
 printf 'subjectAltName=DNS:localhost\n' > ext
 "$O" x509 -req -in srv.csr -CA raiz.pem -CAkey raiz.key -CAcreateserial -out srv.pem -days 2 -extfile ext 2>/dev/null)
servidor() { # variable modo; sin subprocesos, para poder detenerlo al salir
  python3 -I "$ROOT/tests/servidor_tls_prueba.py" "$2" "$tmp/srv.pem" "$tmp/srv.key" > "$tmp/puerto-$2" 2>/dev/null &
  SERVIDORES+=($!)
  for _ in $(seq 1 50); do [ -s "$tmp/puerto-$2" ] && break; sleep 0.1; done
  printf -v "$1" '%s' "$(head -1 "$tmp/puerto-$2")"
}
export NUVEX_SONDEO="$tmp/nuvex-sondeo" NUVEX_SONDEO_RAIZ="$tmp/raiz.pem"
servidor NUVEX_SONDEO_PUERTO fortinet
servidor NUVEX_SONDEO_MUDO mudo
export NUVEX_SONDEO_PUERTO NUVEX_SONDEO_MUDO
[ -n "$NUVEX_SONDEO_PUERTO" ] && [ -n "$NUVEX_SONDEO_MUDO" ] || { echo "no arrancaron los servidores de prueba" >&2; exit 1; }
APP="$ROOT/Nuvex/Sources/Nuvex"
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -D NUVEX_PRUEBAS \
  "$APP/EntornoNuvex.swift" "$APP/AlmacenSecretos.swift" "$APP/Diseno.swift" \
  "$APP/GeometriaVentanaCodigo.swift" "$APP/Modelos.swift" "$APP/VerificacionServidor.swift" \
  "$ROOT/Nuvex/Tests/VerificacionServidorChecks.swift" \
  -o "$tmp/verificacion-servidor-checks"
"$tmp/verificacion-servidor-checks"
