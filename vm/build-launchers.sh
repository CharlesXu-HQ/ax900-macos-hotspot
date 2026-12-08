#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for action in start stop; do
  if test "$action" = start; then label='启动 AX900 热点'; else label='停止 AX900 热点'; fi
  app="$HOME/Desktop/$label.app"
  osacompile -o "$app" "$action-hotspot.applescript"
  plutil -replace CFBundleIdentifier -string "local.ax900.hotspot.$action" "$app/Contents/Info.plist"
  plutil -replace AX900ControllerPath -string "$PWD/hotspot.py" "$app/Contents/Info.plist"
  codesign --force --sign - "$app"
done
