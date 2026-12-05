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

# Sondeo real y tres servidores HTTPS de 127.0.0.1: un FortiGate simulado con
# un certificado de una autoridad de prueba, otro que no envía su intermedio
# (publicado por HTTP en 127.0.0.1) y uno que nunca responde.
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
servidor() { # variable modo [cadena clave]; sin subprocesos, para poder detenerlo al salir
  python3 -I "$ROOT/tests/servidor_tls_prueba.py" "$2" "${3:-$tmp/srv.pem}" "${4:-$tmp/srv.key}" \
    > "$tmp/puerto-$1" 2> "$tmp/puerto-$1.err" &
  local pid=$!
  SERVIDORES+=("$pid")
  # Hasta 60 s: en una máquina de CI recién creada, Python tarda en arrancar.
  for _ in $(seq 1 600); do
    [ -s "$tmp/puerto-$1" ] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if [ ! -s "$tmp/puerto-$1" ]; then
    echo "no arrancó el servidor de prueba $1" >&2
    sed -n '1,40p' "$tmp/puerto-$1.err" >&2
  fi
  printf -v "$1" '%s' "$(head -1 "$tmp/puerto-$1")"
}
mkdir "$tmp/publica"
servidor PUBLICA publica "$tmp/publica" -
(cd "$tmp"
 "$O" req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout inter.key -out inter.csr \
   -subj "/CN=Nuvex prueba intermedia" 2>/dev/null
 printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n' > ext-inter
 "$O" x509 -req -in inter.csr -CA raiz.pem -CAkey raiz.key -CAcreateserial -out inter.pem -days 2 \
   -extfile ext-inter 2>/dev/null
 "$O" x509 -in inter.pem -outform DER -out publica/inter.crt
 "$O" req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout incompleto.key -out incompleto.csr \
   -subj "/CN=localhost" 2>/dev/null
 printf 'subjectAltName=DNS:localhost\nauthorityInfoAccess=caIssuers;URI:http://127.0.0.1:%s/inter.crt\n' "$PUBLICA" > ext-hoja
 "$O" x509 -req -in incompleto.csr -CA inter.pem -CAkey inter.key -CAcreateserial -out incompleto.pem -days 2 \
   -extfile ext-hoja 2>/dev/null)
export NUVEX_SONDEO="$tmp/nuvex-sondeo" NUVEX_SONDEO_RAIZ="$tmp/raiz.pem"
export NUVEX_SONDEO_INTERMEDIO="$("$O" x509 -in "$tmp/inter.pem" -outform DER | base64 | tr -d '\n')"
servidor NUVEX_SONDEO_PUERTO fortinet
servidor NUVEX_SONDEO_INCOMPLETO fortinet "$tmp/incompleto.pem" "$tmp/incompleto.key"
servidor NUVEX_SONDEO_MUDO mudo
export NUVEX_SONDEO_PUERTO NUVEX_SONDEO_INCOMPLETO NUVEX_SONDEO_MUDO
[ -n "$NUVEX_SONDEO_PUERTO" ] && [ -n "$NUVEX_SONDEO_INCOMPLETO" ] && [ -n "$NUVEX_SONDEO_MUDO" ] \
  || { echo "no arrancaron los servidores de prueba" >&2; exit 1; }
APP="$ROOT/Nuvex/Sources/Nuvex"
swiftc -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -D NUVEX_PRUEBAS \
  "$APP/EntornoNuvex.swift" "$APP/AlmacenSecretos.swift" "$APP/Diseno.swift" \
  "$APP/GeometriaVentanaCodigo.swift" "$APP/Modelos.swift" "$APP/VerificacionServidor.swift" \
  "$ROOT/Nuvex/Tests/VerificacionServidorChecks.swift" \
  -o "$tmp/verificacion-servidor-checks"
"$tmp/verificacion-servidor-checks"
