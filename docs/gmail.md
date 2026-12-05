# Leer el código de verificación desde Gmail

Algunas VPN envían un código por correo cada vez que te conectas. Nuvex puede leerlo de tu Gmail y usarlo sin que lo copies, también cuando le pides a Claude Code o a Codex que conecten estando fuera de casa.

Por defecto Nuvex pide permiso de **lectura** (`gmail.readonly`). Solo busca correos del remitente que indiques en cada conexión, recibidos después de empezar a conectar, y nunca guarda el código ni el contenido del correo. En una conexión que aún no lee Gmail, cuando el servidor pide un código, busca además durante un minuto el correo de FortiToken (`DoNotReply@notification.fortinet.net`) solo para proponértelo: nunca lo envía sin que pulses **Enviar código**. Opcionalmente puede enviar a la papelera el mensaje cuyo código completó una conexión, con un permiso adicional explicado más abajo.

Nuvex trae su propio cliente de Google: no hace falta crear nada en Google Cloud. Si tu organización exige su propio proyecto de Google, puedes usar un cliente propio (al final de esta guía).

## 1. Conecta la cuenta en Nuvex

1. Abre **Ajustes de Nuvex › Códigos por correo** y pulsa **Iniciar sesión con Google**. Se abre el navegador.
2. Si Google muestra «Google no verificó esta app», pulsa **Configuración avanzada › Ir a Nuvex** y acepta el permiso de lectura de Gmail. Nuvex no es una app verificada por Google.
3. Al volver, Nuvex muestra tu dirección y «Sesión guardada». La disponibilidad real de Google y el permiso se comprueban al leer un código: tras la primera lectura correcta de la sesión, la cuenta pasa a «Funciona». Debajo dice cuándo leyó el último código y qué conexiones la usan, por ejemplo «Leyó un código hoy · usada por Oficina central y Sucursal».

El token de la sesión se guarda cifrado junto a tus contraseñas, con la clave en el Llavero de macOS. La lectura es opcional: puedes seguir conectándote y escribir el código sin configurar Google.

La cuenta se comprueba en segundo plano y los cambios quedan bloqueados mientras
termina. En macOS 27.2 se observó que el Llavero clásico puede pedir autorización
aunque Nuvex solicite una lectura sin interacción. La aplicación sigue
respondiendo durante la espera, pero Gmail puede requerir esa intervención.
Si no se concede el acceso, Nuvex conserva la cuenta y ofrece recuperarlo; no
es necesario importar de nuevo el cliente.

## 2. Activa la lectura en cada conexión

No hace falta saberlo de antemano. Nuvex aprende en el primer **Conectar** qué
pide cada servidor y lo recuerda por conexión:

- Si el servidor no pide código, la conexión no muestra nada sobre códigos.
- Si lo pide y el correo de FortiToken llega a tu Gmail, la ventana del código
  lo propone con **Leerlo de Gmail las próximas veces** marcado: basta con
  **Enviar código**. Si lo desmarcas, la conexión muestra después «Este servidor
  te envía el código por correo» con **Leerlo de Gmail**.
- Si lo pide y no llega por correo (SMS, FortiToken), la conexión muestra «El
  servidor pide un código · Lo escribes al conectar» con **Me llega por
  correo…** por si lo recibes desde otra dirección.

Las conexiones que ya leían Gmail conservan la lectura. La sección está en
**Ajustes de Nuvex › (tu conexión) › Código de verificación** y muestra el
resultado: «Código automático con Gmail · Suele llegar en 4 s · funcionó hoy».
El tiempo habitual y la fecha se guardan solo cuando un código leído de Gmail
abrió el túnel y Nuvex lo confirmó. Para dejar de leerlo, pulsa **Prefiero
escribirlo yo**.

La conexión debe estar guardada. Si Nuvex no pudo leer los ajustes o estos
requieren una versión posterior, los controles quedan bloqueados y se explica el
motivo. Los fallos de escritura se muestran en la sección y no se anuncian como
un guardado correcto.

