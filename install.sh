#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_BIN_DIR="$HOME/.ai-profiles/bin"
TARGET_SRC_DIR="$HOME/.ai-profiles/src"
LOCAL_BIN_DIR="$HOME/.local/bin"

[[ "$(uname -s)" == "Darwin" ]] || { echo "Error: macOS (Darwin) only." >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "Error: python3 is required." >&2; exit 1; }

python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' || {
  echo "Error: Python 3.9+ is required." >&2
  exit 1
}

mkdir -p "$TARGET_BIN_DIR" "$TARGET_SRC_DIR" "$LOCAL_BIN_DIR"
chmod 700 "$HOME/.ai-profiles"

install -m 0755 "$REPO_DIR/bin/codex-profile" "$TARGET_BIN_DIR/codex-profile"
install -m 0755 "$REPO_DIR/bin/agy-profile" "$TARGET_BIN_DIR/agy-profile"
install -m 0755 "$REPO_DIR/bin/ai-switcher" "$TARGET_BIN_DIR/ai-switcher"

if [[ -d "$REPO_DIR/macos-app/sync-app" ]]; then
  mkdir -p "$TARGET_SRC_DIR/sync-app"
  install -m 0644 "$REPO_DIR/macos-app/sync-app/"*.swift "$TARGET_SRC_DIR/sync-app/"
  install -m 0755 "$REPO_DIR/macos-app/build-sync-app.sh" "$TARGET_SRC_DIR/build-sync-app.sh"
elif [[ -f "$REPO_DIR/macos-app/AIProfilesSync.swift" ]]; then
  install -m 0644 "$REPO_DIR/macos-app/AIProfilesSync.swift" "$TARGET_SRC_DIR/AIProfilesSync.swift"
  install -m 0755 "$REPO_DIR/macos-app/build-sync-app.sh" "$TARGET_SRC_DIR/build-sync-app.sh"
fi

ln -sfn "$TARGET_BIN_DIR/codex-profile" "$LOCAL_BIN_DIR/codex-profile"
ln -sfn "$TARGET_BIN_DIR/agy-profile" "$LOCAL_BIN_DIR/agy-profile"
ln -sfn "$TARGET_BIN_DIR/ai-switcher" "$LOCAL_BIN_DIR/ai-switcher"

echo "✓ Installed codex-profile, agy-profile & ai-switcher to $TARGET_BIN_DIR"
echo "✓ Symlinked into $LOCAL_BIN_DIR"

if [[ "${1:-}" == "--with-sync-app" ]]; then
  bash "$TARGET_SRC_DIR/build-sync-app.sh" --enable-login-item
fi

echo ""
echo "Next steps:"
echo "  1. Dual launch (Codex)      : $TARGET_BIN_DIR/codex-profile init 2 && $TARGET_BIN_DIR/codex-profile launch 2"
echo "  2. Antigravity keychain test: $TARGET_BIN_DIR/agy-profile test-keychain 2"
echo "  3. Dual launch (Antigravity): $TARGET_BIN_DIR/agy-profile init 2 && $TARGET_BIN_DIR/agy-profile launch 2"
echo "  4. Dual-mode App v2.0.0     : bash $TARGET_SRC_DIR/build-sync-app.sh --enable-login-item"
echo "  5. Single-instance switcher : $TARGET_BIN_DIR/ai-switcher seed 2 && $TARGET_BIN_DIR/ai-switcher mode switcher"
