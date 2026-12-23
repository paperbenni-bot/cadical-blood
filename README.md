# cadical-blood

A SAT solver written in [Blood](https://blood-lang.org), following the
algorithms of [CaDiCaL](https://github.com/arminbiere/cadical) in
memory-safe Blood code (no raw pointers, no `unsafe`).

## Features

- **CDCL core:** two-watched-literal propagation with ping-pong watch
  compaction, first-UIP conflict analysis, VSIDS decision heap,
  phase saving, Luby restarts, clause-database reduction with real
  compaction, learned-clause minimization with glue-based ordering.
- **Preprocessing:** forward subsumption and bounded variable
  elimination (`Solver.preprocess`), with watch/reason remapping.
- **Incremental solving:** `assume` / `solve_assumptions` / `failed` /
  `reset_assumptions`, with MiniSat-style `analyzeFinal` failed-literal
  cores.
- **CLI:** DIMACS from a file or stdin, `s`/`v` output, exit codes
  10/20/0.

## Verification and testing

- 68 unit tests (including seeded property tests against brute force,
  model validation, LRAT-adjacent invariants of learned clauses, and
  incremental-vs-one-shot checks).
- **Blood-native verification** (`contracts.blood`): refinement types
  with compiler-proved constructors (`NonZeroLit`, `SmallVar`,
  decision-level bounds), `requires`/`ensures` contracts (the bounds
  prover demonstrably removes a bounds check under `requires`),
  `@budget` allocation baselines, and `verify.spec` model checking of
  the VSIDS heap and watch-list invariants, each with a mutation test
  proving the checker catches a deliberately broken variant.
- **Differential fuzzing against the C++ oracle** (`tools/fuzz.sh`):
  520 generated instances across k-SAT, planted, XOR, unit-heavy,
  duplicate, tautology, empty and long-clause families plus the 85
  `test/cnf` files - zero wrong verdicts and zero invalid witnesses.
- **SIMD scans** (`simd_scan.blood`): vectorized literal searches with
  a measured crossover and scalar fallback.

## Benchmarks

On 8 shared instances (sequential, min of up to 3 attempts, 60 s
timeout) the geomean wall-time ratio versus upstream CaDiCaL 3.1.0 is
**0.916 for the Rust rewrite** and **1.564 for this Blood solver**
(parity on short/easy instances, 1.6-4.5x slower as search difficulty
grows, since inprocessing during search is not implemented yet).
Details and the shared chart:
<https://paperbenni-bot.github.io/cadical>.

## Build and test

Requires the Blood toolchain (`blood`) and Clang 16+.

```sh
blood test      # run the test suite
blood run -- FILE.cnf
blood check
blood lint
```

## Layout

| File | Contents |
|---|---|
| `core.blood` | literal encoding helpers and the DIMACS parser |
| `solver.blood` | clause database, propagation, analysis, search |
| `preprocess.blood` | subsumption and bounded variable elimination |
| `simd_scan.blood` | SIMD literal scan helpers |
| `contracts.blood` | refinement types, contracts and model-checked invariants |
| `verify.blood` | property tests, budgets and model checking |
| `cli.blood` / `main.blood` | command-line interface |
| `tools/` | oracle, fuzz and benchmark drivers |

## License

MIT.