Remitente, asunto, espera, patrón y **Probar** están en **Detalles**, plegado
aunque los hayas personalizado.

1. Al activar la lectura, los campos se rellenan con el formato de FortiToken por correo, que es el habitual:
   - Remitente: `DoNotReply@notification.fortinet.net`
   - Asunto contiene: `AuthCode`

   Esos correos llegan con el asunto «AuthCode: 043051» y el texto «Your authentication token code is 043051.».
2. Si tu servidor envía el código desde otra dirección, cambia el **Remitente**. Es obligatorio.
3. **Asunto contiene** es opcional: sirve para ignorar otros correos del mismo remitente.
4. Pulsa **Detalles › Probar con el último correo**. Nuvex muestra el código enmascarado, por ejemplo `48••13`, si encuentra uno de los últimos 7 días.

Si el código no aparece, escribe en **Detalles › Patrón** una expresión regular con un grupo que capture el código, por ejemplo `Código: (\d{6})`.

## Cómo funciona al conectar

1. Al pulsar **Conectar**, antes de llamar al servidor, Nuvex comprueba que puede leer la sesión de Google. Si macOS debe dar permiso (por ejemplo, tras actualizar Nuvex), lo pide en ese momento, cuando el plazo del código aún no corre. Las recuperaciones automáticas y las conexiones pedidas por un asistente o la Terminal nunca abren ese diálogo; si hace falta, la ventana del código ofrece **Permitir…**.
2. Cuando el servidor pide el código, aparece la ventana del código con el estado en un renglón: «Buscando en Gmail · 0:03» y, si la conexión ya leyó códigos, «Suele llegar en N s.». Si tarda el doble de lo habitual (al menos 15 s), dice «Tarda más de lo habitual (suele llegar en N s)» y deja el cursor en el campo. Si falta el permiso de macOS, el renglón dice «Nuvex necesita tu permiso para leer Gmail» con **Permitir…**; al concederlo, la búsqueda sigue sola.
3. Nuvex consulta Gmail cada segundo durante los primeros 20 s, cuando suelen llegar los códigos, y después cada pocos segundos hasta el tiempo configurado (2 minutos por defecto). Desde la primera consulta revisa a la vez la búsqueda de Gmail y los correos más recientes, porque el índice de búsqueda puede tardar varios segundos en incluir un correo nuevo. De los recientes solo pide remitente, asunto y fecha; el contenido se descarga únicamente si coinciden con la conexión. Esas cabeceras se piden en lotes de cinco, del correo más nuevo al más antiguo; cuando un lote ya incluye uno anterior al intento, el resto espera al sondeo siguiente, de modo que cada sondeo avanza sin saturar a Gmail. Antes de entregar un código revisa también esos restantes, por si alguno trajera otro código. Las cabeceras ya vistas se recuerdan mientras la app sigue abierta con la misma cuenta, así que ni el sondeo siguiente ni la próxima conexión las vuelven a pedir. Si Gmail frena alguna petición, Nuvex la repite una vez sola, salvo que Gmail pida esperar, y entonces respeta el plazo más largo; si el freno sigue, no entrega ningún código, porque el correo sin revisar podría traer otro, y reintenta como ante cualquier fallo pasajero. Un permiso retirado detiene la lectura en seguida. Si hay un fallo de red, cuota o servidor, usa reintentos exponenciales con jitter y respeta `Retry-After`; nunca reintenta sin límite.
4. Al encontrar el código, lo escribe y conecta («Código recibido de … Conectando…»). Puedes pulsar **Revisar** para detenerlo.
5. Si no llega a tiempo, puedes escribirlo a mano o un asistente puede enviarlo con `nuvex codigo`.

### Si Google pide iniciar sesión otra vez

