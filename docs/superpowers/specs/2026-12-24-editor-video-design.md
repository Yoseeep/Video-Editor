# Editor de vídeo para Mac: diseño

Fecha: 24 de diciembre de 2026. Estado: pendiente de aprobación.

Nombre provisional: **Tijera**.

Lo que Jose Manuel ha dicho va marcado como **[pedido]**. El resto son propuestas de Claude que puede cambiar.

## Para qué es

Una app de Mac que quita la parte repetitiva de editar: encuentra los silencios de un vídeo, los enseña para revisarlos y corta solo los aprobados. También pone subtítulos automáticamente.

- Es para uso personal, pero debería servirle a cualquiera. **[pedido]**
- Tiene que ser ligera y eficiente. **[pedido]**
- Tiene que ocupar poco, instalarse fácilmente y desinstalarse sin dejar archivos desordenados. **[pedido]**
- Referencias: CleanShot X y auto-editor. **[pedido]** De la primera se toma lo directo que es usarla; de la segunda, cómo recorta silencios.

Supuesto sin confirmar: los vídeos son MP4 o MOV, sobre todo de alguien hablando, a cámara o grabando la pantalla, sin música continua de fondo. Si fueran MKV o tuvieran música bajo la voz, habría que revisar los formatos admitidos y detectar la voz en vez del volumen.

## Objetivos de la primera versión

1. Abrir un vídeo, revisar los silencios y exportarlo cortado.
2. Generar subtítulos, corregirlos y exportarlos dentro del vídeo o en un archivo `.srt`.
3. Instalarla arrastrándola a Aplicaciones, sin Homebrew ni nada más.
4. Quitarla por completo desde la propia app.

## Qué queda fuera de la primera versión

- Unir varios vídeos, reordenar clips, música, transiciones, títulos y efectos.
- Grabar la pantalla.
- Cuentas, nube, estadísticas de uso y actualizaciones automáticas.
- Windows, Linux, Macs con Intel y versiones anteriores a macOS 26.

## Qué la haría un fracaso aunque funcione

- Que corte algo que el usuario no ha aprobado.
- Que modifique el vídeo original.
- Que deje archivos que el usuario no ha pedido junto a sus vídeos.
- Que revisar los cortes cueste más que hacerlos a mano.

## Formas de construirla que se han valorado

| Opción | A favor | En contra |
|---|---|---|
| A. App nativa con auto-editor por dentro | Más rápida de hacer; motor probado; más formatos | Obliga a instalar Homebrew y auto-editor, o a incluirlos y engordar la app |
| **B. App nativa solo con herramientas de Apple** | La más ligera; no hay que instalar nada más; fácil de quitar | Hay que construir la detección y la exportación; menos formatos |
| Tecnología web (Electron) | Interfaz rápida de hacer | Ocupa y consume más |
| Comprar la app oficial de auto-editor (desde 29 $) | Ya existe | No es propia ni está hecha a medida |

**Se sigue con la B.** Jose Manuel no la ha elegido de forma expresa. Se deduce de que quiere que ocupe poco, se quite sin dejar rastro y le sirva a cualquiera. Aprobar este documento la confirma. Que él ya tenga Homebrew y auto-editor no cambia la elección, porque otras personas no los tendrán.

## Cómo se usa

```
┌────────────────────────────────────────────┐
│                 ▶  vídeo                   │
├────────────────────────────────────────────┤
│ ▂▅▇▅▂░░░░▃▆▇▅▃░░▂▅▇▆▂░░░░░▃▅▇              │
│       [1 cortar] [2 ?]    [3 dejar]        │
├────────────────────────────────────────────┤
│ Silencio 2 · 0:21,4 a 0:22,9               │
│ [Escuchar unión]   [Cortar]   [Dejar]      │
│ Sensibilidad ──●────    Cortar todos       │
│ Dura 4:10, quedará en 3:32      [Exportar] │
└────────────────────────────────────────────┘
```

### Abrir
Se arrastra un vídeo a la ventana o al icono, o se elige con Archivo > Abrir. La app analiza el audio y muestra la forma de onda y los silencios. Cada vídeo tiene su propia ventana y su propio trabajo guardado.

