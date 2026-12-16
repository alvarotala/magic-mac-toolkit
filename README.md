# Magic Mac Toolkit

Utilidad de barra de menús para macOS, escrita en Swift con AppKit y SwiftUI. Incluye un gestor de ventanas y un selector de navegador para enlaces web. Funciona localmente, sin servicios externos ni dependencias de terceros.

## Primer uso

1. Abrí `MagicMacToolkit.xcodeproj` con Xcode 16 o superior, elegí el esquema **MagicMacToolkit** y ejecutalo en **My Mac**. El destino mínimo es macOS 14. También podés abrir directamente la app compilada.
2. En **Ventanas**, usá **Abrir Accesibilidad…** y habilitá Magic Mac Toolkit en **Ajustes del Sistema › Privacidad y seguridad › Accesibilidad**. La app comprueba el permiso periódicamente.
3. Acomodá las ventanas con tus monitores conectados. El gestor aprende automáticamente. **Guardar ahora** toma las posiciones actuales de las ventanas abiertas y no minimizadas.
4. Cerrá el panel para dejar el gestor funcionando. El ícono de la varita en la barra de menús permite abrirlo, pausar, guardar, restaurar o salir. En **Ajustes** podés activar el inicio de sesión.

El proyecto usa firma local ad hoc. Conservá una sola copia en ejecución. Si cambiás la firma o recompilás y macOS deja de reconocer la app, revisá el permiso de Accesibilidad para la nueva copia. Para distribuirla habría que configurar una identidad de firma y notarización.

## Enlaces

Mantené **⌥ Opción** al hacer clic en un enlace HTTP o HTTPS. Elegí una fila del selector para abrirlo. El clic normal y **⌘ + clic** conservan su comportamiento habitual. No hace falta cambiar el navegador predeterminado.

