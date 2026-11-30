#!/usr/bin/env bash
# nuvex-sondeo comprueba un servidor como lo hará el motor: mismas autoridades,
# misma regla de nombre y de huella. Esta prueba lo ejecuta contra servidores
# HTTPS de 127.0.0.1 con certificados efímeros y compara cada caso con una
# copia del motor sin root. No usa credenciales, el ayudante ni la red, salvo
# una consulta DNS de un nombre .invalid, que no existe por definición.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OPENSSL_PREFIX="$(brew --prefix openssl@3)"
O="$OPENSSL_PREFIX/bin/openssl"
fallos=0
falla() { echo "sondeo: $*" >&2; fallos=$((fallos + 1)); }

T="$(mktemp -d /private/tmp/nvx-sondeo-XXXXXX)"
SERVIDORES=()
limpiar() {
  local pid
  for pid in "${SERVIDORES[@]:-}"; do
    [ -z "$pid" ] || { kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
  done
  rm -rf "$T"
}
trap limpiar EXIT

# El sondeo, compilado como en build.sh.
S="$T/nuvex-sondeo"
cc -O2 -Wall -Werror -I"$OPENSSL_PREFIX/include" "$ROOT/Nuvex/Sondeo/nuvex-sondeo.c" \
  -L"$OPENSSL_PREFIX/lib" -lssl -lcrypto -o "$S"

# shellcheck source=tests/motor_prueba.sh
source "$ROOT/tests/motor_prueba.sh"
compilar_motor_prueba "$T" || exit 1

# --- Certificados ---------------------------------------------------------
cd "$T"
clave() { "$O" genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1.key" 2>/dev/null; }
autoridad() { # nombre sujeto [firmante]
  clave "$1"
  if [ -z "${3:-}" ]; then
    "$O" req -x509 -key "$1.key" -out "$1.pem" -subj "$2" -days 3 \
      -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" 2>/dev/null
  else
    "$O" req -new -key "$1.key" -subj "$2" -out "$1.csr" 2>/dev/null
    printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\n' > "$1.ext"
    "$O" x509 -req -in "$1.csr" -CA "$3.pem" -CAkey "$3.key" -CAcreateserial -days 3 \
      -extfile "$1.ext" -out "$1.pem" 2>/dev/null
  fi
}
hoja() { # nombre sujeto SAN firmante [opciones de x509…]
  local nombre="$1" sujeto="$2" san="$3" firmante="$4"; shift 4
  clave "$nombre"
  "$O" req -new -key "$nombre.key" -subj "$sujeto" -out "$nombre.csr" 2>/dev/null
  { [ -z "$san" ] || printf 'subjectAltName=%s\n' "$san"
    printf 'authorityInfoAccess=caIssuers;URI:http://127.0.0.1/intermedia.crt\n'; } > "$nombre.ext"
  "$O" x509 -req -in "$nombre.csr" -CA "$firmante.pem" -CAkey "$firmante.key" -CAcreateserial \
    -extfile "$nombre.ext" -out "$nombre.pem" "$@" 2>/dev/null
}
huella() { "$O" x509 -in "$1.pem" -outform DER | shasum -a 256 | cut -d' ' -f1; }

autoridad raiz "/CN=Nuvex prueba raiz"
autoridad intermedia "/O=Nuvex prueba/CN=Nuvex prueba intermedia" raiz
autoridad fabrica "/O=Fortinet/CN=fortinet-subca2001"
hoja valida "/CN=localhost" "DNS:localhost" intermedia -days 3
hoja caducada "/CN=localhost" "DNS:localhost" intermedia -not_before 20200101000000Z -not_after 20210101000000Z
hoja otro "/CN=otro.example" "DNS:otro.example" intermedia -days 3
hoja comodin "/CN=*.nuvex.test" "DNS:*.nuvex.test" intermedia -days 3
hoja fgt "/CN=FGT60F0000000000" "" fabrica -days 3
cat valida.pem intermedia.pem > valida-cadena.pem
cat caducada.pem intermedia.pem > caducada-cadena.pem
cat otro.pem intermedia.pem > otro-cadena.pem
cat comodin.pem intermedia.pem > comodin-cadena.pem
cat fgt.pem fabrica.pem > fgt-cadena.pem

servidor() { # variable modo cadena clave
  local salida="$T/puerto-$1"
  python3 -I "$ROOT/tests/servidor_tls_prueba.py" "$2" "$3" "$4" > "$salida" 2>/dev/null &
  SERVIDORES+=($!)
  for _ in $(seq 1 50); do [ -s "$salida" ] && break; sleep 0.1; done
  [ -s "$salida" ] || { echo "sondeo: no arrancó el servidor de prueba $1" >&2; exit 1; }
  printf -v "$1" '%s' "$(head -1 "$salida")"
}
servidor P_FORTI fortinet valida-cadena.pem valida.key
servidor P_WEB web valida-cadena.pem valida.key
servidor P_INCOMPLETO fortinet valida.pem valida.key
servidor P_CADUCADA fortinet caducada-cadena.pem caducada.key
servidor P_OTRO fortinet otro-cadena.pem otro.key
servidor P_COMODIN fortinet comodin-cadena.pem comodin.key
servidor P_FABRICA fortinet fgt-cadena.pem fgt.key
servidor P_REDIRIGE redirige valida-cadena.pem valida.key
servidor P_TROZOS trozos valida-cadena.pem valida.key
servidor P_CORTADA cortada valida-cadena.pem valida.key
servidor P_MUDO mudo - -

# --- Ejecución ------------------------------------------------------------
sondeo() { env -i PATH=/usr/bin:/bin "$S" --plazo 2 "$@"; }
campo() { python3 -I -c '
import json, sys
fin, cert = {}, {}
for linea in sys.stdin:
    d = json.loads(linea)
    if "cert" in d: cert = d["cert"]
    if d.get("fin"): fin = d
clave = sys.argv[1]
valor = cert.get(clave[5:]) if clave.startswith("cert.") else fin.get(clave)
print(json.dumps(valor) if not isinstance(valor, str) else valor)
' "$1"; }

comprueba() { # nombre clave esperado salida
  [ "$4" = "$3" ] || falla "$1: $2 debía ser «$3» y fue «$4»"
}

# Cada caso: argumentos del sondeo y del motor equivalentes.
compara() { # nombre aceptado fortinet puerto modo valor
  local nombre="$1" aceptado="$2" fortinet="$3" puerto="$4" modo="$5" valor="$6" salida motor esperado_motor
  if [ "$modo" = ca ]; then
    salida="$(sondeo --host localhost --puerto "$puerto" --ca-file "$valor")"
    motor="$(veredicto_motor "localhost:$puerto" --ca-file="$valor")"
  else
    salida="$(sondeo --host localhost --puerto "$puerto" --trusted-cert "$valor")"
    motor="$(veredicto_motor "localhost:$puerto" --trusted-cert="$valor")"
  fi
  comprueba "$nombre" red ok "$(campo red <<<"$salida")"
  comprueba "$nombre" cert.aceptado "$aceptado" "$(campo cert.aceptado <<<"$salida")"
  comprueba "$nombre" fortinet "$fortinet" "$(campo fortinet <<<"$salida")"
  esperado_motor=rechaza; [ "$aceptado" = true ] && esperado_motor=acepta
  comprueba "$nombre (motor)" veredicto "$esperado_motor" "$motor"
  printf '%s' "$salida" > "$T/salida-$nombre"
}

compara valida          true  si   "$P_FORTI"      ca     "$T/raiz.pem"
compara web             true  no   "$P_WEB"        ca     "$T/raiz.pem"
compara redirige        true  dudoso "$P_REDIRIGE" ca     "$T/raiz.pem"
compara trozos          true  no   "$P_TROZOS"     ca     "$T/raiz.pem"
compara cortada         true  dudoso "$P_CORTADA"  ca     "$T/raiz.pem"
compara incompleta      false null "$P_INCOMPLETO" ca     "$T/raiz.pem"
compara caducada        false null "$P_CADUCADA"   ca     "$T/raiz.pem"
compara otro-nombre     false null "$P_OTRO"       ca     "$T/raiz.pem"
compara otra-autoridad  false null "$P_FORTI"      ca     "$T/fabrica.pem"
compara fabrica         false null "$P_FABRICA"    ca     "$T/raiz.pem"
compara fabrica-huella  true  si   "$P_FABRICA"    huella "$(huella fgt)"
compara huella-ajena    false null "$P_FABRICA"    huella "$(huella valida)"
compara valida-huella   true  si   "$P_FORTI"      huella "$(huella valida)"

# Detalles que la app usa para explicar cada caso.
comprueba incompleta cert.verificacion 20 "$(campo cert.verificacion < "$T/salida-incompleta")"
comprueba incompleta cert.cadena 1 "$(campo cert.cadena < "$T/salida-incompleta")"
comprueba incompleta cert.aia true "$(campo cert.aia < "$T/salida-incompleta")"
comprueba caducada cert.verificacion 10 "$(campo cert.verificacion < "$T/salida-caducada")"
comprueba otro-nombre cert.nombre false "$(campo cert.nombre < "$T/salida-otro-nombre")"
comprueba otro-nombre cert.verificacion 0 "$(campo cert.verificacion < "$T/salida-otro-nombre")"
comprueba fabrica cert.emisorOrganizacion Fortinet "$(campo cert.emisorOrganizacion < "$T/salida-fabrica")"
comprueba fabrica-huella cert.via huella "$(campo cert.via < "$T/salida-fabrica-huella")"
comprueba valida cert.via autoridad "$(campo cert.via < "$T/salida-valida")"
comprueba valida cert.huella "$(huella valida)" "$(campo cert.huella < "$T/salida-valida")"

# Comodín: el nombre se comprueba como el motor (X509_check_host).
salida="$(sondeo --host vpn.nuvex.test --direccion 127.0.0.1 --puerto "$P_COMODIN" --ca-file "$T/raiz.pem")"
comprueba comodin cert.aceptado true "$(campo cert.aceptado <<<"$salida")"
salida="$(sondeo --host a.b.nuvex.test --direccion 127.0.0.1 --puerto "$P_COMODIN" --ca-file "$T/raiz.pem")"
comprueba comodin-dos-niveles cert.aceptado false "$(campo cert.aceptado <<<"$salida")"

# Red: puerto cerrado, servidor que no responde y nombre inexistente.
# Un puerto libre se rechaza al instante. macOS ignora las conexiones a un
# puerto reservado sin escuchar, así que se usa uno recién liberado y, si otro
# programa lo ocupa entretanto, se repite con otro.
red_cerrado=""
for _ in 1 2 3; do
  P_CERRADO="$(python3 -I -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
  red_cerrado="$(sondeo --host localhost --puerto "$P_CERRADO" --ca-file "$T/raiz.pem" | campo red)"
  [ "$red_cerrado" != rechazada ] || break
done
comprueba cerrado red rechazada "$red_cerrado"
inicio=$SECONDS
salida="$(sondeo --host localhost --puerto "$P_MUDO" --ca-file "$T/raiz.pem")"
comprueba mudo tls fallo "$(campo tls <<<"$salida")"
[ $((SECONDS - inicio)) -le 6 ] || falla "mudo: el sondeo no respetó su plazo"
red="$(sondeo --host nuvex-sondeo-prueba.invalid --ca-file "$T/raiz.pem" | campo red)"
case "$red" in noExiste|sinResolver) ;; *) falla "inexistente: red fue «$red»" ;; esac

# Ni SSL_CERT_FILE ni SSL_CERT_DIR añaden autoridades al sondeo.
mkdir dir && cp raiz.pem "dir/$("$O" x509 -hash -noout -in raiz.pem).0"
salida="$(env -i PATH=/usr/bin:/bin SSL_CERT_FILE="$T/raiz.pem" SSL_CERT_DIR="$T/dir" \
  "$S" --plazo 2 --host localhost --puerto "$P_FORTI" --ca-file /etc/ssl/cert.pem)"
comprueba entorno cert.aceptado false "$(campo cert.aceptado <<<"$salida")"

# Argumentos fuera de rango no contactan con nada.
for malos in "--host" "--host x --puerto 0" "--host x --puerto 70000" "--host x --plazo 0" "--otro x"; do
  # shellcheck disable=SC2086
  if "$S" $malos >/dev/null 2>&1; then falla "aceptó «$malos»"; fi
done

[ "$fallos" -eq 0 ] || exit 1
echo "sondeo: mismas conclusiones que el motor"
