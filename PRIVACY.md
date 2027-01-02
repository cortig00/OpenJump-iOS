# OpenJump (Apple / iOS) Privacy Policy / Política de privacidad

**Last updated / Última actualización: January 2, 2027 / 2 de enero de 2027**

## English

OpenJump processes measurements on-device, has no account or OpenJump backend, and does not use automatic analytics, advertising, or telemetry. Copies only leave this device when you explicitly choose to export, create a backup, share, or open a support email draft.

### Data stored on the device

OpenJump stores saved records in a local SQLite database inside the app's private iOS container (`Application Support/OpenJump/openjump.sqlite`). That directory is excluded from device and iCloud backups (`isExcludedFromBackup`). Depending on the features you use, this can include athlete names and optional birth date, sex, notes, weight, height, group membership, testing sessions, jump measurements, Encoder/VBT sessions, mobility evaluations, angle analyses, custom angle templates, FvP assessments, marked events, metrics, calibration data, and trajectory samples.

### Camera, Photos & archived media

- **Camera**: accessed only when you choose to record a jump, Encoder set, or angle clip inside OpenJump.
- **Archived videos**: saved jump and Encoder results can archive a local copy of their source video inside OpenJump's private Application Support directory (`SavedJumpVideos` and `SavedEncoderVideos`) for replay and export. These folders are excluded from device and iCloud backups. You can inspect their size and delete all archived videos at any time from **Settings → Archived videos** without deleting your saved measurements.
- **Angle PNG images**: saved angle analyses store frame PNG images inside OpenJump's private storage, excluded from device and iCloud backups.
- **Optional Photos access**: read/write Photos library access is requested only if you tap **Fast import from Photos** in Settings, so OpenJump can open the local original video faster without re-copying through the system picker.

### Sharing, export & support diagnostics

You may explicitly export CSV files, JSON data copies, ZIP media backups (with optional archived videos), PDF reports, share cards, or annotated videos to destinations you choose in Files or the iOS share sheet. Export and backup files are **not encrypted or authenticated**, and cloud destinations (such as iCloud Drive) may synchronize them under their own policies.

The **About** screen can open an editable support email draft to **openjump.app@gmail.com** pre-filled with basic technical details (app version/build, iOS version, and device model) plus blank prompts for your description and steps to reproduce. It does not attach identifiers, account data, measurements, videos, or file paths, and OpenJump does not send the draft automatically. The About screen also lets you copy or share those same basic technical details via the system share sheet.

### Retention, deletion & manual backups

Data remains on this device until you delete individual records, clear archived videos in Settings, or uninstall the app. Archiving an athlete or group preserves its historical records.

Settings lets you create JSON data copies or ZIP media backups (with optional archived videos), as well as restore Apple backups or import OpenJump Android backups (merge or replace). Restoring an Apple backup or choosing **Replace all** from Android replaces existing local records after confirmation. Because the local database directory and archived videos are excluded from iCloud device backups, keep manual JSON/ZIP backups and copies of important originals separately.

### Non-clinical tool & children

OpenJump is a sports-performance aid, not a medical, clinical, or diagnostic device. It does not automatically transmit health or children's information. Do not send sensitive information about another person in a support email without an appropriate lawful basis and consent.

### Open source & contact

OpenJump Studio for iOS source code is published at <https://github.com/cortig00/OpenJump-iOS> (and the Android version at <https://github.com/cortig00/OpenJump>) under the **GPL-3.0-or-later** license. Questions or deletion requests for a support message you chose to send can be directed to **openjump.app@gmail.com**.

---

## Español

OpenJump procesa las mediciones en el dispositivo, no tiene cuentas ni servidores propios y no utiliza analítica automática, publicidad ni telemetría. Los datos solo salen del dispositivo cuando decides explícitamente exportar, crear una copia, compartir o abrir un borrador de correo de soporte.

### Datos guardados en el dispositivo

