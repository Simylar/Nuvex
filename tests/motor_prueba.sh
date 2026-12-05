# Funciones compartidas por las pruebas que ejecutan el motor sin root.
# Se carga con `source`; no es una prueba por sí misma.

# openssl_de_nuvex: prefijo del OpenSSL que viaja en la app (lo compila la
# primera vez).
openssl_de_nuvex() {
  local raiz
  raiz="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  "$raiz/Nuvex/scripts/openssl.sh" || { echo "no se pudo preparar el OpenSSL de Nuvex" >&2; return 1; }
}

# reenlazar ARCHIVO BIBLIOTECA: cambia su dependencia de BIBLIOTECA por
# @loader_path/BIBLIOTECA. Falla si no la tiene: install_name_tool ignora en
# silencio un nombre que no existe.
reenlazar() {
  local archivo="$1" biblioteca="$2" anterior
  anterior="$(otool -L "$archivo" | awk -v b="$biblioteca" 'NR > 1 && index($1, b) {print $1; exit}')"
  [ -n "$anterior" ] || { echo "$(basename "$archivo") no enlaza con $biblioteca" >&2; return 1; }
  install_name_tool -change "$anterior" "@loader_path/$biblioteca" "$archivo" 2>/dev/null
}

# enlazar_openssl_de_nuvex DIR BINARIO…: copia el OpenSSL de Nuvex en DIR y
# enlaza con él los BINARIOS (que deben estar en DIR), como en el paquete.
# Se llama con «||», que desactiva errexit: cada paso se comprueba.
enlazar_openssl_de_nuvex() {
  local dir="$1" prefijo archivo; shift
  prefijo="$(openssl_de_nuvex)" || return 1
  cp "$prefijo/lib/libssl.3.dylib" "$prefijo/lib/libcrypto.3.dylib" "$dir/" || return 1
  chmod 644 "$dir/libssl.3.dylib" "$dir/libcrypto.3.dylib" || return 1
  reenlazar "$dir/libssl.3.dylib" libcrypto.3.dylib || return 1
  install_name_tool -id @loader_path/libssl.3.dylib "$dir/libssl.3.dylib" 2>/dev/null || return 1
  install_name_tool -id @loader_path/libcrypto.3.dylib "$dir/libcrypto.3.dylib" 2>/dev/null || return 1
  for archivo in "$@"; do
    reenlazar "$archivo" libssl.3.dylib || return 1
    reenlazar "$archivo" libcrypto.3.dylib || return 1
  done
  codesign --force --sign - "$@" "$dir/libssl.3.dylib" "$dir/libcrypto.3.dylib" 2>/dev/null || return 1
  # Ninguna referencia a OpenSSL fuera de DIR y firmas válidas.
  for archivo in "$@" "$dir/libssl.3.dylib" "$dir/libcrypto.3.dylib"; do
    if otool -L "$archivo" | awk 'NR > 1 && /lib(ssl|crypto)\.3\.dylib/ && $1 !~ /^@loader_path\//' | grep -q .; then
      echo "$(basename "$archivo") no usa solo el OpenSSL de Nuvex" >&2
      return 1
    fi
    codesign --verify --strict "$archivo" 2>/dev/null || { echo "firma no válida: $(basename "$archivo")" >&2; return 1; }
  done
}

# compilar_motor_prueba DESTINO: copia vendor/openfortivpn en DESTINO/motor,
# desactiva solo el requisito de root y la compila desde cero con el mismo
# OpenSSL que viaja en la app, con sus bibliotecas junto al binario como en el
# paquete. Deja la ruta del binario en MOTOR_PRUEBA.
compilar_motor_prueba() {
  local destino="$1" raiz openssl_prefix motor
  raiz="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  openssl_prefix="$(openssl_de_nuvex)" || return 1
  motor="$destino/motor"
  cp -R "$raiz/vendor/openfortivpn" "$motor" || return 1
  # Se configura siempre de nuevo: la copia puede traer la configuración de
  # build.sh, que enlaza con rutas que solo existen dentro del paquete.
  if [ -f "$motor/Makefile" ]; then
    make -C "$motor" distclean >/dev/null 2>&1 || rm -f "$motor/Makefile"
  fi
  (cd "$motor" && { [ -x configure ] || ./autogen.sh; } >/dev/null 2>&1 \
    && OPENSSL_CFLAGS="-I$openssl_prefix/include" OPENSSL_LIBS="-L$openssl_prefix/lib -lssl -lcrypto" \
      ./configure --enable-legacy-pppd --with-pppd=/usr/sbin/pppd >/dev/null) \
    || { echo "no se pudo configurar la copia de prueba del motor" >&2; return 1; }
  sed -i '' 's/if (geteuid() != 0) {/if (0) {/' "$motor/src/main.c"
  grep -q 'if (0) {' "$motor/src/main.c" || { echo "no se pudo preparar la copia de prueba del motor" >&2; return 1; }
  # Sin objetos copiados: se compila todo desde el código actual.
  rm -f "$motor/src/"*.o "$motor/openfortivpn"
  make -C "$motor" -j4 >/dev/null 2>&1 || { echo "la copia de prueba del motor no compila" >&2; return 1; }
  enlazar_openssl_de_nuvex "$motor" "$motor/openfortivpn" \
    || { echo "la copia de prueba del motor no usa el OpenSSL de Nuvex" >&2; return 1; }
  MOTOR_PRUEBA="$motor/openfortivpn"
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
