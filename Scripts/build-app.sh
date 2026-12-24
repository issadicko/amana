#!/bin/bash
# Construit « dist/Amana.app », avec le relais de l'extension et l'extension elle-même.
# SIGN_IDENTITY="Developer ID Application: …" signe avec un certificat. Sans lui, la signature est locale (ad hoc).
# CONFIGURATION=debug OUTPUT=<dossier> construit la version de développement, pour les essais.
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${CONFIGURATION:-release}"
# UNIVERSAL=1 construit pour les puces Apple et Intel. Nécessaire pour une version à distribuer.
architectures=()
if [ -n "${UNIVERSAL:-}" ]; then architectures=(--arch arm64 --arch x86_64); fi
swift build -c "$configuration" ${architectures[@]+"${architectures[@]}"} --product Amana
swift build -c "$configuration" ${architectures[@]+"${architectures[@]}"} --product AmanaHost
binaries="$(swift build -c "$configuration" ${architectures[@]+"${architectures[@]}"} --show-bin-path)"
app="${OUTPUT:-dist}/Amana.app"
identity="${SIGN_IDENTITY:--}"

if [ ! -f Resources/AppIcon.icns ]; then
  iconset="$(mktemp -d)/AppIcon.iconset"
  swift Scripts/make-icon.swift "$iconset"
  iconutil -c icns "$iconset" -o Resources/AppIcon.icns
  for size in 16 32 128; do cp "$iconset/icon_${size}x${size}.png" "extension/icons/$size.png"; done
  sips -z 48 48 "$iconset/icon_128x128.png" --out extension/icons/48.png > /dev/null
  cp "$iconset/icon_256x256.png" docs/icon.png
fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binaries/Amana" "$binaries/AmanaHost" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp -R extension "$app/Contents/Resources/extension"
# La couleur d'accent s'applique quand Réglages Système > Apparence est sur « Multicolore ».
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 \
  --accent-color AccentColor --output-partial-info-plist "$(mktemp)" > /dev/null
# Retire les symboles locaux, qui contiennent les chemins du Mac où l'app est construite.
if [ "$configuration" = release ]; then strip -Sx "$app/Contents/MacOS/Amana" "$app/Contents/MacOS/AmanaHost"; fi
# Le relais d'abord : la signature de l'app couvre ensuite tout le paquet.
codesign --force --options runtime --identifier app.amana.host --sign "$identity" "$app/Contents/MacOS/AmanaHost"
codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
echo "Prêt : $app"
