# Tijera para Mac, etapa 1: silencios. Plan de construcción

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Una app de Mac que abre un vídeo, enseña sus silencios, corta solo los aprobados, exporta el resultado y se desinstala sin dejar archivos.

**Architecture:** `TijeraCore` contiene la lógica pura (detección, decisiones, cortes, guardado). `TijeraMedia` la conecta con AVFoundation y el conversor. `TijeraApp` es la interfaz. La vista previa y la exportación usan la misma composición, así que lo que se oye es lo que se exporta.

**Tech Stack:** Swift 6, SwiftUI y AppKit, AVFoundation, Swift Testing, Swift Package Manager, GitHub Actions (`macos-26`). FFmpeg solo como conversor descargable.

**Spec:** `docs/superpowers/specs/2026-12-24-editor-video-design.md`

**Fuera de este plan:** subtítulos (etapa 2), pistas y regrabación (etapa 3) y web (etapa 4). La tarea 1 prueba por adelantado lo más incierto de la etapa 3.

## Global Constraints

- macOS 26 o posterior, solo chip de Apple. Sin sandbox. Firma ad hoc.
- Identificador: `io.github.yoseeep.tijera`. Nombre visible: `Tijera`.
- La app no lleva dependencias externas. El conversor FFmpeg se descarga solo cuando hace falta.
- App de menos de 30 MB sin contar el conversor. Objetivo de análisis: 30 minutos de vídeo en menos de un minuto.
- Nada se corta sin aprobación. Nunca se modifica ni se sobrescribe el original.
- Datos solo en `~/Library/Application Support/io.github.yoseeep.tijera/`. Nada junto a los vídeos.
- Ningún vídeo ni dato de uso sale del Mac.
- Silencio: 0,5 s como mínimo y 0,2 s de margen por defecto. Error máximo de detección: 50 ms.
- Los tiempos son segundos del vídeo original (`Double`), nunca números de fotograma.
- Todo texto visible está en español e inglés. La interfaz funciona en claro y oscuro.
- Cada acción tiene botón, y su atajo se ve en pantalla.

## Review Focus

1. **El vídeo original desaparece mientras se edita** (se mueve, o se desconecta el disco): mensaje claro, opción de localizarlo y trabajo intacto. Prueba en la tarea 9.
2. **Falla la escritura al exportar** (sin espacio o sin permiso): mensaje claro y ningún archivo a medias. Prueba en la tarea 6.
3. **Se marca todo el vídeo para cortar:** no se exporta un archivo vacío; se explica que no queda nada. Pruebas en las tareas 4 y 6.
4. **Vídeo vertical de móvil con giro guardado aparte:** se ve y se exporta con la orientación correcta. Prueba en la tarea 6.
5. **El audio empieza más tarde o acaba antes que la imagen:** silencios y cortes siguen cuadrando con la imagen. Prueba en la tarea 5.

## Archivos

```
.github/workflows/mac.yml            pruebas en cada subida, app y .dmg como descarga
.github/workflows/converter.yml      compila el conversor FFmpeg
spikes/voice-isolation/              prueba desechable (tarea 1)
shared/fixtures/silences.json        casos comunes para Mac y web
mac/Package.swift
mac/Sources/TijeraCore/              TimeRange, LevelEnvelope, SilenceDetector,
                                     ReviewState, History, CutMap, Project, ProjectStore
mac/Sources/TijeraMedia/             AudioAnalyzer, CompositionBuilder, Exporter,
                                     Converter, MediaOpener
mac/Sources/TijeraApp/               TijeraApp, EditorModel, AppCommand, Uninstaller,
                                     Views/, Resources/{es,en}.lproj/Localizable.strings
mac/Tests/{TijeraCoreTests,TijeraMediaTests,TijeraAppTests}/
mac/scripts/bundle.sh, dmg.sh
```

## Cómo se ejecutan las pruebas

`swift test --package-path mac --filter <Suite>`. En un Mac con Swift se ejecuta tal cual. En el entorno de Claude, que no tiene macOS, se sube el commit y se mira el resultado de `mac.yml` con `gh api repos/Yoseeep/Video-Editor/actions/runs?branch=<rama>`. «Falla» y «pasa» se refieren a ese resultado.

