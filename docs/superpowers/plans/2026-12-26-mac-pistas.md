# Tijera para Mac, etapa 3: pistas de sonido. Plan de construcción

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Separar la voz del ruido de fondo, editar cada pista de sonido por su cuenta viendo el vídeo, y regrabar una palabra o una frase.

**Architecture:** El vídeo original no se toca. Las ediciones de sonido son datos (volumen, silencio, tramos borrados, tomas) en tiempos del vídeo original, y `CompositionBuilder` los aplica junto con los cortes, igual para la vista previa que para exportar. La voz, el fondo y las tomas son archivos `.m4a` en la carpeta del trabajo.

**Tech Stack:** Lo de las etapas 1 y 2 más `AVAudioEngine` y el aislador de voz de macOS (`AUSoundIsolation`). Ninguna dependencia ni descarga nueva.

**Spec:** `docs/superpowers/specs/2026-12-24-editor-video-design.md`, apartados «Pistas de sonido», «Corregir una palabra» y «Separación de voz y fondo». Pruebas previas: `spikes/voice-isolation/RESULT.md` y `spikes/audio-tracks/RESULT.md`.

**Fuera de este plan:** separar a varias personas entre sí, imitar la voz con IA, igualar el volumen de toda la voz, añadir música o archivos de sonido, efectos.

## Cómo se usará

```
│ ▶  0:01 / 3:32   Original | Con cortes          [Separar voz y fondo V] │
├──────────────┬──────────────────────────────────────────────────────────┤
│ ▸ Voz        │ ▂▅▇▅▂______▂▅▇[regrabado]▅▂______▂▅▇▅▂                    │
│  A  X  ──●── │                                                          │
│ Fondo        │ ▁▁▂▁▁▁▂▁▁▁▁▁░░borrado░░▁▁▂▁▁▁▁▁▂▁▁▁▁                     │
│  A  X  ●──── │                                                          │
├──────────────┴──────────────────────────────────────────────────────────┤
│ Tramo marcado en Voz:  Borrar en esta pista ⌫   Regrabar R   Cortar C   │
```

- Un vídeo normal se ve como hasta ahora, con una sola onda. Las pistas aparecen al pulsar «Separar voz y fondo», o al abrir un archivo que ya trae varias.
- **A** escucha solo esa pista, **X** la silencia, **T** pasa a la otra. Se marca un tramo arrastrando sobre su onda, como ahora.
- **Borrar en esta pista** calla ese tramo solo ahí, y el vídeo dura lo mismo. **Cortar** quita imagen y sonido, como siempre.
- **Regrabar:** cuenta atrás de 3 segundos, el vídeo corre sin sonido y se graba el micrófono. Después: Aceptar, Repetir o Descartar.
- Todo se deshace con ⌘Z. «Volver al sonido original» quita la separación.

## Global Constraints

- Siguen vigentes todas las de las etapas 1 y 2: macOS 26, chip de Apple, sin sandbox, sin dependencias, textos en español e inglés, claro y oscuro, cada acción con botón y su atajo en pantalla, app por debajo de 30 MB, datos solo en su carpeta.
- Ni el sonido del vídeo ni las tomas salen del Mac.
- Los tiempos guardados son segundos del vídeo original (`Double`).
- La voz original nunca se pierde: regrabar y borrar se aplican al reproducir y al exportar.
- Voz y fondo ocupan unos 150 MB por hora de vídeo; se avisa antes de separar y se borran con el trabajo.
- Con la separación hecha pero sin tocar nada, suena y se exporta el sonido original, no la suma de los dos archivos.
- Los trabajos guardados con versiones anteriores se abren igual.
- «Escuchar solo» es para la vista previa: no se guarda ni afecta a la exportación. «Silenciar» y el volumen sí.
- El micrófono solo se pide al pulsar «Regrabar», y solo está abierto mientras se graba.

## Review Focus

1. **Se deniega el permiso del micrófono**, o no hay ninguno conectado: mensaje claro con acceso a Ajustes, y lo demás sigue funcionando. Prueba en la tarea 6.
2. **La toma dura más que el tramo elegido:** nunca tapa lo siguiente sin avisar. Pruebas en las tareas 2 y 6.
3. **Se corta un trozo de vídeo dentro de una toma o de un tramo borrado:** imagen y sonido siguen juntos. Prueba en la tarea 3.
4. **Se cierra la app separando o grabando**, o se llena el disco: no queda un trabajo roto ni archivos sueltos. Pruebas en las tareas 1 y 4.
5. **Auriculares Bluetooth o micrófono de 16 o 44,1 kHz:** la toma suena a su velocidad y en su sitio. Prueba en la tarea 5.

