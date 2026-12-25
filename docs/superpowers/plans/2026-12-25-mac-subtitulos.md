# Tijera para Mac, etapa 2: subtítulos. Plan de construcción

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Generar subtítulos en el propio Mac, corregirlos en una lista viendo el vídeo, y exportarlos grabados en la imagen, en un `.srt` o de las dos formas.

**Architecture:** Los subtítulos se guardan con los tiempos del vídeo original, palabra por palabra. Lo que se ve y se exporta se calcula cada vez a partir de ellos y de los cortes (`CutMap`), así que cambiar un corte nunca toca una corrección. El mismo dibujo del texto se usa en la vista previa y en la exportación.

**Tech Stack:** Lo de la etapa 1 más Speech (`SpeechAnalyzer`), Core Text y Core Image. Ninguna dependencia nueva.

**Spec:** `docs/superpowers/specs/2026-12-24-editor-video-design.md`, apartado «Subtítulos». Pruebas previas: `spikes/transcription/RESULT.md` y `spikes/burn-in/RESULT.md`.

**Fuera de este plan:** volver a transcribir solo una frase regrabada (etapa 3), traducir, detectar el idioma solo, animar palabras y dibujar los subtítulos en la línea de tiempo.

## Cómo se usará

```
┌──────────────────────────────┬───────────────────────────────┐
│                              │ Subtítulos      Español ▾     │
│          vídeo               │ [Volver a generar]            │
│                              ├───────────────────────────────┤
│   Hola, bienvenidos          │ 0:00,0 – 0:01,9               │
│   al canal.                  │ Hola, bienvenidos al canal.   │
│                              │ 0:03,8 – 0:07,1  ◀ elegido    │
├──────────────────────────────┤ Hoy vamos a ver cómo cortar…  │
│ ▶  0:01 / 3:32   ...         │ [Dividir ⌘D][Unir ⌘J][Borrar] │
│ ▁▂▅▇▅▂▁____▂▅▇▅▂ línea       ├───────────────────────────────┤
│ Cortar C   Dejar D   ...     │ Tamaño  Posición  Fondo       │
└──────────────────────────────┴───────────────────────────────┘
```

La tecla **S** abre y cierra el panel. El vídeo sigue siempre a la vista.

**Cambios al construirlo:** el panel va al lado del vídeo, no a toda la altura, para que quepa en pantallas
pequeñas; y el japonés, el chino y el cantonés no aparecen en la lista, porque sin espacios entre palabras los
subtítulos salían ilegibles.

## Global Constraints

- Siguen vigentes todas las de la etapa 1: macOS 26, chip de Apple, sin sandbox, sin dependencias, textos en español e inglés, claro y oscuro, cada acción con botón y su atajo en pantalla, datos solo en la carpeta de la app.
- Nada de lo que se dice en el vídeo sale del Mac. Solo se descarga el modelo de voz, de Apple, y se avisa antes.
- Los tiempos guardados son segundos del vídeo original (`Double`).
- Como mucho dos líneas de unos 42 caracteres y 6 segundos por subtítulo.
- Una palabra que cae por completo en un corte desaparece del resultado. Un subtítulo corregido a mano se conserva mientras quede visible parte de su tiempo.
- Estilo: tres tamaños, arriba o abajo, con o sin fondo.
- Los trabajos guardados con la versión anterior se abren igual.

## Review Focus

1. **Se deshace mientras se escribe** en un subtítulo: ⌘Z deshace lo escrito, no el último corte; y las letras sueltas no cortan silencios. Prueba en la tarea 6.
2. **No hay internet la primera vez**, o la descarga del modelo falla: mensaje claro, y el resto de la app sigue funcionando. Prueba en la tarea 6.
3. **Se vuelve a generar habiendo correcciones:** se pregunta antes, y ⌘Z las recupera. Prueba en la tarea 6.
4. **Ya hay un `.srt` con ese nombre** en la carpeta: no se pisa sin preguntar. Prueba en la tarea 5.
5. **Vídeo vertical con frases largas:** el texto no se sale de la imagen ni pasa de dos líneas. Prueba en la tarea 5.

## Archivos