Si la sesión caducó (por ejemplo, cambiaste la contraseña de Google) o falta el
permiso de lectura, la ventana del código dice «Google pidió que vuelvas a
iniciar sesión» con **Iniciar sesión…**. Google propone la misma
cuenta. Al volver, la ventana muestra «Sesión recuperada.» y sigue
buscando en el mismo intento, sin otro **Conectar**. Si el intento terminó
mientras tanto, la cuenta queda recuperada, pero Nuvex no vuelve a conectar por
su cuenta: pulsa **Conectar** cuando quieras. Un permiso que falta se vuelve a
autorizar sin cerrar la sesión.

Si aún no hay cuenta de Google, la ventana pregunta «¿Te llega por correo?
Nuvex puede leerlo de Gmail.» con **Leerlo de Gmail…** y **No, lo escribo yo**.
Al iniciar sesión, la conexión pasa a leer el correo de FortiToken y la
búsqueda empieza en ese momento. Si la ventana se cerró antes de terminar en
Google, la conexión queda leyendo Gmail igualmente y lo usará en el próximo
**Conectar**. **No, lo escribo yo** equivale a **Prefiero escribirlo yo** de
Ajustes: no se vuelve a preguntar en esa conexión, y se puede cambiar desde su
página.

Nuvex revisa el árbol MIME completo, incluidas partes de texto que Gmail entrega mediante `attachmentId`. Prueba primero el texto plano y también HTML si el primero no contiene un código. Elige el candidato más reciente por la fecha interna de Gmail y no reutiliza un mensaje ya usado, tampoco tras reiniciar Nuvex: guarda en `ajustes.json` una huella del mensaje y la cuenta durante 24 horas (sin el código ni el contenido) y lo descarta antes de descargarlo. Si los ajustes no se pueden escribir, el código se entrega igual y la protección dura hasta cerrar Nuvex. El cuerpo acumulado tiene un límite de 256 KiB. Tras perder red o reactivar la Mac, una búsqueda pendiente se reanuda automáticamente si el intento de conexión sigue vigente.

El equipo debe estar despierto para consultar Gmail. Durante una suspensión real macOS detiene CPU y red; Nuvex reconcilia el estado al reactivarse, pero no puede recibir el correo mientras está dormido.

## Enviar el correo usado a la papelera · Opcional

En **Ajustes de Nuvex › Códigos por correo › Detalles**, activa
**Enviar el correo a la papelera después de usar el código**. Está desactivado
por defecto, también al actualizar. La elección se guarda inmediatamente y se
conserva al reiniciar; se aplica a todas las conexiones que lean códigos de Gmail.
No cambia la configuración del ayudante.

Nuvex explica el alcance antes de activar la opción. Si la sesión solo tiene
lectura, abre de nuevo el inicio de sesión para solicitar `gmail.modify`, el
permiso mínimo que admite `messages.trash`. Google también permite modificar
y enviar correo con ese permiso; no ofrece uno limitado a la papelera de los
códigos. Nuvex usa únicamente lectura y traslado del mensaje concreto, nunca
envío ni borrado definitivo. Google Workspace o la configuración/verificación
del cliente OAuth pueden impedir concederlo; revisa **Acceso a datos** del
proyecto si Google rechaza el permiso.

Si aún no preparaste el cliente, la opción queda guardada para el siguiente
inicio de sesión. Si cancelas o Google no concede modificación, queda pendiente
de autorización y los correos se conservan. La lectura con una sesión válida
puede seguir funcionando. **Autorizar la papelera…** permite solicitar el acceso
de nuevo desde la cuenta conectada. Las sesiones antiguas conservan su acceso de
lectura: no se amplían permisos al arrancar ni al conectar una VPN.

El traslado requiere las tres condiciones: código de ese correo entregado por
stdin, proceso de conexión satisfactorio y túnel confirmado por una consulta
del mismo intento iniciada después de cumplir los dos primeros requisitos.
Una respuesta tardía de una consulta anterior no autoriza el traslado.
La confirmación del correo caduca a los 30 segundos del resultado satisfactorio
del proceso. Si la consulta vigente muestra el túnel desconectado o el perfil
ausente, se conserva el correo y una conexión posterior no reactiva ese traslado.
Se conserva el mensaje si cancelas, falla el intento,
no puede confirmarse el túnel, se usa otro código manual o responde Terminal.
**Revisar** detiene el envío; si después envías el mismo código encontrado,
mantiene su origen. **Probar con el último correo** nunca mueve mensajes.
Solo se conserva en memoria el ID del mensaje y la identidad de la sesión,
sin persistirlos ni escribirlos en el registro.

