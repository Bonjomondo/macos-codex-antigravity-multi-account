#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_BIN_DIR="$HOME/.ai-profiles/bin"
TARGET_SRC_DIR="$HOME/.ai-profiles/src"
LOCAL_BIN_DIR="$HOME/.local/bin"

[[ "$(uname -s)" == "Darwin" ]] || { echo "Error: macOS (Darwin) only." >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "Error: python3 is required." >&2; exit 1; }

python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' || {
  echo "Error: Python 3.11+ is required (for built-in tomllib)." >&2
  exit 1
}

mkdir -p "$TARGET_BIN_DIR" "$TARGET_SRC_DIR" "$LOCAL_BIN_DIR"
chmod 700 "$HOME/.ai-profiles"

install -m 0755 "$REPO_DIR/bin/codex-profile" "$TARGET_BIN_DIR/codex-profile"
install -m 0755 "$REPO_DIR/bin/agy-profile" "$TARGET_BIN_DIR/agy-profile"
if [[ -f "$REPO_DIR/macos-app/AIProfilesSync.swift" ]]; then
  install -m 0644 "$REPO_DIR/macos-app/AIProfilesSync.swift" "$TARGET_SRC_DIR/AIProfilesSync.swift"
  install -m 0755 "$REPO_DIR/macos-app/build-sync-app.sh" "$TARGET_SRC_DIR/build-sync-app.sh"
fi

ln -sfn "$TARGET_BIN_DIR/codex-profile" "$LOCAL_BIN_DIR/codex-profile"
ln -sfn "$TARGET_BIN_DIR/agy-profile" "$LOCAL_BIN_DIR/agy-profile"

echo "✓ Installed codex-profile & agy-profile to $TARGET_BIN_DIR"
echo "✓ Symlinked into $LOCAL_BIN_DIR"

if [[ "${1:-}" == "--with-sync-app" ]]; then
  bash "$TARGET_SRC_DIR/build-sync-app.sh" --enable-login-item
fi

echo ""
echo "Next steps:"
echo "  1. Codex dual launch        : $TARGET_BIN_DIR/codex-profile init 2 && $TARGET_BIN_DIR/codex-profile launch 2"
echo "  2. Antigravity keychain test: $TARGET_BIN_DIR/agy-profile test-keychain 2"
echo "  3. Antigravity dual launch  : $TARGET_BIN_DIR/agy-profile init 2 && $TARGET_BIN_DIR/agy-profile launch 2"
echo "  4. Floating sync HUD (opt)  : bash $TARGET_SRC_DIR/build-sync-app.sh --enable-login-item"
