#!/usr/bin/env bash
# El motor solo confía en las autoridades que Nuvex le indica: las de
# --ca-file o, sin ellas, la huella exacta de --trusted-cert. Ni el OpenSSL de
# la máquina que compiló ni SSL_CERT_FILE/SSL_CERT_DIR pueden añadir otras.
#
# Compila una copia del motor sin el requisito de root (solo para esta prueba)
# y la conecta a un servidor TLS local de 127.0.0.1 con certificados de
# prueba. No usa credenciales reales, la red ni el ayudante.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE_DIR="$ROOT/vendor/openfortivpn"
OPENSSL_PREFIX="$(brew --prefix openssl@3)"
O="$OPENSSL_PREFIX/bin/openssl"
fallos=0
falla() { echo "motor: $*" >&2; fallos=$((fallos + 1)); }

# Comprobación en el código: el motor no vuelve a cargar las rutas por defecto.
if grep -nE 'set_default_verify_(paths|dir|file|store)|load_verify_(dir|store)' \
     "$ENGINE_DIR/src/"*.c >/dev/null; then
  falla "tunnel.c carga autoridades por defecto de OpenSSL"
fi

T="$(mktemp -d /private/tmp/nvx-motor-XXXXXX)"
SP=""
limpiar() {
  if [ -n "$SP" ]; then kill "$SP" 2>/dev/null || true; wait "$SP" 2>/dev/null || true; fi
  rm -rf "$T"
}
trap limpiar EXIT

# Copia compilable del motor con el requisito de root desactivado.
cp -R "$ENGINE_DIR" "$T/motor"
if [ ! -f "$T/motor/Makefile" ]; then
  (cd "$T/motor" && { [ -x configure ] || ./autogen.sh; } >/dev/null 2>&1 \
    && PKG_CONFIG_PATH="$OPENSSL_PREFIX/lib/pkgconfig" ./configure \
      --enable-legacy-pppd --with-pppd=/usr/sbin/pppd >/dev/null)
fi
sed -i '' 's/if (geteuid() != 0) {/if (0) {/' "$T/motor/src/main.c"
grep -q 'if (0) {' "$T/motor/src/main.c" || { echo "motor: no se pudo preparar la copia de prueba" >&2; exit 1; }
# Sin objetos copiados: se compila todo desde el código actual.
rm -f "$T/motor/src/"*.o "$T/motor/openfortivpn"
make -C "$T/motor" -j4 >/dev/null 2>&1 || { echo "motor: la copia de prueba no compila" >&2; exit 1; }
M="$T/motor/openfortivpn"

# Autoridad y certificado de prueba para localhost, más otra autoridad ajena.
cd "$T"
nueva_ca() {
  "$O" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$1.key" -out "$1.pem" \
    -subj "/CN=Nuvex prueba $1" -days 2 -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign" 2>/dev/null
}
nueva_ca ca
nueva_ca otra
"$O" req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout srv.key -out srv.csr \
  -subj "/CN=localhost" 2>/dev/null
printf 'subjectAltName=DNS:localhost\n' > ext
"$O" x509 -req -in srv.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out srv.pem -days 2 -extfile ext 2>/dev/null
mkdir dir && cp ca.pem "dir/$("$O" x509 -hash -noout -in ca.pem).0"
HUELLA="$("$O" x509 -in srv.pem -outform DER | shasum -a 256 | cut -d' ' -f1)"
AJENA="$(printf '%064d' 0)"

PUERTO=""
for p in 18443 18444 18445 18446; do
  "$O" s_server -accept "127.0.0.1:$p" -cert srv.pem -key srv.key -www -quiet >/dev/null 2>&1 &
  SP=$!
  sleep 0.5
  if kill -0 "$SP" 2>/dev/null; then PUERTO=$p; break; fi
  SP=""
done
[ -n "$PUERTO" ] || { echo "motor: no se pudo abrir el servidor TLS de prueba" >&2; exit 1; }

# Ejecuta el motor con un entorno mínimo y devuelve si aceptó el certificado.
resultado() {
  local entorno="$1"; shift
  local salida
  # shellcheck disable=SC2086
  salida="$(env -i PATH=/usr/bin:/bin $entorno /usr/bin/perl -e 'alarm shift; exec @ARGV' 8 "$M" "localhost:$PUERTO" \
    -c /dev/null -u prueba -p prueba -v -v "$@" 2>&1 || true)"
  [ -z "${NUVEX_DEPURAR:-}" ] || printf "%s\n" "$salida" >&2
  if grep -qE 'Gateway certificate validation succeeded|digest found in white list' <<<"$salida"; then
    echo acepta
  elif grep -q 'validation failed, and the certificate digest is not' <<<"$salida"; then
    echo rechaza
  else
    echo desconocido
  fi
}

espera() {
  local esperado="$1" nombre="$2" entorno="$3"; shift 3
  local obtenido
  obtenido="$(resultado "$entorno" "$@")"
  [ "$obtenido" = "$esperado" ] || falla "$nombre: se esperaba «$esperado» y fue «$obtenido»"
}

espera acepta  "autoridad elegida"                 ""                          --ca-file="$T/ca.pem"
espera rechaza "autoridad distinta"                ""                          --ca-file="$T/otra.pem"
espera acepta  "huella exacta"                     ""                          --trusted-cert="$HUELLA"
espera rechaza "huella ajena"                      ""                          --trusted-cert="$AJENA"
espera rechaza "SSL_CERT_FILE sin autoridades"     "SSL_CERT_FILE=$T/ca.pem"   --trusted-cert="$AJENA"
espera rechaza "SSL_CERT_DIR sin autoridades"      "SSL_CERT_DIR=$T/dir"          --trusted-cert="$AJENA"
espera rechaza "SSL_CERT_FILE con otra autoridad"  "SSL_CERT_FILE=$T/ca.pem"   --ca-file="$T/otra.pem"
espera rechaza "certificados del sistema"          ""                          --ca-file=/etc/ssl/cert.pem

[ "$fallos" -eq 0 ] || exit 1
echo "motor: solo confía en las autoridades indicadas"
