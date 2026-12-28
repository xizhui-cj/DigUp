#!/bin/bash
# Run the preview bundle with disposable fixtures, settings, models and index.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd -P)"
APP="$REPO/build.noindex/DigUp.app"
PLIST="$APP/Contents/Info.plist"
EXPECTED_ID="com.abdurrahim.DigUp.PortalPreview"
[[ -f "$PLIST" ]] || { echo "Build the preview app first." >&2; exit 1; }
ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
[[ "$ID" == "$EXPECTED_ID" ]] || { echo "Refusing to run bundle ID $ID; expected $EXPECTED_ID." >&2; exit 1; }

# Copy the model files so even a model download or replacement cannot alter the source.
SOURCE="${PREVIEW_MODELS:-$HOME/Library/Application Support/DigUp/Models}"
files=(embeddinggemma-2-Q8_0.gguf mmproj-embeddinggemma-2-Q8_0.gguf)
if [[ ! -f "$SOURCE/${files[0]}" || ! -f "$SOURCE/${files[1]}" ]]; then
  SOURCE="$HOME/.cache/huggingface/hub/models--ggml-org--embeddinggemma-2-GGUF/snapshots/bfcd298762cc34d0357ece5ebdd31791a3a374d8"
fi
for file in "${files[@]}"; do
  [[ -f "$SOURCE/$file" ]] || { echo "Missing model $SOURCE/$file; set PREVIEW_MODELS to a folder containing both files." >&2; exit 1; }
done

if pgrep -f "^$APP/Contents/MacOS/DigUp( |$)" >/dev/null; then
  open "$APP"
  exit 0
fi
mkdir -p "$REPO/.dev"
RUN="$(mktemp -d "$REPO/.dev/portal-preview.XXXXXX")"
mkdir -p "$RUN/Models" "$RUN/Files"
for file in "${files[@]}"; do
  cp -cL "$SOURCE/$file" "$RUN/Models/$file" 2>/dev/null || cp -L "$SOURCE/$file" "$RUN/Models/$file"
done
cat > "$RUN/Files/Observatory notes.txt" <<'EOF'
The observatory keeps a violetstone sample inside a glass cabinet.
The violetstone glows softly under the blue lamp during the evening inspection.
EOF
cat > "$RUN/Files/Garden journal.txt" <<'EOF'
The garden team planted rosemary beside the south wall on Monday.
The next watering is scheduled for the following morning.
EOF
cat > "$RUN/Files/Travel checklist.txt" <<'EOF'
Pack the train ticket, a notebook and a warm jacket for the mountain trip.
Confirm the departure time before leaving home.
EOF

cat > "$RUN/Files/寻梦 · 放映笔记.txt" <<'EOF'
寻梦环游记的展映安排在周五晚上。观影后讨论音乐、家庭和记忆。
EOF
cat > "$RUN/Files/课程安排.txt" <<'EOF'
本周的课程主题是电影叙事。请在周三之前阅读寻梦环游记的讨论提纲。
EOF

# Use an alternate shortcut while the installed app owns Shift-Command-Space.
# A unique defaults suite and explicit paths keep this run away from installed settings.
KEY=cmd+shift+space
if pgrep -f '^/Applications/DigUp[.]app/Contents/MacOS/DigUp( |$)' >/dev/null; then
  KEY=cmd+shift+option+space
fi
echo "Preview shortcut: $KEY"
SUITE="$EXPECTED_ID.$(/usr/bin/uuidgen)"
echo "Preview files and log: $RUN"
echo "Preview defaults suite: $SUITE"
open "$APP" --args -defaultsSuite "$SUITE" -indexDir "$RUN/index.noindex" \
  -modelsDir "$RUN/Models" -roots "$RUN/Files" -hotkey "$KEY" -onboarded YES \
  -debugWaitForIndex YES -debugPortalClicks "${PORTAL_PROBE:-NO}" -debugQuery violetstone -debugSnapshot "$RUN/demo"
