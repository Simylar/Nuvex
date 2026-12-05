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

# shellcheck source=tests/motor_prueba.sh
source "$ROOT/tests/motor_prueba.sh"
compilar_motor_prueba "$T" || exit 1

# El sondeo, compilado como en build.sh: con el OpenSSL que viaja en la app y
# sus bibliotecas al lado.
OPENSSL_NUVEX="$(openssl_de_nuvex)"
mkdir "$T/sondeo"
S="$T/sondeo/nuvex-sondeo"
cc -O2 -Wall -Werror -I"$OPENSSL_NUVEX/include" "$ROOT/Nuvex/Sondeo/nuvex-sondeo.c" \
  -L"$OPENSSL_NUVEX/lib" -lssl -lcrypto -o "$S"
enlazar_openssl_de_nuvex "$T/sondeo" "$S" || exit 1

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
# Las hojas indican dónde se publica su intermedio (caIssuers). Por defecto,
# una dirección del servidor de publicación que no existe.
AIA="falta.crt"
hoja() { # nombre sujeto SAN firmante [opciones de x509…]
  local nombre="$1" sujeto="$2" san="$3" firmante="$4"; shift 4
  clave "$nombre"
  "$O" req -new -key "$nombre.key" -subj "$sujeto" -out "$nombre.csr" 2>/dev/null
  { [ -z "$san" ] || printf 'subjectAltName=%s\n' "$san"
    printf 'authorityInfoAccess=caIssuers;URI:http://127.0.0.1:%s/%s\n' "$P_PUBLICA" "$AIA"; } > "$nombre.ext"
  "$O" x509 -req -in "$nombre.csr" -CA "$firmante.pem" -CAkey "$firmante.key" -CAcreateserial \
    -extfile "$nombre.ext" -out "$nombre.pem" "$@" 2>/dev/null
}
huella() { "$O" x509 -in "$1.pem" -outform DER | shasum -a 256 | cut -d' ' -f1; }
base64_der() { "$O" x509 -in "$1.pem" -outform DER | base64 | tr -d '\n'; }

servidor() { # variable modo cadena clave
  local salida="$T/puerto-$1"
  python3 -I "$ROOT/tests/servidor_tls_prueba.py" "$2" "$3" "$4" > "$salida" 2> "$salida.err" &
  local pid=$!
  SERVIDORES+=("$pid")
  # Hasta 60 s: en una máquina de CI recién creada, Python tarda en arrancar.
  for _ in $(seq 1 600); do
    [ -s "$salida" ] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  if [ ! -s "$salida" ]; then
    echo "sondeo: no arrancó el servidor de prueba $1" >&2
    sed -n '1,40p' "$salida.err" >&2
    exit 1
  fi
  printf -v "$1" '%s' "$(head -1 "$salida")"
}
# Donde las autoridades publican sus intermedios, por HTTP sin TLS.
mkdir publica
servidor P_PUBLICA publica "$T/publica" -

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
# Servidores que no envían su intermedio, cada uno con lo que publica su
# autoridad: el intermedio (DER o PKCS#7), la raíz autofirmada, nada, o un
# intermedio de otra autoridad.
autoridad ajena-raiz "/CN=Nuvex prueba otra raiz"
autoridad ajena "/O=Nuvex prueba/CN=Nuvex prueba intermedia" ajena-raiz
"$O" x509 -in intermedia.pem -outform DER -out publica/intermedia.crt
"$O" crl2pkcs7 -nocrl -certfile intermedia.pem -outform DER -out publica/intermedia.p7c 2>/dev/null
"$O" x509 -in raiz.pem -outform DER -out publica/raiz.crt
"$O" x509 -in ajena.pem -outform DER -out publica/ajena.crt
AIA=intermedia.crt hoja completable "/CN=localhost" "DNS:localhost" intermedia -days 3
AIA=intermedia.p7c hoja completable-p7 "/CN=localhost" "DNS:localhost" intermedia -days 3
# Un intermedio con RSA de 1024 bits: TLS lo rechaza por su nivel de seguridad.
"$O" genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:1024 -out debil.key 2>/dev/null
"$O" req -new -key debil.key -subj "/CN=Nuvex prueba intermedia debil" -out debil.csr 2>/dev/null
"$O" x509 -req -in debil.csr -CA raiz.pem -CAkey raiz.key -CAcreateserial -days 3 -extfile intermedia.ext \
  -out debil.pem 2>/dev/null
"$O" x509 -in debil.pem -outform DER -out publica/debil.crt
AIA=debil.crt hoja publica-debil "/CN=localhost" "DNS:localhost" debil -days 3
AIA=raiz.crt hoja publica-raiz "/CN=localhost" "DNS:localhost" intermedia -days 3
AIA=ajena.crt hoja publica-ajena "/CN=localhost" "DNS:localhost" intermedia -days 3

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
servidor P_FORTI_TROZOS forti-trozos valida-cadena.pem valida.key
servidor P_SIN_FIN sin-fin valida-cadena.pem valida.key
servidor P_MUDO mudo - -
servidor P_COMPLETABLE fortinet completable.pem completable.key
servidor P_COMPLETABLE_P7 fortinet completable-p7.pem completable-p7.key
servidor P_PUBLICA_RAIZ fortinet publica-raiz.pem publica-raiz.key
servidor P_PUBLICA_AJENA fortinet publica-ajena.pem publica-ajena.key
servidor P_PUBLICA_DEBIL fortinet publica-debil.pem publica-debil.key

