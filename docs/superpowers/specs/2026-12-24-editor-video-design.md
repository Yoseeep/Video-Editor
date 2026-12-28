# Editor de vídeo para Mac y web: diseño

Primera versión: 24 de diciembre de 2026. Actualizado el 25 con los cambios de Jose Manuel. Estado: aprobado por Jose Manuel el 25 de diciembre de 2026.

Nombre provisional: **Tijera**.

Lo que Jose Manuel ha dicho va marcado como **[pedido]**. El resto son propuestas de Claude que puede cambiar.

## Para qué es

Una app que quita la parte repetitiva de editar: encuentra los silencios, los enseña para revisarlos y corta solo los aprobados. También pone subtítulos y limpia o corrige la voz.

- Es para uso personal, pero debe servirle a cualquiera. **[pedido]**
- App nativa de escritorio para Mac y, aparte, versión web para quien no tenga Mac. **[pedido]**
- Ligera y eficiente. En Mac, fácil de instalar y de quitar sin dejar archivos desordenados. **[pedido]**
- Cuantos más formatos de vídeo, mejor. **[pedido]**
- Fácil de usar, con los atajos a la vista. **[pedido]**
- Referencias: CleanShot X y auto-editor. **[pedido]**

Las grabaciones, en principio, no llevan música, pero pueden tener ruido o murmullos de fondo. **[pedido]**

## Objetivos

1. Abrir un vídeo, revisar los silencios y exportarlo cortado.
2. Generar subtítulos, corregirlos y exportarlos en el vídeo o en un `.srt`.
3. Separar la voz del fondo y editar cada pista por su cuenta, viendo siempre el vídeo. **[pedido]**
4. Regrabar una palabra o frase equivocada encima de la voz. **[pedido]**
5. Ofrecer las mismas funciones en Mac y en la web.

## Qué queda fuera por ahora

- Unir vídeos, reordenar clips, música añadida, transiciones, títulos y efectos.
- Grabar la pantalla.
- Cuentas, nube y estadísticas de uso.
- App instalable para Windows o Linux: usan la web.
- Móviles y tabletas. Macs con Intel y versiones anteriores a macOS 26 en la app de escritorio.
- Imitar la voz con IA para corregir palabras.

## Qué la haría un fracaso aunque funcione

- Que corte o borre algo que el usuario no ha aprobado.
- Que modifique el vídeo original o lo suba a Internet.
- Que deje archivos que el usuario no ha pedido junto a sus vídeos.
- Que revisar los cortes cueste más que hacerlos a mano.
- Que la web y la app de Mac se comporten de forma distinta ante el mismo vídeo.

## Formas de construirla que se han valorado

| Opción | A favor | En contra |
|---|---|---|
| **App nativa en Swift y web aparte** | La mejor integración con Mac y la más ligera | Cada función se hace y se prueba dos veces; la web llega más tarde |
| Un editor web común, también dentro de la app de Mac | Cada función se hace una vez | En Mac la interfaz no es nativa y pesa algo más |
| Envolver auto-editor | Motor probado | No sirve en la web y obliga a instalar o incluir más cosas |

**Jose Manuel eligió la primera el 25 de diciembre de 2026**, aunque Claude recomendaba la segunda.

Para que las dos no se separen con el tiempo, comparten este documento, los textos de la interfaz y un mismo conjunto de vídeos de prueba con los resultados esperados. El código es independiente.

## Cómo se usa

```
┌──────────────────────────────────────────────────┐
│                    ▶  vídeo                      │
├──────────────────────────────────────────────────┤
│ Voz    [S][M] 🔊──●  ▂▅▇▅▂░░▃▆[regrabado]▂▅▇      │
│ Fondo  [S][M] 🔊●──  ▁▁▂▁▁▁▁▁▂▁▁▁▁▁▂▁▁▁▁▁▁▁       │
│ Cortes               [1 cortar]     [2 ?]        │
├──────────────────────────────────────────────────┤
│ Silencio 2 · 0:21,4 a 0:22,9                     │
│ [Escuchar unión E]    [Cortar C]    [Dejar D]    │
│ Dura 4:10, quedará en 3:32    [Exportar Cmd+E]   │
│ Espacio reproducir · ↑↓ silencio · ? atajos      │
└──────────────────────────────────────────────────┘
```