```
mac/Sources/TijeraCore/    Caption.swift (Word, Caption, CaptionStyle, ShownCaption),
                           CaptionBuilder.swift, CaptionTrack.swift, SubRip.swift;  Project.swift*
mac/Sources/TijeraMedia/   Transcriber.swift, CaptionRenderer.swift;  Exporter.swift*, MediaError.swift*
mac/Sources/TijeraApp/     EditorModel+Captions.swift, Views/CaptionsPanel.swift;
                           EditorModel*, AppCommand*, TijeraApp*, Uninstaller*,
                           EditorView*, PlayerView*, ExportSheet*, Localizable.strings*
shared/fixtures/captions.json   casos comunes para Mac y web
docs/instalar.md*, mac/scripts/screenshots.sh*, .github/workflows/mac.yml*
```

`*` = se modifica. Las suites nuevas se añaden a la matriz de `mac.yml`.

## Cómo se ejecutan las pruebas

Como en la etapa 1: `swift test --package-path mac --filter <Suite>`; las de `TijeraCore` también en Linux. Sin macOS a mano, «falla» y «pasa» se leen en `mac.yml`. Los commits que deben fallar llevan `[rojo]`.

---

### Task 1: De palabras a subtítulos

**Files:** Create: `TijeraCore/Caption.swift`, `TijeraCore/CaptionBuilder.swift`, `shared/fixtures/captions.json`. Test: `TijeraCoreTests/CaptionBuilderTests.swift`

**Interfaces — Produces:**
```swift
public struct Word: Codable, Equatable, Sendable { public var text: String; public var range: TimeRange }
public struct Caption: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public internal(set) var range: TimeRange
  public internal(set) var words: [Word]
  public internal(set) var correctedText: String?   // no nil = corregido a mano
  public var text: String { get } }                 // correctedText, o las palabras unidas
public enum CaptionBuilder {
  public static func build(_ words: [Word], lineLength: Int = 42) -> [Caption]
  public static func wrap(_ text: String, lineLength: Int) -> [String] }
```

`Word.text` va sin espacios alrededor y con su puntuación pegada. `build` empieza un subtítulo nuevo cuando: la palabra anterior acaba en `.`, `?`, `!` o `…`; hay una pausa de 0,7 s o más; se pasarían los 6 s; o el texto ya no cabría en dos líneas según `wrap`. `wrap` reparte por palabras y, si hacen falta dos líneas, las deja lo más parecidas posible.

- [x] **Step 1:** Escribir las pruebas; los casos con entrada y salida viven en `captions.json`.

```swift
@Test func breaksAtSentenceEnd()      // "Hola." "Hoy vemos" → 2
@Test func breaksAtLongPause()        // hueco 0,7 → 2; hueco 0,6 → 1
@Test func neverLongerThanSixSeconds()
@Test func neverMoreThanTwoLines()    // 300 palabras: wrap(text, 42).count <= 2 y cada línea <= 42
@Test func balancesTheTwoLines()      // las dos líneas difieren en menos de una palabra larga
@Test func singleHugeWordIsKept()     // 60 letras sin espacios: un subtítulo, una línea, sin perder texto
@Test func noWordsNoCaptions()
```

- [x] **Step 2:** Ejecutar `CaptionBuilderTests`. Falla: `CaptionBuilder` no existe.
- [x] **Step 3:** Implementar. **Step 4:** Pasan las 7.
- [x] **Step 5:** Commit: `Agrupar las palabras en subtítulos`.

### Task 2: Corregir y recolocar con los cortes

**Files:** Create: `TijeraCore/CaptionTrack.swift`. Modify: `TijeraCore/Caption.swift`. Test: `TijeraCoreTests/CaptionTrackTests.swift`

