<p align="right">
  🌐 <a href="README.md">English</a> · <strong>Español (ES)</strong> · <a href="README.es-419.md">Español (LatAm)</a> · <a href="README.pt-BR.md">Português (BR)</a> · <a href="README.pt-PT.md">Português (PT)</a><br>
  <a href="README.fr.md">Français</a> · <a href="README.it.md">Italiano</a> · <a href="README.de.md">Deutsch</a> · <a href="README.pl.md">Polski</a> · <a href="README.tr.md">Türkçe</a> · <a href="README.hi.md">हिन्दी</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

<div align="center">

# OpenJump Studio

**Mide la altura de salto, la velocidad de la barra y los ángulos articulares con tu iPhone.**

Graba un vídeo o elígelo en Fotos. Revisa cada intento fotograma a fotograma<br>
y sigue tu evolución entre sesiones, incluso sin conexión.

**[Descargar en el App Store](https://apps.apple.com/es/app/id6850424731)** · [OpenJump para Android](https://github.com/cortig00/OpenJump)

iOS 16+ · Gratis y de código abierto · [GPL-3.0-or-later](LICENSE)

</div>

<p align="center">
  <img src="docs/screenshots/es-ES/01_performance_lab.png" width="31%" alt="Reproducción de un salto con resultados de altura y velocidad de la barra">
  <img src="docs/screenshots/es-ES/02_jump_analysis.png" width="31%" alt="Salto con contramovimiento de 47,97 cm y fotogramas de despegue y aterrizaje">
  <img src="docs/screenshots/es-ES/03_velocity_training.png" width="31%" alt="Comparación de la velocidad de la barra en cinco repeticiones de press de banca">
</p>

<details>
<summary>Ver más capturas</summary>

<p align="center">
  <img src="docs/screenshots/es-ES/04_video_analysis.png" width="31%" alt="Avance fotograma a fotograma para marcar el despegue y el aterrizaje">
  <img src="docs/screenshots/es-ES/05_rep_analysis.png" width="31%" alt="Calibración del vídeo con el diámetro del disco">
  <img src="docs/screenshots/es-ES/06_philosophy.png" width="31%" alt="Pantalla de inicio con las opciones de saltos, fuerza, movilidad y análisis de vídeo">
</p>

</details>

## Qué puedes medir

- **Saltos.** Marca el despegue y el aterrizaje para estimar la altura a partir del tiempo de vuelo. En los saltos con caída previa (DJ), marca también el primer apoyo para obtener el tiempo de contacto y el índice de fuerza reactiva (RSI). También puedes medir el salto horizontal sin carrera.
- **Velocidad de la barra (experimental).** Calibra el vídeo con una distancia conocida, como el diámetro de un disco. El encoder óptico sigue la barra para que puedas comparar la velocidad, el recorrido y la pérdida de velocidad entre repeticiones.
- **Movilidad y técnica.** Marca ángulos articulares en un fotograma, compara ambos lados del cuerpo o reproduce dos vídeos en paralelo para ver cómo cambia la técnica entre intentos.

## Seguimiento de atletas

Guarda los intentos de cada atleta, organiza grupos y compara los resultados de distintas sesiones. Puedes compartir una tarjeta de resultados o un informe en PDF, exportar mediciones en CSV e importar una copia de seguridad de OpenJump para Android.

Para comparar sesiones, mantén la cámara fija y repite el mismo ángulo de grabación y protocolo de prueba. La elección de los fotogramas y la calibración influyen en las estimaciones. OpenJump está pensado para evaluar el rendimiento deportivo y carece de finalidad diagnóstica.

## Privacidad

OpenJump procesa los vídeos en tu dispositivo, sin cuentas, suscripciones, anuncios ni analítica de uso. Tú decides qué compartir. Las copias manuales se guardan sin cifrar y las copias del dispositivo en iCloud excluyen los vídeos archivados en la app. Conserva los originales o incluye los vídeos en una copia ZIP. Consulta la [política de privacidad](PRIVACY.md).

## Compilar desde Linux

La aplicación para iOS utiliza SwiftUI y AVFoundation. El módulo multiplataforma `OpenJumpCore` contiene la lógica de medición y almacenamiento.

El entorno de desarrollo utiliza Swift 6.4+, [xtool](https://xtool.sh) 1.25+ configurado con el SDK de iOS, las cabeceras de desarrollo de SQLite y `pkg-config`. La comprobación de compatibilidad requiere además `llvm-objdump` y `llvm-nm`.

```bash
git clone https://github.com/cortig00/OpenJump-iOS.git
cd OpenJump-iOS
./scripts/check.sh
```

El script ejecuta las pruebas multiplataforma, compila la aplicación y comprueba la compatibilidad de SwiftUI con iOS 16. Usa `swift test` para ejecutar solo esas pruebas o `xtool dev run` para instalar la app en un iPhone conectado una vez configurada la firma.

## Ayuda

[Comunicar un problema](https://github.com/cortig00/OpenJump-iOS/issues/new) · [Contactar por correo](mailto:openjump.app@gmail.com) · [Apoyar el desarrollo](https://buymeacoffee.com/cortig00)

Indica la versión de la app, el modelo de iPhone, la versión de iOS y los pasos para reproducir el problema. Evita incluir datos personales o vídeos privados de entrenamiento.
