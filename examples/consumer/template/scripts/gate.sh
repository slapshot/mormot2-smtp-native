#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
cd "$(dirname "$BASH_SOURCE")/.."
ROOT="$PWD"
: "${MORMOT_DIR:?Set MORMOT_DIR}"
MORMOT="$(realpath -e "$MORMOT_DIR")"
FPC="$(command -v "${FPC_BIN:-fpc}")"
DEP="$ROOT/dependencies/mormot2-smtp-native"
PIN="$(cat smtp.pin)"
[[ "$(git -C "$DEP" rev-parse HEAD)" == "$PIN" ]]
[[ "$(git ls-tree HEAD dependencies/mormot2-smtp-native | awk '{print $3}')" == "$PIN" ]]
[[ -z "$(git -C "$DEP" status --porcelain)" ]]
source "$DEP/scripts/mormot-pin.env"
[[ "$(git -C "$MORMOT" rev-parse HEAD)" == "$MORMOT_SHA" ]]
[[ -z "$(git -C "$MORMOT" status --porcelain --untracked-files=no)" ]]
[[ "$("$FPC" -iV)" == 3.2.5 ]]
mkdir -p build/evidence
OUT="$ROOT/build/bin"
E="$(mktemp -d "$ROOT/build/evidence/.consumer.XXXXXX")"
archive() {
  local rc=$? tmp
  trap - EXIT
  tmp="$(mktemp "$ROOT/build/evidence/.archive.XXXXXX")"
  tar -cJf "$tmp" -C "$E" . && mv -f "$tmp" "$ROOT/build/evidence/SMTP-01C.tar.xz" || exit 1
  rm -rf "$E"
  echo "Evidence: $ROOT/build/evidence/SMTP-01C.tar.xz"
  exit "$rc"
}
trap archive EXIT
(
  set -Eeuo pipefail
  git rev-parse HEAD
  git submodule status
  echo "FPC=$("$FPC" -iV) mORMot2=$MORMOT_SHA"
  rm -rf "$OUT"; mkdir -p "$OUT/units"
  src="$MORMOT/src"
  cmd=("$FPC" -MDelphi -O1 -g -gl -gh -Tlinux -Px86_64 -Se10 -B)
  for dir in "$src" "$src/core" "$src/net"; do cmd+=("-Fi$dir"); done
  for dir in core crypt lib net app misc; do cmd+=("-Fu$src/$dir"); done
  cmd+=("-Fl$MORMOT/static/x86_64-linux" "-Fu$DEP/src" "-FU$OUT/units" "-FE$OUT" "-o$OUT/smtp-demo" "$ROOT/src/smtp-demo.pas")
  "${cmd[@]}" 2>&1 | tee "$E/build.log"
  python3 "$ROOT/scripts/fixture.py" "$OUT/smtp-demo" "$E"
  echo "===== SMTP-01C PASS ====="
) 2>&1 | tee "$E/gate.log"