**Interfaces — Consumes:** tarea 1, `CutMap`. **Produces:**
```swift
public struct CaptionStyle: Codable, Equatable, Sendable {
  public enum Size: String, Codable, CaseIterable, Sendable { case small, medium, large }
  public enum Position: String, Codable, CaseIterable, Sendable { case top, bottom }
  public var size = Size.medium, position = Position.bottom, hasBackground = true }
public struct ShownCaption: Identifiable, Equatable, Sendable { public let id: UUID; public let text: String; public let range: TimeRange } // tiempo del resultado
public struct CaptionTrack: Codable, Equatable, Sendable {
  public let language: String               // BCP 47, p. ej. "es-ES"
  public var style: CaptionStyle
  public private(set) var captions: [Caption]   // ordenados y sin solaparse
  public init(language: String, captions: [Caption], style: CaptionStyle = .init())
  public var hasCorrections: Bool { get }
  public func shown(in map: CutMap) -> [ShownCaption]
  public mutating func setText(_ id: UUID, _ text: String)       // vacío = borrar; igual al actual = nada
  public mutating func setRange(_ id: UUID, _ range: TimeRange)  // sin pisar a los vecinos; cuenta como corrección
  public mutating func split(_ id: UUID, at time: Double)
  public mutating func merge(_ id: UUID)                         // con el siguiente
  public mutating func remove(_ id: UUID) }
```

Reglas de `shown`:
- Sin corregir: solo las palabras que asoman más de 0,01 s fuera de los cortes; va del principio de la primera al final de la última.
- Corregido: texto completo mientras asome más de 0,01 s de su tramo.
- Dura al menos 1 s si cabe antes del siguiente y del final del vídeo.

`split` reparte las palabras por su punto medio. Si está corregido, parte el texto por el espacio más cercano a la misma proporción de tiempo, y ambas mitades quedan corregidas. No hace nada si alguna mitad quedaría vacía. `merge` une los textos con un espacio; el resultado está corregido si lo estaba alguno.

- [x] **Step 1:** Escribir las pruebas.

```swift
@Test func wordsInsideACutDisappear()          // "uno dos tres", corte sobre "dos" → "uno tres"
@Test func partlyCutWordStays()
@Test func correctedTextSurvivesAPartialCut()  // y desaparece si el corte lo cubre entero
@Test func undoingTheCutBringsEverythingBack() // shown con y sin corte, misma pista
@Test func timesFollowTheCuts()                // corte 2–3 delante → todo 1 s antes
@Test func shortCaptionsLastOneSecond()        // sin solapar al siguiente
@Test func splitAutomaticByWords()
@Test func splitCorrectedByProportion()
@Test func splitAtTheEdgeDoesNothing()
@Test func mergeKeepsCorrections()             // y el último no se une con nada
@Test func editedTimesStayBetweenNeighbours()
@Test func emptyTextRemoves()
```

- [x] **Step 2:** Ejecutar. Falla. **Step 3:** Implementar. **Step 4:** Pasan las 12.
- [x] **Step 5:** Commit: `Corregir subtítulos y recolocarlos con los cortes`.

### Task 3: Archivo `.srt` y guardado

**Files:** Create: `TijeraCore/SubRip.swift`. Modify: `TijeraCore/Project.swift`. Test: `TijeraCoreTests/SubRipTests.swift`, `TijeraCoreTests/ProjectStoreTests.swift`

**Interfaces — Produces:** `public enum SubRip { public static func text(_ captions: [ShownCaption], lineLength: Int = 42) -> String }`; `Project.captions: CaptionTrack?` (opcional, `nil` por defecto; `version` sigue en 1).

- [x] **Step 1:** Escribir las pruebas.

```swift
@Test func writesTheExactFormat()
// "1\n00:00:00,000 --> 00:00:01,900\nHola, bienvenidos al canal.\n\n2\n01:01:01,500 --> …"
@Test func roundsWithoutOverlap()        // 1,9996 → 00:00:02,000; nunca 1,1000
@Test func blankLinesInsideTextAreRemoved()  // romperían el archivo
@Test func oldProjectsStillOpen()        // JSON de la etapa 1, literal en la prueba → captions == nil
@Test func captionsSurviveSaving()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan.
- [x] **Step 5:** Commit: `Escribir .srt y guardar los subtítulos con el trabajo`.

### Task 4: Transcribir

**Files:** Create: `TijeraMedia/Transcriber.swift`. Modify: `TijeraMedia/MediaError.swift`. Test: `TijeraMediaTests/TranscriberTests.swift`

**Interfaces — Consumes:** `Word`, `TrackSelection`. **Produces:**
```swift
public enum TranscriptionStep: Equatable, Sendable { case downloading(Double), listening(Double) }
public enum Transcriber {
  public static func languages() async -> [Locale]            // ordenados por su nombre visible
  public static func needsDownload(_ language: Locale) async -> Bool
  public static func words(of asset: AVAsset, language: Locale, progress: @escaping @Sendable (TranscriptionStep) -> Void) async throws -> [Word]
  public static func releaseModels() async }