## Archivos

```
mac/Sources/TijeraCore/    AudioEdit.swift;  Project*, ProjectStore*, CaptionTrack*
mac/Sources/TijeraMedia/   VoiceSeparator.swift, TakeRecorder.swift;
                           AudioAnalyzer*, CompositionBuilder*, Exporter*, MediaError*
mac/Sources/TijeraApp/     EditorModel+Audio.swift, Views/TrackHeaders.swift, Views/TakeSheet.swift;
                           EditorModel*, AppCommand*, TijeraApp*, Uninstaller*, EditorView*,
                           TimelineView*, SegmentBar*, Localizable.strings*
mac/scripts/bundle.sh*, mac/scripts/screenshots.sh*, mac/Tijera.entitlements, .github/workflows/mac.yml*, docs/instalar.md*
```

`*` = se modifica. Las suites nuevas se añaden a la matriz de `mac.yml`.

## Cómo se ejecutan las pruebas

Como en las etapas anteriores: `swift test --package-path mac --filter <Suite>`; las de `TijeraCore` también en Linux. Sin macOS a mano, «falla» y «pasa» se leen en `mac.yml`. Los commits que deben fallar llevan `[rojo]`.

---

### Task 1: Separar la voz

**Files:** Create: `TijeraMedia/VoiceSeparator.swift`. Modify: `AudioAnalyzer.swift`, `MediaError.swift`. Test: `TijeraMediaTests/VoiceSeparatorTests.swift`, `AudioAnalyzerTests.swift`

**Interfaces — Produces:**
```swift
public enum VoiceSeparator {
  public struct Result: Sendable { public let voice, background: URL }
  public static func estimatedBytes(duration: Double) -> Int      // 192 kb/s por archivo
  /// Escribe voz-<pista>.m4a y fondo-<pista>.m4a en `folder`; si ya existen, los sustituye al terminar.
  public static func separate(_ asset: AVAsset, trackID: CMPersistentTrackID, into folder: URL,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> Result }
// AudioAnalyzer: public static func envelope(of asset: AVAsset, trackID: CMPersistentTrackID?, window:progress:) — nil = mezcla, como hoy
// MediaError: case separationFailed(String), diskFull
```

Lee por trozos con `AVAssetReader`, pasa por `AUSoundIsolation` (voz de alta calidad, mezcla 100 %) en modo offline y resta para obtener el fondo. El retardo se lee de la unidad en cada uso. Mono sigue mono; dos o más canales salen en estéreo. Si la pista de sonido empieza más tarde que el vídeo, el archivo empieza con ese silencio. Se escribe con nombre provisional y se renombra al final. Usa su propia cola, como `AudioAnalyzer`.

- [x] **Step 1:** Escribir las pruebas, con voz de `say` y ruido 12 dB por debajo.

```swift
@Test(arguments: [1, 2]) func removesNoiseFromPauses(channels: Int)  // al menos 15 dB menos en las pausas
@Test func voiceStaysInPlace()            // desfase 0 muestras al principio y al final
@Test func voicePlusBackgroundIsTheOriginal()   // diferencia al menos 20 dB por debajo
@Test func trackStartingLateKeepsItsPlace()     // sonido desde 1 s: la voz también
@Test func cancellingLeavesNoFiles()
@Test func fullDiskIsExplained()          // carpeta en una imagen de disco de 1 MB → .diskFull, sin restos
@Test func measuresOneTrackAlone()        // AudioAnalyzer con dos pistas
```

- [x] **Step 2:** Ejecutar `VoiceSeparatorTests`. Falla: no existe. **Step 3:** Implementar. **Step 4:** Pasan.
- [x] **Step 5:** Commit: `Separar la voz del fondo`.

### Task 2: Las ediciones de sonido como datos

**Files:** Create: `TijeraCore/AudioEdit.swift`. Modify: `Project.swift`, `ProjectStore.swift`. Test: `TijeraCoreTests/AudioEditTests.swift`, `ProjectStoreTests.swift`

