#!/bin/sh
# Differential fuzzing for the Blood SAT solver against the C++ CaDiCaL
# oracle, across seeded CNF families, plus a replay of CaDiCaL's test suite.
#
#   tools/fuzz.sh                    # 65 instances/family + replay (605 runs)
#   tools/fuzz.sh --seeds 200        # more instances per family
#   tools/fuzz.sh --replay-only      # only the 85 test/cnf files
#   tools/fuzz.sh --skip-replay      # only the generated families
#   tools/fuzz.sh --families xor,empty
#
# Every generated instance is a pure function of (family, seed); the corpus
# is emitted by tools/fuzz.blood (`FUZZ_OUT` test hook), so a failure is
# reproduced by its family and seed alone.
#
# Env: OURS=<solver binary> CADICAL=<cpp oracle> TIMEOUT=<ours, seconds>
#      ORACLE_TIMEOUT=<seconds> REPLAY_TIMEOUT=<seconds> BLOOD=<blood>
#      SEEDS=<instances/family> FAILURES=<dir> WORK=<dir> KEEP=<0|1>
set -u

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
: "${CADICAL:=/tmp/opencode/bench-cpp/build/cadical}"
: "${BLOOD:=blood}"
: "${TIMEOUT:=5}"
: "${ORACLE_TIMEOUT:=10}"
: "${REPLAY_TIMEOUT:=15}"
: "${SEEDS:=65}"
: "${FAILURES:=/tmp/opencode/bp3-fuzz-failures}"
: "${WORK:=/tmp/opencode/bp3-fuzz-work}"
: "${KEEP:=0}"

seeds=$SEEDS
families=
replay=1
while [ $# -gt 0 ]; do
    case "$1" in
        --seeds) seeds=$2; shift 2 ;;
        --seeds=*) seeds=${1#*=}; shift ;;
        --families) families=$2; shift 2 ;;
        --families=*) families=${1#*=}; shift ;;
        --timeout) TIMEOUT=$2; shift 2 ;;
        --replay-only) replay=2; shift ;;
        --skip-replay) replay=0; shift ;;
        --keep) KEEP=1; shift ;;
        -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "fuzz: unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -x "$CADICAL" ] || { echo "fuzz: oracle $CADICAL is not executable" >&2; exit 1; }
[ -x "$BLOOD" ] || command -v "$BLOOD" > /dev/null || { echo "fuzz: no blood on PATH" >&2; exit 1; }

rm -rf "$WORK"
mkdir -p "$WORK/out" "$WORK/corpus"
if [ "$KEEP" -eq 0 ]; then rm -rf "$FAILURES"; fi
mkdir -p "$FAILURES"

# --- helper programs -------------------------------------------------------

cat > "$WORK/check_witness.py" <<'PY'
import sys

def parse_witness(text):
    value = {}
    for line in text.splitlines():
        if not line.startswith("v"):
            continue
        for tok in line[1:].split():
            n = int(tok)
            if n == 0:
                continue
            var, val = abs(n), n > 0
            if var in value and value[var] != val:
                return None
            value[var] = val
    return value

