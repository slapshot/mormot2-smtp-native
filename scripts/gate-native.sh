#!/usr/bin/env bash
# Gate nativo zero-Python: preflight nativo autoqualificato, build, suite nativa,
# HeapTrc di suite e per processo, audit delle unit compilate, evidenza archiviata.
# Gli oracoli Python restano nel gate comparativo scripts/gate.sh fino alla review
# indipendente di parità; questo script non ne invoca alcuno e lo autoverifica.
#
# Console output standard (AGENTS.md): colore su TTY, HB_GATE_COLOR=auto|always|never
# e NO_COLOR; il rendering avviene solo dopo tee, quindi l'evidenza resta senza ANSI;
# i renderer annidati sono disabilitati; pipefail e stato reale preservati.
set -Eeuo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELF="$ROOT/scripts/gate-native.sh"
cd "$ROOT"
: "${MORMOT_DIR:?Set MORMOT_DIR to the pinned official checkout}"
MORMOT="$(realpath -e "$MORMOT_DIR")"
FPC="$(command -v "${FPC_BIN:-fpc}")"
source scripts/mormot-pin.env

color_mode="${HB_GATE_COLOR:-auto}"
use_color=0
case "$color_mode" in
  always) use_color=1 ;;
  never) use_color=0 ;;
  auto) [[ -t 1 && -z "${NO_COLOR:-}" ]] && use_color=1 ;;
  *) echo "HB_GATE_COLOR must be auto, always or never" >&2; exit 2 ;;
esac

render() {
  if (( ! use_color )); then
    cat
    return
  fi
  awk -v red=$'\033[1;31m' -v green=$'\033[1;32m' -v yellow=$'\033[1;33m' \
      -v blue=$'\033[1;34m' -v cyan=$'\033[1;36m' -v gray=$'\033[0;37m' \
      -v reset=$'\033[0m' '
  {
    c = ""
    if ($0 ~ /FAIL|Fatal|[Ee]rror:/) c = red
    else if ($0 ~ /PASS|passed successfully/) c = green
    else if ($0 ~ /^=====/) c = cyan
    else if ($0 ~ /[Ww]arning/) c = yellow
    else if ($0 ~ /assertions|unfreed|lines compiled|Total|sha256|RESULT/) c = blue
    else if ($0 ~ /^Compiling |^Linking /) c = gray
    if (c == "") print $0
    else printf "%s%s%s\n", c, $0, reset
    fflush()
  }'
}

mkdir -p build/evidence build/bin
exec 9>build/evidence/.smtp-native-gate.lock
flock -n 9 || { echo "SMTP native gate already running" >&2; exit 1; }
EVIDENCE="$(mktemp -d "$ROOT/build/evidence/.smtp-native.XXXXXX")"
ARCHIVE="$ROOT/build/evidence/SMTP-NATIVE.tar.xz"
OUT="$ROOT/build/bin/native"

publish() {
  local rc=$1 temp
  trap - EXIT
  if (( rc != 0 )); then
    printf '\n===== SMTP NATIVE GATE FAIL (exit=%s) =====\n' "$rc" >> "$EVIDENCE/gate.log"
    printf '\n===== SMTP NATIVE GATE FAIL (exit=%s) =====\n' "$rc" >&2
  fi
  if find "$EVIDENCE" \( -type l -o -type f ! -name '*.log' ! -name '*.json' \) -print -quit | grep -q .; then
    echo "Unexpected evidence file: staging retained at $EVIDENCE" >&2
    exit 1
  fi
  temp="$(mktemp "$ROOT/build/evidence/.archive.XXXXXX")"
  if tar -cJf "$temp" -C "$EVIDENCE" . && mv -f -- "$temp" "$ARCHIVE"; then
    chmod 600 "$ARCHIVE"
    rm -rf -- "$EVIDENCE"
    echo "===== PRIVATE EVIDENCE: $ARCHIVE ====="
    sha256sum "$ARCHIVE"
  else
    rm -f -- "$temp"
    echo "Archive failed; staging retained" >&2
    rc=1
  fi
  exit "$rc"
}
trap 'publish "$?"' EXIT

# Ogni fase: output grezzo nel log di fase e nel flusso del gate, stato reale dal
# primo elemento della pipe. Il colore è applicato una sola volta, dopo il tee
# complessivo, così nessun log di evidenza contiene ANSI.
phase() {
  local label="$1" rc=0
  shift
  "$@" 2>&1 | tee "$EVIDENCE/$label.log"
  rc=${PIPESTATUS[0]}
  if (( rc != 0 )); then
    echo "Phase $label failed with exit $rc" >&2
  fi
  return "$rc"
}

# Renderer annidati disabilitati: i figli non devono colorare l'evidenza.
export NO_COLOR=1

