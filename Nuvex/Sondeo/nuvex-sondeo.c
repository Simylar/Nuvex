/*
 * nuvex-sondeo: comprueba un servidor Fortinet como lo hará el motor, sin
 * credenciales ni privilegios.
 *
 * Repite lo que hace openfortivpn (vendor/openfortivpn/src/tunnel.c) antes de
 * enviar el usuario: resuelve el nombre solo por IPv4 y usa la primera
 * dirección, negocia TLS 1.2 o superior con la misma lista de cifrados y SNI,
 * carga solo las autoridades de --ca-file (nunca las rutas por defecto de
 * OpenSSL) y acepta el certificado con la misma regla: cadena válida y nombre
 * que coincide, o huella SHA-256 exacta. No descarga intermedios.
 *
 * Solo si el certificado se acepta pide /remote/info y /remote/login, sin
 * cookies ni credenciales y sin seguir redirecciones, para reconocer una VPN
 * Fortinet.
 *
 * Escribe una línea JSON por etapa ({"etapa":"..."}) y una final con
 * "fin":true. tests/test_sondeo.sh lo compara con el motor.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

/* Igual que el motor sin --cipher-list ni --insecure-ssl. */
#define CIFRADOS "HIGH:!aNULL:!kRSA:!PSK:!SRP:!MD5:!RC4"
#define SHA256LEN 32
#define MAX_RESPUESTA 32768

static const char *host;
static int puerto = 443;
static const char *ca_file;
static const char *huella;
static const char *direccion;
static int plazo = 6;
static struct sockaddr_in destino;
/* Certificado aceptado: las peticiones de reconocimiento exigen el mismo. */
static unsigned char huella_aceptada[32];

static volatile sig_atomic_t resolviendo;

static void sin_respuesta_dns(int senal)
{
	(void)senal;
	static const char fin[] = "{\"fin\":true,\"red\":\"sinResolver\"}\n";

	if (resolviendo) {
		(void)!write(STDOUT_FILENO, fin, sizeof(fin) - 1);
		_exit(0);
	}
	_exit(4);
}

static void etapa(const char *nombre)
{
	printf("{\"etapa\":\"%s\"}\n", nombre);
	fflush(stdout);
}

/* Texto JSON: escapa comillas, barras y controles; deja pasar UTF-8. */
static void json_texto(FILE *f, const char *s)
{
	fputc('"', f);
	for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
		if (*p == '"' || *p == '\\')
			fprintf(f, "\\%c", *p);
		else if (*p < 0x20 || *p == 0x7f)
			fprintf(f, "\\u%04x", *p);
		else
			fputc(*p, f);
	}
	fputc('"', f);
}

static void campo_texto(FILE *f, const char *clave, const char *valor, int *primero)
{
	if (!valor)
		return;
	fprintf(f, "%s\"%s\":", *primero ? "" : ",", clave);
	json_texto(f, valor);
	*primero = 0;
}

/* Primer valor de un campo del nombre (CN, O), en UTF-8. */
static char *nombre_campo(X509_NAME *nombre, int nid)
{
	int i = X509_NAME_get_index_by_NID(nombre, nid, -1);
	unsigned char *utf8 = NULL;
	char *copia;

	if (i < 0)
		return NULL;
	if (ASN1_STRING_to_UTF8(&utf8, X509_NAME_ENTRY_get_data(X509_NAME_get_entry(nombre, i))) < 0)
		return NULL;
	copia = strdup((char *)utf8);
	OPENSSL_free(utf8);
	return copia;
}

static long long segundos(const ASN1_TIME *t)
{
	struct tm tm;

	if (!t || ASN1_TIME_to_tm(t, &tm) != 1)
		return 0;
	return (long long)timegm(&tm);
}

static int con_aia(X509 *cert)
{
	AUTHORITY_INFO_ACCESS *aia = X509_get_ext_d2i(cert, NID_info_access, NULL, NULL);
	int hay = 0;

	if (!aia)
		return 0;
	for (int i = 0; i < sk_ACCESS_DESCRIPTION_num(aia); i++)
		if (OBJ_obj2nid(sk_ACCESS_DESCRIPTION_value(aia, i)->method) == NID_ad_ca_issuers)
			hay = 1;
	AUTHORITY_INFO_ACCESS_free(aia);
	return hay;
}