### Revisar los silencios
- Cada silencio está **pendiente**, en **cortar** o en **dejar**. Todos empiezan pendientes.
- «Cortar todos» marca de golpe los pendientes, después de haberlos visto en la línea de tiempo.
- «Escuchar unión» reproduce 1,5 segundos antes y después saltándose el silencio, para oír cómo quedaría.
- Los bordes se pueden arrastrar.
- También se puede marcar a mano cualquier tramo, aunque no sea silencio. Un tramo marcado a mano entra directamente en «cortar».
- Al reproducir el vídeo normal se saltan los tramos en «cortar». Un botón permite ver el original.
- Teclado: espacio reproduce, flechas arriba y abajo cambian de silencio, C corta, D deja, Cmd+Z deshace.

### Subtítulos
- El botón «Generar subtítulos» pide el idioma. Propone el idioma del sistema si está disponible.
- La primera vez macOS puede tener que descargar el modelo de voz de ese idioma; la app muestra el progreso. Es lo único que requiere Internet.
- Se corrigen en una lista con texto, inicio y fin. Pulsar uno lleva el vídeo a ese punto. Se pueden dividir, unir y borrar.
- Estilo: tamaño (tres opciones), posición (arriba o abajo) y fondo (con o sin). Nada más en esta versión.
- Si después cambian los cortes, los subtítulos se recolocan solos sin perder las correcciones.

### Exportar
- El usuario elige siempre nombre y carpeta. La app nunca sobrescribe el original.
- Vídeo en MP4, con la misma resolución y los mismos fotogramas por segundo que el original.
- Opciones de subtítulos: ninguno, incrustados en la imagen, archivo `.srt`, o ambos.
- Si quedan silencios pendientes, el diálogo indica cuántos y que se conservarán.
- Se ve el progreso y se puede cancelar. Al cancelar o fallar no queda ningún archivo a medias.

### Desinstalar
El menú tiene «Desinstalar Tijera…». Pide confirmación, avisa de que se pierden los trabajos guardados, borra los datos, mueve la app a la Papelera y se cierra. Los vídeos exportados no se tocan.

## Reglas de funcionamiento

### Qué es un silencio
Casi ninguna grabación tiene silencio absoluto, así que se busca un volumen por debajo de un nivel.

- Se mide el volumen (RMS) de la mezcla de todas las pistas de audio, en ventanas cortas.
- El nivel inicial se calcula a partir del ruido de fondo de cada vídeo. El control de sensibilidad lo sube o lo baja.
- Un silencio dura al menos 0,5 segundos. Se dejan 0,2 segundos de margen a cada lado para no comerse palabras. Ambos valores se pueden cambiar en un apartado de opciones avanzadas.
- El silencio absoluto siempre se detecta, sea cual sea el nivel.
- Al mover la sensibilidad solo se recalculan los pendientes. Lo ya decidido o ajustado a mano se conserva, y no se proponen silencios nuevos encima.
- Si no hay audio, la app lo dice y permite cortar a mano. Si no encuentra silencios, sugiere subir la sensibilidad.

### Cortes
- Se guardan como tramos de tiempo del vídeo original, no como números de fotograma, para que funcionen las grabaciones de pantalla con fotogramas variables.
- En cada unión se aplica un fundido de audio de unos milisegundos para evitar chasquidos.

### Subtítulos
- Se transcribe el audio original, con el tiempo de cada palabra. Los cortes solo cambian la posición de los subtítulos en el resultado.
- Las palabras que caen por completo en un tramo cortado no aparecen en el resultado. Si se ha corregido el texto a mano, el subtítulo se conserva entero mientras quede visible una parte de su tiempo.
- Máximo de dos líneas de unos 42 caracteres y 6 segundos por subtítulo.

### Formatos
- Entrada: lo que macOS puede leer, sobre todo MP4, MOV y M4V con H.264, HEVC o ProRes.
- MKV, WebM y AVI quedan fuera. La app lo explica con un mensaje claro.
- Salida: HEVC si el original es HEVC o HDR; H.264 en los demás casos. El HDR se conserva sin subtítulos incrustados; con ellos, la salida puede pasar a SDR y la app lo avisa.