---

### Task 1: Prueba desechable del aislador de voz

**Files:** Create: `spikes/voice-isolation/main.swift`, `spikes/voice-isolation/RESULT.md`, `.github/workflows/spike.yml` (se borra al terminar)

No es código de producto y no lleva pruebas automáticas. No bloquea las demás tareas.

- [ ] **Step 1:** Generar con `say` una frase en español con pausas de 1 s y mezclarla con dos fondos: ruido constante y murmullos (otras voces `say` a -15 dB).
- [ ] **Step 2:** Pasarla por `kAudioUnitSubType_AUSoundIsolation` con `AVAudioEngine` en modo offline. Guardar `voz.wav` y `fondo.wav`, donde fondo = original - voz, compensando el retardo del efecto.
- [ ] **Step 3:** Medir la bajada del fondo en las pausas, el retardo y si voz + fondo reconstruye el original.
- [ ] **Step 4:** Reproducir ambas pistas en una `AVMutableComposition` y cambiar el volumen de una con `AVAudioMix` durante la reproducción. Comprobar que el cambio se aplica sin reiniciar.
- [ ] **Step 5:** Escribir `RESULT.md` con las medidas. **Sirve** si el fondo baja al menos 15 dB en las pausas con ambos fondos, voz + fondo reconstruye el original y el volumen cambia en vivo. Si el ejecutor de GitHub no puede cargar el efecto, repetir en el Mac de Jose Manuel.
- [ ] **Step 6:** Entregar los WAV a Jose Manuel para que los escuche. Si no sirve, actualizar en el diseño el candidato de la etapa 3. Commit: `Probar el aislador de voz de macOS`.

### Task 2: Proyecto que compila y detección de silencios

**Files:** Create: `mac/Package.swift`, `.github/workflows/mac.yml`, `shared/fixtures/silences.json`, `TijeraCore/{TimeRange,LevelEnvelope,SilenceDetector}.swift`. Test: `TijeraCoreTests/SilenceDetectorTests.swift`

**Interfaces — Produces:**
```swift
public struct TimeRange: Codable, Hashable, Sendable { public var start, end: Double; public var duration: Double { get }
  public func overlaps(_ other: TimeRange) -> Bool }
public struct LevelEnvelope: Sendable { public let windowDuration: Double; public let levels: [Float] } // dBFS, mínimo -120
public struct SilenceSettings: Codable, Equatable, Sendable {
  public var thresholdDB: Float; public var minimumDuration = 0.5; public var margin = 0.2 }
public enum SilenceDetector {
  public static func suggestedThreshold(for: LevelEnvelope) -> Float
  public static func detect(in: LevelEnvelope, settings: SilenceSettings) -> [TimeRange] }
```

- [ ] **Step 1:** Crear el paquete (herramientas 6.2, `.macOS(.v26)`, los tres módulos y sus pruebas) y `mac.yml`, que ejecuta `swift test --package-path mac` en `macos-26` al subir cambios en `mac/`, `shared/` o el propio flujo.
- [ ] **Step 2:** Escribir las pruebas. Ventanas de 0,01 s; «voz» = -20 dB.

```swift
@Test func findsPauseAndLeavesMargin()       // voz 0–2, -70 dB 2–3, voz 3–5, umbral -45 → [2.2, 2.8] ±0.05
@Test func ignoresPauseShorterThanMinimum()  // pausa de 0.4 s → []
@Test func noMarginAtFileEdges()             // silencio 0–1 y 4–5 → [0, 0.8] y [4.2, 5]
@Test func absoluteSilenceIgnoresThreshold() // -120 dB 2–3, umbral -119 → un silencio
@Test func suggestionSeparatesNoiseFromVoice() // fondo -50, voz -20 → umbral > -50 y < -20, y detecta la pausa
@Test func steadySoundHasNoSilences()        // todo a -30 ±1 dB, umbral sugerido → []
@Test func emptyEnvelopeHasNoSilences()
@Test func matchesSharedFixtures()           // recorre shared/fixtures/silences.json
```

