#!/bin/zsh
# Builds dist/Vigil.app. Only Command Line Tools are needed
set -e; cd "${0:A:h}"
swift build -c release --product Vigil
app=dist/Vigil.app; rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources}
cp .build/release/Vigil $app/Contents/MacOS/Vigil
cp -R sdk visuals templates skills AGENTS.md assets/AppIcon.icns $app/Contents/Resources/
cat > $app/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.vigil.Vigil</string>
  <key>CFBundleName</key><string>Vigil</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Vigil</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string><string>de</string><string>es</string><string>fr</string><string>it</string><string>ja</string><string>ko</string><string>pl</string><string>pt-BR</string><string>tr</string><string>uk</string><string>zh-Hans</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Vigil shows the terminal tab where the selected agent is running.</string>
</dict></plist>
P
# Signing for this computer. To hand out to others, a Developer ID certificate is needed
# macOS shows this permission text itself, so its translation has to be in the bundle
mkdir -p $app/Contents/Resources/ru.lproj && echo 'NSAppleEventsUsageDescription = "Vigil показывает вкладку терминала, в которой работает выбранный агент.";' > $app/Contents/Resources/ru.lproj/InfoPlist.strings
codesign --force --sign - $app
echo "Done: $PWD/$app"
