# Cambios

Este archivo sigue el formato de [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y Nuvex usa [versionado semántico](https://semver.org/lang/es/). Cada sección `## [X.Y.Z]` se muestra en la app como «Novedades» y se publica como notas de la versión.

## [4.0.1] - 2026-12-25

### Mejoras
- **Funciona en cualquier Mac con Apple Silicon y macOS 26**: Nuvex necesitaba sin decirlo las herramientas de desarrollo de Apple. En una Mac sin ellas no podía leer las conexiones y **Conectar** quedaba desactivado. Ahora trae todo lo que usa.
- **Más protegida**: macOS impide que otros programas se inserten en Nuvex mientras maneja tus contraseñas y códigos.
- **Motor VPN al día**: openfortivpn 1.24.2 limita la memoria que puede ocupar una respuesta del servidor y rechaza las mal formadas. Como cambia el motor, macOS pedirá una vez tu autorización de administrador para actualizar el ayudante.
- **Actualizaciones más seguras**: Sparkle 2.11.1 corrige fallos de memoria al aplicar una actualización.
- **Registro con fecha**: cada línea del registro indica el día además de la hora.

### Correcciones
- Si la conexión termina mientras Nuvex espera el código, el intento acaba en ese momento con su motivo, sin seguir esperando un código que ya no sirve.
- La petición del código ya no puede perderse si el mensaje del motor llega cortado en mitad de una letra acentuada.

## [4.0.0] - 2026-12-05

### Novedades
- **Nuevo icono Hexa**: tres nodos que se completan al conectar, con el núcleo en verde cuando hay una VPN activa y una insignia con el número cuando hay varias. El sobre indica que se espera un código y el signo de admiración, que algo necesita atención. Con «Reducir movimiento» las animaciones se sustituyen por un dibujo fijo.
- **General con un solo estado**: arriba aparece «Todo listo» o lo primero que falta, con el botón que lo resuelve. Debajo están Actualización de software, con un globo cuando hay una versión nueva, y «Avanzado», que reúne el ayudante, las copias de seguridad y el diagnóstico. Automatización sigue en la barra lateral, debajo de Códigos por correo.
- **Desplegables más fáciles**: el título abre y cierra cada desplegable, no solo la flecha.
- **Un problema, un botón**: si el comando `nuvex` usa otra copia de Nuvex, **Reparar comando** lo arregla con un clic y sin tocar los permisos de los asistentes; si la copia ya no existe, Nuvex lo repara solo.
- **Gmail sin configuración**: Nuvex trae su propio cliente de Google. Para leer los códigos del correo basta con **Iniciar sesión con Google**, sin crear nada en Google Cloud. Quien ya usaba un cliente propio lo conserva; en **Códigos por correo › Avanzado** se puede cambiar entre uno propio y el de Nuvex.
- **Cada aviso lleva a su solución**: los botones «Revisar…» se sustituyen por la acción concreta. **Contraseña…**, **Servidor…** u **Opciones…** abren la conexión con ese campo listo para escribir; **Preparar ayudante…**, **Preparar Codex**, **Iniciar sesión con Google** o **Permitir…** lo resuelven desde el propio aviso.
- **Diagnóstico más claro**: primero lo que necesita atención, cada problema con su botón; las comprobaciones correctas quedan resumidas y plegadas.
- **El código de Gmail, al instante**: Nuvex revisa los correos recientes desde la primera consulta, sin esperar a que la búsqueda de Gmail los indexe; en las pruebas reales, 3 de cada 7 códigos tardaban 9–10 s por esa espera. Consulta cada segundo mientras suele llegar el código, con pocas peticiones a la vez y sin repetir las ya hechas, para que Gmail no lo frene. La ventana del código dice cuánto suele tardar y, si tarda el doble, propone escribirlo a mano.
- **Gmail sencillo**: cada conexión muestra «Código automático con Gmail · Suele llegar en 4 s · funcionó hoy» y pliega remitente, prueba y espera en **Detalles**. La cuenta dice «Funciona» solo después de leer un código, qué conexiones la usan, y separa **Cambiar de cuenta…** de **Olvidar cuenta…**, que pide confirmación.
- **Resolver aquí**: si Google pide volver a iniciar sesión o falta el permiso, la ventana del código lo explica con **Iniciar sesión con Google…** y, al volver, sigue buscando el código en el mismo intento. Sin cuenta de Google, ofrece «¿Te llega por correo?» con **Leerlo de Gmail…** o **No, lo escribo yo**; si la ventana se cierra mientras inicias sesión, la conexión queda leyendo Gmail para el próximo **Conectar**.
- **Permiso tras actualizar**: si macOS necesita tu permiso para usar las contraseñas, el panel y General lo explican con **Permitir…**. Mientras tanto, las conexiones indican «Esperando tu permiso» en lugar de fallar al conectar.

### Mejoras
- **Textos sin jerga**: los avisos dejan de mostrar códigos de error, «cliente OAuth», «realm» o «autorización conjunta». Dicen qué pasa y qué hacer; los detalles técnicos quedan en «Detalles del problema» y en el registro. En General, la sección se llama **Permisos**, con **Autorizar todo…** y **Retirar autorización…**.
- **Diagnóstico al día tras actualizar**: `nuvex diagnostico` y General › Diagnóstico avisan si macOS aún espera tu permiso para usar las contraseñas, con **Permitir…**, en lugar de decir que todo está listo mientras conectar desde Terminal se detiene.
- **Sin diálogos inesperados del Llavero**: tras actualizar, Nuvex ya no abre por su cuenta el diálogo de macOS para usar las contraseñas al arrancar; General lo explica con **Permitir…**. Mientras ese diálogo está abierto, Terminal y el diagnóstico responden que falta tu permiso en lugar de quedarse esperando.
- **Diagnóstico profundo sin diálogos**: `nuvex diagnostico --profundo` lee cada contraseña igual que `conectar` desde Terminal, sin Touch ID ni diálogos de macOS; si hace falta tu permiso, lo indica.
- **Menos falsos cambios de red**: Nuvex ya no trata como cambio de red los avisos internos de macOS en los que no cambia nada, y el registro deja de anotar como «cliente no autorizado» la comprobación que hace `nuvex` antes de cada orden.
- **Sin parpadeos al desconectar**: al desconectar una VPN, las demás conservan su estado y sus botones mientras Nuvex vuelve a comprobar la red; «Comprobando el estado…» solo aparece si tarda más de 3 segundos.
- Las contraseñas y la sesión de Google se guardan cifradas con una sola clave en el Llavero. Tras cada actualización, macOS pide permiso una vez para todas, en lugar de una vez por contraseña.
- Cuenta de Google pasa a llamarse «Códigos por correo» y muestra qué conexiones la usan.
- La página de cada conexión reúne nombre, servidor, usuario y contraseña en un solo bloque, y explica el último fallo junto a su estado.
- Si el archivo de contraseñas no se puede abrir, «Empezar de nuevo…» lo guarda aparte, sin borrarlo, y conserva las conexiones.
- **Añadir conexión** queda al final de la lista de conexiones; importar perfiles se hace desde Copias de seguridad.
- Guardar o cerrar la sesión de Google ya no bloquea la interfaz mientras macOS pide permiso para el Llavero.
- **El servidor se comprueba solo**: al escribir el servidor, Nuvex comprueba sin tu contraseña que existe, que es una VPN Fortinet y si la VPN aceptará su certificado, y lo explica bajo el campo. Si pegas la dirección del navegador, se queda con el servidor y el puerto, y propone el grupo de acceso. **Conectar** espera la comprobación y, si el nombre no existe o no es una VPN Fortinet, no pide la autorización de administrador.
- **Certificado propio en un clic**: si el servidor usa su propio certificado, como el de fábrica de FortiGate, Nuvex pregunta «¿Confías en este servidor?» y basta con **Confiar en este servidor**; los detalles y la comparación con la huella de tu organización quedan plegados. Si después el servidor cambia de certificado, Nuvex lo dice y la decisión vuelve a ser tuya.
- **El certificado completo, sin pasos**: si el servidor no envía su certificado intermedio, Nuvex lo obtiene, comprueba que lo firma una autoridad de confianza y lo guarda con la conexión. Desaparece «Certificado incluido (Prepa)»: las conexiones que lo usaban pasan a la verificación automática sin hacer nada.
- **Ajustes sin saltos**: el título y el contenido ya no se mueven al pasar de General a Diagnóstico u otra página; el botón para volver está siempre en el mismo sitio y solo se activa donde sirve. **Opciones del servidor** empieza plegada y su título indica si están personalizadas.
- General ya no avisa por el estilo «Banners», que macOS pone por defecto: solo aparece si los avisos de Nuvex no se verían. **Cambiar a Alertas…** sigue en Diagnóstico.
- **Certificados más estrictos**: cada conexión confía solo en lo que eliges en **Opciones del servidor**. Con una huella, Nuvex acepta únicamente ese certificado; con la verificación automática, solo las autoridades públicas incluidas en macOS.
- **El código, solo donde hace falta**: Nuvex aprende en el primer Conectar si el servidor pide un código. Las conexiones que no lo piden ya no muestran la sección. Si el código llega a tu Gmail, la ventana del código lo propone y basta con **Enviar código** para leerlo también las próximas veces; si llega por SMS o FortiToken, lo escribes al conectar.
- Si escribes una dirección IPv6, el formulario explica que Nuvex conecta por IPv4 en lugar de fallar al conectar.

### Correcciones
- Una cancelación o un túnel sin confirmar ya no se «descartan»: Nuvex vuelve a comprobar el túnel y, si sigue activo, ofrece **Desconectar**.
- El aviso general del panel explica el problema concreto y ofrece su solución, en lugar de «Revisa los permisos».
- El ayudante sin comprobar ya no aparece como «Sin instalar», y el aviso de autorización tras actualizar incluye **Preparar ayudante…**.
- Si tus conexiones las guardó una versión más nueva, el panel ofrece **Buscar actualización…**.
- Si una reconexión falla por un dato que hay que corregir (contraseña, servidor…), la notificación ofrece **Corregir…** en lugar de **Reintentar**.
- El aviso de varias VPN que comparten rutas o DNS nombra las conexiones y abre sus opciones.
- Si el servidor rechaza un código que llegó más de un minuto después de pedirlo, Nuvex lo señala como causa probable: «El correo con el código llegó tarde», con cuánto tardó, y ofrece **Reintentar**.
- **Cancelar** solo informa de que se canceló cuando el estado del túnel lo confirma. Si el túnel sigue activo, Nuvex vuelve a detenerlo y, si no lo consigue, lo indica en lugar de darlo por cancelado.
- Dos órdenes de conectar a la vez sobre la misma VPN (por ejemplo, desde la app y la Terminal) ya no pueden arrancar dos motores. Cancelar detiene justo ese intento, aunque aún no hubiera llegado al ayudante, y solo se anuncia como cancelado si el túnel no quedó activo.
- Las consultas de detalles del túnel tienen un tiempo límite y no pueden bloquear la actualización del estado.
- Un código de Gmail ya usado no se vuelve a enviar después de reiniciar Nuvex, aunque haya varias copias abiertas.
- Si la cuenta de Google guardada está dañada, Códigos por correo lo explica y ofrece **Configurar de nuevo…**, que pide confirmación y borra solo esa cuenta.
- El motor y sus bibliotecas funcionan en todas las versiones de macOS que Nuvex admite: en 3.5.0 el motor exigía macOS 27.2 aunque la app declaraba macOS 14.

### Compatibilidad
- **Requiere macOS 26 o posterior** (antes, macOS 14). Todas las Mac con Apple Silicon pueden instalarlo. La app, el motor y sus bibliotecas se compilan para ese mínimo y la compilación falla si alguno exige más.
- El motor usa OpenSSL 3.5, la versión con soporte extendido hasta abril de 2030, compilado desde su código oficial en lugar de tomarlo de Homebrew.
- El ayudante de red pasa a la versión 4. Al actualizar, macOS pide una vez la autorización de administrador para instalarlo.
- Las contraseñas guardadas con cualquier 3.x se copian cifradas la primera vez que se usan; los originales del Llavero se conservan. La primera vez puede pedir un permiso por cada una.
- `nuvexctl.sh connect` sin `--password-stdin` deja de leer el Llavero cuando existe el almacén cifrado; usa `nuvex conectar`.

## [3.5.0] - 2026-11-28

### Novedades
- **Aspecto de macOS**: botones, formularios, fondos y el panel del código usan los controles del sistema. El campo del código recibe el borde, el foco y la tipografía de macOS en los modos claro y oscuro.
- **Ajustes empieza por tus conexiones**: General, Actualización, Ayudante, Automatización y Cuenta de Google se agrupan en la sección «Nuvex». Todas las conexiones comparten un mismo color, y el color queda para indicar su estado.
- **Alta sin perder de vista los datos**: al pulsar **Conectar**, el formulario sigue visible mientras la barra inferior muestra cada paso: guardado, autorización de macOS, conexión con el servidor, código o error.

### Mejoras
- El panel de la barra de menús es más ligero y su cabecera resume todas las conexiones, por ejemplo «1 conectada · 1 conectando», sin ocultar la que ya está activa. VoiceOver anuncia el mismo resumen.
- El icono de la barra de menús se adapta al color de la barra en todos los estados.
- Cuenta de Google se abre desde cada conexión. Al autorizar, Nuvex vuelve a esa conexión con la lectura de correo activada. Si la conexión cambió o ya no existe, la autorización se conserva sin activar nada.
- La cabecera de Automatización indica lo primero que falta y cómo resolverlo, y solo nombra los asistentes instalados.
- Si el ayudante no responde, Nuvex lo explica y ofrece prepararlo desde Ajustes, el alta, la exportación y los avisos.

### Correcciones
- `nuvex conectar` solo informa de una conexión correcta cuando su estado se ha confirmado. Una caída o una comprobación que quedó anticuada por un cambio de red devuelven su resultado concreto.
- Después de un error de certificado, de servidor o de grupo de acceso, guardar la corrección en Ajustes vuelve a ofrecer **Conectar**, sin tener que escribir otra vez la contraseña.
- Si el servidor acepta la contraseña pero no completa el acceso después de pedir el código, por ejemplo porque el correo llegó tarde, Nuvex lo indica como «Verificación no completada» y ofrece **Reintentar** en lugar de pedir que cambies tus datos.
- Después de un rechazo de autenticación, de túnel o de servidor, puedes **Reintentar sin cambios** desde los detalles de la conexión, su menú contextual o Ajustes.
- Las cuentas de macOS con un punto en el nombre (por ejemplo, `nombre.apellido`) ya pueden usar el ayudante. Basta con prepararlo una vez desde Ajustes › Ayudante.
- Preparar el ayudante en dos cuentas de la misma Mac, o mientras empieza una conexión, ya no reemplaza el motor en uso. Nuvex espera a que termine la otra preparación o pide cancelar ese intento.

### Compatibilidad
- Se conservan el identificador de la app, el protocolo del comando, los perfiles y las entradas del Llavero.
- Al actualizar no se vuelve a pedir la autorización de administrador mientras el ayudante instalado siga funcionando.
- Continúan los requisitos de Apple Silicon y macOS 14 o posterior. La app se compila con Xcode 27.2 y el SDK de macOS 27.2.

## [3.4.0] - 2026-10-30

### Novedades
- **Correos con códigos a la papelera**: una opción en Cuenta de Google permite mover el mensaje después de usar su código y confirmar la conexión. Está desactivada por defecto, conserva tu elección y pide autorización adicional de Google. Los mensajes pueden recuperarse desde la papelera; no se borran definitivamente.
- **Recuperación opcional de conexiones**: puedes activar «Reconectar si se pierde la conexión» en General. Tras una caída confirmada, Nuvex espera a tener red e intenta recuperar la conexión una vez con los permisos existentes. Puedes cancelar la espera y el servidor puede pedir otro código. Está desactivada por defecto.

### Mejoras
- El primer uso abre directamente el formulario para añadir una conexión. El nombre es opcional y **Conectar** guarda, prepara el ayudante y conecta, con las autorizaciones que macOS necesite.
- Al corregir un error o reabrir una ventana durante la sesión, Nuvex conserva el avance y recupera primero el código o la operación pendiente.
- General muestra primero las acciones necesarias para las funciones que utilizas y permite consultar aparte todos los permisos y capacidades.
- Las autorizaciones válidas se reutilizan y los avisos rutinarios de los asistentes quedan desactivados por defecto, conservando las decisiones anteriores.

### Correcciones
- Varias conexiones que renuevan la misma sesión de Google reciben un resultado coherente; cerrar o cambiar la sesión descarta sus respuestas antiguas.
- Reintentar manualmente, descartar o cancelar una caída limpia su estado anterior. Si la espera de recuperación se interrumpe, el aviso no se pierde y se vuelve a comprobar la disponibilidad sin gastar el intento antes de iniciarlo.
- El aviso de acceso al Llavero se retira cuando una comprobación completa confirma que ya está resuelto.
- La lectura de la cuenta de Google se realiza fuera de la interfaz: una espera del Llavero ya no bloquea las ventanas ni el control desde Terminal. Mientras se comprueba, los cambios de cuenta quedan bloqueados para conservar los datos guardados.
- Los ajustes de lectura de Gmail no escriben desde conexiones sin guardar ni desde una configuración bloqueada, e informan los errores de guardado.
- Restaurar conexiones conserva las autorizaciones y exclusiones actuales; los resultados distinguen lo guardado de los pasos todavía pendientes.

### Compatibilidad
- Se conservan el identificador de la app, el protocolo del comando y los datos existentes. No se amplían permisos de Gmail sin una decisión explícita.
- Continúan los requisitos de Apple Silicon y macOS 14 o posterior. El canal existente usa la identidad de firma «Nuvex Release» y actualizaciones firmadas con Sparkle; no equivale a una distribución notarizada por Apple.
- En el Llavero clásico de macOS 27.2 se observó una petición de autorización al leer la cuenta de Google pese a solicitar una lectura sin interacción. Puede requerir la intervención de la persona; no se garantiza el arranque desatendido de Gmail en esa condición.

## [3.3.0] - 2026-10-24

### Nuevo diseño
- Nuvex estrena un sistema visual unificado inspirado en macOS y Liquid Glass, con materiales, color, tipografía, espaciado, sombras y estados interactivos coherentes.
- El panel, la bienvenida, Ajustes, actualización de software, exportación y los diálogos se adaptan mejor a los modos claro y oscuro.
- La ventana del código de verificación permanece dentro del área visible, permite desplazamiento y conserva sus acciones accesibles en pantallas pequeñas y configuraciones con varios monitores.
- La navegación, los mensajes de estado y los componentes reutilizables ofrecen una experiencia más clara sin cambiar las conexiones existentes.

### Automatización
- Codex y Claude Code pueden recibir una autorización persistente, acotada y revocable para `~/.local/bin/nuvex`, sin desactivar globalmente sus sandboxes.
- El comando abre Nuvex en segundo plano cuando hace falta; la app continúa atendiendo con el menú oculto o la sesión bloqueada mientras la sesión de usuario siga iniciada.
- Una sola acción configura el CLI, las skills, las reglas de los agentes detectados y el inicio con la sesión; las skills gestionadas se mantienen actualizadas sin reemplazar archivos ajenos.
- El diagnóstico muestra el estado de Codex y Claude Code sin iniciar una VPN.

### Gmail y autenticación
- La lectura de Gmail admite mensajes MIME completos, contenido adjunto y códigos presentes solo en HTML.
- La búsqueda tolera retrasos de indexación, filtra correctamente por el momento de la conexión y vuelve a leer de forma acotada un correo recién recibido cuyo contenido aún no esté listo.
- Los reintentos respetan los límites de Gmail y distinguen fallos recuperables de sesiones revocadas, sin registrar códigos, correos ni tokens.

### VPN y estabilidad
- Nuvex recupera automáticamente el control local y reconcilia el estado de las VPN después de reactivar la Mac o recuperar la conexión de red.
- Las conexiones canceladas, las reconexiones y las solicitudes simultáneas mantienen un estado consistente sin dejar tareas ni operaciones duplicadas.
- El socket de automatización se recupera si su escucha se interrumpe o desaparece su ruta.

### Seguridad
- Las reglas de agentes son privadas, idempotentes y revocables; solo autorizan el comando oficial de Nuvex.
- El control local valida el usuario, el binario oficial, el protocolo y la política configurada para cada VPN.
- La actualización conserva el motor autorizado cuando no cambió, evitando solicitudes administrativas innecesarias.

### Correcciones
- Gmail ya no deja esperando una conexión cuando el correo es visible pero todavía no aparece en todos los resultados de búsqueda.
- Una reconexión posterior ya no puede recibir por error el resultado tardío de un intento anterior.
- Las conexiones en espera pueden cancelarse correctamente, incluso mientras macOS solicita acceso al Llavero.
- Codex Desktop descubre la skill y reutiliza su autorización aunque use un directorio de configuración aislado.
- El comando encuentra siempre la instalación y el socket correctos aunque un agente use un entorno aislado.
- El icono de Nuvex conserva el logotipo correcto en los tamaños pequeños usados por Ítems de inicio y otras vistas del sistema.

### Compatibilidad y limitaciones conocidas
- Los artefactos oficiales de esta versión son para Mac con Apple Silicon (arm64) y macOS 14 o posterior.
- Perfiles, preferencias, credenciales del Llavero, cuenta Gmail, políticas de automatización y protocolo del CLI conservan sus formatos actuales; la actualización no requiere migración destructiva.
- macOS no ejecuta Nuvex, Gmail ni los agentes durante una suspensión real. Al despertar se reanudan únicamente las operaciones que continúen vigentes; antes de iniciar sesión tampoco están disponibles la automatización por usuario ni su Llavero.
- En Claude Code, enviar manualmente un código mediante una tubería puede requerir una aprobación puntual; Nuvex no amplía la autorización a comandos ajenos como `printf`.
- La certificación física de bloqueo de sesión, suspensión, reactivación, reinicio y pérdida de Internet debe completarse en cada entorno donde esas condiciones sean críticas.

## [3.2.1] - 2026-10-20

### Correcciones
- Codex y Claude Code ya no se quedan esperando cuando su sandbox impide abrir Nuvex: el comando `nuvex` lo detecta al momento y les indica repetir la orden fuera del sandbox, sin abrir la app de forma insegura. Pulsa **Actualizar** en las habilidades de **Ajustes › Automatización** para que los asistentes reciban estas instrucciones.

## [3.2.0] - 2026-10-20

### Mejoras
- Automatización usa estados, eventos y motivos estables en JSON, limita el tiempo de respuesta y permite un diagnóstico profundo opcional del Llavero.
- Las instalaciones nuevas piden confirmación antes de aceptar acciones remotas; las preferencias existentes se conservan.
- El diagnóstico ejecuta el comando instalado de extremo a extremo y diferencia configuración local de credenciales o servidores realmente probados.
- Las actualizaciones y su publicación validan SemVer sin regresiones, compilación, canal, tipo de paquete, HTTPS, firma EdDSA y espacio disponible; el siguiente arranque exige la versión exacta y conserva cualquier diagnóstico pendiente hasta mostrarlo.
- La prueba de actualización completa reproduce en copias temporales la descarga firmada, el parche delta, la extracción y el reemplazo; además comprueba que una interrupción o una firma inválida conserve intacta la versión anterior, sin modificar la app instalada ni depender de servicios externos.
- La pantalla de actualización distingue entre una instalación programada y una que espera a que termine una conexión, un guardado o la preparación del ayudante.
- La versión instalada y la compilación candidata se identifican claramente; después de reiniciar se confirma el resultado y, si la instalación no se completó, se informa que la versión anterior y los datos se conservaron.
- Los fallos ocurridos fuera de la pantalla de actualización dejan un aviso discreto en el panel y un indicador en Ajustes hasta que se revisan.
- Los fallos de red, firma, configuración, espacio o permisos muestran una explicación segura y una acción útil, sin exponer detalles técnicos internos.

### Correcciones
- `nuvex conectar` ya no informa un fallo durante el intervalo entre el arranque del túnel y su confirmación en el estado.
- `nuvex desconectar` puede cancelar una conexión que aún está arrancando o esperando un código.
- Una cancelación solo se informa como completada tras confirmar el estado del túnel; una confirmación en la Mac ya vencida no ejecuta la orden.
- Un diagnóstico con pendientes devuelve un código de salida distinto de cero y el registro se rota para no crecer indefinidamente.
- La instalación y la restauración desde código conservan la app anterior hasta verificar firma, versión, arranque y control local; si fallan, la recuperan y vuelven a abrir, sin cerrar otras copias de Nuvex ni continuar con una conexión en curso cuyo estado no se pudo comprobar.
- Cancelar una búsqueda temprana ya no permite que una respuesta tardía reactive la actualización, y las notas HTML se convierten localmente sin cargar recursos externos.
- Una actualización descargada se extrae y verifica antes de ofrecer instalarla al cerrar; el diagnóstico anterior no se borra por un fallo de búsqueda ajeno.
- La publicación se cancela si no puede recuperar el appcast anterior y comprueba que cada ZIP conserve su versión y canal, evitando perder historial o mover versiones entre estable y beta.

## [3.1.2] - 2026-10-18

### Mejoras
- **Conectar desde toda la fila**: cuando una VPN está desconectada, ya no hace falta acertar en el candado; pulsar cualquier parte de la fila inicia la conexión. Las conexiones activas conservan sus detalles desplegables.
- **Automatización más fácil de comprobar**: Ajustes revisa permisos, ayudante, Llavero, conexiones, comando y habilidades sin intentar conectar una VPN.
- **Control remoto más robusto**: valida el comando y la versión del protocolo, e impide que dos órdenes modifiquen la misma conexión al mismo tiempo.
- **Ajustes siempre navegables**: la barra lateral se mantiene visible porque contiene la navegación principal de la ventana.
- **Versiones anteriores sin duplicados**: el instalador guarda los respaldos como ZIP para que macOS no los muestre como copias adicionales de Nuvex.

### Correcciones
- Al quitar una habilidad, Nuvex conserva cualquier otro archivo que exista en su carpeta y no sigue enlaces simbólicos.
- La herramienta de control puede reutilizar el motor y las bibliotecas de la app instalada cuando no hay una compilación local.
- La publicación conserva las URL correctas de versiones anteriores al generar actualizaciones delta.

## [3.1.1] - 2026-10-18

### Mejoras
- **Cancelar una conexión en curso**: mientras una VPN conecta, su fila muestra el tiempo transcurrido y un botón «Cancelar». Las demás VPN no se tocan.
- **Errores de Gmail que se entienden**: si no se puede leer el código del correo, el panel dice por qué (sesión caducada, permiso que falta, Gmail API desactivada o sin conexión), cómo resolverlo y ofrece «Volver a buscar».
- **Qué se guardó y qué quedó pendiente**: al guardar una conexión, Nuvex indica por separado las conexiones, las contraseñas del Llavero y el ayudante de red, con «Autorizar el ayudante ahora» si hace falta.

### Correcciones
- «Buscar actualizaciones» ya no abre una segunda ventana: todo ocurre en Ajustes › Actualización de software.
- Las consultas al motor tienen tiempo límite y ya no pueden quedarse esperando para siempre; un intento de conexión que no termina se detiene a los 5½ minutos.

## [3.1.0] - 2026-10-17

### Novedades
- **Actualización de software**: Nuvex busca versiones nuevas cada día, te muestra qué cambió y se actualiza con un clic. Tus conexiones, contraseñas y ajustes se conservan, y las VPN siguen conectadas mientras se instala.
- **Conecta con Claude Code o Codex**: pídeles «conéctame a la VPN de la oficina» y lo harán, incluso si no estás frente a la Mac. Tú decides qué pueden hacer en Ajustes › Automatización.
- **Código por correo automático**: conecta tu cuenta de Gmail (solo lectura) y Nuvex usará el código de FortiToken en cuanto llegue.
- **Aviso de desconexión con Reconectar**: si una VPN se cae, el aviso se queda en pantalla con el estilo «Alertas» y la reconecta sin abrir la app.
- **Exportar e importar conexiones** en un archivo cifrado con una frase, para llevarlas a otra Mac. Las contraseñas son opcionales y piden Touch ID.

### Mejoras
- Icono de la barra más claro: verde al estar conectada y con un trazo animado mientras conecta.
- La ventana del código de verificación ya no bloquea Nuvex y muestra de qué VPN es.
- Copias automáticas de la configuración antes de cada actualización, con restauración desde Ajustes › General.
- Comprobación tras actualizar: si macOS necesita volver a autorizar algo, Nuvex lo pide en ese momento.

## [3.0.0] - 2026-10-16

### Añadido
- Interfaz renovada al estilo de macOS: panel compacto, Ajustes por conexión, bienvenida y mensajes de error con acción.