static const char *resolver(void)
{
	struct addrinfo pistas = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM };
	struct addrinfo *res = NULL;
	int r;

	memset(&destino, 0, sizeof(destino));
	destino.sin_family = AF_INET;
	destino.sin_port = htons((unsigned short)puerto);
	if (direccion) {
		return inet_pton(AF_INET, direccion, &destino.sin_addr) == 1 ? NULL : "error";
	}
	resolviendo = 1;
	alarm((unsigned)plazo + 4);
	r = getaddrinfo(host, NULL, &pistas, &res);
	if (r == 0) {
		/* Como el motor: la primera dirección IPv4. */
		destino.sin_addr = ((struct sockaddr_in *)res->ai_addr)->sin_addr;
		freeaddrinfo(res);
		resolviendo = 0;
		alarm(0);
		return NULL;
	}
	if (r == EAI_NONAME
#ifdef EAI_NODATA
	    || r == EAI_NODATA
#endif
	   ) {
		struct addrinfo cualquiera = { .ai_family = AF_INET6, .ai_socktype = SOCK_STREAM };

		res = NULL;
		r = getaddrinfo(host, NULL, &cualquiera, &res);
		resolviendo = 0;
		alarm(0);
		if (r == 0) {
			freeaddrinfo(res);
			return "soloIPv6";
		}
		/* Solo una respuesta negativa definitiva afirma que no existe. */
		if (r == EAI_NONAME
#ifdef EAI_NODATA
		    || r == EAI_NODATA
#endif
		   )
			return "noExiste";
		return "sinResolver";
	}
	resolviendo = 0;
	alarm(0);
	return "sinResolver";
}

/* Conexión TCP con plazo. Devuelve el socket o -1 con el motivo en *motivo. */
static int conectar(const char **motivo)
{
	int s = socket(AF_INET, SOCK_STREAM, 0);
	int banderas, error = 0;
	socklen_t largo = sizeof(error);
	struct pollfd p;
	struct timeval tv = { .tv_sec = plazo, .tv_usec = 0 };

	if (s < 0) {
		*motivo = "error";
		return -1;
	}
	banderas = fcntl(s, F_GETFL, 0);
	fcntl(s, F_SETFL, banderas | O_NONBLOCK);
	if (connect(s, (struct sockaddr *)&destino, sizeof(destino)) != 0) {
		if (errno != EINPROGRESS) {
			*motivo = errno == ECONNREFUSED ? "rechazada" : "sinRespuesta";
			close(s);
			return -1;
		}
		p.fd = s;
		p.events = POLLOUT;
		if (poll(&p, 1, plazo * 1000) != 1) {
			*motivo = "sinRespuesta";
			close(s);
			return -1;
		}
		getsockopt(s, SOL_SOCKET, SO_ERROR, &error, &largo);
		if (error) {
			*motivo = error == ECONNREFUSED ? "rechazada" : "sinRespuesta";
			close(s);
			return -1;
		}
	}
	fcntl(s, F_SETFL, banderas);
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
#ifdef SO_NOSIGPIPE
	int uno = 1;

	setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &uno, sizeof(uno));
#endif
	return s;
}

static SSL_CTX *contexto(void)
{
	SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());

	if (!ctx)
		return NULL;
	/* Sin SSL_CTX_set_default_verify_paths: solo las autoridades elegidas. */
	if (ca_file && !SSL_CTX_load_verify_locations(ctx, ca_file, NULL)) {
		SSL_CTX_free(ctx);
		return NULL;
	}
	if (!SSL_CTX_set_cipher_list(ctx, CIFRADOS)
	    || !SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION)) {
		SSL_CTX_free(ctx);
		return NULL;
	}
	return ctx;
}

