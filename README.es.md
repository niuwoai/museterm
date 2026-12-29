# MuseTerm

[Sitio oficial](https://museterm.app/) · [Instalación en Mac (en inglés)](https://museterm.app/help-start.html) · [Ver la demostración](https://museterm.app/terminal-handoff.html)

```sh
brew install --cask niuwoai/tap/museterm
```

[English](README.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | **Español** | [Français](README.fr.md)

**Una terminal de macOS diseñada para la era de la IA: atajos grabados al instante, gestión multi-harness, asistencia de comandos con doble pulsación de Ctrl, túneles de sesión y actualizaciones sin cortes, todo en una sola app nativa.**

MuseTerm es una terminal multipestaña ligera y rápida para macOS construida con SwiftUI y potenciada por SwiftTerm. No es simplemente otro emulador de terminal: cuando alternas entre varios agentes de IA, saltas entre múltiples servidores y vas y vienes entre tareas repetitivas y comandos puntuales, MuseTerm elimina uno a uno los puntos de fricción que realmente te frenan.

## Video de presentación

[![Video de presentación de MuseTerm: tu terminal simbiótica con la IA](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP-poster.jpg)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)

Haz clic en la portada o reprodúcelo directamente: **[Ver el video de presentación HD de 1 minuto (1080p MP4)](https://img.niuwoai.com/mac-apps/media/MuseTerm-MCP.mp4)**

- `00:00` Introducción: MuseTerm · Tu terminal simbiótica con la IA
- `00:09` **01 Orquestación MCP**: Cede una pestaña de terminal ya autenticada a la IA con bloqueo de entrada y recuperación manual en un clic
- `00:37` **02 Continuidad móvil**: Empareja WillDeep en Android con tu Mac mediante código QR para ver y controlar terminales desde el teléfono
- `00:54` **03 Herramientas de operaciones**: Transferencia de archivos `rz/sz` en la barra lateral y utilidades de sesión
- `01:04` Consigue MuseTerm

## Funciones clave

### 1. Atajos grabados + transferencia rz/sz + túneles de sesión

Hay tres cosas que siempre frenan el día a día de desarrollo y operaciones: volver a escribir comandos repetitivos, pelearse para transferir archivos y alcanzar servicios ocultos en redes internas profundas.

- **Atajos grabados de terminal**: Graba la entrada actual de tu terminal y reprodúcela con un clic conservando los tiempos originales. Soporta verificación con Touch ID, bloqueo de reproducción por IA, edición en JSON y agrupación por etiquetas. La entrada sensible se cifra con AES-GCM y el JSON solo guarda referencias.
- **Transferencia de archivos rz/sz**: Sube y descarga directamente desde la barra lateral, con comprobación automática de la dependencia remota `lrzsz` y progreso en tiempo real. No vuelvas a interrumpir tu flujo por olvidar instalar `lrzsz`.
- **Túneles de sesión**: Tras hacer saltos SSH manuales por dos o tres bastiones, reenvía con un clic un puerto local `127.0.0.1` hacia MySQL, PostgreSQL, Redis o cualquier servicio TCP en la red interna más profunda. Sube primero de forma automática un asistente estático en Go, con respaldo en Python 3. El inspector lateral derecho muestra rutas, tráfico y detalles de conexiones en tiempo real.

![Interfaz principal de MuseTerm: barra lateral de proyectos y terminal](docs/media/museterm-overview.png)

### 2. Gestión unificada de múltiples Harness y Coding Agents

Cuando ejecutas Claude Code, Codex y WillDeep a la vez, ¿en qué pestaña está cada uno, en qué estado se encuentra y cuál está esperando tu respuesta? La barra lateral de MuseTerm te da esa respuesta de un vistazo.

- **Identidad del agente en tiempo real en la barra lateral**: Iconos de marca junto a indicadores de estado (ejecutando / esperando / finalizado), con nombre completo y criterio de detección al pasar el cursor. Cada fila muestra la insignia corta del shell (`zsh`/`bash`/`fish`) y etiquetas de entorno (`DEV`/`STG`/`PROD`).
- **Títulos de sesión claros al instante**: Las pestañas locales muestran el nombre del directorio actual, las de SSH conservan `user@host` y el nombre de la tarea del agente se puede ver al pasar el cursor.
- **No te pierdas ninguna alerta pendiente**: Cuando un agente necesita una respuesta o aprobación, el punto rojo de la barra lateral se sincroniza con las notificaciones. Las solicitudes ya vistas permanecen hasta que reanudes el trabajo explícitamente, sin desaparecer por un simple vistazo. También agrupa comandos fallidos, tareas largas completadas y salidas de procesos en la misma lista. [Eventos de sesión e integración con agentes](docs/AGENT_STATE_EVENTS.md)

### 3. Control de terminal desde el móvil y sesiones entre pestañas

Usa una versión compatible y emparejada de WillDeep para Android para conectarte a MuseTerm en tu Mac por Internet o red local (LAN), supervisando cada terminal y estado de agente bajo el modelo «1 pestaña = 1 sesión».

- **Visualización y cambio entre pestañas**: Elige desde el teléfono qué pestaña vigilar y con qué sesión seguir conversando sin estar pegado al escritorio.
- **Control en lenguaje natural**: Tras activar **Allow creating terminal tabs** (permitir crear pestañas de terminal) y **Allow controlling terminal tabs** (permitir controlar pestañas de terminal) en la tarjeta del dispositivo del Mac, el teléfono puede abrir nuevas pestañas de shell local a través del hub de WillDeep y controlarlas en lenguaje natural (cambiar de directorio, iniciar `agy` / `codex` / `claude` / `willdeep` y continuar la conversación).
- **Aislamiento de permisos por dispositivo**: Ni la entrada de terminal ni la creación de pestañas se conceden automáticamente al escanear el QR; el almacén de secretos, los atajos, los lanzadores de perfiles SSH y los eventos de ratón permanecen aislados. En el modo LAN clásico, los permisos de ver, enviar y crear siguen autorizándose por separado para cada dispositivo en el Mac.

En el propio Mac también puedes separar cualquier pestaña en ejecución como un **panel flotante sin bordes** manteniendo vivo el proceso: fíjalo siempre encima, devuélvelo a la ventana principal o ciérralo. Vigila la salida de compilación mientras conversas con un agente sin amontonar todo en una sola ventana.

[Guía de acceso móvil](docs/MOBILE_LAN_CONTINUATION.md)

### 4. Doble pulsación de Ctrl: barra flotante de comandos con IA

Pulsa `Control` dos veces seguidas dentro de la terminal para desplegar la barra de asistencia de IA en la parte inferior. Describe lo que necesitas en lenguaje natural y MuseTerm, teniendo en cuenta tu directorio actual, destino SSH, usuario y entorno de shell, propondrá hasta dos comandos listos para insertar.

Por ejemplo, escribe «buscar archivos mayores de 20 MB» para obtener el comando `find` correspondiente con explicación y nivel de riesgo. Al pulsar **Fill current terminal** (rellenar terminal actual) solo se escribe el texto sin pulsar Enter automáticamente: la ejecución siempre queda bajo tu control. Puedes cambiar el atajo a doble pulsación de `Shift` o desactivarlo en **Settings › Behavior**.

### 5. La IA opera la terminal: tú inicias sesión, la IA ejecuta

Mediante el protocolo MCP, los agentes de IA pueden leer el contenido de la terminal, tomar el control de una pestaña concreta y ejecutar comandos, mientras todo permanece **totalmente visible** en MuseTerm.

Escenario típico: inicias sesión SSH en un servidor y el agente de IA realiza despliegues, ejecuta pruebas o revisa registros en esa misma pestaña. Cuando aparece una contraseña o una confirmación de alto riesgo, la IA te devuelve el control o puedes hacer clic en **Unlock and take control** (desbloquear y tomar el control) en cualquier momento. Desbloquear solo recupera el teclado y nunca detiene los comandos en ejecución.

- **Bloqueo de entrada visible durante el control**, evitando que tus pulsaciones se mezclen con las de la IA
- **La IA puede liberar el control voluntariamente**, y tú puedes desbloquearlo manualmente en cualquier momento
- **Liberación automática tras 120 segundos sin entrada**, con renovación de concesión para tareas largas
- **Escritura desactivada por defecto**, requiere autorización en Keychain por cliente y es revocable en cualquier momento
- **Todas las operaciones se registran en un log de auditoría local** con permisos `0600`

Consulta la sección [Comparte una terminal con la IA](#comparte-una-terminal-con-la-ia) más abajo.

### 6. Gestión de secretos: la IA nunca ve el texto plano

MuseTerm incorpora gestión de secretos para que **los modelos jamás tengan acceso al texto plano de los secretos gestionados**.

- **Generación y almacenamiento**: Genera o importa secretos en **Settings › Automation › Secrets**. Se guardan en un macOS Data Protection Keychain independiente, sin sincronización y accesible únicamente en este equipo.
- **Aislamiento por referencia**: Los secretos se referencian como `muse-secret-ref:<uuid>`. CLI y MCP solo obtienen referencias, y ninguna herramienta puede canjear una referencia por texto plano. La IA siempre recibe un identificador, nunca la credencial real.
- **Intercepción de escritura**: Los puntos de entrada de escritura de la terminal y MCP inspeccionan los datos antes de guardarlos; si detectan posibles credenciales en texto plano, rechazan la solicitud sin devolver el valor original.
- **Lectura anonimizada**: Las capturas de pantalla y salidas de comandos pasan por una capa de anonimización antes de llegar a las herramientas de IA, ocultando tokens comunes, claves API, credenciales en URL y bloques de claves privadas.

[Límites de lectura y escritura de secretos](docs/MUSETERM_SECRET_BOUNDARY.md)

### 7. Interfaz y Runtime desacoplados: actualiza sin cortes y conserva todas las pestañas

Actualizar una terminal convencional obliga a reiniciar toda la aplicación, perdiendo compilaciones a medias, saltos SSH abiertos durante horas y agentes de IA en pleno trabajo. MuseTerm separa por completo la **interfaz (UI)** del **Runtime de terminal en segundo plano (demonio)**:

- **Runtime independiente para las sesiones**: Los PTY de terminal, shells locales, conexiones SSH y procesos en ejecución pertenecen al proceso en segundo plano `museterm-runtime`, independiente del ciclo de vida de las ventanas.
- **Actualiza la interfaz sin tocar el núcleo**: Al actualizar MuseTerm solo se reemplaza la app de interfaz, sin matar ni reiniciar el Runtime activo solo para igualar versiones.
- **Reabre y retoma sin interrupciones**: Al cerrar y volver a abrir la nueva versión de la interfaz, todas tus pestañas, divisiones de paneles, historial visible, sesiones SSH y agentes en curso siguen intactos exactamente donde los dejaste. Los procesos solo finalizan cuando cierras explícitamente una pestaña o panel dividido.

[Guía de actualización y conservación de sesiones](docs/UPGRADING_QTERM_RUNTIME.md)

## Comparte una terminal con la IA

Conecta herramientas de IA como Claude Code a través de MCP para leer el contenido de la terminal, tomar el control de una pestaña específica y ejecutar comandos. Todo el proceso es visible en MuseTerm y puedes pulsar **Unlock and take control** en cualquier momento para recuperar el teclado.

![MCP toma el control de una terminal, ejecuta pruebas y devuelve el teclado tras el desbloqueo manual](docs/media/mcp-ai-takeover.gif)

Secuencia de la demostración: **Tomar el control de la terminal objetivo → Ejecutar pruebas de ejemplo en Ruby → Desbloqueo manual → Continuar escribiendo con el teclado**. El GIF procede de una grabación real de la ventana de la app controlada mediante un script a través del puente MCP integrado; no se invocó ningún modelo ni se simuló la respuesta de Claude Code. [Ver MP4](docs/media/mcp-ai-takeover.mp4) · [Notas del material](docs/media/README.md)

![Estado de control por IA y botón de desbloqueo manual](docs/media/ai-input-lock.png)

Durante el control por IA, la terminal objetivo muestra un bloqueo de entrada para que las pulsaciones humanas no se mezclen con las de la IA. Desbloquear solo recupera el control de entrada sin detener comandos en curso, y la IA también puede liberar el control por sí misma.

### Conectar Claude Code

1. Abre **Settings → MCP & command line** en MuseTerm y haz clic en **Install CLI**.
2. Registra el servidor MCP desde la terminal:

   ```bash
   claude mcp add --transport stdio --scope user museterm -- "$HOME/.local/bin/museterm" mcp
   ```

3. Ejecuta `/mcp` en Claude Code para confirmar que `museterm` está conectado. `--scope user` hace que esta conexión esté disponible en todos los proyectos de tu usuario.
4. Si quieres que la IA pueda escribir comandos, activa **Allow paired clients to write** en la misma pantalla de ajustes de MuseTerm y pulsa **Pair museterm CLI**.

Puedes darle a Claude Code una instrucción como esta:

> Usa MuseTerm MCP para listar primero las pestañas y leer la terminal de demostración. Una vez confirmada, toma el control de esa pestaña, ejecuta `pwd` y `git status --short`, lee el resultado y finalmente libera el control. No toques ninguna otra pestaña.

La secuencia básica de llamadas MCP es `help` → `list_tabs` → `read_screen` → `takeover_tab` → `send_text` / `send_key` → `release_tab`. La toma de control y las operaciones posteriores deben usar el mismo UUID explícito de pestaña dentro de la misma conexión MCP. Para tareas largas se puede llamar a `renew_tab_control` para renovar la concesión; tras 120 segundos sin entrada exitosa ni renovación, el control se libera automáticamente.

Para interactuar con TUIs compatibles con ratón, puedes invocar `send_mouse(tab, column, row, button)` tras tomar el control de la pestaña. `column` y `row` son coordenadas de celda de terminal basadas en 1, y `button` admite `left`, `middle` o `right` (`left` por defecto). La TUI objetivo debe tener habilitado el seguimiento de ratón y en MuseTerm debe estar activo **Settings → Behavior → Forward mouse reporting**. La codificación X10 soporta hasta la columna/fila 223 y devuelve un error explícito si se supera; el modo SGR-pixel envía las coordenadas de píxel del centro de la celda objetivo. Esta herramienta envía informes de ratón de terminal y no mueve ni hace clic con el cursor del sistema macOS.

Otros clientes MCP compatibles con stdio también pueden configurar `$HOME/.local/bin/museterm` como comando y `mcp` como argumento. Para más información sobre estados de agentes y elementos pendientes, consulta [Eventos de sesión e integración con agentes](docs/AGENT_STATE_EVENTS.md).

## Capacidades principales

- **Terminal multipestaña**: Atajos para crear, cambiar y cerrar pestañas; acceso directo con `Cmd+1` a `Cmd+9` y navegación con `Cmd+Shift+[` / `]`.
- **Agrupación por proyectos y paneles divididos**: Divisiones horizontales/verticales con foco independiente, ajuste de proporciones, movimiento y restauración; ancho de barra lateral ajustable (`220–420pt`) con guardado automático.
- **UI y Runtime desacoplados (actualizaciones sin cortes)**: Los PTY están gestionados por un Runtime independiente en segundo plano; actualizar la interfaz no reinicia el núcleo, conservando todas las pestañas, divisiones y sesiones al reabrir. El estado nativo de WillDeep, las alertas pendientes y las esperas CLI/MCP comparten la misma identidad de sesión.
- **Imágenes inline nativas**: Kitty Graphics Protocol, iTerm2 Inline Images y Sixel, con presupuesto de caché configurable por pestaña.
- **Vista previa lateral de imágenes y Markdown**: Ventana independiente, zoom, alternancia de código fuente y entrada desde `museterm preview` / MCP. [Guía de uso](docs/MEDIA_PREVIEW.md)
- **Gestor de hosts SSH**: Saltos múltiples, claves independientes y comandos automáticos tras conectar; importa entradas `Host` desde `~/.ssh/config` con expansión de `Include` y coincidencia `glob`.
- **Paneles flotantes de terminal**: Separa pestañas en ejecución como paneles flotantes sin bordes manteniendo el proceso vivo, con opciones para fijar encima, devolver a la ventana principal o cerrar.
- **Búsqueda de comandos y diagnóstico**: Bloques estructurados de comandos, primera línea de diagnóstico en comandos fallidos, tokens de filtro como `risk:dangerous` y AI Explain.
- **Panel de tareas y puertos**: Escaneo de puertos locales en escucha, búsqueda de procesos, inspección de PID e inserción rápida de escaneos, listados de procesos, `SIGTERM` y `SIGKILL`.
- **Asistencia de comandos en lenguaje natural con IA**: Pulsa `Control` dos veces en la terminal para abrir la barra inferior; describe el objetivo (por ejemplo, «buscar archivos mayores de 20 MB») para generar candidatos con contexto, explicación y nivel de riesgo, insertándolos sin ejecución automática.
- **Exportación y reproducción de Runbooks**: Genera Markdown a partir de bloques de comandos, scripts parametrizados, salida anonimizada y confirmación paso a paso.
- **40 temas**: Catppuccin, Tokyo Night, Rosé Pine, Gruvbox y más, con paleta ANSI de 16 colores sincronizada.
- **Confirmaciones de seguridad**: Confirmación de pegado multilínea, reglas para comandos peligrosos y menú contextual en selecciones (copiar / escapar / explicar con IA).
- **Puente CLI / MCP**: Solo lectura por defecto; la escritura exige autorización en Keychain por cliente. Compatibilidad con AppleScript para gestión de pestañas y ejecución síncrona.
- **Actualizaciones automáticas**: Appcast firmado con Sparkle 2.

## Ejecución local

1. Abre `museterm.xcodeproj`
2. Selecciona el esquema `museterm`
3. Ejecuta el proyecto en Xcode

## Operaciones habituales

Si marcaste **Do not ask again** (no volver a preguntar) al cerrar una pestaña en ejecución, la preferencia queda guardada en el equipo. Para restaurar el diálogo de confirmación, ejecuta:

```bash
defaults delete im.some.museterm terminal.skipRunningTabCloseConfirmation
```

## Versión

Versión actual: `v1.274.4`

Para actualizar desde versiones anteriores conservando las sesiones activas, consulta la [Guía de actualización](docs/UPGRADING_QTERM_RUNTIME.md).

Para detalles sobre eventos de sesión, estados de agentes, agregación de pendientes y esperas condicionales CLI/MCP, consulta [Eventos de sesión e integración con agentes](docs/AGENT_STATE_EVENTS.md).