- [ ] **Step 3:** Ejecutar `SilenceDetectorTests`. Falla porque los tipos no existen.
- [ ] **Step 4:** Implementar. Una ventana es silenciosa si está por debajo del umbral o a -90 dB o menos. La duración mínima se comprueba antes de aplicar el margen, y el margen solo se aplica en los lados que tocan sonido. Umbral sugerido, con percentiles de las ventanas por encima de -90 dB:

```swift
let floor = p10, voice = p90
return voice - floor < 10 ? floor - 6 : min(max(floor + 0.35 * (voice - floor), -60), -20)
```

- [ ] **Step 5:** Ejecutar `SilenceDetectorTests`. Pasan las 8.
- [ ] **Step 6:** Commit: `Detectar silencios`.

### Task 3: Decisiones del usuario

**Files:** Create: `TijeraCore/{ReviewState,History}.swift`. Test: `TijeraCoreTests/ReviewStateTests.swift`

**Interfaces — Consumes:** `TimeRange`. **Produces:**
```swift
public enum Decision: String, Codable, Sendable { case pending, cut, keep }
public struct Segment: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID; public var range: TimeRange; public var decision: Decision
  public var isManual: Bool; public var isAdjusted: Bool }
public struct ReviewState: Codable, Equatable, Sendable {
  public let duration: Double; public private(set) var segments: [Segment] // ordenados y sin solaparse
  public init(duration: Double)
  public var cuts: [TimeRange] { get }; public var pendingCount: Int { get }
  public mutating func replaceDetected(_ ranges: [TimeRange])
  public mutating func decide(_ id: UUID, _ decision: Decision)
  public mutating func cutAllPending()
  public mutating func addManualCut(_ range: TimeRange)
  public mutating func setRange(_ id: UUID, _ range: TimeRange)
  public mutating func remove(_ id: UUID) }
public struct History<State: Equatable> { public private(set) var current: State
  public init(_ state: State); public var canUndo, canRedo: Bool { get }
  public mutating func apply(_ change: (inout State) -> Void); public mutating func undo(); public mutating func redo() }
```

- [ ] **Step 1:** Escribir las pruebas.

```swift
@Test func detectedStartsPending()            // replaceDetected → pendingCount == n, cuts vacío
@Test func onlyApprovedAreCut()               // uno cut, uno keep, uno pending → cuts.count == 1
@Test func redetectKeepsDecisionsAndEdits()   // cut, keep y ajustado conservan id y rango; el resto se sustituye
@Test func redetectSkipsOverlapWithDecided()  // detectado que pisa un decidido → no se añade
@Test func manualCutIsApprovedAndAbsorbs()    // manual 2–4 sobre pendiente 3–5 → un solo corte 2–5
@Test func manualCutTrimsKeptSegment()        // manual 2–4 sobre keep 3–5 → corte 2–4 y keep 4–5
@Test func edgesStayInsideVideoAndNeighbours()// setRange se limita a 0...duration y a los tramos vecinos
@Test func cutAllLeavesKeptAlone()
@Test func undoRedoRestoresExactState()       // y un cambio nuevo vacía redo
@Test func noOpDoesNotCreateHistory()
```

- [ ] **Step 2:** Ejecutar `ReviewStateTests`. Falla. **Step 3:** Implementar. **Step 4:** Pasan las 10.
- [ ] **Step 5:** Commit: `Guardar las decisiones sobre cada silencio`.

### Task 4: Mapa de cortes y guardado

**Files:** Create: `TijeraCore/{CutMap,Project,ProjectStore}.swift`. Test: `TijeraCoreTests/{CutMapTests,ProjectStoreTests}.swift`

