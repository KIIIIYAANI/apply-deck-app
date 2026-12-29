#!/bin/bash
# Builds "Apply Deck.app" (uses the Swift tools already on this Mac, works offline).
# Usage: deck/build.sh            -> builds Apply Deck.app in the project folder. Keep the app there: it uses the files next to it.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
app="$root/Apply Deck.app"
command -v swiftc >/dev/null || { echo "Install Apple's command line tools first: xcode-select --install"; exit 1; }
node_path="$(command -v node || true)"
[ -n "$node_path" ] || { echo "Install Node.js 20 or newer first: https://nodejs.org"; exit 1; }
[ -d "$root/node_modules" ] || (cd "$root" && npm install --omit=dev)
tmp="$(mktemp -d)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -parse-as-library -o "$app/Contents/MacOS/Apply Deck" "$here/main.swift" "$here/portal.swift" "$here/records.swift" "$here/questions.swift" "$here/details.swift" "$here/coach.swift" "$here/aisettings.swift" "$here/intro.swift" "$here/privacy.swift" "$here/anyjob.swift" "$here/applied.swift" "$here/answers.swift" "$here/questionhelp.swift" "$here/browse.swift" "$here/formanswers.swift" "$here/setup.swift" "$here/career.swift" -framework SwiftUI -framework AppKit -framework WebKit -framework Security

# icon: a document with a little arrow, drawn in code
cat > "$tmp/icon.swift" <<'SWIFT'
import Cocoa
let s: CGFloat = 1024
let img = NSImage(size: NSSize(width: s, height: s))
img.lockFocus()
let bg = NSBezierPath(roundedRect: NSRect(x: 80, y: 80, width: 864, height: 864), xRadius: 190, yRadius: 190)
NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.42, blue: 0.95, alpha: 1), ending: NSColor(calibratedRed: 0.36, green: 0.20, blue: 0.80, alpha: 1))!.draw(in: bg, angle: -60)
let page = NSBezierPath(roundedRect: NSRect(x: 300, y: 230, width: 400, height: 520), xRadius: 40, yRadius: 40)
NSColor.white.setFill(); page.fill()
NSColor(calibratedWhite: 0.75, alpha: 1).setFill()
for i in 0..<5 { NSBezierPath(roundedRect: NSRect(x: 360, y: 620 - CGFloat(i) * 70, width: i == 4 ? 160 : 280, height: 26), xRadius: 13, yRadius: 13).fill() }
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 640, y: 330)); arrow.line(to: NSPoint(x: 820, y: 330)); arrow.line(to: NSPoint(x: 820, y: 260))
arrow.line(to: NSPoint(x: 930, y: 380)); arrow.line(to: NSPoint(x: 820, y: 500)); arrow.line(to: NSPoint(x: 820, y: 430))
arrow.line(to: NSPoint(x: 640, y: 430)); arrow.close()
NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.20, alpha: 1).setFill(); arrow.fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT
swiftc -o "$tmp/icon" "$tmp/icon.swift" -framework Cocoa
"$tmp/icon" "$tmp/icon.png"
mkdir "$tmp/i.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$tmp/icon.png" --out "$tmp/i.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$tmp/icon.png" --out "$tmp/i.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$tmp/i.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp "$here/engine.js" "$app/Contents/Resources/engine.js"   # the form engine the Apply Portal runs inside each page

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Apply Deck</string>
  <key>CFBundleDisplayName</key><string>Apply Deck</string>
  <key>CFBundleIdentifier</key><string>local.resumegen.applydeck</string>
  <key>CFBundleExecutable</key><string>Apply Deck</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>ResumeGenRoot</key><string>$root</string>
  <key>NodePath</key><string>$node_path</string>
</dict></plist>
EOF
codesign --force --deep --sign - "$app" >/dev/null 2>&1 || true
rm -rf "$tmp"
echo "Built: $app"