Se realiza un traslado por intento, sin reintentos ni autorizaciones en segundo
plano. Si Gmail no lo confirma, el aviso queda en **Cuenta de Google** y la VPN
no se desconecta. Un fallo de red puede dejar el resultado indeterminado:
comprueba Gmail antes de mover el mensaje manualmente. Cerrar la app antes del
traslado puede dejar el correo en su carpeta; no hay cola persistente.

Desactivar la opción detiene traslados todavía no enviados; una petición ya
enviada puede completarse. No restaura mensajes ni revoca el permiso de Google.
Para volver a solo lectura, cierra sesión y vuelve a entrar con la opción
desactivada, o retira el acceso desde Google. Los mensajes pueden recuperarse
desde la papelera mientras Gmail los conserve allí, conforme a sus políticas.

Referencias: [messages.trash](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.messages/trash),
[alcance de gmail.modify](https://developers.google.com/workspace/gmail/api/auth/scopes) y
[OAuth para escritorio](https://developers.google.com/identity/protocols/oauth2/native-app).
Las apps instaladas solicitan de nuevo el conjunto de permisos; no se usa
autorización incremental ni se solicita `https://mail.google.com/`.

## Quitar el acceso

- **Cambiar de cuenta…** abre Google para elegir otra cuenta. Si eliges una distinta, Nuvex guarda la nueva y retira el acceso de la anterior; si Google no lo confirma, Nuvex lo avisa. Si cancelas, conserva la que tenías. Una cuenta con la sesión caducada también se puede olvidar.
- **Detalles › Olvidar cuenta…** pide confirmación, dice qué conexiones la usan, revoca el acceso en Google y lo borra del Llavero. Esas conexiones vuelven a pedirte el código al conectar.
- Al olvidar la cuenta se retiran también los permisos guardados de esa sesión; se conserva el cliente para volver a iniciar sesión.
- También puedes retirarlo desde [tu cuenta de Google › Seguridad › Apps de terceros](https://myaccount.google.com/connections).

## Usar tu propio cliente de Google · Opcional

Solo hace falta si tu organización no permite el cliente de Nuvex. Las cuentas configuradas con un cliente propio en versiones anteriores lo conservan: Nuvex nunca lo sustituye sin que lo pidas.

1. Entra en [Google Cloud Console](https://console.cloud.google.com/) y crea un proyecto, por ejemplo «Nuvex».
2. En **APIs y servicios › Biblioteca**, busca **Gmail API** y pulsa **Habilitar**.
3. En **APIs y servicios › Pantalla de consentimiento de OAuth** (o **Google Auth Platform**):
   - Tipo de usuario: **Externo**. Nombre de la app: «Nuvex». Correo de asistencia: el tuyo.
   - En **Público** o **Usuarios de prueba**, añade tu dirección de Gmail.
   - Pulsa **Publicar app** para pasarla a **En producción**. Si la dejas en modo de prueba, Google cierra la sesión cada 7 días.
4. En **Credenciales › Crear credenciales › ID de cliente de OAuth**, elige **App de escritorio** y descarga el archivo JSON. No lo compartas.
5. En Nuvex, abre **Códigos por correo › Detalles › Usar un cliente propio…**, pulsa **Importar archivo de Google…** y vuelve a iniciar sesión. Si ya tienes los datos separados, usa **Introducir los datos manualmente**.

**Detalles › Usar el cliente de Nuvex…** retira el acceso del cliente propio, lo borra y vuelve al de Nuvex; después inicia sesión otra vez.