**Interfaces — Consumes:** `TimeRange`, `ReviewState`, `SilenceSettings`. **Produces:**
```swift
public struct CutMap: Equatable, Sendable { public init(duration: Double, cuts: [TimeRange])
  public let kept: [TimeRange]; public var outputDuration: Double { get }
  public func toOutput(_ source: Double) -> Double  // dentro de un corte → punto de unión
  public func toSource(_ output: Double) -> Double }
public struct Project: Codable, Identifiable, Sendable { public let id: UUID; public var sourcePath: String
  public var bookmark: Data; public var convertedFile: String?; public var settings: SilenceSettings
  public var review: ReviewState; public var updatedAt: Date }  // version = 1
public final class ProjectStore: Sendable { public init(root: URL)
  public func save(_: Project) throws; public func load(_ id: UUID) throws -> Project
  public func list() -> [(project: Project, bytes: Int)]  // más reciente primero
  public func find(sourcePath: String) -> Project?; public func delete(_ id: UUID) throws
  public func folder(for id: UUID) -> URL }
```

- [ ] **Step 1:** Escribir las pruebas.

```swift
@Test func mapsTimesAcrossCuts()        // 10 s, cortes 2–3 y 5–7 → salida 7; toOutput(8)==5; toOutput(6)==4; toSource(5)==8
@Test func mergesTouchingCuts()
@Test func everythingCutLeavesNothing() // kept vacío, outputDuration 0
@Test func noCutsIsIdentity()
@Test func roundTripsProject()
@Test func deleteRemovesWholeFolder()
@Test func corruptProjectIsSkippedInList() // los demás se siguen viendo y el dañado no se borra
@Test func findsWorkForSameVideo()
```

- [ ] **Step 2:** Ejecutar ambas suites. Falla. **Step 3:** Implementar: una carpeta por trabajo con `project.json`, escrito de forma atómica. **Step 4:** Pasan las 8.
- [ ] **Step 5:** Commit: `Calcular el resultado de los cortes y guardar el trabajo`.

### Task 5: Leer el audio de un vídeo real

**Files:** Create: `TijeraMedia/AudioAnalyzer.swift`, `TijeraMediaTests/FixtureMaker.swift`. Test: `TijeraMediaTests/AudioAnalyzerTests.swift`

**Interfaces — Consumes:** `LevelEnvelope`. **Produces:**
```swift
public enum MediaError: Error, Equatable { case unreadable(String), noVideo, sourceMissing, nothingLeft,
  wouldOverwriteSource, cannotWrite, conversionFailed(String), downloadFailed }
public enum AudioAnalyzer { public static func envelope(of: AVAsset, window: Double = 0.01,
  progress: @Sendable (Double) -> Void) async throws -> LevelEnvelope? } // nil = sin audio
// Solo pruebas: genera vídeos con AVAssetWriter
struct FixtureMaker { static func video(duration: Double, silences: [TimeRange], size: CGSize = .init(width: 160, height: 90),
  fps: Int = 10, audioOffset: Double = 0, audioTracks: Int = 1, transform: CGAffineTransform = .identity,
  codec: AVVideoCodecType = .h264, beepAndFlashEvery: Double? = nil) async throws -> URL }
```

- [ ] **Step 1:** Escribir las pruebas.

```swift
@Test func detectsKnownSilencesInRealFile()  // silencios 2–3 y 6–8, margen 0 → error ≤ 0.05
@Test func mixesAllAudioTracks()             // tono solo en la pista 2 durante 2–3 → no es silencio
@Test func noAudioReturnsNil()
@Test func lateAudioStaysAligned()           // audioOffset 1 → 0–1 es silencio y el resto no se desplaza
@Test func cancelsPromptly()                 // cancelar la Task → CancellationError en < 1 s
@Test func thirtyMinutesUnderAMinute()       // mide e imprime el tiempo; límite 60 s
```

- [ ] **Step 2:** Ejecutar `AudioAnalyzerTests`. Falla. **Step 3:** Implementar con `AVAssetReaderAudioMixOutput` a mono Float32 de 48 kHz, por bloques y sin cargar el archivo entero. Los huecos sin muestras valen -120 dB. **Step 4:** Pasan las 6.
- [ ] **Step 5:** Commit: `Analizar el audio de los vídeos`.

### Task 6: Vista previa y exportación

**Files:** Create: `TijeraMedia/{CompositionBuilder,Exporter}.swift`. Test: `TijeraMediaTests/ExporterTests.swift`

