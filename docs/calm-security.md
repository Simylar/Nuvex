# Apple + Premium / Calm Security

Propuesta evaluada sobre la interfaz SwiftUI/AppKit de Nuvex 3.4.0
(`1d5f804`). La primera iteración se construyó en una copia aislada. Esta
página documenta su diseño y sus límites. [La guía de estilo](../STYLE_GUIDE.md)
documenta la implementación del repositorio.

## Decisión de producto

La experiencia cotidiana empieza con tres preguntas. ¿Qué conexiones puedo
usar? ¿Cuál está activa o necesita mi intervención? ¿Qué puedo hacer ahora?
La respuesta cabe en el panel de la barra de menús. Ajustes concentra la
edición y las decisiones duraderas. La ventana de verificación mantiene el
foco en una acción que vence y pertenece a una conexión concreta.

La identidad reside en el hexágono de Nuvex en la barra de menús, el azul
mineral de los estados en curso y una jerarquía serena. Cada estado tiene
nombre y símbolo. En el panel de conexiones, el verde corresponde a un túnel
comprobado. La ventana del código describe su propio estado sin anunciar una
VPN activa.

Apple recomienda apoyar los flujos de Mac en la barra de menús, el teclado,
las ventanas redimensionables y los controles del sistema. macOS 27 refina el
tratamiento de barras laterales, barras de herramientas y bordes de
desplazamiento. Nuvex aprovecha ese comportamiento a través de
`MenuBarExtra`, `NavigationSplitView`, `List`, `Form` y `safeAreaBar`.
El producto declara macOS 14 como mínimo y conserva los respaldos existentes.
[Diseñar para macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) ·
[Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/) ·
[What’s new in SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269/).

## Auditoría y alcance

| Área | Antes | Después o siguiente decisión | Por qué |
| --- | --- | --- | --- |
| Barra de menús | Hexágono reconocible. El contador aún puede reflejar la última consulta fallida. El anuncio reúne operaciones con distinto significado. | **Iteración.** Conservar la marca y mostrar el contador solo cuando el estado es válido. Distinguir código pendiente, reconexión y desconexión en el nombre accesible. | Una consulta fallida debe conservar el contexto sin hacer pasar una lectura antigua por vigente. |
| Panel diario | Cabecera pequeña. Una VPN activa, un intento y distintos avisos compiten en la misma lista. | **Iteración.** Dar jerarquía a la cabecera y conservar filas y atajos en su orden. Dar a cada fila una acción explícita. Trasladar una versión disponible al comando de actualización y mantener visible el fallo de instalación. | Permite escanear el panel sin que se muevan los destinos conocidos de ⌘1–⌘9. |
| Estado sin comprobar | El aviso aparece debajo de las filas. Los detalles de una conexión pueden parecer vigentes. | **Iteración.** Poner la comprobación encima de la lista, omitir el acceso a detalles del túnel durante la incertidumbre y mantener accesible detener un túnel o cancelar un intento. | La incertidumbre y su resolución se leen antes de los datos afectados. |
| Caída y autenticación | La fila puede quedar en «Cambiar…» y la explicación requiere desplegar detalles. Ajustes muestra el título del error sin su explicación. | **Iteración.** Identificar la acción de credenciales, mostrar la explicación del modelo en el detalle y conservar el registro bajo demanda. | La persona llega a la edición con el motivo del fallo y un camino de recuperación. |
| Añadir conexión | El alta inicial, «Añadir conexión» del panel y «+» en Ajustes abren dos formularios con resultados distintos. | **Siguiente.** Estudiar unificar el alta explícita alrededor del flujo existente `Bienvenida`, conservando una entrada de importación y sin sacrificar borradores. Mantener separados Guardar y Conectar al editar un perfil. | El primer uso ya guarda, prepara y conecta en una acción. Antes de unificar entradas hay que comprobar los casos en que se añade un perfil para configurarlo más tarde. |
| Verificación | Icono grande, ejemplo numérico, contador y estado de Gmail compiten con el campo. El botón «Conectar» aparece antes de confirmar el túnel. | **Iteración.** Nombre de la conexión visible, campo nativo con foco, «Enviar código» y acciones fijas al pie. Gmail queda debajo del campo. Añadir acceso al mismo panel desde Ajustes cuando está pendiente. | Enviar el código y confirmar el túnel son dos sucesos distintos. Un problema de correo permite seguir escribiendo o pegando el código. |
| Gestión de conexiones | La barra lateral antepone opciones globales y asigna un color diferente a cada perfil. El estado de la contraseña puede truncarse. | **Iteración.** Primero Conexiones y después Nuvex. SF Symbols en la navegación, estado del perfil en el detalle y texto de Llavero más breve. Conservar `+`, `−`, menú contextual, borradores y ⌘S. | La conexión se reconoce por su nombre, servidor y estado. La selección y el foco los administra macOS. |
| General, permisos y ayudante | General ya resume hasta tres pendientes. La autorización conjunta y el diagnóstico agregan densidad. | **Siguiente.** Mantener el resumen y conectar cada bloqueo con su pantalla. Revisar el lenguaje de alcance antes de cambiar la estructura. | Acceder a una función, consentir su uso y conceder un permiso externo son pasos distintos. |
| Cuenta de Google y código por conexión | Coexisten el cliente OAuth, sesión, papelera y reglas de extracción. Son tareas de frecuencias distintas. | **Siguiente.** Destacar el siguiente paso de la cuenta y dejar las decisiones opcionales en su contexto. Conservar lectura por conexión, entrada manual, consentimiento de Google y papelera voluntaria. | Un fallo de una función opcional no debe bloquear la verificación manual ni degradar el estado de una VPN conectada. |
| Automatización y Terminal | La pantalla reúne permisos, agentes, exclusiones, diagnóstico y comandos. | **Siguiente.** Jerarquizar qué está permitido y para qué perfiles antes del diagnóstico. Conservar revocación y comprobaciones avanzadas. | La interfaz debe mostrar el alcance efectivo de la delegación. |
| Importación, exportación y copias | Acciones en la barra lateral y en General. Exportar y restaurar ya distinguen datos y consecuencias. | **Siguiente.** Unificar nombres y expectativas de entrada. Conservar selección, cifrado, confirmación y resultados parciales. | La comodidad de acceso no puede ocultar qué se sobrescribe o qué datos se incluyen. |
| Actualización y novedades | Hay entrada en Ajustes, comando y avisos. El flujo distingue disponibilidad, firma, preparación, instalación y verificación posterior. | **Iteración.** Reducir el peso de la disponibilidad rutinaria en el panel. **Siguiente.** Afinar el texto y la jerarquía de estados en su pantalla. | Una actualización rutinaria no requiere el mismo protagonismo que un túnel fallido. |
| Ventanas, reapertura y notificaciones | La app recupera primero código o alta pendiente y después una conexión relevante. Los avisos dependen de preferencias. | **Conservar.** Revisar restauración de foco y coexistencia de ventanas durante la integración. | El panel es transitorio y la operación puede seguir en curso al cerrarlo. |