**Interfaces — Consumes:** `TimeRange`. **Produces:**
```swift
public enum TrackSource: Codable, Hashable, Sendable { case original(Int32), voice(Int32), background(Int32) }
public struct Take: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID; public let file: String; public let length: Double
  public var range: TimeRange         // lo que sustituye en la pista
  public var gain: Double }           // para igualarla a la voz
public struct AudioTrack: Codable, Identifiable, Equatable, Sendable {
  public var id: TrackSource { get }
  public var volume: Double           // 0...2, por defecto 1
  public var isMuted, isRemoved: Bool
  public private(set) var erased: [TimeRange]   // ordenados y unidos
  public private(set) var takes: [Take] }       // ordenadas y sin solaparse
public struct AudioEdit: Codable, Equatable, Sendable {
  public private(set) var tracks: [AudioTrack]
  public init(originals: [Int32])
  public var files: Set<String> { get }          // las que hay que conservar
  public mutating func split(_ id: Int32)        // original → voz y fondo
  public mutating func join(_ id: Int32)         // volver al sonido original
  public mutating func update(_ id: TrackSource, _ change: (inout AudioTrack) -> Void)
  /// Lo que suena. Una separación sin tocar se resuelve como la pista original.
  public func audible(solo: TrackSource?) -> [AudioTrack] }
extension AudioTrack {
  public mutating func erase(_ range: TimeRange); public mutating func restore(_ range: TimeRange)
  public mutating func add(_ take: Take); public mutating func removeTake(_ id: UUID)
  /// Tramos con su volumen, en tiempo original; la toma ya descontada.
  public func levels(duration: Double) -> [(range: TimeRange, volume: Double)] }
public enum TakeFit: Equatable, Sendable { case fits, longer(by: Double) }
public func fit(length: Double, in range: TimeRange) -> TakeFit   // tolerancia 0,05 s
// Project: public var audio: AudioEdit?   (opcional, version sigue en 1)
// ProjectStore.sweep(): borra también voz-*, fondo-* y toma-* que el trabajo no nombre
```

- [x] **Step 1:** Escribir las pruebas.

```swift
@Test func erasingMergesNeighbours();  @Test func restoringPartOfAnErasedStretch()
@Test func untouchedSplitSoundsLikeTheOriginal()   // audible → [.original]; con volumen 0,5 en el fondo → las dos
@Test func removedAndMutedTracksAreSilent()
@Test func soloIgnoresMute()                       // se oye aunque esté silenciada; solo de nil = normal
@Test func joinForgetsVoiceAndBackground()
@Test func newTakeReplacesTheOneItCovers()         // solapadas: la nueva gana y la vieja se recorta
@Test func longerTakeIsReported()                  // 1,2 s en 1,0 s → .longer(by: 0,2)
@Test func oldProjectsOpenWithoutAudio();  @Test func sweepRemovesOnlyUnusedAudio()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan.
- [x] **Step 5:** Commit: `Guardar las ediciones de cada pista de sonido`.

### Task 3: Oírlas y exportarlas

**Files:** Modify: `CompositionBuilder.swift`, `Exporter.swift`. Test: `TijeraMediaTests/AudioMixTests.swift`

**Interfaces — Consumes:** tareas 1 y 2, `CutMap`. **Produces:**
```swift
public struct AudioSources: Sendable { public let folder: URL }     // dónde están voz-, fondo- y toma-
CompositionBuilder.build(from: AVAsset, map: CutMap, audio: AudioEdit?, sources: AudioSources?, solo: TrackSource? = nil)
CompositionBuilder.mix(for: EditedMedia, audio: AudioEdit, solo: TrackSource?) -> AVAudioMix  // solo volúmenes, sin rehacer el vídeo
Exporter.export(..., audio: AudioEdit?, sources: AudioSources?, ...)
```

Todos los cambios de volumen, los bordes de tramos borrados y las tomas llevan fundidos de 5 ms. `audio: nil` da exactamente lo de hoy. Si falta un archivo de voz o fondo, `build` lanza `.sourceMissing` y la tarea 4 lo rehace.

- [x] **Step 1:** Escribir las pruebas; miden el nivel del archivo exportado, con un tono distinto por pista.

```swift
@Test func erasingSilencesOnlyThatTrack()     // la otra igual, misma duración
@Test func volumeChangesTheLevel()            // 200 % → +6 dB ±0,5; 50 % → −6
@Test func untouchedSplitExportsTheOriginal() // mismo sonido que sin separar
@Test func cutsInsideTakesAndErasuresStayInSync()  // corte a mitad: el resto de la toma cae en su sitio, ±1 fotograma
@Test func takeReplacesTheVoiceOnly();  @Test func joinsDoNotClick()
@Test func changingVolumeKeepsPlaying()       // mix() nuevo sobre el mismo AVPlayerItem: la posición no salta
@Test func twoTracksInTheFileMixAsBefore()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan estas y todas las de `ExporterTests`.
- [x] **Step 5:** Commit: `Reproducir y exportar las pistas editadas`.

### Task 4: Las pistas en la ventana

