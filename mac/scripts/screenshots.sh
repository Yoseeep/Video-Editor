#!/bin/bash
# Abre la app con un vídeo de prueba y guarda capturas en claro y oscuro, español e inglés.
# Solo para GitHub Actions: cambia preferencias del sistema. Uso: screenshots.sh <app> <salida> <es|en>
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Solo para GitHub Actions"; exit 1; }
app=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); out=$2; language=$3; mkdir -p "$out"
id=io.github.yoseeep.tijera
video="$RUNNER_TEMP/Mi grabación.mp4"
cp "$(dirname "$0")/../../shared/fixtures/video/demostracion.mp4" "$video"

shot() {
  sleep "${2:-2}"; screencapture -x "$out/$1.png"
  sips -Z 1300 -s format jpeg -s formatOptions 60 "$out/$1.png" --out "$out/$1.jpg" >/dev/null
  # También en el registro, para poder revisarlas sin descargar nada.
  echo "CAPTURA $1 $(base64 -i "$out/$1.jpg" | tr -d '\n')"
}
key() { osascript -e "tell application \"System Events\" to $1" || echo "Sin permiso para pulsar teclas"; }
quit() { osascript -e "tell application id \"$id\" to quit" || pkill -x Tijera; sleep 1; }

# Espera a que el vídeo esté abierto y sus silencios, buscados: antes, la app no atiende los atajos.
ready() {
  for try in $(seq 1 20); do control mirar - "$unreviewed" >/dev/null 2>&1 && { sleep 1; return; }; sleep 2; done
  echo "No se ha abierto el vídeo a tiempo"; failed=1
}

# Mueve el ratón a un punto de la pantalla, en tanto por uno, y si hay un segundo punto arrastra hasta él.
mouse() { # <x> <y> [<x> <y>]
  osascript -l JavaScript - "$@" <<'SCRIPT' || { echo "No se ha podido mover el ratón"; failed=1; }
ObjC.import("AppKit"); ObjC.import("CoreGraphics")
function run(values) {
  const size = $.NSScreen.mainScreen.frame.size, [x, y, toX, toY] = values.map(Number)
  const post = (type, x, y) => { $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent($(), type, $.CGPointMake(x * size.width, y * size.height), 0)); delay(0.05) }
  post(5, x - 0.01, y); post(5, x, y)
  if (toX === undefined) return
  post(1, x, y)
  for (let step = 1; step <= 10; step++) post(6, x + (toX - x) * step / 10, y + (toY - y) * step / 10)
  post(2, toX, toY)
}
SCRIPT
}

# Busca un control de la ventana por su clase o por cualquiera de sus etiquetas, y lo pulsa, le da el foco o solo mira si está.
control() { # <pulsar|enfocar|mirar> <clase o -> <etiqueta o ->
  osascript - "$@" <<'SCRIPT'
on run {action_, role_, label_}
  tell application "System Events" to tell process "Tijera"
    set place to window 1
    if (count of sheets of window 1) > 0 then set place to sheet 1 of window 1
    set everything to entire contents of place
    set seen to {}
    repeat with element in everything
      set matches to true
      if role_ is not "-" then
        try
          set matches to (role of element is role_)
        on error
          set matches to false
        end try
      end if
      if matches and label_ is not "-" then
        set matches to false
        try
          if (name of element as text) starts with label_ then set matches to true
        end try
        repeat with attribute_ in {"AXDescription", "AXTitle", "AXHelp"}
          try
            set text_ to (value of attribute (contents of attribute_) of element) as text
            set end of seen to text_
            if text_ starts with label_ then set matches to true
          end try
        end repeat
      end if
      if matches then
        if action_ is "pulsar" then
          click element
        else if action_ is "enfocar" then
          set value of attribute "AXFocused" of element to true
        end if
        return "hecho"
      end if
    end repeat
  end tell
  set AppleScript's text item delimiters to " | "
  error "No está el control " & role_ & " " & label_ & " entre " & (count of everything) & ": " & (seen as text)
end run
SCRIPT
}