# --- Ejecución ------------------------------------------------------------
sondeo() { env -i PATH=/usr/bin:/bin "$S" --plazo 2 "$@"; }
# La autoridad de prueba publica en 127.0.0.1; la app nunca pasa esta opción.
completar() { sondeo --aia-locales pruebas "$@"; }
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
compara forti-trozos    true  si   "$P_FORTI_TROZOS" ca  "$T/raiz.pem"
compara sin-fin         true  dudoso "$P_SIN_FIN"  ca     "$T/raiz.pem"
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

# Intermedio que falta: el sondeo lo obtiene y lo da por bueno solo si el
# certificado queda verificado con las autoridades elegidas. El motor, con esas
# autoridades más el intermedio (el archivo que prepara el ayudante), lo acepta.
for caso in completable completable-p7; do
  [ "$caso" = completable ] && puerto="$P_COMPLETABLE" || puerto="$P_COMPLETABLE_P7"
  salida="$(completar --host localhost --puerto "$puerto" --ca-file "$T/raiz.pem")"
  comprueba "$caso" cert.aceptado true "$(campo cert.aceptado <<<"$salida")"
  comprueba "$caso" cert.via intermedio "$(campo cert.via <<<"$salida")"
  comprueba "$caso" cert.intermedio "$(base64_der intermedia)" "$(campo cert.intermedio <<<"$salida")"
  comprueba "$caso" fortinet si "$(campo fortinet <<<"$salida")"
  comprueba "$caso (motor sin intermedio)" veredicto rechaza \
    "$(veredicto_motor "localhost:$puerto" --ca-file="$T/raiz.pem")"
done
{ cat raiz.pem
  printf -- '-----BEGIN CERTIFICATE-----\n'
  base64_der intermedia | fold -w 64
  printf '\n-----END CERTIFICATE-----\n'; } > autoridades-ayudante.pem
comprueba "completable (motor con intermedio)" veredicto acepta \
  "$(veredicto_motor "localhost:$P_COMPLETABLE" --ca-file="$T/autoridades-ayudante.pem")"
salida="$(sondeo --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/raiz.pem" --intermedio "$(base64_der intermedia)")"
comprueba "intermedio guardado" cert.via autoridad "$(campo cert.via <<<"$salida")"
comprueba "intermedio guardado" fortinet si "$(campo fortinet <<<"$salida")"
for caso in "publica-raiz:$P_PUBLICA_RAIZ" "publica-ajena:$P_PUBLICA_AJENA" "sin-publicar:$P_INCOMPLETO" \
            "publica-debil:$P_PUBLICA_DEBIL"; do
  salida="$(completar --host localhost --puerto "${caso#*:}" --ca-file "$T/raiz.pem")"
  comprueba "${caso%%:*}" cert.aceptado false "$(campo cert.aceptado <<<"$salida")"
  comprueba "${caso%%:*}" cert.intermedio null "$(campo cert.intermedio <<<"$salida")"
done
# El intermedio débil tampoco vale para el motor, ni con el archivo del ayudante.
{ cat raiz.pem debil.pem; } > autoridades-debil.pem
comprueba "publica-debil (motor con intermedio)" veredicto rechaza \
  "$(veredicto_motor "localhost:$P_PUBLICA_DEBIL" --ca-file="$T/autoridades-debil.pem")"
# Sin la opción de pruebas, una dirección local nunca se contacta.
salida="$(sondeo --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/raiz.pem")"
comprueba "aia local" cert.aceptado false "$(campo cert.aceptado <<<"$salida")"
# Otras autoridades: el intermedio no basta para llegar a ellas.
salida="$(completar --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/ajena-raiz.pem")"
comprueba "completable con otra raiz" cert.aceptado false "$(campo cert.aceptado <<<"$salida")"
# Un autofirmado nunca entra como intermedio, ni un texto que no es base64.
salida="$(sondeo --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/ajena-raiz.pem" --intermedio "$(base64_der raiz)")"
comprueba "intermedio autofirmado" tls configuracion "$(campo tls <<<"$salida")"
salida="$(sondeo --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/raiz.pem" --intermedio "no es base64")"
comprueba "intermedio ilegible" tls configuracion "$(campo tls <<<"$salida")"
salida="$(sondeo --host localhost --puerto "$P_COMPLETABLE" --ca-file "$T/ajena-raiz.pem" --intermedio "$(base64_der intermedia)")"
comprueba "intermedio de otra raiz" tls configuracion "$(campo tls <<<"$salida")"

# Lo que nuvexctl.sh pregunta antes de entregar un intermedio al motor.
intermedio_ok() { "$S" --ca-file "$1" --comprobar-intermedio "$2" >/dev/null 2>&1; }
intermedio_ok "$T/raiz.pem" "$(base64_der intermedia)" || falla "comprobar: rechazó el intermedio válido"
for caso in "raiz:$(base64_der raiz)" "ajena:$(base64_der ajena)" "debil:$(base64_der debil)" "basura:AAAA"; do
  if intermedio_ok "$T/raiz.pem" "${caso#*:}"; then falla "comprobar: aceptó ${caso%%:*}"; fi
done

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
for malos in "--host" "--host x --puerto 0" "--host x --puerto 70000" "--host x --plazo 0" "--otro x" \
             "--host x --intermedio AAAA" "--host x --aia-locales si" \
             "--ca-file /etc/ssl/cert.pem --comprobar-intermedio AAAA --host x"; do
  # shellcheck disable=SC2086
  if "$S" $malos >/dev/null 2>&1; then falla "aceptó «$malos»"; fi
done

[ "$fallos" -eq 0 ] || exit 1
echo "sondeo: mismas conclusiones que el motor"
