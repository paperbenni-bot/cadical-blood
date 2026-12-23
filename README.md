# cadical-blood

A SAT solver in [Blood](https://blood-lang.org), written as a
memory-safe port of the ideas and algorithms of
[CaDiCaL](https://github.com/arminbiere/cadical).

The solver is a CDCL implementation: two-watched-literal unit
propagation, first-UIP conflict analysis with clause learning,
VSIDS-style activity, phase saving and restarts, over a DIMACS
front end. Clauses are owned by index in a single vector and there
are no raw pointers anywhere.

## Status

Early but working: the core solver agrees with brute force on
random small formulas and solves the pigeonhole instances in the
test suite.

## Build and test

Requires the Blood toolchain (`blood`) and Clang 16+.

```sh
blood test      # run the test suite
blood run       # run the CLI
blood check     # type/ownership checks
blood lint
```

## Layout

| File | Contents |
|---|---|
| `core.blood` | literal encoding helpers and the DIMACS parser |
| `solver.blood` | clause database, propagation, analysis, search |
| `main.blood` | command line entry point |

## License

MIT.