def main():
    cnf_path, witness_path = sys.argv[1], sys.argv[2]
    value = parse_witness(open(witness_path, encoding="utf-8", errors="replace").read())
    if value is None:
        return 3  # contradictory witness
    satisfied = False
    for line in open(cnf_path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line[0] in "cp%":
            continue
        for tok in line.split():
            n = int(tok)
            if n == 0:
                if not satisfied:
                    return 1  # clause falsified
                satisfied = False
            elif value.get(abs(n)) == (n > 0):
                satisfied = True
    return 0

sys.exit(main())
PY

cat > "$WORK/minimize.py" <<'PY'
# Greedy clause/literal minimization while a differential property holds.
#   minimize.py MODE IN.cnf OUT.cnf OURS CADICAL TIMEOUT
# MODE is `mismatch` (verdicts differ) or `witness` (ours says SAT but the
# witness falsifies a clause).
import subprocess
import sys
import time
import os

mode, cnf_in, cnf_out, ours, cadical = sys.argv[1:6]
timeout = float(sys.argv[6])
deadline = time.time() + 120.0
budget = [0]

def read_cnf(path):
    clauses = []
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.strip()
        if not line or line[0] in "cp%":
            continue
        cur = []
        for tok in line.split():
            n = int(tok)
            if n == 0:
                clauses.append(cur)
                cur = []
            else:
                cur.append(n)
    return clauses

def write_cnf(path, clauses):
    maxvar = max((abs(x) for c in clauses for x in c), default=0)
    with open(path, "w", encoding="utf-8") as f:
        f.write("p cnf %d %d\n" % (maxvar, len(clauses)))
        for c in clauses:
            f.write(" ".join(map(str, c)) + (" " if c else "") + "0\n")

def run(prog, path):
    try:
        p = subprocess.run([prog, path], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=timeout)
        return p.returncode, p.stdout.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return 124, ""

def witness_ok(cnf_path, out):
    import tempfile, os
    fd, wp = tempfile.mkstemp(suffix=".wit")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(out)
        p = subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "check_witness.py"), cnf_path, wp], stdout=subprocess.DEVNULL)
        return p.returncode == 0
    finally:
        os.unlink(wp)

def holds(clauses):
    if time.time() > deadline or budget[0] > 4000:
        return False
    budget[0] += 1
    write_cnf(cnf_out + ".tmp", clauses)
    orc, out = run(ours, cnf_out + ".tmp")
    if mode == "witness":
        return orc == 10 and not witness_ok(cnf_out + ".tmp", out)
    if orc not in (10, 20):
        return False
    crc, _ = run(cadical, cnf_out + ".tmp")
    return crc in (10, 20) and orc != crc

clauses = read_cnf(cnf_in)
if not holds(clauses):
    print("minimize: property does not hold on the input; kept as is")
    write_cnf(cnf_out, clauses)
    sys.exit(0)

start_len = sum(len(c) for c in clauses)
changed = True
while changed and time.time() < deadline:
    changed = False
    for i in range(len(clauses)):
        cand = clauses[:i] + clauses[i + 1:]
        if holds(cand):
            clauses = cand
            changed = True
            break
    if changed:
        continue
    for ci in range(len(clauses)):
        for li in range(len(clauses[ci]) - 1, -1, -1):
            cand = [list(c) for c in clauses]
            del cand[ci][li]
            if holds(cand):
                clauses = cand
                changed = True
                break
        if changed:
            break

write_cnf(cnf_out, clauses)
end_len = sum(len(c) for c in clauses)
print("minimize: %d clauses/%d lits -> %d clauses/%d lits (%d candidate solves)"
      % (len(read_cnf(cnf_in)), start_len, len(clauses), end_len, budget[0]))
if os.path.exists(cnf_out + ".tmp"):
    os.unlink(cnf_out + ".tmp")
PY

if [ -z "${OURS:-}" ]; then
    OURS="$WORK/cadical-blood"
    ( cd "$root" && "$BLOOD" build -o "$OURS" ) || exit 1
fi
[ -x "$OURS" ] || { echo "fuzz: ours $OURS is not executable" >&2; exit 1; }

tally() { # EXIT -> verdict word
    case "$1" in
        10) echo SAT ;;
        20) echo UNSAT ;;
        0) echo UNKNOWN ;;
        124) echo TIMEOUT ;;
        *) echo "EXIT$1" ;;
    esac
}

results="$WORK/results.tsv"
: > "$results"

# --- generated families ----------------------------------------------------

