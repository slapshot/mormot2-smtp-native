#!/usr/bin/env bash
# Standalone gate; synthetic fixtures only.
set -Eeuo pipefail
umask 077
ROOT="$(cd "$(dirname "$BASH_SOURCE")/.." && pwd)"
cd "$ROOT"
: "${MORMOT_DIR:?Set MORMOT_DIR to the pinned official checkout}"
MORMOT="$(realpath -e "$MORMOT_DIR")"
FPC="$(command -v "${FPC_BIN:-fpc}")"
source scripts/mormot-pin.env
PROFILE="${SMTP_PROFILE:-smoke}"
case "$PROFILE" in smoke|full) ;; *) echo "SMTP_PROFILE must be smoke or full" >&2; exit 2;; esac
mkdir -p build/evidence build/bin
exec 9>build/evidence/.smtp-gate.lock
flock -n 9 || { echo "SMTP gate already running" >&2; exit 1; }
EVIDENCE="$(mktemp -d "$ROOT/build/evidence/.smtp-$PROFILE.XXXXXX")"
ARCHIVE="$ROOT/build/evidence/SMTP-01AB-$PROFILE.tar.xz"
OUT="$ROOT/build/bin/$PROFILE"
publish() {
  local rc=$1 temp
  trap - EXIT
  if (( rc != 0 )); then printf '\n===== SMTP GATE FAIL (exit=%s) =====\n' "$rc" >> "$EVIDENCE/gate.log"; fi
  if find "$EVIDENCE" \( -type l -o -type f ! -name '*.log' ! -name '*.json' \) -print -quit | grep -q .; then
    echo "Unexpected evidence file: staging retained at $EVIDENCE" >&2; exit 1
  fi
  temp="$(mktemp "$ROOT/build/evidence/.archive.XXXXXX")"
  if tar -cJf "$temp" -C "$EVIDENCE" . && mv -f -- "$temp" "$ARCHIVE"; then
    chmod 600 "$ARCHIVE"
    rm -rf -- "$EVIDENCE"
    echo "===== PRIVATE EVIDENCE: $ARCHIVE ====="
    sha256sum "$ARCHIVE"
  else
    rm -f -- "$temp"; echo "Archive failed; staging retained" >&2; rc=1
  fi
  exit "$rc"
}
trap 'publish "$?"' EXIT
run() (
  set -Eeuo pipefail
  echo "===== SMTP-01AB $PROFILE ====="
  date -Is
  uname -srmo
  openssl version -a
  python3 --version
  git rev-parse HEAD
  git status --short --branch
  [[ "$("$FPC" -iV)" = '3.2.5' ]]
  [[ "$(git -C "$MORMOT" rev-parse HEAD)" = "$MORMOT_SHA" ]]
  [[ -z "$(git -C "$MORMOT" status --porcelain --untracked-files=no)" ]]
  [[ -z "$(git -C "$MORMOT" status --porcelain --untracked-files=all -- src)" ]]
  echo "FPC=$("$FPC" -iV) mORMot2=$MORMOT_SHA"
  sha256sum "$FPC"
  python3 scripts/preflight.py
  find src labs scripts -type f ! -path '*/__pycache__/*' -print0 | sort -z | xargs -0 sha256sum > "$EVIDENCE/input-hashes.log"
  rm -rf -- "$OUT"
  mkdir -p "$OUT/units"
  src="$MORMOT/src"
  cmd=("$FPC" -MDelphi -O1 -g -gl -gh -Tlinux -Px86_64 -Se10 -B)
  for dir in "$src" "$src/core" "$src/net"; do cmd+=("-Fi$dir"); done
  for dir in core crypt lib net app misc; do cmd+=("-Fu$src/$dir"); done
  if [[ -d "$MORMOT/static/x86_64-linux" ]]; then
    cmd+=("-Fl$MORMOT/static/x86_64-linux")
    find "$MORMOT/static/x86_64-linux" -maxdepth 1 -type f -print0 | sort -z | xargs -0 -r sha256sum > "$EVIDENCE/static-hashes.log"
  fi
  cmd+=("-Fu$ROOT/src" "-Fu$ROOT/labs/smtp-01" "-FU$OUT/units" "-FE$OUT" "-o$OUT/smtp-01" "$ROOT/labs/smtp-01/main.pas")
  printf ' %q' "${cmd[@]}"; printf '\n'
  "${cmd[@]}" 2>&1 | tee "$EVIDENCE/build.log"
  find "$OUT/units" -name '*.ppu' -printf '%f\n' | sort > "$EVIDENCE/compiled-units.log"
  if grep -Ei '^(mormot\.(db|orm|rest|soa)\.|.*sqlite)' "$EVIDENCE/compiled-units.log"; then
    echo "Unexpected persistence or service dependency" >&2; exit 1
  fi
  cd "$EVIDENCE"
  # SMTP_EVIDENCE_DIR: il runner TSynTests porta il cwd sulla directory
  # dell'eseguibile, quindi gli artefatti per-processo dei test nativi isolati
  # richiedono il percorso esplicito della directory di evidenza.
  SMTP_EVIDENCE_DIR="$EVIDENCE" HEAPTRC="log=$EVIDENCE/native-heap.log" \
    "$OUT/smtp-01" 2>&1 | tee native.log
  # Secret scan (M4-1, design §D.4): nessun materiale di credenziale nei log nativi
  if grep -Fq -e 'fixture-user' -e 'fixture-password' \
      -e 'Zml4dHVyZS1wYXNzd29yZA==' -e 'AGZpeHR1cmUtdXNlcgBmaXh0dXJlLXBhc3N3b3Jk' native.log; then
    echo "Credential-bearing literal found in native.log" >&2; exit 1
  fi
  python3 "$ROOT/scripts/preflight.py" --native-log native.log
  grep -E '^[[:space:]]*0 unfreed memory blocks' native-heap.log
  python3 "$ROOT/labs/smtp-01/wire_test.py" "$OUT/smtp-01" "$EVIDENCE" 2>&1 | tee wire.log
  python3 "$ROOT/labs/smtp-01/tls_test.py" "$OUT/smtp-01" "$EVIDENCE" 2>&1 | tee tls.log
  if [[ "$PROFILE" == full ]]; then
    python3 "$ROOT/labs/smtp-01/load_test.py" "$OUT/smtp-01" "$EVIDENCE/load-full" --full 2>&1 | tee load-full.log
    python3 "$ROOT/labs/smtp-01/load_test.py" "$OUT/smtp-01" "$EVIDENCE/load-nodelay" --nodelay-ab 2>&1 | tee load-nodelay.log
  else
    python3 "$ROOT/labs/smtp-01/load_test.py" "$OUT/smtp-01" "$EVIDENCE/load" 2>&1 | tee load.log
  fi
  echo "===== SMTP-01AB $PROFILE PASS ====="
)
run 2>&1 | tee "$EVIDENCE/gate.log"