### Datos guardados
- El trabajo se guarda solo, en `~/Library/Application Support/<identificador>/`. No se crea nada junto a los vídeos.
- Se guardan las decisiones, los subtítulos y la referencia al vídeo, nunca una copia del vídeo. La forma de onda es caché y puede rehacerse.
- Si el vídeo se ha movido y no se encuentra, la app pide localizarlo.
- Desde una lista de recientes se puede retomar o borrar cada trabajo.

### Límites de «como si nunca hubiera existido»
- El desinstalador borra los datos, preferencias y cachés de la app en las carpetas conocidas de la Biblioteca. Si alguien solo arrastra la app a la Papelera, esos archivos pequeños se quedan.
- El modelo de voz lo descarga y administra macOS, que lo comparte con otras apps. El desinstalador libera la reserva, pero es macOS quien decide cuándo borrarlo ([documentación de Apple](https://developer.apple.com/documentation/speech/assetinventory)).

## Cómo se construye

Decisiones de Claude, porque Jose Manuel no ha pedido elegirlas:

- **Swift con SwiftUI**, y AppKit donde la línea de tiempo lo necesite. Sin dependencias externas.
- **AVFoundation** para leer, reproducir y exportar. **SpeechAnalyzer y SpeechTranscriber** para transcribir ([macOS 26 o posterior](https://developer.apple.com/documentation/speech/speechtranscriber)). Hay [una lista publicada](https://antongubarenko.substack.com/p/ios-26-speechanalyzer-guide) que incluye el español de España, tomada de una versión beta.
- **Sin sandbox**, para que el desinstalador pueda borrar sus datos y retirar la app. Esto descarta la App Store en esta versión.
- La lógica (detectar, combinar tramos, recolocar subtítulos, escribir `.srt`) va en un módulo sin interfaz, con pruebas automáticas.
- Interfaz en español e inglés, porque debería servirle a cualquiera.
- **Compilación en GitHub**, para no tener que instalar Xcode. El repositorio es público y sus [ejecutores estándar no tienen coste](https://docs.github.com/en/billing/managing-billing-for-github-actions/about-billing-for-github-actions). El resultado es un `.dmg` descargable.

### Instalación y firma
Sin una cuenta de desarrollador de Apple de pago, macOS bloquea la primera apertura y hay que autorizar la app a mano. Es asumible para uso personal, pero una molestia seria para otras personas.

Propuesta: empezar sin cuenta, con instrucciones claras, y decidir sobre ella cuando la app esté lista para compartirse. El diseño no cambia: solo se añade un paso a la compilación.

## Cómo se sabrá que está bien

- Con un audio de prueba con silencios en posiciones conocidas, los encuentra con un error máximo de 50 ms, con y sin ruido de fondo.
- Sin aprobar nada, la exportación dura lo mismo que el original.
- El audio y la imagen siguen sincronizados al final de un vídeo de 30 minutos con 100 cortes o más.
- El archivo original es idéntico antes y después.
- Después de desinstalar no queda ningún archivo de la app en la Biblioteca.
- La app instalada ocupa menos de 30 MB. Es un objetivo, todavía sin medir.
- Un vídeo de 30 minutos queda analizado en menos de 30 segundos en un MacBook Air con chip de Apple. También es un objetivo sin medir.
- Jose Manuel prueba los subtítulos con un vídeo suyo. Su calidad en español no se ha comprobado.

Las pruebas de imagen, sonido y transcripción reales se hacen en su Mac.

## Orden de construcción

1. **Silencios**: abrir, revisar, exportar y desinstalar. Ya es utilizable.
2. **Subtítulos**: generar, corregir y exportar. Completa la primera versión.

Después, cada una con su propio diseño, por orden de recomendación:

3. Cortar vídeo borrando frases de la transcripción.
4. Detectar muletillas («eh», «este…»). Antes hay que comprobar si el transcriptor de Apple las escribe o las omite.
5. Acelerar los silencios en vez de cortarlos.
6. Formato vertical para redes.
7. Igualar el volumen de la voz.
8. Unir y reordenar varios clips.

## Qué queda a criterio de quien construya

- El tamaño de las ventanas de análisis, el cálculo del nivel inicial y la duración del fundido, mientras se cumplan las pruebas.
- El formato interno de los trabajos guardados.
- Los detalles visuales, dentro de la disposición mostrada, con apariencia nativa en claro y oscuro.
