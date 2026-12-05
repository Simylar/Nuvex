"""Servidor HTTPS de prueba en 127.0.0.1 para tests/test_sondeo.sh.

Uso: servidor_tls_prueba.py MODO CADENA.pem CLAVE.pem
     servidor_tls_prueba.py publica DIRECTORIO -
Modos:
  fortinet  responde como un FortiGate sin credenciales: /remote/login redirige
            a ?lang=en y /remote/info devuelve el XML <info><api …/></info>.
  web       una página web cualquiera: 404 en /remote/….
  redirige  una web que redirige todo a otra página: no basta para decir que
            no es una VPN Fortinet.
  trozos    una web que responde 404 por trozos (chunked), completa.
  forti-trozos  un FortiGate que responde por trozos y parte la marca
            «<info» entre dos de ellos.
  cortada   igual, pero cierra TLS limpiamente antes del trozo final.
  sin-fin   igual, con el trozo final pero sin la línea vacía que cierra.
  mudo      acepta la conexión y nunca responde (servidor lento).
  publica   HTTP sin TLS: sirve los archivos de DIRECTORIO, como la dirección
            caIssuers de una autoridad que publica sus intermedios.
Escribe el puerto elegido en la primera línea de la salida y sigue en marcha
hasta que se le detenga. No usa la red: solo la interfaz de bucle local.
"""

import http.server
import os
import socket
import ssl
import sys
import threading
import time


class Fortinet(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def responder(self, estado, cuerpo=b"", tipo="text/html", ubicacion=None):
        self.send_response(estado)
        if ubicacion:
            self.send_header("Location", ubicacion)
        self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(cuerpo)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(cuerpo)

    def do_GET(self):
        if self.path == "/remote/info":
            self.responder(200, b'<?xml version="1.0" encoding="UTF-8"?><info><api encmethod="0" '
                                b'salt="00000000" remoteauthtimeout="30" sso_port="8020"/></info>',
                           "text/xml")
        elif self.path == "/remote/login":
            self.responder(303, ubicacion="/remote/login?lang=en")
        else:
            self.responder(404)

    def do_POST(self):
        self.responder(404)


class Web(Fortinet):
    def do_GET(self):
        if self.path == "/":
            self.responder(200, b"<html><body>Bienvenido a la web de la empresa</body></html>")
        else:
            self.responder(404, b"<html><body>No encontrado</body></html>")


class Redirige(Fortinet):
    def do_GET(self):
        self.responder(302, ubicacion="https://localhost/inicio")


class Trozos(Fortinet):
    cortar = False

    def do_GET(self):
        self.wfile.write(b"HTTP/1.1 404 Not Found\r\nContent-Type: text/html\r\n"
                         b"Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                         b"13\r\n<html>No encontrado\r\n")
        if not self.cortar:
            self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()
        self.close_connection = True
        try:
            self.connection.unwrap()  # cierre TLS limpio (close_notify)
        except (OSError, ssl.SSLError):
            pass


class Cortada(Trozos):
    cortar = True


class SinFin(Trozos):
    """Envía «0\\r\\n» y cierra: falta la línea vacía final."""
    cortar = True

    def do_GET(self):
        self.wfile.write(b"HTTP/1.1 404 Not Found\r\nContent-Type: text/html\r\n"
                         b"Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                         b"13\r\n<html>No encontrado\r\n0\r\n")
        self.wfile.flush()
        self.close_connection = True
        try:
            self.connection.unwrap()
        except (OSError, ssl.SSLError):
            pass


class FortiTrozos(Fortinet):
    """Respuestas válidas por trozos: los límites parten «<info» y «<api»."""

    def do_GET(self):
        if self.path == "/remote/info":
            estado, trozos = b"200 OK", [b'<?xml version="1.0"?><in', b'fo><ap',
                                         b'i encmethod="0" salt="00000000"/></info>']
        else:
            estado, trozos = b"404 Not Found", [b"<html>No ", b"encontrado</html>"]
        cuerpo = b"".join(b"%x;ext=1\r\n%s\r\n" % (len(t), t) for t in trozos) + b"0\r\nX-Fin: 1\r\n\r\n"
        self.wfile.write(b"HTTP/1.1 " + estado + b"\r\nContent-Type: text/xml\r\n"
                         b"Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n" + cuerpo)
        self.wfile.flush()
        self.close_connection = True
        try:
            self.connection.unwrap()
        except (OSError, ssl.SSLError):
            pass


class Publica(http.server.BaseHTTPRequestHandler):
    directorio = "."

    def log_message(self, *args):
        pass

    def do_GET(self):
        nombre = self.path.lstrip("/")
        ruta = os.path.join(self.directorio, nombre)
        if "/" in nombre or not nombre or not os.path.isfile(ruta):
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        with open(ruta, "rb") as archivo:
            cuerpo = archivo.read()
        self.send_response(200)
        self.send_header("Content-Type", "application/pkix-cert")
        self.send_header("Content-Length", str(len(cuerpo)))
        self.end_headers()
        self.wfile.write(cuerpo)


def mudo(sock):
    conexiones = []
    while True:
        cliente, _ = sock.accept()
        conexiones.append(cliente)  # se mantiene abierta, sin responder


def main():
    modo, cadena, clave = sys.argv[1:4]
    if modo == "mudo":
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        sock.listen(8)
        print(sock.getsockname()[1], flush=True)
        mudo(sock)
        return
    if modo == "publica":
        Publica.directorio = cadena
        servidor = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Publica)
        print(servidor.server_address[1], flush=True)
        servidor.serve_forever()
        return
    manejador = {"fortinet": Fortinet, "web": Web, "redirige": Redirige,
                  "trozos": Trozos, "cortada": Cortada,
                  "forti-trozos": FortiTrozos, "sin-fin": SinFin}[modo]
    servidor = http.server.ThreadingHTTPServer(("127.0.0.1", 0), manejador)
    contexto = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    contexto.load_cert_chain(cadena, clave)
    servidor.socket = contexto.wrap_socket(servidor.socket, server_side=True)
    print(servidor.server_address[1], flush=True)
    threading.Thread(target=servidor.serve_forever, daemon=True).start()
    while True:
        time.sleep(3600)


if __name__ == "__main__":
    main()