# Un vídeo con voz en cada idioma: la demostración con una frase de `say` como sonido.
voiced() { # <voz> <texto> <salida>
  say -v "$1" --data-format=LEI16@48000 -o "$RUNNER_TEMP/voz.wav" "$2"
  cat > "$RUNNER_TEMP/unir.swift" <<'SWIFT'
import AVFoundation
let a = CommandLine.arguments, mix = AVMutableComposition()
for (path, type) in [(a[1], AVMediaType.video), (a[2], .audio)] {
    let source = AVURLAsset(url: URL(filePath: path))
    // La pista deja de servir si su vídeo se libera antes de usarla.
    defer { withExtendedLifetime(source) {} }
    let track = try await source.loadTracks(withMediaType: type)[0]
    let range = try await track.load(.timeRange)
    try mix.addMutableTrack(withMediaType: type, preferredTrackID: 0)!.insertTimeRange(range, of: track, at: .zero)
}
try await AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetPassthrough)!.export(to: URL(filePath: a[3]), as: .mov)
SWIFT
  swift "$RUNNER_TEMP/unir.swift" "$video" "$RUNNER_TEMP/voz.wav" "$3"
}

{
  defaults write $id AppleLanguages "($language)"
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $language = en ] && echo true || echo false)"
  open "$app"; shot "$language-1-inicio" 4
  quit

  # Subtítulos: generar, corregir escribiendo letras que también son atajos, y exportar de las dos formas.
  if [ $language = es ]; then
    voice=Mónica; text="Hola, bienvenidos al canal. [[slnc 1500]] Hoy vamos a cortar los silencios de un vídeo."; generate="Generar"; both="En la imagen y"; fixed="cada dedo cocido"; unreviewed="Sin revisar, de"; style="Estilo"; background="Fondo"; smart="Color inteligente"; solo="Escuchar solo esta pista"
  else
    voice=Samantha; text="Hello and welcome to the channel. [[slnc 1500]] Today we are going to cut the silences of a video."; generate="Generate"; both="In the picture and"; fixed="decided codec disc"; unreviewed="Not reviewed, from"; style="Style"; background="Background"; smart="Smart color"; solo="Listen to this track only"
  fi
  mkdir -p "$RUNNER_TEMP/voz"; spoken="$RUNNER_TEMP/voz/Con voz $language.mov"
  voiced "$voice" "$text" "$spoken" || failed=1
  open -a "$app" "$spoken"; ready
  key 'keystroke "s"'; shot "$language-7-subtitulos-vacio"
  control pulsar AXButton "$generate" || { echo "No se han podido generar los subtítulos"; exit 1; }
  # La primera vez macOS descarga la voz.
  for try in $(seq 1 30); do sleep 3; control enfocar AXTextArea - 2>/dev/null >&2 && break; control enfocar AXTextField - 2>/dev/null >&2 && break; done
  sleep 1; shot "$language-8-subtitulos"
  # ⌘Z dentro del campo deshace lo escrito, no un corte.
  key 'keystroke "borrador"'; sleep 1; key 'keystroke "z" using command down'; shot "$language-8b-deshacer-escritura" 1
  key 'keystroke "a" using command down'; key "keystroke \"$fixed\""; shot "$language-9-escribiendo" 1
  key 'key code 36'; sleep 1
  # La ayuda del selector y el subtítulo arrastrado a otro sitio.
  mouse 0.292 0.541; shot "$language-9b-ayuda"
  mouse 0.326 0.466 0.24 0.2; shot "$language-9c-arrastrado" 1
  # Sin fondo y con el color inteligente, sobre una zona clara del vídeo.
  control pulsar AXRadioButton "$style" && mouse 0.75 0.30 && shot "$language-9d-estilo" \
    && control pulsar AXCheckBox "$smart" && shot "$language-9e-color-con-fondo" 3 \
    && control pulsar AXCheckBox "$background" && shot "$language-9e-color" 3 \
    || { echo "No se ha podido cambiar el estilo"; failed=1; }
  key 'keystroke "s" using shift down'; shot "$language-9f-ocultos" 1; key 'keystroke "s" using shift down'
  key 'keystroke "e" using command down'; sleep 2
  control pulsar AXPopUpButton - ; sleep 1; key 'key code 125'; key 'key code 125'; key 'key code 36'; shot "$language-10-exportar"
  key 'key code 36'; sleep 2
  for try in 1 2 3 4; do key 'key code 36'; sleep 4; ls "$RUNNER_TEMP"/voz/*.srt 2>/dev/null | grep -q "Con voz $language" && break; done
  # Con los subtítulos en la imagen, un Mac de GitHub muy cargado puede tardar más de un minuto.
  for try in $(seq 1 30); do ls "$RUNNER_TEMP"/voz/*.srt 2>/dev/null | grep -q "Con voz $language" && break; sleep 3; done
  sleep 3; shot "$language-11-exportado"
  srt=$(ls "$RUNNER_TEMP"/voz/*.srt 2>/dev/null | grep "Con voz $language")
  [ -n "$srt" ] && { echo "== $srt"; cat "$srt"; }
  grep -q "$fixed" "${srt:-/dev/null}" 2>/dev/null || { echo "No se ha guardado la corrección en el .srt ($language)"; failed=1; }
  key 'key code 53'; quit

  # Pistas de sonido: separar la voz, callar el fondo y borrar un tramo solo en él.
  noisy="$RUNNER_TEMP/voz/Pistas $language.mov"; cp "$spoken" "$noisy"
  open -a "$app" "$noisy"; ready
  key 'keystroke "v"'; shot "$language-12-separar" 1; key 'key code 36'
  for try in $(seq 1 60); do sleep 2; control mirar AXButton "$solo" >/dev/null 2>&1 && break; done
  shot "$language-13-pistas" 1
  key 'keystroke "t"'; key 'keystroke "i"'; key 'key code 51'; key 'keystroke "a"'; shot "$language-14-borrado" 1
  # Regrabar. Los Mac de GitHub pueden no tener micrófono: entonces se ve el aviso.
  key 'keystroke "t"'; key 'keystroke "r"'; shot "$language-15-regrabar" 1
  key 'tell process "UserNotificationCenter" to click button "Allow" of window 1'; shot "$language-16-cuenta" 1
  sleep 3; shot "$language-17-grabando" 1; # Lo que sigue, con la ventana más pequeña posible: tiene que caber todo.
  key 'tell process "Tijera" to set size of window 1 to {860, 640}'
  key 'keystroke "r"'; shot "$language-18-revisar" 2
  key 'key code 36'; sleep 1; key 'keystroke "i"'; shot "$language-19-con-toma" 1
  ls ~/Library/Application\ Support/$id/Trabajos/*/toma-*.m4a || { echo "No se ha guardado la toma"; failed=1; }
  key 'tell process "Tijera" to set size of window 1 to {1280, 860}'
  key 'key code 53'
  control mirar AXButton "$solo" >/dev/null || { echo "No se ha separado la voz"; failed=1; }
  # Dividir por persona, con la descarga de verdad. Aquí habla una sola: tiene que decirlo y no cambiar nada.
  key 'keystroke "p"'; shot "$language-20-dividir" 1; key 'key code 36'; sleep 20; shot "$language-21-una-persona"
  ls -d ~/Library/Application\ Support/$id/Modelos/Personas || { echo "No se han descargado los modelos de personas"; failed=1; }
  # Mejorar la música, también con su descarga. Aquí no hay: tiene que decirlo.
  key 'key code 53'; key 'keystroke "V" using shift down'; shot "$language-22-mejorar" 1; key 'key code 36'; sleep 45; shot "$language-23-sin-musica"
  ls -d ~/Library/Application\ Support/$id/Modelos/musica.mlmodelc || { echo "No se ha descargado el modelo de música"; failed=1; }
  ls -l ~/Library/Application\ Support/$id/Trabajos/*/*.m4a || { echo "No están los archivos de la voz"; failed=1; }
  key 'key code 53'; quit

  # Silencios.
  open -a "$app" "$video"; ready; shot "$language-2-editor"
  key 'keystroke "c"'; key 'keystroke "d"'; shot "$language-3-decisiones"
  # Marcar un tramo con el teclado, viendo el original.
  key 'keystroke "o"'; key 'keystroke "i"'; shot "$language-3b-marcado-original"
  key 'key code 53'; key 'keystroke "o"'; shot "$language-3c-deseleccionado" 1
  # Ampliar con un tramo elegido lejos de la reproducción, para que quede fuera de la vista.
  key 'keystroke "i"'
  osascript -e 'tell application "System Events" to keystroke space'; sleep 5; osascript -e 'tell application "System Events" to keystroke space'
  osascript - "$([ $language = es ] && echo Acercar || echo "Zoom in")" <<'SCRIPT' || { echo "No se ha podido ampliar"; failed=1; }
on run {wanted}
  set seen to {}
  tell application "System Events" to tell process "Tijera"
    set everything to entire contents of window 1
    repeat with element in everything
      set labels to {}
      repeat with label in {"AXDescription", "AXTitle", "AXHelp"}
        try
          set text_ to value of attribute (contents of label) of element
          if text_ is not missing value then set end of labels to text_ as text
        end try
      end repeat
      if labels contains wanted then
        repeat 4 times
          click element
          delay 0.3
        end repeat
        return "Ampliado"
      end if
      set seen to seen & labels
    end repeat
  end tell
  set AppleScript's text item delimiters to " | "
  error "no está el botón entre: " & (seen as text)
end run
SCRIPT
  shot "$language-3d-ampliado" 1
  pgrep -x Tijera >/dev/null || { echo "La app se ha cerrado al ampliar"; failed=1; }
  key 'key code 53'
  key 'keystroke "?"'; shot "$language-4-atajos" 1
  key 'key code 53'; key 'keystroke "e" using command down'; shot "$language-5-exportar"
  before=$(ls "$RUNNER_TEMP"/*.mp4 | wc -l)
  key 'key code 36'; sleep 2
  # El panel de guardar puede tardar en atender al teclado.
  for try in 1 2 3 4; do
    key 'key code 36'; sleep 4
    [ "$(ls "$RUNNER_TEMP"/*.mp4 | wc -l)" -gt "$before" ] && break
  done
  shot "$language-6-exportado"
  key 'key code 53'; quit
}

echo "== Exportado"; ls -l "$RUNNER_TEMP"/*.mp4
[ "$(ls "$RUNNER_TEMP"/*.mp4 | wc -l)" -eq 2 ] || { echo "No se ha exportado"; failed=1; }

echo "== Desinstalar"
rm -rf /Applications/Tijera.app; cp -R "$app" /Applications/
defaults write $id AppleLanguages "(es)"
open /Applications/Tijera.app; sleep 4
find ~/Library -iname '*yoseeep.tijera*' 2>/dev/null
key 'tell process "Tijera" to click menu item "Desinstalar Tijera…" of menu 1 of menu bar item 2 of menu bar 1' & sleep 3
shot desinstalar 1
key 'tell process "Tijera" to click button "Desinstalar" of window 1' ; sleep 16
pgrep -x Tijera && { echo "La app sigue abierta"; failed=1; }
[ -e /Applications/Tijera.app ] && { echo "La app sigue en Aplicaciones"; failed=1; }
left=$(find ~/Library -iname '*yoseeep.tijera*' 2>/dev/null)
[ -z "$left" ] && echo "No queda ningún archivo" || { echo "QUEDAN: $left"; failed=1; }
ls ~/Library/Logs/DiagnosticReports 2>/dev/null | grep -i tijera && { echo "La app se ha cerrado de golpe"; failed=1; }
exit ${failed:-0}
