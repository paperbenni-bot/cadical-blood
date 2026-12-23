#!/bin/sh
# Sequential timing benchmark: the Blood solver vs the C++ CaDiCaL oracle.
#
#   tools/bench.sh [CNF...]
#
# With no arguments it benchmarks a fixed mixed list (repo test/cnf slow
# instances plus pigeonhole files generated on the fly).  Each instance is
# run alternately (Blood first on odd attempts) with a minimum of 3
# attempts (or 1 when the first attempt is >= 2 s on both), keeping the
# minimum time.  Prints one CSV row per instance:
#
#   instance,blood_s,cpp_s,blood_rc,cpp_rc
#
# Env: OURS=<solver binary> CADICAL=<cpp oracle> TIMEOUT=<seconds>
#      BLOOD=<blood> ATTEMPTS=<n> WORK=<scratch dir>
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
: "${CADICAL:=/tmp/opencode/bench-cpp/build/cadical}"
: "${TIMEOUT:=60}"
: "${BLOOD:=blood}"
: "${ATTEMPTS:=3}"
: "${WORK:=/tmp/cadical-blood-bench}"

mkdir -p "$WORK" || exit 1

if [ -z "${OURS:-}" ]; then
    OURS="$WORK/cadical-blood"
    ( cd "$root" && "$BLOOD" build -o "$OURS" ) || exit 1
fi
[ -x "$CADICAL" ] || { echo "bench: $CADICAL is not executable" >&2; exit 1; }

list="$WORK/files"
: > "$list"
if [ "$#" -gt 0 ]; then
    for arg in "$@"; do printf '%s\n' "$arg" >> "$list"; done
else
    # Pigeonhole PHP(n+1, n), UNSAT, a classic scaling check.
    for n in 4 5 6 7 8; do
        f="$WORK/php$n.cnf"
        if [ ! -f "$f" ]; then
            python3 - "$n" "$f" <<'PY'
import sys
n, path = int(sys.argv[1]), sys.argv[2]
pigeons, holes = n + 1, n
var = lambda p, h: p * holes + h + 1
lines = []
for p in range(pigeons):
    lines.append(" ".join(str(var(p, h)) for h in range(holes)) + " 0")
for h in range(holes):
    for p in range(pigeons):
        for q in range(p + 1, pigeons):
            lines.append(f"{ -var(p, h)} {-var(q, h)} 0")
open(path, "w").write(f"p cnf {pigeons*holes} {len(lines)}\n" + "\n".join(lines) + "\n")
PY
        fi
        printf '%s\n' "$f" >> "$list"
    done
    # Slow repository instances (UNSAT/SAT mixed).
    for f in prime65537 add64 add128 ph6; do
        [ -f "/home/benjamin/stuff/cadical/test/cnf/$f.cnf" ] &&
            printf '%s\n' "/home/benjamin/stuff/cadical/test/cnf/$f.cnf" >> "$list"
    done
fi

# Seconds with millisecond precision (usable as CSV field).
now() { date +%s%3N; }

run_once() { # binary instance -> prints "milliseconds rc"
    bin=$1 inst=$2
    start=$(now)
    timeout "$TIMEOUT" "$bin" -q "$inst" >/dev/null 2>&1
    rc=$?
    end=$(now)
    echo "$((end - start)) $rc"
}

echo "instance,blood_s,cpp_s,blood_rc,cpp_rc"
while IFS= read -r inst; do
    [ -f "$inst" ] || continue
    best_b=; best_c=; rc_b=; rc_c=
    attempt=1
    while [ "$attempt" -le "$ATTEMPTS" ]; do
        if [ $((attempt % 2)) -eq 1 ]; then
            rb=$(run_once "$OURS" "$inst"); rc=$(run_once "$CADICAL" "$inst")
        else
            rc=$(run_once "$CADICAL" "$inst"); rb=$(run_once "$OURS" "$inst")
        fi
        tb=${rb% *}; trc=${rb#* }; tc=${rc% *}; crc=${rc#* }
        if [ -z "$best_b" ] || [ "$tb" -lt "$best_b" ]; then best_b=$tb; rc_b=$trc; fi
        if [ -z "$best_c" ] || [ "$tc" -lt "$best_c" ]; then best_c=$tc; rc_c=$crc; fi
        # One attempt is enough when both already take >= 2 s.
        [ "$tb" -ge 2000 ] && [ "$tc" -ge 2000 ] && break
        attempt=$((attempt + 1))
    done
    # Milliseconds to seconds with 3 decimals.
    bs=$(awk "BEGIN { printf \"%.3f\", $best_b / 1000 }")
    cs=$(awk "BEGIN { printf \"%.3f\", $best_c / 1000 }")
    echo "$inst,$bs,$cs,$rc_b,$rc_c"
done < "$list"
