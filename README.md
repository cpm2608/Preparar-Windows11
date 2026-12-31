# Preparar-Windows11

Script de PowerShell para preparar una instalación de Windows 11 en un solo comando.

## Uso rápido

Abre **PowerShell** y ejecuta:

```powershell
irm https://raw.githubusercontent.com/cpm2608/Preparar-Windows11/main/Preparar-Windows11.ps1 | iex
```

El script solicita automáticamente permisos de administrador (UAC) y al finalizar pregunta si deseas reiniciar Windows.

## Simulación (sin cambios)

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/cpm2608/Preparar-Windows11/main/Preparar-Windows11.ps1))) -DryRun
```

## Parámetros opcionales

Se pueden combinar usando la forma con `scriptblock::Create`:

- `-DryRun` — Simula todas las acciones sin aplicar cambios ni pedir UAC.
- `-ForceOffice` — Fuerza la descarga y reinstalación de Microsoft 365 aunque ya esté actualizado.
- `-ForceChrome` — Fuerza la descarga y reinstalación de Google Chrome.
- `-RemoveWebView2` — Elimina también Microsoft Edge WebView2 Runtime.

Ejemplo:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/cpm2608/Preparar-Windows11/main/Preparar-Windows11.ps1))) -ForceChrome -RemoveWebView2
```

## ¿Qué hace el script?

- Desactiva el Control Inteligente de Aplicaciones.
- Si detecta una GPU **NVIDIA**, descarga e instala **NVIDIA App** (`nvidia.com/es-la/software/nvidia-app/`) y la última versión oficial del controlador Game Ready WHQL (GTX 1660 SUPER), eliminando los instaladores al terminar.
- Configura las opciones de Windows Update e instala actualizaciones pendientes **(sin actualizaciones opcionales)**.
- Desactiva la copia de seguridad de carpetas conocidas de OneDrive y desinstala OneDrive.
- Instala o actualiza **Microsoft 365** (`O365ProPlusRetail`, x64, `es-mx`) verificando la última versión estable disponible (omite si ya está al día y borra el instalador al terminar).
- Instala **AutoGuardadoOffice** para Word, Excel y PowerPoint (con exclusión en Windows Defender para %LOCALAPPDATA%\AutoGuardadoOffice).
- Instala o actualiza **Google Chrome** y **Nilesoft Shell** verificando la última versión estable disponible (y borra los instaladores al terminar).
- Instala **NanaZip** y **Fotos de Microsoft** desde Microsoft Store (si no están instalados).
- Desinstala **Microsoft Edge** (conservando WebView2 por defecto) y bloquea su reinstalación.
- Elimina aplicaciones preinstaladas no deseadas y bloquea su reinstalación.
- Configura el menú Inicio en modo lista con Chrome y Microsoft Store, y ancla Chrome primero en la barra de tareas.
- Activa el modo oscuro, detección de redes en redes privadas e historial del portapapeles (`Win+V`).
- Oculta el icono de contenido destacado y la Papelera del escritorio, muestra la Papelera y quita **Galería** en el Explorador, muestra extensiones de archivo, activa **Finalizar tarea** en la barra de tareas y refresca los iconos.
- Desactiva telemetría, resultados web al buscar, recomendaciones, sugerencias de autoinstalación, experiencias personalizadas, consejos en línea, página de inicio y contenido sugerido de Configuración, experiencia de bienvenida y *"Termina de configurar su dispositivo"*.
- Desactiva herramientas de escritura (IA) en el Bloc de notas mediante directiva (`DisableAIFeatures = 1`).
- Configura la región en **Español (Nicaragua)** (es-NI), fecha corta `dd/MM/aaaa` (`dd/MM/yyyy`) y hora en formato 12 horas (`hh:mm tt` / `hh:mm:ss tt`).
- Actualiza todos los paquetes instalados con `winget upgrade --all` aceptando todos los acuerdos automáticamente (`--accept-package-agreements --accept-source-agreements --silent --disable-interactivity`).

## Registro (log)

- Al ejecutarse localmente: se guarda en `Preparar-Windows11.log` junto al script.
- Al ejecutarse con `irm ... | iex`: se guarda en `%TEMP%\Preparar-Windows11.log`.