S = escuchar solo esa pista. M = silenciarla.

### Abrir
Se arrastra un vídeo o se elige. La app analiza el audio y muestra la forma de onda y los silencios.

### Revisar los silencios
- Cada silencio está **pendiente**, en **cortar** o en **dejar**. Todos empiezan pendientes.
- «Cortar todos» marca de golpe los pendientes.
- «Escuchar unión» reproduce 1,5 segundos antes y después saltándose el silencio.
- Los bordes se arrastran. También se puede marcar a mano cualquier tramo para cortarlo.
- Al reproducir se saltan los tramos en «cortar». Un botón permite ver el original.

### Pistas de sonido
- Si el archivo ya trae varias pistas de audio, por ejemplo micrófono y sistema, cada una aparece por separado.
- «Separar» crea tres pistas: la voz principal, la música, si la hay, y el ambiente. Se puede volver al sonido original en cualquier momento.
- En cada pista se puede cambiar el volumen, silenciarla, escucharla sola, eliminarla o borrar un tramo.
- **Borrar en una pista** deja ese tramo en silencio solo en esa pista; el vídeo dura lo mismo. **Cortar** quita el tramo entero, con imagen y sonido. Son dos acciones con nombre y color distintos.
- El vídeo está siempre visible y sincronizado mientras se edita el sonido. **[pedido]** Los cambios se oyen al reproducir, sin tener que exportar.

### Corregir una palabra
Interpretación de lo pedido: se graba la corrección con el micrófono y sustituye a la voz original en ese tramo.

1. Se selecciona la palabra o la frase en la pista de voz.
2. Se pulsa «Regrabar». Hay una cuenta atrás, el vídeo se reproduce y se graba el micrófono.
3. Se escucha en su sitio y se acepta, se repite o se descarta. La voz original nunca se pierde.

El volumen de la toma se iguala al de la voz y los bordes llevan un fundido corto. Si la toma dura más que la selección, la app avisa y permite ampliar el tramo o recortar la toma. Nunca tapa lo siguiente sin avisar.

Límite: la imagen no cambia. Si se ve la boca de quien habla, puede notarse. El micrófono o la sala también pueden sonar distintos.

### Subtítulos
- Se elige el idioma y se generan. Se corrigen en una lista con texto, inicio y fin; se pueden dividir, unir y borrar.
- Estilo: tres tamaños, arriba o abajo, con o sin fondo.
- Si cambian los cortes, se recolocan sin perder las correcciones.
- Si se regraba una frase, la app ofrece volver a transcribir solo ese tramo.

### Exportar
- MP4 con la misma resolución y los mismos fotogramas por segundo que el original.
- Subtítulos: ninguno, incrustados, `.srt` o ambos.
- El usuario elige nombre y carpeta. En los navegadores que no lo permiten, el vídeo va a Descargas.
- Si quedan silencios pendientes, se indica cuántos y que se conservarán.
- Hay progreso y se puede cancelar. Nunca se sobrescribe el original ni queda un archivo a medias.

### Atajos
**[pedido]** Cada botón lleva su atajo escrito, una barra inferior enseña los útiles en ese momento y la tecla «?» abre la lista completa. Todo se puede hacer también con el ratón. En Windows y Linux se muestra Ctrl en lugar de Cmd.

