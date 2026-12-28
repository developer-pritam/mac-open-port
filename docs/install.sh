#!/bin/sh
# Installs the latest PortBar into /Applications:
#   curl -fsSL https://portbar.developerpritam.in/install.sh | sh
# A copy fetched with curl is not quarantined, so macOS opens it without the "unidentified developer" warning.
set -eu

URL="https://github.com/developer-pritam/mac-open-port/releases/latest/download/PortBar.zip"
# A folder in the system's temporary area: macOS clears it on its own.
TMP=$(mktemp -d)

echo "Downloading PortBar…"
curl -fsSL "$URL" -o "$TMP/PortBar.zip"
ditto -x -k "$TMP/PortBar.zip" "$TMP/new"
[ -d "$TMP/new/PortBar.app" ] || { echo "The download did not contain PortBar.app" >&2; exit 1; }

DEST=/Applications
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }

pkill -x PortBar 2>/dev/null || true
# Move any older copy out of the way instead of overwriting it in place.
[ -e "$DEST/PortBar.app" ] && mv "$DEST/PortBar.app" "$TMP/previous.app"
ditto "$TMP/new/PortBar.app" "$DEST/PortBar.app"
open "$DEST/PortBar.app"
echo "PortBar is installed in $DEST and running."
