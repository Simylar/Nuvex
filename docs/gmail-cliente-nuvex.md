# Cliente OAuth de Nuvex

**Estado (4.0):** implementado. Las versiones publicadas incluyen un cliente
«App de escritorio» de Nuvex, incorporado al compilar desde el secreto
`NUVEX_CLIENTE_GOOGLE_JSON` (docs/publicar.md); nunca está en el repositorio.
Con él basta con **Iniciar sesión con Google**. Los clientes propios se
conservan y se pueden elegir en **Códigos por correo › Detalles**. Volver al
cliente de Nuvex pide confirmación, retira el acceso del cliente propio y
requiere iniciar sesión de nuevo. La sesión recuerda con qué cliente se abrió y
se renueva con ese mismo cliente.

Siguen pendientes, fuera del código, la verificación de Google para los
permisos restringidos y la pantalla de consentimiento definitiva: mientras
tanto Google muestra «Google no verificó esta app». El resto de esta nota
recoge el análisis previo.

Con el cliente actual, la configuración ya puede empezar desde cada conexión.
Cuenta de Google se abre con «Volver a «X»». Al autorizar, Nuvex vuelve a esa
conexión con la lectura activada (FortiToken si no tenía formato). Al cancelar
o resolver el error, vuelve sin cambios. El regreso corresponde al inicio de
sesión lanzado desde esa conexión. Si mientras tanto se abre la configuración
desde otra conexión, o la conexión se elimina, la autorización se conserva,
pero no se activa la lectura en ninguna. La entrada manual del código sigue
disponible en todo momento.

## Beneficio esperado

Un cliente de escritorio propiedad del proyecto Nuvex permitiría ofrecer
**Conectar con Google** sin pedir que cada persona cree un proyecto en Google
Cloud o importe su archivo JSON. La selección de lectura por conexión y el
consentimiento de Google seguirían siendo explícitos. Tener un cliente propio
no concede acceso a una cuenta ni elimina por sí solo los avisos de verificación.

## Trabajo previo a una decisión

1. Definir quién administra el proyecto, sus cuotas, la marca, el dominio, la
   política de privacidad y el soporte. Revisar los requisitos vigentes de Google.
2. Registrar un cliente de tipo **App de escritorio**, conservar PKCE y el
   retorno local compatibles con el flujo nativo. Un cliente distribuido en una
   app de escritorio no puede tratar su secreto incluido como confidencial.
3. Revisar la verificación exigida por `gmail.readonly` y por `gmail.modify`
   para la papelera opcional, ambos permisos restringidos.
   Las excepciones y obligaciones dependen del uso y la distribución. Un cliente
   común no evita el consentimiento ni las restricciones de administradores de
   Google Workspace.
4. Diseñar una adopción opcional que conserve los clientes personales y sus
   sesiones. Cambiar de cliente puede requerir iniciar sesión y consentir de nuevo;
   no debe migrarse ni invalidarse una cuenta silenciosamente.
5. Probar revocación, cuenta sin permiso, cuota agotada, restricciones de dominio,
   cancelación y recuperación del Llavero. Mantener siempre la entrada manual del
   código como alternativa.

## Requisitos que debe cumplir el cliente oficial

Si se decide distribuirlo, el cliente debe encajar en el flujo que la app ya
implementa, sin cambiarlo:

| Requisito | Estado actual en Nuvex |
|---|---|
| Tipo de cliente | **App de escritorio** de Google Cloud; nunca «Aplicación web». |
| Retorno | Servidor local de un solo uso en `http://127.0.0.1:<puerto efímero>`; no se registran URI fijas. |
| PKCE | `code_challenge_method=S256` con verificador nuevo por intento. |
| Permisos | `gmail.readonly` por defecto; `gmail.modify` solo si la persona activa la papelera. Se comprueban los permisos concedidos. |
| Renovación | `access_type=offline`; el token de actualización vive en el Llavero y una revocación lleva a «Vuelve a iniciar sesión». |
| Secretos | Ninguno en el repositorio, perfiles, copias, registros ni capturas. El identificador del cliente se incorporaría al compilar la versión firmada, no al código fuente. |
| Elección | Opcional y explícita. Los clientes personales importados siguen funcionando y no se migran en silencio. |
| Revocación | Olvidar cuenta pide a Google revocar el token y lo retira del Llavero; si Google no confirma la revocación, Nuvex lo avisa. Cambiar de cuenta revoca el token anterior solo cuando la nueva cuenta queda guardada y es distinta. |

El cliente oficial no cambia la atribución de códigos. Un código solo se envía
solo si pertenece sin duda al intento. Si llegan varios códigos, si otra
conexión espera con el mismo remitente y asunto, o si un intento reciente
terminó sin usar su correo, Nuvex no envía el código: la persona lo escribe a
mano. La entrada manual y el formato FortiToken siguen siempre disponibles.

Este repositorio no contiene el cliente OAuth de Nuvex: se incorpora al compilar la versión firmada.

## Límites de la propuesta

No se necesita proponer un servidor que lea o custodie el correo para evaluar
un cliente nativo común. Introducir un servidor ampliaría el alcance y los
requisitos de privacidad. Google exige una evaluación de seguridad en ciertos
casos de acceso a datos restringidos desde o a través de servidores de terceros;
no se presupone que el modelo exclusivamente local requiera lo mismo.

La conveniencia y viabilidad de distribuir el cliente deben decidirse después
de verificar esos requisitos. Esta nota no promete aprobación, coste ni plazo.

## Fuentes oficiales consultadas

- [OAuth para aplicaciones nativas](https://developers.google.com/identity/protocols/oauth2/native-app).
- [Políticas de OAuth](https://developers.google.com/identity/protocols/oauth2/policies).
- [Verificación de permisos restringidos](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification).
- [Problemas de autenticación de Gmail](https://developers.google.com/workspace/gmail/api/troubleshoot-authentication-authorization).
