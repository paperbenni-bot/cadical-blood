#!/bin/sh
# Compare the Blood CLI against the C++ CaDiCaL oracle on DIMACS files and
# check every SAT witness line against the formula.
#
#   tools/oracle.sh [CNF_DIR_OR_FILE...]
#
# With no arguments it scans /home/benjamin/stuff/cadical/test/cnf.
# Env: OURS=<solver binary> CADICAL=<cpp oracle> TIMEOUT=<seconds> BLOOD=<blood>
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
: "${CADICAL:=/tmp/opencode/bench-cpp/build/cadical}"
: "${TIMEOUT:=10}"
: "${BLOOD:=blood}"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/cadical-oracle.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

if [ -z "${OURS:-}" ]; then
    OURS="$tmp/cadical-blood"
    ( cd "$root" && "$BLOOD" build -o "$OURS" ) || exit 1
fi
[ -x "$CADICAL" ] || { echo "oracle: $CADICAL is not executable" >&2; exit 1; }

if [ "$#" -eq 0 ]; then
    set -- /home/benjamin/stuff/cadical/test/cnf
fi

list="$tmp/files"
: > "$list"
for arg in "$@"; do
    if [ -d "$arg" ]; then
        for f in "$arg"/*.cnf; do
            [ -f "$f" ] && printf '%s\n' "$f" >> "$list"
        done
    else
        printf '%s\n' "$arg" >> "$list"
    fi
done

verdict() {
    case "$1" in
        10) echo SAT ;;
        20) echo UNSAT ;;
        0) echo UNKNOWN ;;
        124) echo TIMEOUT ;;
        *) echo "EXIT$1" ;;
    esac
}

check_witness() { # CNF WITNESS -> 0 when the witness satisfies every clause
    python3 - "$1" "$2" <<'PY'
import sys

cnf_path, witness_path = sys.argv[1], sys.argv[2]
value = {}
for line in open(witness_path, encoding="utf-8", errors="replace"):
    if not line.startswith("v"):
        continue
    for tok in line[1:].split():
        n = int(tok)
        if n == 0:
            continue
        var, val = abs(n), n > 0
        if var in value and value[var] != val:
            sys.exit(3)
        value[var] = val

satisfied = False
for line in open(cnf_path, encoding="utf-8", errors="replace"):
    line = line.strip()
    if not line or line[0] in "cp%":
        continue
    for tok in line.split():
        n = int(tok)
        if n == 0:
            if not satisfied:
                sys.exit(1)
            satisfied = False
        elif value.get(abs(n)) == (n > 0):
            satisfied = True
sys.exit(0)
PY
}

total=0 agree=0 mismatch=0 our_timeout=0 both_timeout=0 cpp_timeout=0 witness_ok=0 witness_bad=0
while IFS= read -r f; do
    total=$((total + 1))
    timeout "$TIMEOUT" "$OURS" "$f" > "$tmp/ours.out" 2> "$tmp/ours.err"
    orc=$?
    timeout "$TIMEOUT" "$CADICAL" "$f" > "$tmp/cpp.out" 2> /dev/null
    crc=$?
    if [ "$orc" -eq 124 ] && [ "$crc" -eq 124 ]; then
        both_timeout=$((both_timeout + 1))
        continue
    fi
    if [ "$orc" -eq 124 ]; then
        our_timeout=$((our_timeout + 1))
        printf 'timeout   %s (oracle: %s)\n' "$f" "$(verdict "$crc")"
        continue
    fi
    if [ "$crc" -eq 124 ]; then
        cpp_timeout=$((cpp_timeout + 1))
        printf 'oracle-timeout %s (ours: %s)\n' "$f" "$(verdict "$orc")"
        continue
    fi
    if [ "$orc" -ne "$crc" ]; then
        mismatch=$((mismatch + 1))
        printf 'MISMATCH  %s: ours=%s oracle=%s\n' "$f" "$(verdict "$orc")" "$(verdict "$crc")"
        continue
    fi
    agree=$((agree + 1))
    if [ "$orc" -eq 10 ]; then
        grep '^v' "$tmp/ours.out" > "$tmp/witness"
        if check_witness "$f" "$tmp/witness"; then
            witness_ok=$((witness_ok + 1))
        else
            witness_bad=$((witness_bad + 1))
            printf 'BAD WITNESS %s\n' "$f"
        fi
    fi
done < "$list"

printf '\nsummary: total=%d agree=%d mismatch=%d timeout(ours)=%d timeout(both)=%d oracle_timeout=%d witness_ok=%d witness_bad=%d\n' \
    "$total" "$agree" "$mismatch" "$our_timeout" "$both_timeout" "$cpp_timeout" "$witness_ok" "$witness_bad"

[ "$mismatch" -eq 0 ] && [ "$witness_bad" -eq 0 ]
