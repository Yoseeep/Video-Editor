#!/bin/bash
# Abre la app con un vídeo de prueba y guarda capturas en claro y oscuro, español e inglés.
# Solo para GitHub Actions: cambia preferencias del sistema. Uso: screenshots.sh <app> <salida>
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Solo para GitHub Actions"; exit 1; }
app=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); out=$2; mkdir -p "$out"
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

for language in es en; do
  defaults write $id AppleLanguages "($language)"
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $language = en ] && echo true || echo false)"
  open "$app"; shot "$language-1-inicio" 4
  quit
  open -a "$app" "$video"; shot "$language-2-editor" 6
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
done

echo "== Exportado"; ls -l "$RUNNER_TEMP"/*.mp4
[ "$(ls "$RUNNER_TEMP"/*.mp4 | wc -l)" -eq 3 ] || { echo "No se ha exportado en los dos idiomas"; failed=1; }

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
