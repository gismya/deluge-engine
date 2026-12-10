#!/bin/sh
# The Runner target's last build phase (spec §12): copies the Engine into the app bundle at
# Contents/MacOS/deluge-engine and signs it ad hoc, so Xcode's ad hoc signature of the bundle covers it. The GUI
# starts the Engine from there by absolute path (EngineBackend.resolveExecutablePath).
#
# The Engine comes from $DELUGE_ENGINE_BUILD/deluge-engine, by default build/release/ at the repo root. Without one
# the app builds with no Engine inside (the removed GUI-only CI job did that) and says so at start; tools/run_app.py builds
# the Engine first.
set -eu

build_dir="${DELUGE_ENGINE_BUILD:-$PROJECT_DIR/../../build/release}"
src="$build_dir/deluge-engine"
dest="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH/deluge-engine"

if [ ! -f "$src" ]; then
  echo "warning: no Engine at $src, so the app has none inside. Build it first (python3 tools/run_app.py does)."
  # A stale Engine from an earlier build would not match this one.
  if [ -e "$dest" ]; then unlink "$dest"; fi
  exit 0
fi

ditto "$src" "$dest"
codesign --force --sign - --timestamp=none --identifier "$PRODUCT_BUNDLE_IDENTIFIER.engine" "$dest"
echo "embedded $src as $dest"