**Interfaces — Consumes:** `CutMap`, `MediaError`, `FixtureMaker`. **Produces:**
```swift
public struct EditedMedia { public let composition: AVMutableComposition; public let audioMix: AVAudioMix }
public enum CompositionBuilder { public static func build(from: AVAsset, map: CutMap) async throws -> EditedMedia }
public enum Exporter { public static func export(_ asset: AVAsset, source: URL, map: CutMap, to: URL,
  progress: @Sendable (Double) -> Void) async throws }
```

- [ ] **Step 1:** Escribir las pruebas.

```swift
@Test func noCutsKeepsDuration()          // ±0.1 s
@Test func removesOnlyRequestedRanges()   // 10 s, cortes 2–3 y 5–7 → 7 s ±0.1
@Test func staysInSyncAfterManyCuts()     // 30 min, 100 cortes, pitido y destello → desfase final ≤ 0.1 s (un fotograma a 10 fps)
@Test func keepsPortraitOrientation()     // giro de 90° → preferredTransform y tamaño visible iguales
@Test func keepsResolutionAndFrameRate()
@Test func hevcStaysHevcAndH264StaysH264()
@Test func fadesEveryJoin()               // audioMix baja y sube 5 ms en cada unión
@Test func refusesToOverwriteSource()     // también a través de un enlace simbólico → .wouldOverwriteSource
@Test func nothingLeftThrows()            // .nothingLeft
@Test func failedWriteLeavesNoFile()      // carpeta sin permiso → .cannotWrite, sin archivos nuevos
@Test func cancelLeavesNoFile()
@Test func sourceBytesUnchanged()         // SHA-256 igual antes y después
```

- [ ] **Step 2:** Ejecutar `ExporterTests`. Falla.
- [ ] **Step 3:** Implementar. `AVAssetExportSession` con `AVAssetExportPresetHEVCHighestQuality` si el original es HEVC o HDR y `AVAssetExportPresetHighestQuality` en los demás casos, siempre `.mp4`. Exportar a un temporal en el volumen de destino y moverlo solo al acabar bien.
- [ ] **Step 4:** Pasan las 12. **Step 5:** Commit: `Exportar el vídeo cortado`.

### Task 7: Más formatos

**Files:** Create: `.github/workflows/converter.yml`, `TijeraMedia/{Converter,MediaOpener}.swift`. Test: `TijeraMediaTests/ConverterTests.swift`

**Interfaces — Consumes:** `MediaError`. **Produces:**
```swift
public struct Converter: Sendable { public init(binary: URL)
  public static func install(into: URL, progress: @Sendable (Double) -> Void) async throws -> Converter
  public static let downloadBytes: Int
  public func convert(_ source: URL, into folder: URL, progress: @Sendable (Double) -> Void) async throws -> URL }
public enum OpenResult { case ready(URL), needsConversion }
public enum MediaOpener { public static func inspect(_ url: URL) async throws -> OpenResult }
```

- [ ] **Step 1:** `converter.yml`, de ejecución manual: compila FFmpeg para arm64 con licencia LGPL (sin `--enable-gpl` ni `--enable-nonfree`), con `libdav1d` y VideoToolbox. Lo publica como descarga `converter-1` con el código fuente usado y la licencia. Fijar en `Converter.swift` la URL, el tamaño y el SHA-256.
- [ ] **Step 2:** Escribir las pruebas. Los archivos se generan con el propio conversor.

```swift
@Test func opensMp4MovM4vDirectly()        // .ready
@Test(arguments: ["mkv", "webm", "avi", "wmv", "flv", "ts"]) func convertsAndKeepsDuration(_ ext: String) // ±0.1 s, con audio
@Test func remuxesH264WithoutReencoding()  // MKV con H.264 → mismos paquetes de vídeo
@Test func rejectsTamperedDownload()       // SHA distinto → .downloadFailed y sin binario
@Test func garbageFileGivesReadableError() // .conversionFailed, sin archivo a medias
@Test func cancelStopsProcess()
```

- [ ] **Step 3:** Ejecutar `ConverterTests`. Falla.
- [ ] **Step 4:** Implementar con `Process` y una lista de argumentos, nunca un texto para el shell. Primero copiar H.264, HEVC o AAC a `.mov`; si no se puede, recodificar con `hevc_videotoolbox` y AAC. Descargar por HTTPS y comprobar el SHA-256 antes de dar permiso de ejecución.
- [ ] **Step 5:** Pasan todas. **Step 6:** Commit: `Abrir MKV, WebM, AVI y otros formatos`.