### Quitarla
- **En Mac:** «Desinstalar Tijera…» pide confirmación, borra los datos y los modelos descargados, manda la app a la Papelera y se cierra. Si solo se arrastra la app a la Papelera, esos archivos se quedan. El modelo de voz de Apple lo administra macOS, que [decide cuándo borrarlo](https://developer.apple.com/documentation/speech/assetinventory).
- **En la web:** «Borrar mis datos» elimina los trabajos y modelos guardados en el navegador.

## Reglas de funcionamiento

### Qué es un silencio
- Se busca un volumen (RMS) por debajo de un nivel, porque casi ninguna grabación tiene silencio absoluto. El absoluto se detecta siempre.
- El nivel inicial se calcula con el ruido de fondo de cada vídeo; el control de sensibilidad lo cambia.
- Si la voz está separada, se mide solo esa pista. Así el ruido de fondo no esconde las pausas.
- Dura al menos 0,5 segundos y se dejan 0,2 de margen a cada lado. Ambos valores se cambian en opciones avanzadas.
- Al mover la sensibilidad o separar la voz solo se recalculan los pendientes. Lo decidido se conserva.
- Sin audio, la app lo dice y permite cortar a mano.

### Cortes y pistas
- Todo se guarda como tramos de tiempo del vídeo original, para admitir fotogramas variables.
- Las ediciones no modifican los archivos: se aplican al reproducir y al exportar, con la misma lógica en ambos casos.
- Cada unión lleva un fundido de unos milisegundos para evitar chasquidos.
- Todo se puede deshacer y rehacer.

### Separación de voz y fondo
- Se hace en el dispositivo. La música y el ambiente son el sonido original repartido por tipos con TIGER-DnR; en ninguna de las dos debe oírse la voz principal. **[pedido]**
- **En Mac**, el primer candidato es el [aislador de voz que ya trae macOS](https://developer.apple.com/documentation/audiotoolbox/kaudiounitsubtype_ausoundisolation), porque no añade descargas ni peso.
- **En la web**, y en Mac si el de Apple no da buen resultado, el candidato es [Inworld Voice Isolator](https://rits.shanghai.nyu.edu/ai/inworld-open-sources-a-48-khz-voice-isolator-in-two-checkpoints/), de licencia Apache 2.0. Según sus autores, no elimina bien una voz de fondo de volumen parecido a la principal. Por su número de parámetros ocuparía entre 64 y 256 MB; es un cálculo, no una medida.
- Alternativa más ligera para la web: [DeepFilterNet](https://github.com/Rikorose/DeepFilterNet), que reduce ruido.
- Los modelos se descargan la primera vez que se usan, con su tamaño avisado antes.
- **[pedido, 27 de diciembre de 2026]** Lo que no es la voz se reparte por tipos: gente, música y ruidos. Debe sonar natural, sin ruido fabricado, y sin que se oiga la voz principal. Como idea menos firme, una pista por persona que habla. Plan, aprobado el mismo día: `docs/superpowers/plans/2026-12-27-mac-tipos-de-sonido.md`.
- No se promete separar a dos personas que hablan justo a la vez.

### Subtítulos
- En Mac se usa el transcriptor de Apple ([macOS 26 o posterior](https://developer.apple.com/documentation/speech/speechtranscriber)). En la web, un modelo Whisper que se descarga la primera vez. Los textos pueden variar un poco entre ambos.
- Las palabras que caen por completo en un corte desaparecen del resultado. Un subtítulo corregido a mano se conserva mientras quede visible parte de su tiempo.
- Máximo de dos líneas de unos 42 caracteres y 6 segundos.

### Formatos
- **Directos en Mac:** MP4, MOV y M4V, con los códecs que admite macOS.
- **Directos en la web:** MP4, MOV, M4V, MKV, WebM y TS, que [lee la biblioteca elegida](https://mediabunny.dev/guide/supported-formats-and-codecs). El códec de dentro depende del navegador.
- **Con conversión previa:** el resto, como AVI, WMV y FLV, además de MKV, WebM y TS en Mac. Se usa un conversor basado en FFmpeg que se descarga solo si hace falta. Si basta con cambiar el contenedor, no se pierde calidad y es rápido; si hay que recodificar, tarda más y se avisa.
- La copia convertida es temporal: se guarda con los datos de la app y se borra con el trabajo.
- Si aun así no se puede abrir, la app dice qué le falta al archivo. No se puede garantizar que abra todos.
- **Salida:** MP4 con AAC. En Mac, HEVC si el original es HEVC o HDR y H.264 en los demás casos; en la web, H.264. Si el HDR pasa a SDR, la app lo avisa.

### Datos guardados
- El trabajo se guarda solo, en la carpeta de datos de la app o en el navegador. Son las decisiones, las tomas de voz, las pistas separadas y los subtítulos; nunca una copia del vídeo, salvo la convertida de los formatos que lo necesitan.
- Si no se puede reabrir el vídeo, la app pide elegirlo de nuevo.
- La lista de recientes permite retomar o borrar cada trabajo y muestra cuánto ocupa.
- Nada se envía a un servidor. Solo se descargan los modelos, el conversor y, en su caso, la propia web.

## Cómo se construye

Jose Manuel ha elegido que sean dos aplicaciones. El resto son decisiones de Claude, porque él ha dicho «como mejor consideres».

**App de Mac**
- Swift con SwiftUI, y AppKit donde la línea de tiempo lo necesite.
- AVFoundation para leer, reproducir y exportar; SpeechAnalyzer para transcribir.
- Sin sandbox, para que el desinstalador pueda quitarlo todo. Esto descarta la App Store por ahora.
- Se compila en GitHub, para no tener que instalar Xcode. El resultado es un `.dmg`.
- Sin cuenta de desarrollador de Apple de pago al principio: macOS pedirá autorizar la app a mano la primera vez. Se decidirá al compartirla.

**Web**
- TypeScript, con [Mediabunny](https://github.com/Vanilagy/mediabunny) y WebCodecs para leer y exportar con la aceleración del equipo.
- Para ordenador, en Chrome, Edge, Firefox y Safari 26 o posterior, las versiones recientes [con WebCodecs](https://caniuse.com/webcodecs). Si al navegador le falta algo, se avisa antes de empezar.
- Alojamiento estático, sin servidor propio. Dónde y con qué dirección se decide antes de publicarla.

**En las dos**
- La lógica va separada de la interfaz y con pruebas automáticas.
- Interfaz en español e inglés, en claro y oscuro.
- Todo vive en el mismo repositorio, en carpetas separadas.

## Cómo se sabrá que está bien

Ningún programa puede garantizar cero errores. Para acercarse a «sin errores», cada etapa se entrega solo si pasa estas pruebas en su plataforma; en la web, en los cuatro navegadores:

- Con silencios en posiciones conocidas, los encuentra con un error máximo de 50 ms.
- Sin aprobar nada, la exportación dura lo mismo que el original.
- Audio e imagen siguen sincronizados al final de un vídeo de 30 minutos con 100 cortes.
- Lo que se oye en la vista previa coincide con lo exportado.
- Borrar un tramo en una pista no cambia las demás ni la duración.
- El archivo original es idéntico antes y después.
- Un fallo muestra un mensaje comprensible y no pierde el trabajo guardado.
- Hay un vídeo de prueba por cada formato directo y otro para la conversión.
- Tras desinstalar no quedan archivos de la app en la Biblioteca.

Objetivos sin medir todavía: app de Mac de menos de 30 MB sin contar modelos ni conversor, y 30 minutos de vídeo analizados en menos de un minuto en un MacBook Air con chip de Apple.

Jose Manuel comprueba con vídeos suyos la calidad de la separación y de los subtítulos.

## Orden de construcción

0. **Prueba técnica desechable en Mac:** comprobar el aislador de voz de macOS y la reproducción sincronizada de varias pistas. Si algo falla, se revisa el diseño antes de seguir.
1. **Mac, silencios:** revisión, formatos, atajos, exportación y desinstalación.
2. **Mac, subtítulos.**
3. **Mac, pistas:** separar voz y fondo, editar cada pista y regrabar.
4. **Web:** primero una prueba técnica de la separación en el navegador, y después las mismas tres etapas en el mismo orden.

Cada etapa deja algo utilizable y tiene su propio plan. La app de Mac va primero porque es la que usará Jose Manuel, y la web aprovecha las decisiones ya probadas.

Después, por orden de recomendación: cortar borrando frases de la transcripción, detectar muletillas, separar a varias personas, acelerar silencios, formato vertical, igualar el volumen de la voz y unir clips.

## Qué queda a criterio de quien construya

- El cálculo del nivel inicial, las ventanas de análisis y la duración de los fundidos, mientras se cumplan las pruebas.
- El modelo de Whisper, el conversor y el formato interno de los trabajos, comprobando sus licencias.
- Los detalles visuales, dentro de la disposición mostrada.