static SSL *saludar(SSL_CTX *ctx, int s)
{
	SSL *ssl = SSL_new(ctx);

	if (!ssl)
		return NULL;
	SSL_set_fd(ssl, s);
	SSL_set_mode(ssl, SSL_MODE_AUTO_RETRY);
	SSL_set_tlsext_host_name(ssl, host);
	if (SSL_connect(ssl) != 1) {
		SSL_free(ssl);
		return NULL;
	}
	return ssl;
}

struct respuesta {
	int estado;
	/* La respuesta llegó entera: cierre limpio o tamaño anunciado completo. */
	int completa;
	char ubicacion[512];
	char cuerpo[MAX_RESPUESTA + 1];
};

/* GET sin cookies ni credenciales. No sigue redirecciones. */
static int pedir(SSL_CTX *ctx, const char *ruta, struct respuesta *r)
{
	const char *motivo;
	char peticion[1024], anfitrion[300];
	char *datos = r->cuerpo, *fin, *linea;
	int s, n, total = 0;
	SSL *ssl;

	memset(r, 0, sizeof(*r));
	s = conectar(&motivo);
	if (s < 0)
		return -1;
	ssl = saludar(ctx, s);
	if (!ssl) {
		close(s);
		return -1;
	}
	{
		/* Otro saludo puede llegar a otro servidor (un balanceador): solo
		 * cuenta si presenta el mismo certificado ya aceptado. */
		X509 *otro = SSL_get1_peer_certificate(ssl);
		unsigned char d[32];
		unsigned int largo_d = 0;
		int mismo = otro && X509_digest(otro, EVP_sha256(), d, &largo_d) > 0
		            && largo_d == 32 && memcmp(d, huella_aceptada, 32) == 0;

		X509_free(otro);
		if (!mismo) {
			SSL_free(ssl);
			close(s);
			return -1;
		}
	}
	if (puerto == 443)
		snprintf(anfitrion, sizeof(anfitrion), "%s", host);
	else
		snprintf(anfitrion, sizeof(anfitrion), "%s:%d", host, puerto);
	n = snprintf(peticion, sizeof(peticion),
	             "GET %s HTTP/1.1\r\nHost: %s\r\nUser-Agent: Mozilla/5.0 SV1\r\n"
	             "Accept: */*\r\nConnection: close\r\n\r\n", ruta, anfitrion);
	if (SSL_write(ssl, peticion, n) != n)
		goto cerrar;
	int limpio = 0;

	while (total < MAX_RESPUESTA) {
		n = SSL_read(ssl, datos + total, MAX_RESPUESTA - total);
		if (n <= 0) {
			int e = SSL_get_error(ssl, n);

			limpio = e == SSL_ERROR_ZERO_RETURN
			         || (e == SSL_ERROR_SYSCALL && ERR_peek_error() == 0 && n == 0);
			break;
		}
		total += n;
	}
	datos[total] = '\0';
	if (sscanf(datos, "HTTP/1.%*d %d", &r->estado) != 1)
		r->estado = 0;
	fin = strstr(datos, "\r\n\r\n");
	if (fin) {
		long anunciado = -1;
		int por_trozos = 0;
		char *cl;

		*fin = '\0';
		for (cl = strstr(datos, "\r\n"); cl; cl = strstr(cl + 2, "\r\n"))
			if (strncasecmp(cl + 2, "Content-Length:", 15) == 0)
				anunciado = strtol(cl + 17, NULL, 10);
			else if (strncasecmp(cl + 2, "Transfer-Encoding:", 18) == 0)
				por_trozos = 1;
		long cuerpo = (long)(total - (fin + 4 - datos));

		/* Por trozos solo está entera si llegó el trozo final vacío. */
		if (por_trozos)
			r->completa = total < MAX_RESPUESTA && limpio && cuerpo >= 5
			              && memcmp(datos + total - 5, "0\r\n\r\n", 5) == 0;
		else
			r->completa = total < MAX_RESPUESTA
			              && (anunciado >= 0 ? cuerpo >= anunciado : limpio);
		for (linea = strstr(datos, "\r\n"); linea; linea = strstr(linea + 2, "\r\n")) {
			if (strncasecmp(linea + 2, "Location:", 9) == 0) {
				char *v = linea + 11, *corte = strstr(v, "\r\n");
				size_t largo = corte ? (size_t)(corte - v) : strlen(v);

				while (*v == ' ' && largo) {
					v++;
					largo--;
				}
				if (largo >= sizeof(r->ubicacion))
					largo = sizeof(r->ubicacion) - 1;
				memcpy(r->ubicacion, v, largo);
				break;
			}
		}
		memmove(datos, fin + 4, (size_t)(total - (fin + 4 - datos)) + 1);
	} else {
		datos[0] = '\0';
	}
cerrar:
	SSL_shutdown(ssl);
	SSL_free(ssl);
	close(s);
	return 0;
}