### Task 8: Modelo del editor y atajos

**Files:** Create: `TijeraApp/{EditorModel,AppCommand}.swift`. Test: `TijeraAppTests/{EditorModelTests,AppCommandTests}.swift`

**Interfaces — Consumes:** todo lo anterior. **Produces:**
```swift
enum AppCommand: CaseIterable { case playPause, previous, next, cut, keep, cutAll, markRange, previewJoin,
  toggleOriginal, undo, redo, export, showShortcuts
  var title: LocalizedStringResource { get }; var keyLabel: String { get }; var shortcut: KeyboardShortcut { get } }
@MainActor @Observable final class EditorModel {
  enum Phase: Equatable { case empty, needsConverter(bytes: Int), converting(Double), analyzing(Double), ready, sourceMissing, failed(String) }
  init(store: ProjectStore); private(set) var phase: Phase; private(set) var review: ReviewState
  private(set) var envelope: LevelEnvelope?; var selection: UUID?; var markedRange: TimeRange?
  var showsOriginal: Bool; var settings: SilenceSettings; let player: AVPlayer
  var outputDuration: Double { get }
  func open(_ url: URL) async; func installConverterAndContinue() async; func relocate(to: URL) async
  func perform(_ command: AppCommand); func isEnabled(_ command: AppCommand) -> Bool
  func export(to: URL, progress: @Sendable (Double) -> Void) async throws }
```

Atajos: Espacio reproducir · ↑ y ↓ silencio · C cortar · D dejar · Mayús+C cortar todos · M cortar el tramo marcado · E escuchar unión · O ver original · Cmd+Z y Mayús+Cmd+Z · Cmd+E exportar · ? atajos.

- [ ] **Step 1:** Escribir las pruebas.

```swift
@Test func openFindsSilencesAllPending()
@Test func reopeningSameVideoRestoresDecisions()
@Test func thresholdChangeKeepsDecisions()
@Test func previewSkipsOnlyApprovedCuts()     // duración del playerItem == outputDuration; con showsOriginal == original
@Test func previewJoinPlaysAroundPending()    // 1.5 s antes y después, saltándose el silencio sin aprobarlo
@Test func decidingSelectsNextPending()
@Test func missingSourceKeepsWork()           // borrar el archivo → .sourceMissing; relocate recupera las decisiones
@Test func noAudioStillAllowsManualCut()
@Test func exportDisabledWhenNothingLeft()
@Test func shortcutsAreUnique()
@Test func everyCommandHasBothLanguages()
```

- [ ] **Step 2:** Ejecutar ambas suites. Falla. **Step 3:** Implementar. Guardar 0,5 s después del último cambio y al cerrar. Al rehacer la composición, conservar la posición con `CutMap`. **Step 4:** Pasan las 11.
- [ ] **Step 5:** Commit: `Conectar la edición, la vista previa y los atajos`.

### Task 9: Interfaz

**Files:** Create: `TijeraApp/TijeraApp.swift`, `TijeraApp/Views/{EditorView,PlayerView,TimelineView,SegmentBar,ShortcutsPanel,WelcomeView,ExportSheet,AdvancedSettings}.swift`, `Resources/{es,en}.lproj/Localizable.strings`, `mac/scripts/bundle.sh`. Test: `TijeraAppTests/TimelineGeometryTests.swift`

**Interfaces — Consumes:** `EditorModel`, `AppCommand`. **Produces:** `bundle.sh <salida>` crea `Tijera.app` firmada ad hoc; `struct TimelineGeometry { init(duration: Double, width: Double, zoom: Double, offset: Double); func x(for: Double) -> Double; func time(at: Double) -> Double }`