run() (
  set -Eeuo pipefail
  echo "===== SMTP NATIVE GATE ====="
  date -Is
  uname -srmo
  echo "HB_GATE_COLOR=$color_mode use_color=$use_color"
  git rev-parse HEAD
  git status --short --branch
  [[ "$("$FPC" -iV)" = '3.2.5' ]]
  [[ "$(git -C "$MORMOT" rev-parse HEAD)" = "$MORMOT_SHA" ]]
  [[ -z "$(git -C "$MORMOT" status --porcelain --untracked-files=no)" ]]
  [[ -z "$(git -C "$MORMOT" status --porcelain --untracked-files=all -- src)" ]]
  echo "FPC=$("$FPC" -iV) mORMot2=$MORMOT_SHA"
  sha256sum "$FPC"

  # Autoverifica zero-Python: nessuna invocazione nel corpo eseguibile dello
  # script. Il token è composto per concatenazione perché il letterale non
  # compaia nel file e la verifica non intercetti se stessa.
  token="py""thon"
  if grep -vE '^[[:space:]]*#' "$SELF" |
     grep -qE "(^|[^A-Za-z0-9_./-])${token}[0-9.]*([^A-Za-z0-9_./-]|$)"; then
    echo "Python invocation found in gate-native.sh" >&2
    exit 1
  fi
  echo "===== ZERO PYTHON SELF-AUDIT PASS ====="

  rm -rf -- "$OUT"
  mkdir -p "$OUT/units-preflight" "$OUT/units-suite"
  src="$MORMOT/src"
  cmd=("$FPC" -MDelphi -O1 -g -gl -gh -Tlinux -Px86_64 -Se10 -B)
  for dir in "$src" "$src/core" "$src/net"; do cmd+=("-Fi$dir"); done
  for dir in core crypt lib net app misc; do cmd+=("-Fu$src/$dir"); done
  if [[ -d "$MORMOT/static/x86_64-linux" ]]; then
    cmd+=("-Fl$MORMOT/static/x86_64-linux")
    find "$MORMOT/static/x86_64-linux" -maxdepth 1 -type f -print0 |
      sort -z | xargs -0 -r sha256sum > "$EVIDENCE/static-hashes.log"
  fi

  phase build-preflight "${cmd[@]}" -FU"$OUT/units-preflight" -FE"$OUT" \
    -osmtp-preflight "$ROOT/scripts/smtp-preflight.lpr"
  phase build-suite "${cmd[@]}" -Fu"$ROOT/src" -Fu"$ROOT/labs/smtp-01" \
    -FU"$OUT/units-suite" -FE"$OUT" -osmtp-01 "$ROOT/labs/smtp-01/main.pas"

  find "$OUT/units-suite" -name '*.ppu' -printf '%f\n' | sort > "$EVIDENCE/compiled-units.log"
  if grep -Ei '^(mormot\.(db|orm|rest|soa)\.|.*sqlite)' "$EVIDENCE/compiled-units.log"; then
    echo "Unexpected persistence or service dependency" >&2
    exit 1
  fi

  phase preflight-self-test env HEAPTRC="log=$EVIDENCE/preflight-heap.log" \
    "$OUT/smtp-preflight" --self-test
  grep -qE '^[[:space:]]*0 unfreed memory blocks' "$EVIDENCE/preflight-heap.log" ||
    { echo "Preflight self-test heap not clean" >&2; exit 1; }
  # Ogni fase del preflight ha il proprio report HeapTrc: senza, il dump su stderr
  # a fine processo si intreccia con l'output della fase e ne tronca la coda.
  phase preflight-source env HEAPTRC="log=$EVIDENCE/preflight-source-heap.log" \
    "$OUT/smtp-preflight" --root "$ROOT" --source
  grep -qE '^[[:space:]]*0 unfreed memory blocks' "$EVIDENCE/preflight-source-heap.log" ||
    { echo "Preflight source heap not clean" >&2; exit 1; }

  find src labs scripts -type f ! -path '*/__pycache__/*' -print0 |
    sort -z | xargs -0 sha256sum > "$EVIDENCE/input-hashes.log"

  cd "$EVIDENCE"
  phase native-suite env SMTP_EVIDENCE_DIR="$EVIDENCE" \
    HEAPTRC="log=$EVIDENCE/native-heap.log" "$OUT/smtp-01"
  # Nessuna credenziale fittizia nei log nativi, come nel gate comparativo.
  if grep -Fq -e 'fixture-user' -e 'fixture-password' \
      -e 'Zml4dHVyZS1wYXNzd29yZA==' -e 'AGZpeHR1cmUtdXNlcgBmaXh0dXJlLXBhc3N3b3Jk' \
      native-suite.log; then
    echo "Credential-bearing literal found in native-suite.log" >&2
    exit 1
  fi
  grep -E '^[[:space:]]*0 unfreed memory blocks' native-heap.log
  for heap in native-*-heap.log; do
    [[ -e "$heap" ]] || { echo "No per-child heap report" >&2; exit 1; }
    grep -qE '^[[:space:]]*0 unfreed memory blocks' "$heap" ||
      { echo "Per-child heap not clean: $heap" >&2; exit 1; }
  done
  phase native-completeness env HEAPTRC="log=$EVIDENCE/preflight-completeness-heap.log" \
    "$OUT/smtp-preflight" --native-log "$EVIDENCE/native-suite.log"
  grep -qE '^[[:space:]]*0 unfreed memory blocks' \
    "$EVIDENCE/preflight-completeness-heap.log" ||
    { echo "Preflight completeness heap not clean" >&2; exit 1; }

  total="$(grep -oE 'Total assertions failed for all test suits: +0 / [0-9,]+' native-suite.log |
    grep -oE '[0-9,]+$' | tr -d ',')"
  children="$(find . -maxdepth 1 -name 'native-*-heap.log' | wc -l)"
  [[ -n "$total" && "$children" -gt 0 ]] || {
    echo "Cannot summarize native results (total='$total' children=$children)" >&2
    exit 1
  }
  echo "SMTP_NATIVE_RESULT python_used=0 assertions=$total failed=0 child_heap_reports=$children"
  echo "===== SMTP NATIVE GATE PASS ====="
)
run 2>&1 | tee "$EVIDENCE/gate.log" | render