static int contiene(const char *texto, const char *buscado)
{
	return strcasestr(texto, buscado) != NULL;
}

static int uso(void)
{
	fprintf(stderr, "uso: nuvex-sondeo --host NOMBRE [--puerto N] [--ca-file ARCHIVO | --trusted-cert HUELLA]\n");
	return 2;
}

int main(int argc, char **argv)
{
	const char *motivo = NULL;
	SSL_CTX *ctx;
	SSL *ssl;
	X509 *cert;
	int s, primero;
	unsigned char digest[SHA256LEN];
	unsigned int largo = 0;
	char huella_hex[2 * SHA256LEN + 1];

	for (int i = 1; i < argc; i += 2) {
		const char *a = argv[i];
		const char *v = i + 1 < argc ? argv[i + 1] : NULL;

		if (!v)
			return uso();
		if (strcmp(a, "--host") == 0)
			host = v;
		else if (strcmp(a, "--puerto") == 0)
			puerto = atoi(v);
		else if (strcmp(a, "--ca-file") == 0)
			ca_file = v;
		else if (strcmp(a, "--trusted-cert") == 0)
			huella = v;
		else if (strcmp(a, "--direccion") == 0)
			direccion = v;
		else if (strcmp(a, "--plazo") == 0)
			plazo = atoi(v);
		else
			return uso();
	}
	if (!host || !*host || strlen(host) > 253 || puerto < 1 || puerto > 65535 || plazo < 1 || plazo > 30)
		return uso();
	signal(SIGALRM, sin_respuesta_dns);
	signal(SIGPIPE, SIG_IGN);

	etapa("buscar");
	motivo = resolver();
	if (motivo) {
		printf("{\"fin\":true,\"red\":\"%s\"}\n", motivo);
		return 0;
	}
	s = conectar(&motivo);
	if (s < 0) {
		printf("{\"fin\":true,\"red\":\"%s\"}\n", motivo);
		return 0;
	}

	etapa("certificado");
	ctx = contexto();
	if (!ctx) {
		close(s);
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"configuracion\"}\n");
		return 0;
	}
	ssl = saludar(ctx, s);
	if (!ssl) {
		unsigned long e = ERR_peek_last_error();
		const char *razon = e ? ERR_reason_error_string(e) : NULL;

		close(s);
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"fallo\"");
		if (razon) {
			printf(",\"tlsError\":");
			json_texto(stdout, razon);
		}
		printf("}\n");
		return 0;
	}
	cert = SSL_get1_peer_certificate(ssl);
	if (!cert) {
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"sinCertificado\"}\n");
		return 0;
	}

	/* La regla de ssl_verify_cert. */
	long verificacion = SSL_get_verify_result(ssl);
	int nombre = X509_check_host(cert, host, 0, 0, NULL) == 1;
	int por_autoridad = verificacion == X509_V_OK && nombre;
	int por_huella = 0;

	if (X509_digest(cert, EVP_sha256(), digest, &largo) > 0 && largo == SHA256LEN) {
		for (int i = 0; i < SHA256LEN; i++)
			sprintf(&huella_hex[2 * i], "%02x", digest[i]);
		huella_hex[2 * SHA256LEN] = '\0';
		por_huella = huella && strlen(huella) >= 2 * SHA256LEN
		             && memcmp(huella_hex, huella, 2 * SHA256LEN) == 0;
	} else {
		huella_hex[0] = '\0';
	}
	int aceptado = por_autoridad || por_huella;

	if (aceptado)
		memcpy(huella_aceptada, digest, sizeof(huella_aceptada));
	STACK_OF(X509) *cadena = SSL_get_peer_cert_chain(ssl);
	char *sujeto_cn = nombre_campo(X509_get_subject_name(cert), NID_commonName);
	char *emisor_cn = nombre_campo(X509_get_issuer_name(cert), NID_commonName);
	char *emisor_o = nombre_campo(X509_get_issuer_name(cert), NID_organizationName);

	printf("{\"fin\":false,\"cert\":{");
	primero = 1;
	fprintf(stdout, "\"aceptado\":%s,\"via\":\"%s\",\"verificacion\":%ld,\"nombre\":%s,"
	        "\"autofirmado\":%s,\"cadena\":%d,\"aia\":%s,\"noAntes\":%lld,\"noDespues\":%lld,\"huella\":\"%s\"",
	        aceptado ? "true" : "false",
	        por_autoridad ? "autoridad" : por_huella ? "huella" : "ninguna",
	        verificacion, nombre ? "true" : "false",
	        X509_check_issued(cert, cert) == X509_V_OK ? "true" : "false",
	        cadena ? sk_X509_num(cadena) : 0,
	        con_aia(cert) ? "true" : "false",
	        segundos(X509_get0_notBefore(cert)), segundos(X509_get0_notAfter(cert)),
	        huella_hex);
	primero = 0;
	campo_texto(stdout, "sujeto", sujeto_cn, &primero);
	campo_texto(stdout, "emisor", emisor_cn, &primero);
	campo_texto(stdout, "emisorOrganizacion", emisor_o, &primero);
	printf("}}\n");
	fflush(stdout);
	free(sujeto_cn);
	free(emisor_cn);
	free(emisor_o);
	X509_free(cert);
	SSL_shutdown(ssl);
	SSL_free(ssl);
	close(s);

	if (!aceptado) {
		printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"ok\"}\n");
		return 0;
	}

	etapa("reconocer");
	struct respuesta *info = calloc(1, sizeof(*info));
	struct respuesta *login = calloc(1, sizeof(*login));
	int con_info = 0, con_login = 0;

	if (!info || !login)
		return 3;
	if (pedir(ctx, "/remote/info", info) == 0 && info->estado == 200
	    && contiene(info->cuerpo, "<info") && contiene(info->cuerpo, "<api"))
		con_info = 1;
	if (pedir(ctx, "/remote/login", login) == 0) {
		if (login->estado >= 300 && login->estado < 400 && strstr(login->ubicacion, "/remote/login"))
			con_login = 1;
		else if (login->estado == 200
		         && (contiene(login->cuerpo, "/remote/") || contiene(login->cuerpo, "fortinet")
		             || contiene(login->cuerpo, "ftnt")))
			con_login = 1;
	}
	const char *fortinet;

	if (con_info || con_login)
		fortinet = "si";
	else if (info->completa && login->completa
	         && ((info->estado >= 200 && info->estado < 300) || (info->estado >= 400 && info->estado < 500))
	         && ((login->estado >= 200 && login->estado < 300) || (login->estado >= 400 && login->estado < 500)))
		/* Dos respuestas HTTP enteras, sin redirecciones ni errores del
		 * servidor y sin señales de Fortinet: es otra cosa. */
		fortinet = "no";
	else
		fortinet = "dudoso";
	printf("{\"fin\":true,\"red\":\"ok\",\"tls\":\"ok\",\"fortinet\":\"%s\",\"senales\":[%s%s%s]}\n",
	       fortinet, con_info ? "\"info\"" : "", con_info && con_login ? "," : "",
	       con_login ? "\"login\"" : "");
	free(info);
	free(login);
	SSL_CTX_free(ctx);
	return 0;
}