- [ ] **Step 1:** Escribir las pruebas `timeAndPositionRoundTrip`, `zoomKeepsTimeUnderCursor` y `clampsOutsideVideo`. Ejecutar. Falla.
- [ ] **Step 2:** Implementar la ventana como en el dibujo del diseño, sin las pistas Voz y Fondo, que llegan en la etapa 3. Una ventana por vídeo.
  - **Inicio:** zona para soltar un vídeo, botón Abrir y recientes con nombre, fecha, tamaño y Borrar.
  - **Línea de tiempo:** `NSView` con forma de onda, tramos con color **y** texto (cortar, dejar, `?`), bordes arrastrables, selección arrastrando y zoom con pellizco.
  - **Barra:** tiempos del silencio, botones con su atajo, sensibilidad, «Dura 4:10, quedará en 3:32» y Exportar.
  - **Avisos:** sin silencios, «No he encontrado silencios. Prueba a subir la sensibilidad.»; sin audio, «Este vídeo no tiene sonido. Puedes cortar tramos a mano.»; conversor, tamaño de la descarga antes de aceptar.
  - **Exportar:** si hay pendientes, «Quedan N silencios sin revisar. Se conservarán.»; progreso, Cancelar y «Mostrar en Finder».
  - **VoiceOver:** cada tramo anuncia posición, duración y decisión.
- [ ] **Step 3:** `bundle.sh`: `swift build -c release --arch arm64`, `Info.plist` (identificador, macOS 26 mínimo, tipos de vídeo que abre), recursos y `codesign --sign -`. Falla si la app pasa de 30 MB.
- [ ] **Step 4:** En `mac.yml`, abrir la app con un vídeo de prueba y guardar capturas en claro y oscuro, español e inglés. Revisarlas una a una: nada cortado ni solapado.
- [ ] **Step 5:** Pasan todas las pruebas. **Step 6:** Commit: `Añadir la interfaz del editor`.

### Task 10: Desinstalar, empaquetar y probar en el Mac

**Files:** Create: `TijeraApp/Uninstaller.swift`, `mac/scripts/dmg.sh`, `docs/instalar.md`. Modify: `TijeraApp/TijeraApp.swift` (menú), `mac.yml`, `README.md`. Test: `TijeraAppTests/UninstallerTests.swift`

**Interfaces — Produces:**
```swift
struct Uninstaller { init(home: URL, bundleID: String, app: URL)
  var paths: [URL] { get }; func removeData() throws; func scheduleFinalCleanup(afterExitOf pid: Int32) throws }
```

- [ ] **Step 1:** Escribir las pruebas con una carpeta de usuario temporal.

```swift
@Test func removesEveryKnownPath()   // y nada más: un archivo vecino con nombre parecido sobrevive
@Test func missingPathsAreFine()
@Test func neverTouchesExports()     // un vídeo en Movies sobrevive
@Test func cleansFilesRewrittenOnExit() // recrear el .plist, terminar el proceso → desaparece
```

- [ ] **Step 2:** Ejecutar `UninstallerTests`. Falla.
- [ ] **Step 3:** Implementar. Rutas, todas dentro de `~/Library`: `Application Support/<id>`, `Caches/<id>`, `HTTPStorages/<id>`, `Preferences/<id>.plist` y `Saved Application State/<id>.savedState`. El menú «Desinstalar Tijera…» confirma con «Se borrarán tus trabajos guardados. Tus vídeos no se tocan.», borra, manda la app a la Papelera y se cierra. La limpieza final espera a que termine el proceso y borra solo esas rutas exactas.
- [ ] **Step 4:** Pasan las 4.
- [ ] **Step 5:** `dmg.sh` crea `Tijera.dmg` con la app y un acceso a Aplicaciones; `mac.yml` lo deja como descarga. `docs/instalar.md` explica cómo abrirla la primera vez y cómo quitarla.
- [ ] **Step 6:** Commit: `Desinstalar por completo y crear el instalador`.
- [ ] **Step 7:** Prueba en el Mac de Jose Manuel, con un vídeo suyo: instalar y abrir, revisar, exportar, comprobar el sonido de las uniones, abrir un MKV y desinstalar. Después, `find ~/Library -iname '*yoseeep.tijera*'` no devuelve nada.

## Al terminar

Se abre un pull request con la etapa completa. La etapa 2, los subtítulos, tendrá su propio plan.