// MediaError: + noAudio, languageUnavailable, modelDownloadFailed, transcriptionFailed(String)
```

- Motor: `SpeechTranscriber` si está disponible y admite el idioma; si no, `DictationTranscriber` con puntuación.
- Audio: se lee con `AVAssetReaderAudioMixOutput` de las mismas pistas que suenan, en el formato de `SpeechAnalyzer.bestAvailableAudioFormat`, y se envía por partes con su tiempo (`AnalyzerInput(buffer:bufferStartTime:)`). Sin archivos temporales. La lectura va en su propia cola, como en `AudioAnalyzer`, y espera al motor para no llenar la memoria.
- Los tiempos salen de `audioTimeRange`. La puntuación suelta se une a la palabra anterior; lo que venga sin tiempo se une a la vecina.
- Si se agotan las reservas de idiomas de la app, se libera la más antigua y se reintenta una vez.

- [x] **Step 1:** Escribir las pruebas con una voz de `say` en español. Miden tiempos y no el acierto del texto, porque los Mac de GitHub solo tienen el motor de dictado.

```swift
@Test func spanishIsOffered()
@Test func wordsHaveOrderedTimes()       // no vacío, ordenadas, dentro del vídeo
@Test func pausesHaveNoWords()           // dos frases separadas 2 s: nada en el segundo central
@Test func lateAudioKeepsItsTime()       // audio que empieza en 1,5 s → primera palabra después de 1,3
@Test func videoWithoutSpeechGivesNothing()
@Test func videoWithoutAudioExplainsWhy()   // .noAudio
@Test func cancellingStops()             // CancellationError en menos de 2 s
@Test func loosePunctuationJoinsTheWord()   // sobre la función que convierte AttributedString en [Word]
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan las 8.
- [x] **Step 5:** Commit: `Transcribir la voz en el propio Mac`.

### Task 5: Dibujar y exportar

**Files:** Create: `TijeraMedia/CaptionRenderer.swift`. Modify: `TijeraMedia/Exporter.swift`, `MediaError.swift`. Test: `TijeraMediaTests/CaptionRendererTests.swift`, `TijeraMediaTests/ExporterTests.swift`

**Interfaces — Consumes:** `ShownCaption`, `CaptionStyle`, `CaptionBuilder.wrap`, `SubRip`. **Produces:**
```swift
public struct CaptionImage: @unchecked Sendable { public let image: CGImage; public let frame: CGRect } // origen abajo a la izquierda, en píxeles del vídeo
public enum CaptionRenderer { public static func draw(_ text: String, style: CaptionStyle, canvas: CGSize) -> CaptionImage? }
public struct CaptionOutput: Sendable { public var captions: [ShownCaption]; public var style: CaptionStyle; public var burnsIn: Bool; public var writesFile: Bool }
// Exporter.export(..., captions: CaptionOutput? = nil, replacesCaptionFile: Bool = false, ...)
// Exporter.captionFile(for video: URL) -> URL        // mismo nombre, .srt
// MediaError: + captionFileExists, captionFileFailed   (este último: el vídeo sí se ha guardado)
```

- Letra del sistema, blanca. Con fondo: negro al 65 % con esquinas redondeadas. Sin fondo: borde negro. Tamaño: 4 %, 5,5 % o 7 % del lado corto. Margen: 6 % del alto. Ancho máximo: 90 %.
- Si no cabe en dos líneas dentro del ancho, la letra se reduce hasta que quepa.
- Grabado: `videoComposition(with:applyingCIFiltersWithHandler:)`, con cada imagen preparada una sola vez. Solo se usa si se graban subtítulos; sin ellos la exportación queda exactamente como hoy.
- El `.srt` se prepara en la carpeta temporal y se coloca después del vídeo, en UTF-8.

- [x] **Step 1:** Escribir las pruebas.

