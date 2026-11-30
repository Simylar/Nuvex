# Funciones compartidas por las pruebas que ejecutan el motor sin root.
# Se carga con `source`; no es una prueba por sí misma.

# compilar_motor_prueba DESTINO: copia vendor/openfortivpn en DESTINO/motor,
# desactiva solo el requisito de root y la compila desde cero. Deja la ruta
# del binario en MOTOR_PRUEBA.
compilar_motor_prueba() {
  local destino="$1" raiz openssl_prefix
  raiz="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  openssl_prefix="$(brew --prefix openssl@3)"
  cp -R "$raiz/vendor/openfortivpn" "$destino/motor"
  if [ ! -f "$destino/motor/Makefile" ]; then
    (cd "$destino/motor" && { [ -x configure ] || ./autogen.sh; } >/dev/null 2>&1 \
      && PKG_CONFIG_PATH="$openssl_prefix/lib/pkgconfig" ./configure \
        --enable-legacy-pppd --with-pppd=/usr/sbin/pppd >/dev/null)
  fi
  sed -i '' 's/if (geteuid() != 0) {/if (0) {/' "$destino/motor/src/main.c"
  grep -q 'if (0) {' "$destino/motor/src/main.c" || { echo "no se pudo preparar la copia de prueba del motor" >&2; return 1; }
  # Sin objetos copiados: se compila todo desde el código actual.
  rm -f "$destino/motor/src/"*.o "$destino/motor/openfortivpn"
  make -C "$destino/motor" -j4 >/dev/null 2>&1 || { echo "la copia de prueba del motor no compila" >&2; return 1; }
  MOTOR_PRUEBA="$destino/motor/openfortivpn"
}

# veredicto_motor HOST:PUERTO [ARGUMENTOS…]: «acepta», «rechaza» o
# «desconocido» según la validación del certificado del motor de prueba.
# ENTORNO_MOTOR puede añadir variables («SSL_CERT_FILE=…»).
veredicto_motor() {
  local destino="$1" salida; shift
  # shellcheck disable=SC2086
  salida="$(env -i PATH=/usr/bin:/bin ${ENTORNO_MOTOR:-} /usr/bin/perl -e 'alarm shift; exec @ARGV' 8 \
    "$MOTOR_PRUEBA" "$destino" -c /dev/null -u prueba -p prueba -v -v "$@" 2>&1 || true)"
  [ -z "${NUVEX_DEPURAR:-}" ] || printf '%s\n' "$salida" >&2
  if grep -qE 'Gateway certificate validation succeeded|digest found in white list' <<<"$salida"; then
    echo acepta
  elif grep -q 'validation failed, and the certificate digest is not' <<<"$salida"; then
    echo rechaza
  else
    echo desconocido
  fi
}