**Files:** Create: `EditorModel+Audio.swift`, `Views/TrackHeaders.swift`. Modify: `EditorModel.swift`, `AppCommand.swift`, `TijeraApp.swift`, `EditorView.swift`, `TimelineView.swift`, `SegmentBar.swift`, `Localizable.strings` (es, en). Test: `TijeraAppTests/AudioModelTests.swift`, `AudioViewTests.swift`, `AppCommandTests.swift`

**Interfaces — Consumes:** tareas 1 a 3. **Produces:**
```swift
struct Edit { var review; var captions; var audio: AudioEdit? }        // un solo deshacer para todo
enum SeparationPhase: Equatable { case idle, working(Double), failed(String) }
var separation: SeparationPhase { get }; var activeTrack: TrackSource?; var solo: TrackSource?
var trackEnvelopes: [TrackSource: LevelEnvelope] { get }
func separate(); func cancelSeparation(); func editAudio(merging: Bool, _ change: (inout AudioEdit) -> Void)
```
Comandos nuevos: `separate` V, `nextTrack` T, `soloTrack` A, `muteTrack` X, `eraseInTrack` ⌫, `removeTrack` ⇧⌫.

- Separar no bloquea: se puede seguir revisando, con progreso y Cancelar. Antes avisa: «Se hace en tu Mac y ocupará unos N MB mientras guardes este trabajo.»
- Al terminar, los silencios se miden solo en la voz y se recalculan los pendientes; lo decidido se conserva.
- Mover un volumen es un solo paso de deshacer y se oye sin parar el vídeo.
- ⌫ sobre un tramo ya borrado lo recupera, y el botón lo dice.
- Los silencios y cortes se dibujan sobre todas las pistas; los tramos borrados, solo en la suya, con otro color y la palabra «borrado».
- Con más de una pista, la línea de tiempo crece sin tapar el vídeo; en una ventana de 860 × 600 caben dos y las demás se desplazan.
- Si faltan los archivos de voz y fondo al abrir, se rehacen solos con aviso.

- [x] **Step 1:** Escribir las pruebas, con una separación simulada.

```swift
@Test func separatingKeepsDecisions();  @Test func silencesAreMeasuredInTheVoice()
@Test func oneUndoForCutsCaptionsAndAudio();  @Test func volumeDragIsOneUndoStep()
@Test func soloIsNotExportedNorSaved();  @Test func eraseActsOnTheActiveTrackOnly()
@Test func closingWhileSeparatingLeavesNothing();  @Test func reopeningRestoresTracks()
@Test func missingVoiceFileIsRebuilt();  @Test func singleTrackLooksAsBefore()   // sin cabeceras, 110 puntos
@Test func clickingALaneSelectsItsTrack();  @Test func deleteKeyWhileTypingDoesNotErase()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan, y `AppCommandTests` confirma atajos únicos y ambos idiomas.
- [x] **Step 5:** Commit: `Editar cada pista de sonido viendo el vídeo`.
- [x] **Step 6:** Entregar esta versión a Jose Manuel para que oiga la separación con un vídeo suyo, y seguir sin esperar. Si no le convence, solo cambia `VoiceSeparator.swift`; el candidato siguiente está en el diseño.

### Task 5: Grabar una toma

**Files:** Create: `TijeraMedia/TakeRecorder.swift`, `mac/Tijera.entitlements`. Modify: `mac/scripts/bundle.sh`, `MediaError.swift`. Test: `TijeraMediaTests/TakeRecorderTests.swift`

**Interfaces — Produces:**
```swift
public protocol Microphone: Sendable { func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void) throws; func stop() }
public actor TakeRecorder {
  public static func requestAccess() async -> Bool
  public init(folder: URL, microphone: any Microphone = SystemMicrophone())
  public func start(id: UUID) throws                       // toma-<id>.m4a, 48 kHz mono
  public func markStart(at host: UInt64)                   // el instante en que el vídeo echó a andar
  public func finish() async throws -> (file: String, length: Double, level: Float)  // recorta lo anterior a la marca
  public func cancel() async }
public func matchingGain(take: Float, voice: Float) -> Double   // iguala RMS; limitado a −12…+12 dB
// MediaError: case microphoneDenied, noMicrophone, recordingFailed(String)
```

`bundle.sh` añade `NSMicrophoneUsageDescription`, traducida en ambos idiomas, y firma con `com.apple.security.device.audio-input`: sin ese permiso, el modo protegido con que se firma la app deja el micrófono en silencio.

- [x] **Step 1:** Escribir las pruebas con un micrófono simulado.

```swift
@Test(arguments: [16_000, 44_100, 48_000]) func takeKeepsItsSpeedAndPlace(rate: Double)  // pitido a 0,5 s de la marca: cae a 0,5 ±0,01
@Test func soundBeforeTheMarkIsDropped();  @Test func cancellingLeavesNoFile()
@Test func unpluggingTheMicrophoneIsExplained();  @Test func gainIsLimited()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan; `codesign -d --entitlements -` muestra el permiso en la app construida.
- [x] **Step 5:** Commit: `Grabar una corrección con el micrófono`.

