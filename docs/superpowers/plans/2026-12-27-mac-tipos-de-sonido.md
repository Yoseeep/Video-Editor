# Tijera para Mac, etapa 3b: separar por tipos de sonido y por persona. Plan de construcción

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Que lo que no es la voz principal se reparta en pistas que suenan naturales (gente, música y ruidos), y que la voz se pueda dividir por persona.

**Architecture:** La voz la sigue sacando el aislador de macOS, sin cambios. Lo que queda al restarla se reparte con un modelo abierto que va dentro de la app; el reparto suma siempre ese resto, así que no quedan huecos que rellenar. Las pistas por persona no son archivos nuevos: son la misma pista de voz, con una lista de quién habla en cada momento.

**Tech Stack:** Lo de la etapa 3 más Core ML. Modelo de tipos: [TIGER-DnR](https://huggingface.co/JusperLee/TIGER-DnR) (Apache 2.0). Personas: [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) con los modelos [Community-1](https://huggingface.co/FluidInference/speaker-diarization-coreml) (CC BY 4.0).

**Spec:** `docs/superpowers/specs/2026-12-24-editor-video-design.md`, apartados «Pistas de sonido» y «Separación de voz y fondo», con el cambio pedido el 27 de diciembre de 2026.

**Fuera de este plan:** la versión web, separar a dos personas que hablan justo a la vez, una pista por cada murmullo, poner el nombre de quien habla en los subtítulos.

## Lo elegido tras la prueba (28 de diciembre de 2026)

Jose Manuel oyó la prueba y eligió «TIGER, y HTDemucs si lo quieres». **Donde este plan diga otra cosa, manda este apartado.** Las medidas están en `spikes/sound-types/RESULT.md`.

- Las pistas son **Voz, Música y Ambiente**. No hay «Gente» ni «Ruidos»: el modelo no distingue los murmullos de los demás ruidos.
- Música y Ambiente son el sonido **original** repartido con TIGER, no lo que queda al restar la voz. La parte que TIGER da a la voz principal se descarta, porque ya está en su pista. Por eso las tres no suman el original; sin tocar ninguna, suena el original.
- El modelo ocupa 5 MB dentro de la app. Son tres archivos por vídeo como mucho, unos 4 MB por minuto.
- **«Mejorar la música»** descarga HTDemucs solo si se pulsa, se puede deshacer y se puede borrar. «Desinstalar Tijera…» también lo borra.
- La fidelidad mínima que pedía la tarea 1 no se alcanza cuando la música llega con mucho eco. Jose Manuel lo oyó y lo aceptó.

## Qué pasó y qué cambia

En la versión del 27 de diciembre, mientras alguien habla, la pista de fondo no lleva el sonido grabado: lleva un ruido fabricado. En una habitación tranquila apenas se nota. En un bar, donde se habla casi todo el rato, se oye solo ese ruido, como una radio sin sintonizar. **Ese relleno ya se ha quitado** (27 de diciembre): mientras se construye este plan, el fondo es el sonido real con la voz principal más baja, aunque aún se oye.

```
│ Voz          │ ▂▅▇▅▂______▂▅▇▅▂______▂▅▇▅▂     tal como suena ahora      │
│ Gente        │ ▁▂▁▂▁▂▁▁▂▁▂▁▂▁▁▂▁▂▁▂▁▁▂▁▂▁▂     murmullos y otras voces   │
│ Música       │ ▃▃▄▃▃▄▃▃▄▃▃▄▃▃▄▃▃▄▃▃▄▃▃▄▃▃▄                               │
│ Ruidos       │ ____▇__________▅▅___________     vasos, golpes, teclas    │
```

- **V** separa, como ahora. Cada pista se silencia, se borra por tramos, se escucha sola o cambia de volumen con los controles que ya hay.
- Solo aparecen las pistas que tienen algo: un vídeo sin música no enseña «Música».
- **Dividir por persona** (P), en la pista de voz, la cambia por «Persona 1», «Persona 2»… Se les puede poner nombre. Volver a pulsar las une.

### Lo que se puede esperar

| | Peso | Calidad publicada | Límite |
|---|---|---|---|
| Tipos de sonido | 17 MB el original; unos 9 MB al pasarlo a 16 bits, dentro de la app (hoy el instalador ocupa 1,3 MB) | [12,7 dB en voz, 10,2 en música y 8,1 en ruidos](https://huggingface.co/audiojs/tiger-dnr), medidos por terceros en 30 clips de cine en inglés | Puede confundir risas con gente o con ruidos, y una canción cantada con gente |
| Personas | Unos 25 MB, descargados solo la primera vez que se usa | Sin cifra fiable para un bar | Si dos hablan a la vez, ese trozo va entero a uno de los dos |

**Nada de esto se ha probado aún con sonido de bar.** Por eso la tarea 1 es una prueba, y Jose Manuel oye el resultado antes de construir lo demás.

## Global Constraints

- Siguen vigentes las de las etapas 1 a 3: macOS 26, chip de Apple, sin sandbox, textos en español e inglés, cada acción con botón y atajo en pantalla, app por debajo de 30 MB, datos solo en su carpeta, nada sale del Mac.
- **La pista de voz no cambia**: mismo aislador, mismos ajustes, mismo archivo `voz-N.m4a`.
- **Ninguna pista lleva ruido fabricado.** Si algo se quita, queda más bajo o en silencio.
- **En Gente, Música y Ruidos no se entiende ninguna palabra de la voz principal.**
- Con la separación hecha pero sin tocar nada, suena y se exporta el sonido original.
- Los trabajos guardados se abren igual; los que tenían una sola pista de fondo se separan de nuevo sin perder sus ediciones.
- Cuatro archivos por vídeo como mucho: unos 300 MB por hora en estéreo (hoy 150). Se avisa antes.
- Única dependencia nueva: FluidAudio, con versión exacta. Las licencias de los modelos se enseñan en «Acerca de Tijera».
- «Desinstalar Tijera…» borra también los modelos descargados.

## Review Focus

1. **Una habitación tranquila con teclas**, el primer vídeo de Jose Manuel: no debe aparecer una pista «Gente» que solo lleve restos de su voz. Prueba en la tarea 4.
2. **Un trabajo guardado con la versión anterior**, con el fondo silenciado o con tramos borrados: esas ediciones pasan a todas las pistas nuevas. Prueba en la tarea 2.
3. **Un vídeo de una hora:** la memoria no crece con la duración y se puede cancelar. Prueba en la tarea 3.
4. **Sin conexión la primera vez que se divide por persona:** mensaje claro, y la voz sigue como estaba. Prueba en la tarea 6.
5. **Una sola persona, o un silencio entero:** se dice, y no se crean pistas vacías. Prueba en la tarea 6.

## Archivos

```
mac/Sources/TijeraCore/    SpectrumSplitter.swift, SpeakerTurns.swift;
                           AudioEdit*, BackgroundCleaner* (pasa a VoiceRemover.swift), ProjectStore*
mac/Sources/TijeraMedia/   SoundSorter.swift, SpeakerFinder.swift; VoiceSeparator*, CompositionBuilder*
mac/Sources/TijeraApp/     EditorModel+Audio*, EditorModel*, AppCommand*, TrackHeaders*, Uninstaller*,
                           Localizable.strings*
mac/Models/                SoundTypes.mlpackage, LICENCIAS.md
spikes/sound-types/        convert.py, measure.py, RESULT.md
mac/Package.swift*, mac/scripts/bundle.sh*, mac/scripts/screenshots.sh*, .github/workflows/mac.yml*, docs/instalar.md*
```

`*` = se modifica. Las suites nuevas se añaden a la matriz de `mac.yml`. Los commits que deben fallar llevan `[rojo]`.

---

### Task 1: Prueba con sonido de bar, antes de construir

Desechable, en un Mac de GitHub. Decide si se sigue.

**Files:** Create: `spikes/sound-types/{convert.py,measure.py,RESULT.md}`, `.github/workflows/spike.yml` (se quita al acabar)

**Interfaces:** Produces: `mac/Models/SoundTypes.mlpackage`. Entrada `mix` `[1, 2, 1025, 1034]`: 12 s en mono a 44,1 kHz, transformada de 2048 con salto de 512, ventana de Hann, parte real e imaginaria. Salida `stems` `[1, 6, 1025, 1034]`: gente, música y ruidos, en ese orden, cada una con sus dos partes.

- [ ] **Step 1: Escena.** Dos personas en español en primer plano que se pisan 2 s, doce voces de fondo con eco, música, risas y vasos, con cada parte guardada por separado. Otra escena: una persona y teclas en una habitación.
- [ ] **Step 2: Convertir** TIGER-DnR (revisión `b7a59560bbca10febbcd46fb01600f868e587f57`) a Core ML de 16 bits. Expected: menos de 12 MB y diferencia con el original por debajo de -40 dB.
- [ ] **Step 3: Comparar cuatro caminos:** aplicar el modelo al sonido original o a lo que queda sin la voz; y usar su salida tal cual o solo como proporción para repartir lo que hay.
- [ ] **Step 4: Medir** cada camino. Se sigue si el mejor cumple todo:
  - un reconocedor de voz no saca de Gente, Música ni Ruidos ninguna palabra de la voz principal;
  - música y ruidos, a 5 dB o más de su original;
  - las tres pistas juntas quedan a menos de 3 dB del fondo verdadero en cada medio segundo;
  - al menos el doble de rápido que la duración del vídeo.
- [ ] **Step 5: Personas.** Pasar FluidAudio por la voz aislada de la escena. Expected: dos personas, y el turno correcto en al menos el 90 % del tiempo en que habla una sola.
- [ ] **Step 6: Escribir `RESULT.md`**, quitar `spike.yml` y hacer commit. Pasar a Jose Manuel los sonidos de antes y después.

**Parada:** se sigue cuando Jose Manuel diga que suena bien. Si no se cumplen las medidas o la conversión falla, se le presentan las alternativas con su peso: [Bandit v2](https://huggingface.co/rostrumstudios/bandit-v2) (unos 80 MB por tipo, CC BY-SA 4.0) o [HTDemucs](https://huggingface.co/jenila-ai/htdemucs-coreml) (105 MB, MIT, solo distingue la música).

---

### Task 2: Las pistas nuevas en el trabajo

**Files:** Modify: `AudioEdit.swift`, `ProjectStore.swift`; Test: `AudioEditTests.swift`, `ProjectStoreTests.swift`

**Interfaces:** Produces:
- `TrackSource.people(Int32)`, `.music(Int32)`, `.effects(Int32)`, con archivos `gente-N.m4a`, `musica-N.m4a`, `ruidos-N.m4a`. `.background` se sigue leyendo.
- `AudioEdit.split(_ id: Int32, into rest: [TrackSource])` sustituye a `split(_:)`.
- `AudioEdit.replaceBackground(_ id: Int32, with rest: [TrackSource])`.

- [ ] **Step 1: Pruebas que fallan**

```swift
@Test func splittingKeepsWhatWasEdited() {
    var edit = AudioEdit(originals: [1]); edit.update(.original(1)) { $0.erase(TimeRange(start: 1, end: 2)) }
    edit.split(1, into: [.people(1), .music(1), .effects(1)])
    #expect(edit.tracks.map(\.id) == [.voice(1), .people(1), .music(1), .effects(1)])
    #expect(edit.tracks.allSatisfy { $0.erased == [TimeRange(start: 1, end: 2)] })
    #expect(edit.audible().map(\.id) == [.original(1)])
}
@Test func mutingOneTypeLeavesTheOthers() {
    var edit = AudioEdit(originals: [1]); edit.split(1, into: [.people(1), .music(1)])
    edit.update(.music(1)) { $0.isMuted = true }
    #expect(edit.audible().map(\.id) == [.voice(1), .people(1)])
}
@Test func oldBackgroundPassesItsEditsToEveryType() {
    var edit = oldProject().audio!   // JSON de la versión anterior: fondo silenciado y con el tramo 3-4 borrado
    edit.replaceBackground(1, with: [.people(1), .effects(1)])
    for id in [TrackSource.people(1), .effects(1)] { #expect(edit[id]?.isMuted == true && edit[id]?.erased == [TimeRange(start: 3, end: 4)]) }
    #expect(edit[.background(1)] == nil)
}
```

  Y en `ProjectStoreTests`: `sweep()` borra `gente-3`, `musica-3`, `ruidos-3` y `fondo-sin-voz-2`, y conserva los que usa el trabajo.
- [ ] **Step 2:** `swift test --filter "AudioEdit|ProjectStore"`. Expected: no compila, `type 'TrackSource' has no member 'people'`.
- [ ] **Step 3: Implementar.** `audible()` devuelve el original solo si todas las pistas de ese número están igual y sin tomas. `join` quita todas.
- [ ] **Step 4:** Misma orden. Expected: PASS. **Step 5: Commit.**

---

### Task 3: Repartir el sonido por tipos

**Files:** Create: `SpectrumSplitter.swift`, `SoundSorter.swift`; Modify: `Package.swift`, `bundle.sh`; Test: `SpectrumSplitterTests.swift`, `SoundSorterTests.swift`

**Interfaces:** Consumes: `SoundTypes.mlpackage`. Produces:
- `struct SpectrumSplitter { init(channels: Int, weigh: @escaping ([Float]) throws -> [[Float]]); mutating func process(_ sound: [[Float]]) throws -> [[[Float]]]; mutating func finish() throws -> [[[Float]]] }`. Devuelve `[tipo][canal][muestra]`; `weigh` recibe 12 s en mono en forma de espectro y da el peso de cada tipo por frecuencia. Tramos de 12 s, uno cada 8, fundidos entre sí.
- `final class SoundSorter { init() throws; func weigh(_ spectrum: [Float]) throws -> [[Float]] }`, con el modelo ya compilado dentro de la app.

- [ ] **Step 1: Pruebas que fallan** en `SpectrumSplitterTests`: `partsAddUpToTheWhole` (con pesos al azar, la suma de los tipos difiere de la entrada menos de 0,0001), `everyPartKeepsTheLength` (1, 5.000 y 700.000 muestras), `chunkSizeDoesNotMatter`, `channelsStayApart` y `memoryDoesNotGrow` (tras 10 minutos guarda menos de 30 s de sonido).
- [ ] **Step 2:** `swift test --filter SpectrumSplitter`. Expected: no compila.
- [ ] **Step 3: Implementar `SpectrumSplitter`**, usando la `Fourier` que ya hay, sacada a su archivo. Expected: PASS.
- [ ] **Step 4: Prueba que falla** en `SoundSorterTests`: `musicAndSpeechGoToTheirTracks`: con un acorde sostenido más una frase de `Sounds.say`, el acorde está al menos 6 dB más alto en Música que en las otras, y la frase, en Gente.
- [ ] **Step 5: Implementar `SoundSorter`.** `bundle.sh` compila el modelo con `xcrun coremlcompiler` y lo copia a `Resources`. Expected: PASS, y la app por debajo de 30 MB.
- [ ] **Step 6: Commit.**

---

### Task 4: Separar en voz, gente, música y ruidos

**Files:** Rename: `BackgroundCleaner.swift` a `VoiceRemover.swift`; Modify: `VoiceSeparator.swift`; Test: `VoiceRemoverTests.swift`, `VoiceSeparatorTests.swift`

**Interfaces:** Consumes: `SpectrumSplitter`, `SoundSorter`. Produces: `VoiceSeparator.separate(...) async throws -> [TrackSource]`, los tipos que tienen sonido; `estimatedBytes` cuenta cuatro archivos.

`VoiceRemover` conserva la comparación con la voz que ya hace `BackgroundCleaner` y solo baja lo que se parece a ella, sin poner nada en su lugar. Se aplica a Gente y, si la tarea 1 lo pide, a las otras.

- [ ] **Step 1: Pruebas que fallan**
  - `nothingIsMadeUp`: con la voz sonando y un fondo en silencio, la salida nunca supera a la entrada en ningún tramo de 10 ms.
  - `musicGoesOnWhileSomeoneSpeaks`: Música, durante la voz, a menos de 3 dB de su nivel sin voz.
  - `quietRoomHasNoPeopleTrack`: voz con eco y teclas; devuelve `[.effects(1)]`. Un tipo cuenta solo si, cuando la voz principal calla, pasa de -55 dB durante 1 s o más.
  - `voiceTrackIsTheSameAsBefore`: `voz-1.m4a` igual que con el aislador solo, muestra a muestra.
  - `cancellingLeavesNothing`: con los cuatro archivos.
- [ ] **Step 2:** `swift test --filter "VoiceRemover|VoiceSeparator"`. Expected: fallan las cinco.
- [ ] **Step 3: Implementar.** **Step 4:** Expected: PASS. **Step 5: Commit.**

---

### Task 5: Verlo en la app. Primera entrega

**Files:** Modify: `EditorModel+Audio.swift`, `EditorModel.swift`, `TrackHeaders.swift`, `Localizable.strings` (es, en), `screenshots.sh`, `instalar.md`; Test: `AudioModelTests.swift`

**Interfaces:** Consumes: `split(_:into:)`, `replaceBackground`, `separate(...) -> [TrackSource]`.

Textos: «Gente / People», «Música / Music», «Ruidos / Noises», «Separar sonidos / Separate sounds».

- [ ] **Step 1: Pruebas que fallan:** `onlyTypesWithSoundAppear`, `oldProjectSeparatesAgainAndKeepsItsEdits`, `retakesOnlyInVoiceTracks` (R apagado en los otros tres) y `silencesStillComeFromTheVoice`.
- [ ] **Step 2:** `swift test --filter AudioModel`. Expected: FAIL. **Step 3: Implementar.** Con cinco pistas, la línea de tiempo se desplaza y el vídeo no encoge. **Step 4:** Expected: PASS.
- [ ] **Step 5:** El recorrido de `screenshots.sh` separa una escena con música, la silencia y exporta, en los dos idiomas. Mirar las capturas. **Step 6: Commit.**
- [ ] **Step 7: Jose Manuel la prueba** con su vídeo del bar y con el de las teclas. Se sigue con la tarea 6 cuando dé el visto bueno.

---

### Task 6: Saber quién habla

**Files:** Create: `SpeakerTurns.swift`, `SpeakerFinder.swift`; Modify: `AudioEdit.swift`, `Package.swift`; Test: `SpeakerTurnsTests.swift`, `SpeakerFinderTests.swift`, `AudioEditTests.swift`

**Interfaces:** Produces:
- `struct SpeakerTurn: Codable, Equatable, Sendable { var speaker: Int; var range: TimeRange }`
- `[SpeakerTurn].arranged(duration: Double) -> [SpeakerTurn]`
- `TrackSource.speaker(Int32, Int)`, cuyo archivo es `voz-N.m4a`; `AudioTrack.name: String?`; `AudioTrack.limits: [TimeRange]?`, fuera de los cuales calla.
- `AudioEdit.divide(_ id: Int32, by turns: [SpeakerTurn])` y `unite(_ id: Int32)`.
- `SpeakerFinder.turns(in voice: URL, models: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn]`

- [ ] **Step 1: Pruebas que fallan** de `arranged`: las personas se numeran por orden de aparición; los turnos cubren el vídeo entero sin huecos, para no comerse el principio de una palabra; si dos se pisan, el trozo es de quien ya hablaba; un turno de menos de 0,3 s se une al anterior.
- [ ] **Step 2: Pruebas que fallan** de `AudioEdit`: dividir y no tocar nada sigue sonando como el original; silenciar a una persona calla solo sus turnos; las tomas y lo borrado pasan a la persona que habla ahí; `unite` devuelve la pista de voz con esas ediciones.
- [ ] **Step 3:** Expected: no compila. **Step 4: Implementar.** Expected: PASS.
- [ ] **Step 5: Pruebas que fallan** de `SpeakerFinder`: dos voces de `Sounds.say` que se alternan dan dos personas con sus turnos a menos de 0,5 s; una sola voz da una; silencio da una lista vacía; sin red ni modelos lanza `MediaError.modelUnavailable` y no deja nada a medias.
- [ ] **Step 6: Implementar** con `OfflineDiarizerManager`, con los modelos en la carpeta de datos de la app. Expected: PASS. **Step 7: Commit.**

---

### Task 7: Dividir por persona en la app. Segunda entrega

**Files:** Modify: `AppCommand.swift`, `EditorModel+Audio.swift`, `TrackHeaders.swift`, `Uninstaller.swift`, `Localizable.strings`, `screenshots.sh`, `instalar.md`; Test: `AudioModelTests.swift`

- [ ] **Step 1: Pruebas que fallan:** P solo se ofrece con la voz separada; pide permiso con el tamaño antes de descargar; con una sola persona avisa «Solo se oye a una persona» y no cambia nada; el nombre puesto con doble clic se guarda y se deshace; regrabar funciona en la pista de una persona; desinstalar borra los modelos.
- [ ] **Step 2:** `swift test --filter AudioModel`. Expected: FAIL. **Step 3: Implementar.** **Step 4:** Expected: PASS. **Step 5: Commit.**
- [ ] **Step 6:** Recorrido y capturas en los dos idiomas. Una revisión de código de todo el plan, y arreglar lo importante.
- [ ] **Step 7: Jose Manuel la prueba** con un vídeo en el que hablen dos personas.
