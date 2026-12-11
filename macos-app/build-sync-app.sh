#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SWIFT_SRC="${SRC_DIR}/AIProfilesSync.swift"
APP_DIR="${HOME}/Applications/AI Profiles Sync.app"
BIN_PATH="${APP_DIR}/Contents/MacOS/AI Profiles Sync"
PLIST_PATH="${APP_DIR}/Contents/Info.plist"
AGENT_PLIST="${HOME}/Library/LaunchAgents/local.ai-profiles.sync-hud.plist"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "❌ swiftc not found. Please install Xcode Command Line Tools: xcode-select --install" >&2
  exit 1
fi

echo "==> Compiling native macOS app: ${APP_DIR} ..."
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources"

swiftc -O -framework Cocoa "${SWIFT_SRC}" -o "${BIN_PATH}"
chmod 755 "${BIN_PATH}"

cat > "${PLIST_PATH}" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>AI Profiles Sync</string>
  <key>CFBundleExecutable</key>
  <string>AI Profiles Sync</string>
  <key>CFBundleIdentifier</key>
  <string>local.ai-profiles.sync-hud</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>AI Profiles Sync</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

/usr/bin/xattr -dr com.apple.quarantine "${APP_DIR}" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "${APP_DIR}"
echo "  ✓ Built & signed ${APP_DIR}"

if [[ "${1:-}" == "--enable-login-item" ]]; then
  mkdir -p "${HOME}/Library/LaunchAgents"
  cat > "${AGENT_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.ai-profiles.sync-hud</string>
  <key>ProgramArguments</key>
  <array>
    <string>${BIN_PATH}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
</dict>
</plist>
EOF
  /bin/launchctl bootout "gui/$(id -u)/local.ai-profiles.sync-hud" 2>/dev/null || true
  /bin/launchctl bootstrap "gui/$(id -u)" "${AGENT_PLIST}" 2>/dev/null || /bin/launchctl load -w "${AGENT_PLIST}" 2>/dev/null || true
  echo "  ✓ Installed Login Item LaunchAgent: ${AGENT_PLIST}"
fi
