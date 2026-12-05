#!/usr/bin/env bash
set -euo pipefail

# Build Kickstarter.app (macOS release) locally and deploy it to Mac Mini over Tailscale SSH.
#
# Usage:
#   ./deploy.sh                  # build + deploy to worker@100.101.186.56
#   ./deploy.sh --skip-build     # deploy existing release build without rebuilding
#   MACMINI_HOST=worker@IP ./deploy.sh

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_HOST="${MACMINI_HOST:-worker@100.101.186.56}"
LOCAL_APP="${ROOT_DIR}/build/macos/Build/Products/Release/kickstarter.app"
REMOTE_APP="/Applications/Kickstarter.app"
SKIP_BUILD=false

for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=true ;;
    -h|--help)
      echo "Usage: $0 [--skip-build]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ "$SKIP_BUILD" != "true" ]]; then
  echo "==> Building Kickstarter.app (macOS release)..."
  (cd "$ROOT_DIR" && flutter build macos --release)
fi

if [[ ! -d "$LOCAL_APP" ]]; then
  echo "[-] Release app not found at: $LOCAL_APP" >&2
  exit 1
fi

echo "==> [${REMOTE_HOST}] Stopping running Kickstarter instance(s)..."
ssh "$REMOTE_HOST" 'bash -s' <<'EOF'
set -euo pipefail
uid="$(id -u)"
launchctl bootout "gui/${uid}/kickstarter" 2>/dev/null || true
pkill -TERM -if "Kickstarter.app/Contents/MacOS/kickstarter" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if ! pgrep -if "Kickstarter.app/Contents/MacOS/kickstarter" >/dev/null 2>&1; then
    break
  fi
  sleep 0.5
done
pkill -KILL -if "Kickstarter.app/Contents/MacOS/kickstarter" 2>/dev/null || true
EOF

echo "==> [${REMOTE_HOST}] Syncing ${REMOTE_APP}..."
rsync -az --delete "${LOCAL_APP}/" "${REMOTE_HOST}:${REMOTE_APP}/"

echo "==> [${REMOTE_HOST}] Clearing quarantine & launching Kickstarter..."
ssh "$REMOTE_HOST" 'bash -s' <<'EOF'
set -euo pipefail
uid="$(id -u)"
plist="${HOME}/Library/LaunchAgents/kickstarter.plist"
xattr -dr com.apple.quarantine /Applications/Kickstarter.app 2>/dev/null || true

if [[ -f "$plist" ]]; then
  launchctl bootstrap "gui/${uid}" "$plist" 2>/dev/null || launchctl kickstart -k "gui/${uid}/kickstarter"
else
  open -a /Applications/Kickstarter.app
fi

sleep 2
count="$(pgrep -if "Kickstarter.app/Contents/MacOS/kickstarter" | wc -l | tr -d ' ')"
echo "    Running Kickstarter processes: ${count}"
if [[ "$count" -ne 1 ]]; then
  echo "[-] Expected exactly 1 Kickstarter process, found ${count}" >&2
  pgrep -af -i kickstarter || true
  exit 1
fi
pgrep -af -i "Kickstarter.app/Contents/MacOS/kickstarter"
EOF

echo "==> Deploy complete."