```swift
@Test(arguments: Size.allCases) func staysInsideTheFrame(_ size: Size)   // 1920×1080 y 1080×1920, texto de 84 caracteres
@Test func topAndBottomAreMirrored()
@Test func neverMoreThanTwoLinesInVertical()
@Test func burnedTextAppearsOnTime()     // corte en 4–6; texto visible en 3,05 y 4,9, no en 2,9 ni 5,05
@Test func rotatedVideoKeepsTextUpright()
@Test func hdrStaysHDR()                 // fuente HLG de 10 bits
@Test func withoutCaptionsNothingChanges()
@Test func writesTheCaptionFileNextToTheVideo()
@Test func neverReplacesACaptionFileSilently()   // .captionFileExists antes de empezar; el archivo no cambia
@Test func cancellingLeavesNoFiles()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan estas y todas las de `ExporterTests`.
- [x] **Step 5:** Commit: `Grabar los subtítulos en el vídeo o en un .srt`.

### Task 6: Estado, atajos y deshacer

**Files:** Create: `TijeraApp/EditorModel+Captions.swift`. Modify: `EditorModel.swift`, `AppCommand.swift`, `TijeraApp.swift`. Test: `TijeraAppTests/CaptionModelTests.swift`, `AppCommandTests.swift`

**Interfaces — Consumes:** tareas 1 a 5. **Produces:**
```swift
struct Edit: Equatable { var review: ReviewState; var captions: CaptionTrack? }   // History<Edit>: un solo deshacer para todo
typealias Transcribe = @Sendable (AVAsset, Locale, @escaping @Sendable (TranscriptionStep) -> Void) async throws -> [Word]
// EditorModel.init(..., transcribe: @escaping Transcribe = Transcriber.words)
enum CaptionPhase: Equatable { case idle, working(TranscriptionStep), failed(String), nothingHeard }
var captions: CaptionTrack? { get }; var captionPhase: CaptionPhase { get }; var captionLanguage: Locale
var selectedCaption: UUID?; var showsCaptions: Bool; var isTyping: Bool
var shownCaption: ShownCaption? { get }          // el de la posición actual, para la vista previa
func generateCaptions(); func cancelCaptions(); func editCaptions(_ change: (inout CaptionTrack) -> Void)
```
Comandos nuevos: `toggleCaptions` S, `splitCaption` ⌘D, `mergeCaption` ⌘J, `deleteCaption` ⇧⌘⌫.

- Elegir un subtítulo lleva el vídeo a su principio. «Dividir» usa la posición del vídeo.
- Generar es un solo paso de deshacer. Conserva el estilo. Se puede seguir revisando silencios mientras tanto.
- Al generar, `lineLength` es 42 en vídeo horizontal y 24 en vertical.
- Idioma por defecto: el del Mac si está admitido; si no, español. El trabajo recuerda el suyo.
- En la vista «Original» los subtítulos usan los tiempos sin cortes. Los guarda el mismo autoguardado.

- [x] **Step 1:** Escribir las pruebas con una transcripción simulada (`transcribe`).

```swift
@Test func generatedCaptionsFollowTheCuts()
@Test func oneUndoForCutsAndCaptions()          // cortar, corregir, ⌘Z, ⌘Z
@Test func typingUndoDoesNotTouchCuts()         // isTyping → .undo no cambia el modelo
@Test func regeneratingIsUndoable()             // recupera las correcciones
@Test func decidingWhileListeningIsKept()
@Test func failedDownloadLeavesTheRestWorking() // .failed; cortar y exportar siguen activos
@Test func silenceInsteadOfVoiceIsExplained()   // [] → .nothingHeard, captions == nil
@Test func cancellingKeepsPreviousCaptions()
@Test func closingStopsListening()
@Test func reopeningRestoresCaptions()
@Test func previewShowsTheCaptionUnderThePlayhead()  // con cortes, original y unión
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan estas, `EditorModelTests` y `AppCommandTests`, que ya exige atajos únicos y ambos idiomas.
- [x] **Step 5:** Commit: `Conectar los subtítulos con la edición y deshacer`.

### Task 7: Interfaz