## Reglas visuales para la siguiente iteración

| Sistema | Regla de Calm Security |
| --- | --- |
| Tipografía | SF del sistema. Usar `Tipo.titulo` para una tarea, `Tipo.cuerpoEnfasis` para el nombre de la conexión, `Tipo.cuerpo` y `Tipo.apoyo` para texto de trabajo. Cifras monoespaciadas solo en datos que cambian o se introducen como código. No usar texto terciario para instrucciones. |
| Color | Probar `Paleta.calmaTexto` con azul mineral `#254F7B` en claro y `#A0C6F2` en oscuro. Los botones y el foco siguen el acento de macOS. Éxito, atención y error conservan sus roles en `Paleta`. Los tonos van acompañados de nombre y símbolo. |
| Espaciado | Reutilizar `Espacio` y `Tamano`. En la muestra, filas de al menos 48 pt, ancho del panel de 360 pt, Ajustes a partir de 780 × 580 pt y verificación a partir de 300 × 280 pt. Dejar que los nombres largos se ajusten y los detalles se desplacen. |
| Superficies | Cromo y material administrados por macOS. Mantener formularios y contenido en superficies neutras. Dejar el vidrio regular para controles y navegación que lo reciben del sistema. Comprobar siempre con fondo claro, oscuro y de alto detalle. [Materials](https://developer.apple.com/design/human-interface-guidelines/materials). |
| Iconografía | Marca propia en el icono de la barra. SF Symbols en controles y estados. Marca de verificación para conexión confirmada, puntos para intento y signo de interrogación para una lectura indeterminada. Usar iconos compactos y con etiquetas en acciones que lo requieren. |
| Interacción | Una acción principal por tarea. Mantener Cancelar y Enviar visibles con desplazamiento. Conservar selección, atajos y clic de fila. Ampliar detalle sin cambiar de pantalla cuando la explicación sea breve. |
| Movimiento | Preservar solo el movimiento que comunica progreso o apertura. En la fila se detiene el anillo con «Reducir movimiento». La descripción del estado permanece visible. Los cambios de diseño se prueban sin animaciones de entrada. |
| Accesibilidad | Usar contraste en la superficie efectiva y verificar 4.5:1 para texto normal, incluidos los mensajes y los enlaces en oscuro. Probar teclado, lectura de nombre, estado y acción, ajuste de texto largo y visibilidad del foco en ventanas pequeñas. [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [Dark Mode](https://developer.apple.com/design/human-interface-guidelines/dark-mode). |

## Contratos que guían el diseño

- VPN activa significa túnel confirmado por una consulta vigente. El modelo
  conserva la responsabilidad de confirmar el estado y de asociar cada
  respuesta con su intento.
- El Llavero, Touch ID, el ayudante y OAuth tienen estados y autoridades
  propios. Enviar un código, autorizar un permiso y guardar un perfil tienen
  resultados independientes.
- La recuperación automática es opcional y cancelable. Reutiliza permisos
  vigentes y reserva un intento por conexión iniciada manualmente.
- Se preservan rutas, DNS, TLS, formatos de importación, exclusiones, permisos
  y los contratos de Terminal, asistentes y actualización. La iteración visual
  no requiere cambios en esos componentes.

## Resultado de la primera iteración

- **Capturas nativas.** 32 renderizados de las mismas vistas con datos ficticios,
  antes y después. Ocho escenarios en claro y oscuro. Se incluyeron Ajustes a
  780 × 580 y 1180 × 820 pt y verificación a 300 × 280 y 360 × 340 pt. Los
  renderizados usan los respaldos de materiales del modo de captura.
- **Interacción nativa en macOS 27.2.** Compilación de depuración y pruebas
  locales de la app. Se verificaron el foco inicial, Tab, Retorno y Escape
  del alta. ⌘1 disparó la acción esperada en las filas de conexión,
  desconexión y reconexión y no inició una conexión de estado desconocido.
  El `NSPanel` de verificación recibió el foco, conservó la solicitud ante
  Retorno vacío, envió un código ficticio con Retorno y canceló con Escape.
  También se ejecutaron las comprobaciones existentes de recuperación,
  desconexión confirmada y asociación del código al intento.
- **Legibilidad.** El azul mineral obtuvo un contraste mínimo de 7,77:1 en
  las superficies sólidas comprobadas en claro y de 8,20:1 en oscuro. La
  primera revisión detectó símbolos laterales oscuros y truncamiento del
  estado de la contraseña. Se corrigieron ambos y se volvió a renderizar.
  Los ratios se refieren al token y esas superficies, no al material compuesto.
- **Comparador.** Playwright verificó la carga de las 32 capturas, el foco con
  Tab y las opciones de escenario, apariencia y vista a 1024 y 320 px.

La mayor ganancia se observa al pedir un código o perder certeza del estado.
El panel mantiene visibles el problema y su acción, y el código se puede
enviar con independencia de Gmail. Ajustes gana coherencia y legibilidad,
aunque las secciones globales conservan su densidad original. La fila del
panel usa más altura. Conviene comprobar el coste en listas largas y pantallas
pequeñas antes de integrar el cambio.

## Validación pendiente y orden de trabajo

1. Revisar la composición de materiales del panel y Ajustes abiertos, el orden
   completo con Acceso total con teclado y el anuncio con VoiceOver. Probar
   aumento de contraste, reducción de transparencia y movimiento, y el respaldo
   en macOS 14. El entorno de esta iteración no tenía VoiceOver activo ni
   permiso de Accesibilidad para inspeccionar otras apps.
2. Probar en una sesión autorizada la secuencia conectar, verificar, perder la
   red y recuperar o cancelar. Incluir una consulta fallida con varias VPN y
   el diálogo de macOS cuando falte el ayudante. Esta iteración usó datos
   ficticios para evitar interrumpir VPN y tocar el Llavero o Gmail reales.
3. Revisar el alta explícita antes de propagar la dirección a permisos y Gmail.
   Medir si se puede añadir desde ambos puntos de entrada sin perder el
   borrador ni forzar a conectarse cuando solo se desea preparar un perfil.
   Después, aplicar las mismas reglas a automatización y mantenimiento.
