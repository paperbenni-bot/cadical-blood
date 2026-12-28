# Performance notes

Measured on this machine against upstream CaDiCaL 3.1.0 (the C++ oracle),
sequential runs, min of 2-3 attempts. Ratios are `Blood / C++` wall time
(`< 1` = Blood faster).

## Current state (shared 8-instance subset)

Geomean **~0.70x** of C++ (Blood faster overall). The one sustained loss is
`prime4294967297` at ~1.33x.

## Toolchain

Built with Blood 0.0.21 (`package.blood`, verify package lock updated to
v0.0.21). Upgrading the compiler from 0.0.20 to 0.0.21 alone leaves the
generated code equivalent (5-instance control set: product of time
ratios 1.01). The 0.0.21 stdlib adds `sort_unstable_by`, now used for
clause-reduction and vivification candidate ordering (the comparators
are total orders including the index tie-break, so the ordering is
identical); product of time ratios 0.96 with 4 of 5 instances faster.

## Policies that measured best (kept)

| Change | Evidence |
|---|---|
| Preprocessing on by default; 2 elimination rounds; literal-growth guard 200% | subset geomean 1.49x (off) -> 0.86-0.91x |
| Rarest-literal subsumption scan + marked subset test | mult96 14.1 s -> 7.5 s, mult128 37 -> 18.4 s |
| Blocking literals + local clause slice in propagation | propagate instructions -23% (callgrind), php10_9 -21% |
| Keep low-glue clauses during reduction (glue <= 4) | add1024 36.5 s -> 11.0 s (209k -> 33k conflicts); subset unchanged; thresholds 2/4/6 equivalent |
| Vivification during search (`vivify.blood`, 4000-propagation budget every 40k conflicts) | php10_9 5.04 -> 4.06 s (157k -> 113k conflicts), add1024 11.6 -> 11.2 s, prime4294967297 3.8 -> 3.7 s; trade-off phpseq12 28.0 -> 31.4 s. Product of time ratios 0.88; a 2000/20k variant was rejected at 1.06 |

## Measured and rejected (do not retry without new evidence)