### Task 6: Regrabar en su sitio

**Files:** Create: `Views/TakeSheet.swift`. Modify: `EditorModel+Audio.swift`, `EditorModel+Captions.swift`, `CaptionTrack.swift`, `AppCommand.swift`, `TimelineView.swift`, `SegmentBar.swift`, `Localizable.strings`. Test: `TijeraAppTests/TakeModelTests.swift`, `CaptionTrackTests.swift`

**Interfaces — Consumes:** todo lo anterior y `Transcriber`. **Produces:**
```swift
enum TakePhase: Equatable { case idle, countdown(Int), recording(Double), review(Take, TakeFit), failed(String) }
var take: TakePhase { get }
func startTake(); func finishTake(); func acceptTake(extending: Bool); func repeatTake(); func discardTake()
// CaptionTrack: public mutating func replace(_ range: TimeRange, with words: [Word])
```
Comando nuevo: `record` R, activo con un tramo marcado en una pista.

- Sin separar la voz se puede regrabar, avisando de que también cambiará el fondo en ese tramo.
- Durante la grabación el vídeo va sin sonido, para que no entre por el micrófono. Se para con R o Espacio, o sola 5 segundos después del final del tramo.
- En la revisión se oye en su sitio, con 1,5 s antes y después. Return acepta, R repite, Esc descarta.
- Si es más larga: «La toma dura 0,4 s más.» con «Ampliar el tramo», que dice que tapará lo que suene ahí, y «Recortar la toma». Hay que elegir una.
- Al aceptar, si hay subtítulos en ese tramo, ofrece «Actualizar los subtítulos de este tramo». Se deshace en el mismo paso que la toma.
- Sin permiso: «Tijera no puede usar el micrófono.» y botón «Abrir Ajustes».

- [x] **Step 1:** Escribir las pruebas con micrófono y transcripción simulados.

```swift
@Test func acceptedTakeReplacesTheVoice();  @Test func discardingLeavesEverythingAsItWas()
@Test func longTakeNeedsAChoice();  @Test func extendingCoversExactlyTheTake()
@Test func deniedMicrophoneLeavesTheRestWorking();  @Test func noMicrophoneIsExplained()
@Test func videoIsSilentWhileRecording();  @Test func closingWhileRecordingLeavesNoFile()
@Test func captionsOfTheTakeAreReplaced();  @Test func undoRemovesTakeAndItsCaptions()
```

- [x] **Step 2:** Falla. **Step 3:** Implementar. **Step 4:** Pasan.
- [x] **Step 5:** Commit: `Regrabar una palabra en su sitio`.

### Task 7: Recorrido completo, desinstalar y probar en el Mac

**Files:** Modify: `Uninstaller.swift`, `mac/scripts/screenshots.sh`, `mac.yml`, `docs/instalar.md`, `README.md`. Test: `UninstallerTests.swift`

- [x] **Step 1:** Prueba `forgetsTheMicrophonePermission`: `run` llama a una función inyectada `resetPermissions` antes de mover la app, y si falla sigue adelante. Falla.
- [x] **Step 2:** Implementarla con `tccutil reset Microphone <id>`, que solo funciona mientras macOS aún conoce la app.
- [x] **Step 3:** Ampliar `screenshots.sh`, en ambos idiomas: vídeo con voz y ruido, separar, bajar el fondo, borrar un tramo, escuchar solo, exportar, medir que el ruido ha bajado y desinstalar sin restos. Revisar las capturas una a una, en claro y oscuro.
- [x] **Step 4:** Pasan todas las suites. **Step 5:** Commit: `Comprobar las pistas de principio a fin`.
- [ ] **Step 6:** Prueba en el Mac de Jose Manuel, lo que no se puede medir en los Mac de GitHub: ruido y murmullos reales, que el volumen se oiga al momento, y regrabar una palabra con su micrófono y con auriculares.

## Al terminar

Revisión de código de toda la etapa y pull request. Después viene la versión web, con su propio plan.

**Límite conocido:** como la app no lleva firma de desarrollador de pago, macOS puede volver a pedir el permiso del micrófono al instalar cada versión nueva.
