#!/usr/bin/env bash
set -Eeuo pipefail
HERE="$(cd "$(dirname "$BASH_SOURCE")" && pwd)"
PIN=3885b7762d47dac31295d4c5970d045732ca3371
[[ $# -eq 1 ]] || { echo "Usage: $0 NEW_PROJECT_DIRECTORY" >&2; exit 2; }
DEST="$1"
[[ ! -e "$DEST" && ! -L "$DEST" ]] || { echo "Destination exists: $DEST" >&2; exit 1; }
mkdir -p "$DEST"
DEST="$(realpath -e "$DEST")"
cp -a "$HERE/template/." "$DEST/"
git -C "$DEST" init -b main
git -C "$DEST" submodule add -- https://github.com/slapshot/mormot2-smtp-native.git dependencies/mormot2-smtp-native
DEP="$DEST/dependencies/mormot2-smtp-native"
git -C "$DEP" checkout --detach "$PIN"
printf '%s\n' "$PIN" > "$DEST/smtp.pin"
git -C "$DEST" add -- .gitignore .gitmodules smtp.pin README.md src scripts dependencies/mormot2-smtp-native
git -C "$DEST" commit -m "Initial independent SMTP consumer"
git -C "$DEST" submodule status