| Experiment | Result |
|---|---|
| Inprocessing during search: bounded 1-round elimination, cap `max_var/10`, every 10k conflicts | phpseq12 27 s -> 55 s, prime4294967297 +16% (php10_9 5.0 -> 3.9 s) |
| Same with cap `max_var/20`, every 20k conflicts | phpseq12 112 s |
| Growing the reduction interval (`2000 + 500*reductions`) | phpseq12 27 -> 49 s (php10_9 5.0 -> 4.1 s) |
| Elimination-only during search with CaDiCaL-style growing bound (2, 4, 8, ...) every 10k conflicts | identical conflict counts on add1024/phpseq12 (the bound never reaches anything that matters) plus per-round overhead: add1024 11.0 -> 11.5 s, prime4294967297 3.71 -> 3.90 s |
| Integrated adaptive inprocessing (probe+vivify+eliminate sharing a tick-based effort budget, adaptive interval and elim bound) | product of time ratios 1.39: phpseq12 30.9 -> 24.4 s, prime4294967297 3.6 -> 3.0 s, add1024 11.0 -> 10.6 s, but php10_9 4.0 -> 8.5 s; reverted |
| Vivify every 10k conflicts at a 10%-of-ticks budget (probe disabled; diagnostics show probe units = 0) | product 1.40: phpseq12 31.7 -> 24.1 s, add1024 11.8 -> 11.0 s, prime4294967297 3.6 -> 3.3 s, but php10_9 4.0 -> 8.4 s (rounds with 1000+ shortened clauses); reverted |
| Vivify every 10k conflicts capped at 4000 propagations | product 1.98: php9 4.2 -> 7.6 s, mult96 +14%; reverted |
| Stable-mode-only inprocessing (probe 0 + vivify 10% ticks every 10k, runs only during stable phase) | 5-instance product 0.63: php9 4.1 -> 3.6, phpseq12 31.5 -> 24.1, add1024 11.3 -> 10.5, prime4G 3.8 -> 3.6, mult96 7.5 -> 8.1; but on the shared 8-instance subset it regressed php9_8 0.34 -> 0.41, prime65537 0.095 -> 0.113, add64 0.024 -> 0.026 (geomean 0.64 -> 0.67); reverted |
| Faithful adaptive inprocessing (probe + vivify + elimination with per-technique budgets and productivity gating) | correctness clean (90/90 tests, 85/85 oracle, 0 fuzz mismatches), but performance gate failed: structured product 2.263 (php10_9 2.11x, php9_8 1.48x), SATLIB sample product 5927.56 with 15 instances >1.10x (max 16.78x); reverted |
| CaDiCaL-style inprocessing driver (square-root intervals: 25*100*log10(phase+9), probe/vivify/elimination with tick budgets) | correctness clean (90/90 tests, 85/85 oracle, 0 fuzz mismatches), but performance gate failed badly: add1024 1.34-1.35x, phpseq12 4.21-4.24x, php9 7.01-7.02x; even with elimination disabled it remained 7x on php9, so the schedule itself is too aggressive; reverted |
| Conservative inprocessing driver (4000 vivify + 1000 probe + elim cap 2 every 40k, interval doubles when unproductive) | correctness clean (90/90 tests, 85/85 oracle, 0 fuzz mismatches), but performance gate failed: phpseq12 2.18x, php9 2.57x, add1024 1.195x (product 6.94); probe/elimination overhead on top of the production vivify schedule is harmful; reverted |
| Binary-backbone probing slice (probe only variables occurring in binary clauses, 5000-propagation budget every 100k conflicts) | correctness clean (92/92 tests, 85/85 oracle, 159/160 fuzz agree), but performance gate failed: phpseq12 2.77x, php9 3.57x, add1024 1.21x (product 12.29); probing overhead still dominates; reverted |
| Hyper-binary resolution (unit case: if both polarities of a variable imply the same literal through binary clauses, derive that literal as a unit) | correctness clean (94/94 tests, 85/85 oracle, 159/160 fuzz agree), but performance gate failed: phpseq12 2.69x, php9 3.60x, add1024 1.19x (product 11.25); the pass is too expensive relative to its benefit; reverted |
| Blocked clause elimination (scoped preprocessing pass) | unsound in the attempted implementation: removed clauses from an UNSAT formula, making it SAT (e.g. a 15-clause/5-variable random instance); not applied. Correct BCE requires careful handling of unit-propagated clauses and protected reasons |
| Full CaDiCaL-style inprocessing driver (probe 1000 + vivify 4000 + elimination cap 2 every 50k, adaptive interval/bound) | correctness clean (91/91 tests, 85/85 oracle, 0 fuzz mismatches), but performance gate failed: phpseq12 3.81x, php9 3.78x, add1024 1.19x, prime4G 1.08x (product 18.0); reverted |
| Reason-side VSIDS bumping (CaDiCaL `bump_also_reason_literals`, depth 1), gated to focused mode after warm-up | 5-instance control set looked like a large win (add1024 10.7 -> 9.3, phpseq12 30.3 -> 11.2, php10_9 4.0 -> 1.1, mult96 7.5 -> 7.0, prime4G 3.54 -> 3.50; product 0.083), but a 36-instance stratified SATLIB sample regressed badly (uf250-054 8.47x, uf250-099 2.60x, pret150_25 1.34x, uuf250-01 1.22x, uuf250-099 1.10x; product 2.02) and fuzz timed out on planted_0; reverted |
| VSIDS decay 0.95 -> 0.98 (`var_inc /= 0.98`) | 59-instance SATLIB sample product 1.12 with severe regressions (ii/parity/phole/pret 1.48-3.45x) despite uf250 wins; reverted |
| VSIDS decay 0.95 -> 0.90 (`var_inc /= 0.90`) | SATLIB sample product 5.21 with severe regressions (phole/parity/pret/uuf250 1.09-6.94x); reverted |
| Failed-literal probing every 20k conflicts, 2000-propagation budget | SATLIB sample product 0.087 but max 3.08 (uf250-01 3.08x, phole hole9 2.48x); mixed; reverted |
| Clause reduction removes 25% instead of 50% of learnt clauses (`start = 3*n/4`) | SATLIB sample product 183.8 with severe regressions (phole 1.8-2.97x, pret 1.27x, uf250 3.39x); keeping more clauses is much worse; reverted |
| Clause reduction interval 2000 -> 5000 conflicts | SATLIB sample product 265.7 with severe regressions (uf250-077 13.96x, phole 3.19x, uf250-099 1.36x); less frequent reduction is much worse; reverted |
| Clause reduction interval 2000 -> 1000 conflicts | SATLIB sample product 2.71 with severe regressions (uf250-077 6.15x, phole hole9 4.11x, jnh304 1.14x); more frequent reduction is also worse; reverted |
| Adaptive vivification (interval doubles when a round shortens nothing) | SATLIB sample product 0.089 but max 2.02 (phole hole9 2.02x, uf250-01 1.99x); mixed; reverted |
| Vivification every 20k conflicts at a 2000-propagation budget | SATLIB sample product 0.23 but max 2.23 (phole hole9 2.23x, uf250-01 2.15x, uuf250-031 1.91x); mixed; reverted |
| Restart margin mode-dependent (focused 10%, stable 25%) | SATLIB sample product 0.19 but max 2.04 (phole 2.04x, parity 1.15x, pret 1.12x); mixed; reverted |
| Restart margin 1.10 -> 1.20 | SATLIB sample product 5.32 with max 1.96 (phole 1.96x, uuf250-031 1.73x); reverted |
| Restart margin 1.10 -> 1.00 | SATLIB sample product 3419.5 with severe regressions (phole 1.82-2.93x, uf250 1.19-3.14x, uuf250 1.02-2.13x); reverted |
| Failed-literal probing every 50k conflicts, 5000-propagation budget (kept vivify) | SATLIB sample product 0.206 but max 2.00 (phole hole9 2.00x, uf250-01 1.75x, pret150_60 1.24x); mixed; reverted |
| Adaptive vivification (4000-propagation budget, interval doubles when a round shortens nothing) | SATLIB sample product 0.768 but max 1.211 (flat30-31 1.21x); essentially neutral; reverted |
| Always-focused mode (`stabilizing()` returns false) | SATLIB sample product 83.5 with severe regressions (uf250 3.5-7.3x, phole 2.08-2.21x); reverted |
| Always-stable mode (`stabilizing()` returns true) | SATLIB sample product 1.34e25 with catastrophic timeouts (uf250/uuf250/pret/phole); reverted |
| Disabling learned-clause minimization (`s.minimize_learnt` skipped) | SATLIB sample product 33.9 with severe regressions (phole 6.36x, uuf250 2.34x, uf250 3.40x); minimization is essential; reverted |
| Reusing `analyze`/`lit_redundant` scratch vectors (`std.mem.take`) | allocations 3.90M -> 0.97M, but wall time regressed badly (php9 1.10 -> 3.93 s, phpseq12 11.07 -> 29.88 s, add1024 9.26 -> 11.02 s); not a win; reverted |
| Luby-only restarts (glucose restarts disabled) | SATLIB sample product 359676 with catastrophic regressions (uuf250 2.38-5.98x, phole 5.35x); reverted |
| Reason-side VSIDS bumping, asserting-literal only (depth 1) | still regresses SATLIB (phole 2.0-2.7x, uuf250 1.25-1.86x, uf250-077 1.21x; product 6.03 on 59-instance sample); reverted |
| Reason-side VSIDS bumping (CaDiCaL `bump_also_reason_literals`, depth 1, all learnt literals) | unguarded: add1024 11.3 -> 7.9 s, phpseq12 31.1 -> 4.7 s, php10_9 4.0 -> 0.49 s, prime4294967297 3.6 -> 3.5 s, but mult96 7.5 -> 10.5 s (+40%) and planted_0 times out (base 3.38 s); focused-only gate still mult96 7.7 -> 10.3 s (+34%) and php10_9 4.0 -> 0.93 s; rejected |\n| Narrow Clause header (glue `u64`→`u32`, activity `f64`→`f32`: 56→48 B) | RSS −5% but time neutral (product of ratios 0.98-1.04, above the 0.95 keep bar), reverted. A flat literal arena is blocked: `preprocess`, `vivify`, `walk` and `verify` index `s.clauses` fields directly |
| Chronological backtracking (always backjump to `level-1` instead of the second-highest level, unit clauses still rooted) | add1024 11.1 -> 45.6 s, phpseq12 30.6 -> 48.7 s, php10_9 4.1 -> 6.7 s; product of time ratios 10.21 (mult96 0.97, prime4294967297 0.98), reverted. Without the unit guard it assigned learnt units above level 0 and broke 8 prime instances (false UNSAT) |
| VMTF queue for focused-mode decisions (CaDiCaL `queue.cpp`) | add1024 6.4 -> 10.1 s, php10_9 4.1 -> 29.2 s, prime4294967297 3.7 -> 10.3 s; product of time ratios ~35, reverted |
| Used-based tier clause management (CaDiCaL `tier.cpp`/`reduce.cpp`: histogram-derived tier1/tier2, used-conditioned keep) | phpseq12 31.5 -> 25.0 s (713k -> 371k conflicts) but add1024 6.7 -> 8.9 s and php10_9 4.2 -> 7.0 s (bigger kept database); product of time ratios 1.61, reverted |
| Failed-literal probing during search (`probe.blood`, kept but not scheduled) | 2k-round every 20k: phpseq12 conflicts -21% but php10_9 5.0 -> 5.6 s, prime4294967297 +5%. 500-budget every 50k: php10_9 3.1 s but phpseq12 44.5 s. No schedule wins on both |
| Disabling clause reduction entirely | add1024 conflicts 209k -> 35k but php10_9 5.0 -> 17.5 s, phpseq12 timeout |
| Variable cap / elimination bound growth / occurrence bound 20-50 | all worse on the prime family |

## Where the benchmark time goes

Share of total C++ runtime by instance size (one-shot runs):

| Tier | <10 ms | 10-100 ms | 0.1-1 s | 1-10 s | >10 s |
|---|---:|---:|---:|---:|---:|
| 202-instance set | 0.4% | 0.6% | 2.2% | 11.7% | 85.2% |
| SATLIB (530) | 0.1% | 0.1% | 3.3% | 34.4% | 62.0% |

Aggregate time is dominated by large instances, so that is where optimization
effort goes. Small-instance speed still matters for library/incremental use
(many calls per second inside SMT solvers, model checkers, config solvers),
which our one-shot benchmarks do not model; a many-calls benchmark would be
needed to justify optimizing there.

## Remaining gaps (structured encodings)

`phpseq11/12`, `add1024/2048`, `mult64/96/128` are still 5-77x slower than
C++ at equal verdicts. Conflict counts show the cause is search quality
(add1024: 33k conflicts now vs 8.5k in C++; phpseq12: ~690k vs 31k), not
propagation cost. C++ closes this with its full inprocessing-during-search
stack (probing, vivification, elimination with adaptive limits); the naive
and bounded variants tried here were measured harmful, so closing the gap
would need a much more faithful reimplementation of that architecture.
