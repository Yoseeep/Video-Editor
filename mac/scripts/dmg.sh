#!/bin/bash
# Crea Tijera.dmg con la app y un acceso a Aplicaciones. Uso: dmg.sh <Tijera.app> <salida.dmg>
set -euo pipefail
app=$1; dmg=$2; folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
cp -R "$app" "$folder/"
ln -s /Applications "$folder/Applications"
hdiutil create -volname Tijera -srcfolder "$folder" -ov -format UDZO "$dmg" >/dev/null
hdiutil verify "$dmg" >/dev/null
echo "Creado $dmg ($(du -k "$dmg" | cut -f1) KB)"
