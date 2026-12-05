#!/usr/bin/env python3
"""Incorpora el cliente de escritorio de Google a Info.plist.

Uso: cliente_google.py RUTA.json INFO.plist

Lee solo el formato «installed» que descarga Google Cloud y añade las claves
NuvexGoogleCliente y NuvexGoogleSecreto al Info.plist indicado. Nunca imprime
los valores: el archivo vive fuera del repositorio (o en un secreto de GitHub
Actions) y no debe acabar en registros de compilación.
"""
import json
import plistlib
import sys

SUFIJO = ".apps.googleusercontent.com"
LIMITE = 128 * 1024


def falla(mensaje: str) -> "None":
    print(f"cliente_google: {mensaje}", file=sys.stderr)
    sys.exit(1)


def imprimible(valor: str) -> bool:
    return bool(valor) and all(32 < ord(c) < 127 for c in valor)


def leer(ruta: str) -> "tuple[str, str]":
    try:
        with open(ruta, "rb") as archivo:
            datos = archivo.read(LIMITE + 1)
    except OSError:
        falla("no se pudo leer el archivo del cliente de Google")
    if len(datos) > LIMITE:
        falla("el archivo del cliente de Google es demasiado grande")
    try:
        cliente = json.loads(datos)["installed"]
        identificador = cliente["client_id"]
        secreto = cliente["client_secret"]
    except (ValueError, KeyError, TypeError):
        falla("el archivo no es un cliente de Google de tipo «App de escritorio»")
    if not isinstance(identificador, str) or not isinstance(secreto, str):
        falla("el archivo no contiene un cliente de escritorio válido")
    identificador, secreto = identificador.strip(), secreto.strip()
    if not identificador.endswith(SUFIJO) or not imprimible(identificador) or not imprimible(secreto):
        falla("el archivo no contiene un cliente de escritorio válido")
    return identificador, secreto


def main() -> None:
    if len(sys.argv) != 3:
        falla("uso: cliente_google.py RUTA.json INFO.plist")
    identificador, secreto = leer(sys.argv[1])
    try:
        with open(sys.argv[2], "rb") as archivo:
            info = plistlib.load(archivo)
        info["NuvexGoogleCliente"] = identificador
        info["NuvexGoogleSecreto"] = secreto
        with open(sys.argv[2], "wb") as archivo:
            plistlib.dump(info, archivo)
    except (OSError, plistlib.InvalidFileException):
        falla("no se pudo actualizar Info.plist")


if __name__ == "__main__":
    main()