if [ "$replay" -ne 2 ]; then
    echo "== generating corpus: $((${seeds} * 8)) instances (seeds 0..$((seeds - 1)) per family)"
    ( cd "$root" && FUZZ_OUT="$WORK/corpus" FUZZ_SEEDS="$seeds" \
        "$BLOOD" test tools/fuzz.blood -k "emit corpus" --show-output ) \
        > "$WORK/emit.log" 2>&1 || { cat "$WORK/emit.log" >&2; exit 1; }

    echo "== differential run: ours=$OURS oracle=$CADICAL timeout=${TIMEOUT}s"
    while IFS=' ' read -r family seed path; do
        [ -n "${path:-}" ] || continue
        if [ -n "$families" ]; then
            case ",$families," in
                *",$family,"*) ;;
                *) continue ;;
            esac
        fi
        name="${family}_${seed}"
        start=$(date +%s%N)
        timeout "$TIMEOUT" "$OURS" "$path" > "$WORK/out/$name.out" 2> "$WORK/out/$name.err"
        orc=$?
        end=$(date +%s%N)
        ms=$(( (end - start) / 1000000 ))
        timeout "$ORACLE_TIMEOUT" "$CADICAL" "$path" > "$WORK/out/$name.cpp.out" 2> "$WORK/out/$name.cpp.err"
        crc=$?

        status=agree
        detail="-"
        if [ "$orc" -eq 124 ]; then
            status=timeout
            detail="ours TIMEOUT after ${TIMEOUT}s; oracle=$(tally "$crc")"
        elif [ "$orc" -ne 10 ] && [ "$orc" -ne 20 ]; then
            status=error
            detail="ours exit $orc; oracle=$(tally "$crc")"
        elif [ "$crc" -eq 124 ]; then
            status=oracle_timeout
            detail="oracle TIMEOUT; ours=$(tally "$orc")"
        elif [ "$orc" -ne "$crc" ]; then
            status=mismatch
            detail="ours=$(tally "$orc") oracle=$(tally "$crc")"
        elif [ "$orc" -eq 10 ]; then
            grep '^v' "$WORK/out/$name.out" > "$WORK/out/$name.wit" || :
            if python3 "$WORK/check_witness.py" "$path" "$WORK/out/$name.wit"; then
                detail="SAT witness ok"
            else
                status=bad_witness
                detail="SAT witness INVALID"
            fi
        fi

        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$family" "$seed" "$status" "$ms" "$orc" "$crc" >> "$results"

        case "$status" in
            agree|oracle_timeout) ;;
            *)
                [ "$status" = timeout ] && echo "timeout   $name (${ms}ms) $detail"
                [ "$status" = mismatch ] && echo "MISMATCH  $name $detail"
                [ "$status" = bad_witness ] && echo "BAD WIT   $name $detail"
                [ "$status" = error ] && echo "ERROR     $name $detail"
                cp "$path" "$FAILURES/$name.cnf"
                {
                    echo "kind: $status"
                    echo "family: $family seed: $seed"
                    echo "ours_exit: $orc oracle_exit: $crc elapsed_ms: $ms"
                    echo "detail: $detail"
                    echo "instance: $name.cnf"
                } > "$FAILURES/$name.txt"
                if [ "$status" = mismatch ] || [ "$status" = bad_witness ]; then
                    echo "  minimizing..."
                    python3 "$WORK/minimize.py" \
                        "$([ "$status" = mismatch ] && echo mismatch || echo witness)" \
                        "$path" "$FAILURES/$name.min.cnf" \
                        "$OURS" "$CADICAL" "$TIMEOUT" | sed 's/^/  /'
                fi
                ;;
        esac
    done < "$WORK/corpus/manifest.txt"
fi

# --- replay of the CaDiCaL test suite ---------------------------------------

