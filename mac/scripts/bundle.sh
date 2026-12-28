#!/bin/bash
# Crea Tijera.app en la carpeta indicada. Uso: mac/scripts/bundle.sh <salida> [versión]
set -euo pipefail
out=${1:?Falta la carpeta de salida}; version=${2:-0.1.0}
root=$(cd "$(dirname "$0")/.." && pwd); app="$out/Tijera.app"; limit_mb=30

swift build --package-path "$root" -c release --arch arm64 --product TijeraApp
bin=$(swift build --package-path "$root" -c release --arch arm64 --show-bin-path)

rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/TijeraApp" "$app/Contents/MacOS/Tijera"
strip -x "$app/Contents/MacOS/Tijera"
cp -R "$root/Sources/TijeraApp/Resources/"*.lproj "$app/Contents/Resources/"
[ -f "$root/Icon/Tijera.icns" ] && cp "$root/Icon/Tijera.icns" "$app/Contents/Resources/"
mkdir -p "$app/Contents/Resources/Models"
for model in "$root/Models/"*.mlpackage; do xcrun coremlcompiler compile "$model" "$app/Contents/Resources/Models" >/dev/null; done
cp "$root/Models/"LICENCIA* "$app/Contents/Resources/Models/"
# Lo que enseña «Acerca de Tijera».
cat > "$app/Contents/Resources/Credits.html" <<HTML
<meta charset="utf-8"><div style="font: 11px -apple-system; text-align: center">TIGER-DnR (Mohan Xu, Kai Li, Guo Chen, Xiaolin Hu), <a href="https://huggingface.co/JusperLee/TIGER-DnR">Apache 2.0</a><br>FluidAudio, <a href="https://github.com/FluidInference/FluidAudio">Apache 2.0</a><br>pyannote Community-1, <a href="https://huggingface.co/pyannote/speaker-diarization-community-1">CC BY 4.0</a><br>HTDemucs, <a href="https://github.com/facebookresearch/demucs">MIT</a></div>
HTML
[ "$(ls -d "$app/Contents/Resources/Models/"*.mlmodelc | wc -l)" -eq 3 ] || { echo "Faltan los modelos de sonido"; exit 1; }
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.yoseeep.tijera</string>
  <key>CFBundleName</key><string>Tijera</string>
  <key>CFBundleDisplayName</key><string>Tijera</string>
  <key>CFBundleExecutable</key><string>Tijera</string>
  <key>CFBundleIconFile</key><string>Tijera</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>${GITHUB_RUN_NUMBER:-1}</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>es</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.video</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>To record a correction over the voice in your video. Nothing leaves your Mac.</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Video</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.movie</string><string>org.matroska.mkv</string><string>org.webmproject.webm</string></array>
  </dict></array>
</dict></plist>
PLIST
# Sin este permiso, el modo protegido deja el micrófono en silencio.
codesign --force --options runtime --entitlements "$root/Tijera.entitlements" --sign - "$app"
codesign -d --entitlements - "$app" 2>/dev/null | grep -q audio-input || { echo "Falta el permiso del micrófono"; exit 1; }
codesign --verify --strict "$app"
size=$(du -sm "$app" | cut -f1)
echo "TAMAÑO de la app: $(du -sk "$app" | cut -f1) KB"
[ "$size" -le "$limit_mb" ] || { echo "La app pasa de $limit_mb MB"; exit 1; }