**Files:** Create: `Views/CaptionsPanel.swift`. Modify: `EditorView`, `PlayerView`, `ExportSheet`, `ShortcutsPanel`, `TijeraApp`, `Localizable.strings` (es, en). Test: `TijeraAppTests/CaptionViewTests.swift`

**Interfaces — Consumes:** `EditorModel`, `CaptionRenderer.draw`, `Exporter.captionFile`.

- [x] **Step 1:** Escribir las pruebas.

```swift
@Test func overlayMatchesTheVideoArea()   // vídeo 9:16 en ventana ancha: el texto cae sobre la imagen, no en las bandas
@Test func typingInAWindowDoesNotCut()    // ventana real, campo activo, tecla «c» → ningún corte
@Test func exportingSavesTheTextBeingTyped()
```

- [x] **Step 2:** Falla.
- [x] **Step 3:** Implementar el panel del dibujo, de 320 puntos, a la derecha.
  - **Vacío:** idioma, botón «Generar subtítulos» y «Se hace en tu Mac. La primera vez, macOS descarga la voz de este idioma.», esta última frase solo si hace falta.
  - **En marcha:** «Descargando la voz… 40 %» o «Escuchando… 40 %», y Cancelar.
  - **Lista:** texto editable, inicio y fin con pasos de 0,1 s, y el subtítulo que suena resaltado. Los que tapa un corte se ven atenuados, con «Dentro de un corte».
  - **Estilo:** tamaño, posición y fondo, siempre visibles al pie.
  - **Volver a generar** con correcciones: «Se sustituirán tus correcciones. Puedes deshacerlo con ⌘Z.»
  - **Avisos:** «No he oído ninguna voz en este vídeo.»; sin conexión, «No se ha podido descargar la voz. Comprueba la conexión e inténtalo de nuevo.»
- [x] **Step 4:** Vista previa: la imagen de `CaptionRenderer` se coloca sobre `AVPlayerLayer.videoRect`, a la resolución de la pantalla.
- [x] **Step 5:** Hoja de exportar: «Subtítulos: No incluir / En la imagen / Archivo .srt / Ambos», solo si los hay; recuerda lo último elegido en el trabajo abierto, y empieza en «En la imagen». Con ellos en la imagen avisa: «Tardará más que sin subtítulos.» Si ya existe el `.srt`, pregunta antes de sustituirlo.
- [x] **Step 6:** Pasan las pruebas. VoiceOver lee cada subtítulo con su tiempo.
- [x] **Step 7:** Commit: `Añadir el panel de subtítulos`.

### Task 8: Recorrido completo, desinstalar y probar en el Mac

**Files:** Modify: `Uninstaller.swift`, `mac/scripts/screenshots.sh`, `mac.yml`, `docs/instalar.md`, `README.md`. Test: `UninstallerTests.swift`

- [x] **Step 1:** Prueba `releasesVoiceModels`: `run` llama una vez a una función `releaseModels` inyectada, solo si la desinstalación sigue adelante. Falla.
- [x] **Step 2:** Implementarla con `Transcriber.releaseModels()`. Los modelos los guarda macOS, compartidos con otras apps: la app renuncia a ellos y macOS los borra cuando decide. Explicarlo así en `docs/instalar.md`.
- [x] **Step 3:** Ampliar `screenshots.sh`, en ambos idiomas: vídeo con voz de `say`, abrir panel, generar, corregir uno, cortar un silencio, exportar «Ambos», comprobar el `.srt` y que la imagen lleva texto, y desinstalar sin restos. Revisar las capturas una a una, en claro y oscuro.
- [x] **Step 4:** Pasan todas las suites. La app sigue por debajo de 30 MB.
- [x] **Step 5:** Commit: `Comprobar los subtítulos de principio a fin`.
- [x] **Step 6:** Prueba en el Mac de Jose Manuel, con un vídeo suyo: generar en español, valorar los aciertos, corregir, cambiar un corte y exportar de las dos formas. Es la única forma de medir la calidad, porque el motor bueno de Apple no funciona en los Mac de GitHub.

## Al terminar

Revisión de código de toda la etapa y pull request. Si la transcripción de Apple no convence en la prueba, solo se cambia `Transcriber.swift`: lo demás no depende del motor. La etapa 3, las pistas de audio, tendrá su propio plan.