OpenJump guarda los registros en una base de datos SQLite local dentro del contenedor privado de iOS (`Application Support/OpenJump/openjump.sqlite`). Ese directorio queda excluido de las copias de seguridad del dispositivo e iCloud (`isExcludedFromBackup`). Según las funciones que uses, puede incluir nombres de atletas, fecha de nacimiento opcional, sexo, notas, peso, estatura, grupos, sesiones de testing, mediciones de salto, sesiones de Encoder/VBT, evaluaciones de movilidad, análisis de ángulos, plantillas personalizadas, perfiles FvP, eventos marcados, métricas, calibraciones y muestras de trayectoria.

### Cámara, Fotos y multimedia archivada

- **Cámara**: se utiliza únicamente cuando decides grabar un salto, una serie de Encoder o un vídeo para ángulos dentro de OpenJump.
- **Vídeos archivados**: los resultados guardados de saltos y Encoder pueden archivar una copia local del vídeo original en el almacenamiento privado de OpenJump (`SavedJumpVideos` y `SavedEncoderVideos`) para revisarlos y exportarlos. Estas carpetas quedan excluidas de las copias de seguridad del dispositivo e iCloud. Puedes consultar el espacio ocupado y borrar todos los vídeos archivados desde **Ajustes → Vídeos archivados** sin perder tus mediciones.
- **Imágenes PNG de ángulos**: los análisis de ángulos guardan fotogramas PNG en almacenamiento privado excluido de copias en iCloud o del dispositivo.
- **Acceso opcional a Fotos**: el permiso de lectura/escritura de la fototeca solo se solicita si activas **Importación rápida desde Fotos** en Ajustes, para abrir más rápido el original local cuando esté disponible.

### Compartición, exportación y diagnósticos

Puedes exportar explícitamente archivos CSV, copias JSON, copias ZIP multimedia (con vídeos archivados opcionales), informes PDF, tarjetas para compartir o vídeos anotados al destino que elijas en Archivos o en la hoja de compartir de iOS. Las exportaciones y copias **no están cifradas ni autenticadas** y servicios en la nube como iCloud Drive pueden sincronizarlas según sus propias políticas.

La pantalla **Acerca de** puede abrir un borrador editable de correo para **openjump.app@gmail.com** con detalles técnicos básicos (versión/compilación, versión de iOS y modelo de dispositivo) y campos vacíos para describir el problema. No adjunta identificadores, datos de cuenta, mediciones, vídeos ni rutas, y nunca se envía automáticamente. También permite copiar o compartir esos mismos diagnósticos básicos mediante la hoja del sistema.

### Conservación, borrado y copias manuales

Los datos permanecen en el dispositivo hasta que eliminas registros, borras los vídeos archivados desde Ajustes o desinstalas la app. Archivar un atleta o grupo conserva su historial.

Ajustes permite crear copias JSON o copias ZIP multimedia (con vídeos archivados opcionales), así como restaurar copias de Apple o importar copias de OpenJump Android (combinar o reemplazar). Restaurar una copia Apple o elegir **Reemplazar todo** desde Android sustituye los registros locales tras confirmación. Como el directorio de la base de datos local y los vídeos archivados se excluyen de las copias de iCloud, conserva copias manuales JSON/ZIP y tus originales importantes por separado.

### Uso deportivo y menores

OpenJump es una ayuda de rendimiento deportivo, no un dispositivo médico, clínico ni diagnóstico. No transmite automáticamente información de salud ni de menores. No incluyas datos sensibles de otra persona en un correo de soporte sin base legal y consentimiento adecuados.

### Código abierto y contacto

El código fuente de OpenJump Studio para iOS se publica en <https://github.com/cortig00/OpenJump-iOS> (y la versión para Android en <https://github.com/cortig00/OpenJump>) bajo licencia **GPL-3.0-or-later**. Para dudas o solicitudes sobre mensajes de soporte que hayas enviado voluntariamente, escribe a **openjump.app@gmail.com**.
