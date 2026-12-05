# Componentes de terceros

## openfortivpn

El motor VPN se distribuye con su código fuente en `vendor/openfortivpn/`. Consulta su archivo `LICENSE` (GNU GPL versión 3) y los avisos de autoría de sus archivos. El paquete compilado incluye una copia de esa licencia.

## OpenSSL 3

La compilación incorpora `libssl.3.dylib` y `libcrypto.3.dylib` de OpenSSL 3.5, compiladas por `Nuvex/scripts/openssl.sh` desde el código oficial de la versión y el SHA-256 fijados en `Nuvex/scripts/plataforma.sh`. OpenSSL 3 se distribuye bajo Apache License 2.0. `Nuvex/build.sh` copia el archivo `LICENSE.txt` de ese código a `Nuvex.app/Contents/Resources/OpenSSL-LICENSE.txt`, para que la licencia coincida con las bibliotecas efectivamente incluidas.

## Certificado de CA

`nuvexconfig.py` contiene el certificado público de la CA intermedia RapidSSL TLS RSA CA G1 (DigiCert). Solo se usa para convertir las conexiones de versiones anteriores que elegían «Certificado incluido»: pasan a usar las autoridades del sistema más ese intermedio. No contiene claves privadas.