replay_dir=/home/benjamin/stuff/cadical/test/cnf
if [ "$replay" -ne 0 ] && [ -d "$replay_dir" ]; then
    echo "== replay: $replay_dir (timeout ${REPLAY_TIMEOUT}s)"
    : > "$WORK/replay.tsv"
    for f in "$replay_dir"/*.cnf; do
        [ -f "$f" ] || continue
        base=$(basename "$f")
        timeout "$REPLAY_TIMEOUT" "$OURS" "$f" > "$WORK/out/replay.out" 2> "$WORK/out/replay.err"
        orc=$?
        timeout "$REPLAY_TIMEOUT" "$CADICAL" "$f" > "$WORK/out/replay.cpp.out" 2>/dev/null
        crc=$?
        status=agree
        if [ "$orc" -eq 124 ] && [ "$crc" -eq 124 ]; then status=both_timeout
        elif [ "$orc" -eq 124 ]; then status=timeout
        elif [ "$crc" -eq 124 ]; then status=oracle_timeout
        elif [ "$orc" -ne 10 ] && [ "$orc" -ne 20 ]; then status=error
        elif [ "$orc" -ne "$crc" ]; then status=mismatch
        elif [ "$orc" -eq 10 ]; then
            grep '^v' "$WORK/out/replay.out" > "$WORK/out/replay.wit" || :
            python3 "$WORK/check_witness.py" "$f" "$WORK/out/replay.wit" || status=bad_witness
        fi
        printf '%s\t%s\t%s\t%s\n' "$base" "$status" "$(tally "$orc")" "$(tally "$crc")" >> "$WORK/replay.tsv"
        case "$status" in
            agree) ;;
            *) echo "replay $base: $status (ours=$(tally "$orc") oracle=$(tally "$crc"))" ;;
        esac
    done
fi

# --- summaries -------------------------------------------------------------

if [ -s "$results" ]; then
    echo
    echo "== per-family summary (generated)"
    awk -F'\t' '
        { fam=$1; total[fam]++
          if ($3=="agree") agree[fam]++
          else if ($3=="mismatch") mismatch[fam]++
          else if ($3=="timeout") timeout[fam]++
          else if ($3=="oracle_timeout") otimeout[fam]++
          else if ($3=="bad_witness") badwit[fam]++
          else if ($3=="error") error[fam]++
          ms[fam]+=$4 }
        END {
          n=split("random_ksat planted xor unit_heavy duplicates tautologies empty long_clauses", order, " ")
          for (i=1;i<=n;i++) { fam=order[i]
            if (!(fam in total)) continue
            printf "%-13s total=%-4d agree=%-4d mismatch=%-2d timeout=%-2d oracle_timeout=%-2d bad_witness=%-2d error=%-2d avg_ms=%d\n",
              fam, total[fam], agree[fam]+0, mismatch[fam]+0, timeout[fam]+0, otimeout[fam]+0, badwit[fam]+0, error[fam]+0, ms[fam]/total[fam]
          }
        }' "$results"
    echo
    printf 'generated totals: '
    awk -F'\t' '
        { total++; if ($3=="agree") agree++; else if ($3=="mismatch") mismatch++
          else if ($3=="timeout") timeout++; else if ($3=="oracle_timeout") otimeout++
          else if ($3=="bad_witness") badwit++; else if ($3=="error") error++ }
        END { printf "total=%d agree=%d mismatch=%d timeout(ours)=%d oracle_timeout=%d bad_witness=%d error=%d\n",
              total, agree+0, mismatch+0, timeout+0, otimeout+0, badwit+0, error+0 }' "$results"
fi

if [ -s "$WORK/replay.tsv" ]; then
    echo
    echo "== replay summary"
    awk -F'\t' '
        { total++
          if ($2=="agree") agree++; else if ($2=="mismatch") mismatch++
          else if ($2=="timeout") timeout++; else if ($2=="both_timeout") btimeout++
          else if ($2=="oracle_timeout") otimeout++; else if ($2=="bad_witness") badwit++
          else if ($2=="error") error++ }
        END { printf "replay: total=%d agree=%d mismatch=%d timeout(ours)=%d both_timeout=%d oracle_timeout=%d bad_witness=%d error=%d\n",
              total, agree+0, mismatch+0, timeout+0, btimeout+0, otimeout+0, badwit+0, error+0 }' "$WORK/replay.tsv"
fi

if [ -d "$FAILURES" ]; then
    echo
    echo "artifacts: $FAILURES"
    ls "$FAILURES"
fi