- El panel aparece cerca del cursor. Podés elegir por número, usar ↑ y ↓ con Enter, copiar el enlace o cancelar con Esc. Si hay varios perfiles compatibles, cada uno tiene su propia fila.
- En **Enlaces** podés pausar el atajo independientemente del gestor, cambiar la tecla, actualizar los navegadores o abrir **Probar selector** con `example.com`. El ejemplo solo navega si elegís un destino.
- Es necesario habilitar **Accesibilidad** para reconocer los enlaces al hacer clic. El monitor solo consulta el elemento bajo el cursor al detectar la combinación exacta. Si la app no expone un enlace accesible o no responde en 75 ms, deja pasar el clic original. Algunas apps asignan acciones propias a ⌥ + clic. En estos casos, copiá la dirección y usá **Abrir enlace copiado…** en el menú de la varita.
- Se detectan navegadores con Launch Services. Para Chrome, Brave, Edge, Chromium y Vivaldi se leen los nombres y directorios de perfil de `Local State` de las ubicaciones habituales. Los perfiles elegidos se abren con `--profile-directory`. Un navegador con un solo perfil se abre normalmente. En Safari se respetan [sus reglas de perfil para enlaces externos](https://support.apple.com/es-es/105100). En otros navegadores sin integración de perfiles, el selector ofrece la aplicación.
- El módulo no cambia las preferencias de los navegadores ni guarda un historial de enlaces. Lee el portapapeles solo al pedirlo desde el menú. Guarda únicamente el estado del atajo y la tecla elegida en UserDefaults.

## Ventanas

- Guarda una posición y tamaño por ventana y por combinación de pantallas. Identifica el panel integrado y usa el UUID del monitor externo cuando está disponible. Convierte las coordenadas de macOS al sistema de Accesibilidad y respeta el área útil del monitor.
- Suspende el aprendizaje durante el reposo. Al despertar, iniciar o cambiar la configuración, espera a que se estabilicen las pantallas. Si un monitor aparece tarde, vuelve a aplicar su distribución. macOS puede mover las ventanas temporalmente mientras tanto.
- Cuando se reabre una app, intenta reconocer sus ventanas por aplicación, identificador de Accesibilidad y título. Si faltan datos, usa posiciones recientes libres de esa misma app. Varias ventanas idénticas o con títulos cambiantes pueden intercambiar posiciones.
- Deja las ventanas minimizadas en el Dock. Cuando se vuelven a abrir, intenta recuperar su posición y tamaño anterior. Evita diálogos, ventanas modales, apps ocultas y pantalla completa nativa. No cambia de Space ni abre aplicaciones cerradas.
- Usa avisos de Accesibilidad y una revisión periódica de respaldo. Tras solicitar un movimiento, verifica el resultado y limita los reintentos. Algunas aplicaciones restringen cambios de tamaño o posición. **Actividad** muestra los eventos recientes de la sesión.
- **Restaurar** aplica las últimas posiciones aprendidas. **Guardar ahora** actualiza esa memoria. Al borrar las posiciones desde **Ajustes**, el gestor se pausa.

## Datos

Las posiciones se escriben de forma atómica en
`~/Library/Application Support/MagicMacToolkit/positions-v1.json`.
Se guardan los nombres e identificadores de apps, monitores, geometrías y fechas. Los títulos de ventana y los identificadores AX se convierten a hashes SHA-256 antes de persistirlos. No se captura la pantalla. La actividad permanece en memoria. La preferencia de pausa usa UserDefaults.

## Desarrollo

- `App/` contiene la barra de menús, el ciclo de vida y el protocolo `ToolkitModule`. Para agregar un módulo, implementá el protocolo y registralo en la lista `modules` de `AppDelegate`.
- `Core/` contiene la geometría, el emparejamiento de ventanas, la espera de pantallas y el almacenamiento local.
- `Windows/` conecta las notificaciones de macOS, las pantallas físicas y la API de Accesibilidad con el motor.
- `Links/` contiene la detección de enlaces por Accesibilidad, el catálogo de navegadores, la selección de perfiles y el panel flotante.
- `UI/` contiene el panel, los ajustes y el mapa de pantallas. El mapa se dibuja con SwiftUI a partir de las dimensiones en puntos.
- `MagicMacToolkitTests/` cubre la lógica sin mover ventanas ni solicitar permisos.

Para probar con el Xcode instalado en Aplicaciones, incluso si xcode-select apunta a Command Line Tools, ejecutá desde la raíz del repo

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project MagicMacToolkit.xcodeproj -scheme MagicMacToolkit -destination 'platform=macOS' test
xcodebuild -project MagicMacToolkit.xcodeproj -scheme MagicMacToolkit -configuration Release -destination 'platform=macOS' build
```

## Prueba manual de integración

1. Conectá una segunda pantalla y mové una ventana estándar a cada monitor. Verificá el nombre del monitor en **Posiciones guardadas**.
2. Cerrá y volvé a abrir una de las apps. Comprobá su posición y tamaño.
3. Minimizá una ventana del segundo monitor. Poné la Mac en reposo y despertala. Al estabilizarse las pantallas, la ventana debe seguir minimizada. Abrila desde el Dock y verificá que vuelva al segundo monitor.
4. Desconectá el monitor externo, mové una ventana en el integrado y volvé a conectar el monitor. La distribución de dos pantallas debe conservarse.
5. En **Enlaces**, verificá la lista de navegadores y usá **Probar selector**. Comprobá que Esc cierre el panel, que las flechas cambien la selección y que se distingan los perfiles.
6. En un enlace web accesible, comprobá que ⌥ + clic muestre un solo selector, sin navegar hasta que elijas destino. Verificá ⌘ + clic y el clic normal con el atajo predeterminado.
7. Probá un perfil de Chromium con el navegador cerrado y de nuevo con otro perfil abierto. Verificá que el enlace se abra en el perfil elegido y conserve los parámetros y el fragmento.
