# harness2-pascal

Agent engine, durable workflows and harness improvement in Object Pascal, over
[mORMot 2](https://github.com/synopse/mORMot2) and mormot2-ai only. The improvement
loop is a port of [Harness²](https://github.com/google-research/harness2).

## Layers

| units | content |
|---|---|
| `harness.app.session`, `.tools` | agents: tools, sub-agents, limits, retries, costs |
| `harness.app.flow`, `.stage` | workflows: steps, parallelism, journal, resume, budget |
| `harness.app.improve`, `.evidence`, `.native`, `.report` | improvement loop |
| `src/dom` | entities and interfaces, with no storage nor network |
| `src/infra` | mORMot ORM over SQLite3, process execution, folders |
| `src/serv` | composition of everything, and the `harness2` program |

The first two layers do not need the third one.

Files stay in memory and in the database, deduplicated by SHA-256. They are written on
disk only to execute a command, or by `--export`.

## Build

FPC 3.2.3 or later (Win64, Linux x86_64) or Delphi (Win64). Set `mormot2`, `mormot2ai` and
`fpc3` in the environment or in `build.local.ps1`: see `build.ps1`.

    ./build.ps1 -Compiler fpc                                          # or linux, dcc64
    ./build.ps1 -Compiler fpc -Project src/serv/harness2.dpr -NoRun

## Use

    harness2 demo --candidates 2
    harness2 run examples/letters/harness2.json --export out

Run the same command again to resume: finished steps are read from the journal, and only
what depends on a modified input is executed. The exit code is 0 only if every task succeeded.

An improved harness can be used in any program with `CreateHarnessAgent()`.

`AllowRun` lets an agent execute commands with the rights of the current user. This is not a
sandbox: use a container if you can not trust what the model runs.

## Compared to the original

`tests/fixtures/harness2.py` executes the original code to produce the reference values.
Prompts, seeded shuffles, diffs, validation messages and task order are the same, and so are
the mission and evidence of each session of the demo.

Differences:

- agents run in process: there is no opencode nor codex command line. Their file layouts
  are supported, and our own agents use the `native` one;
- the experience library is computed from the journal, so a modified early task executes
  the later ones again if what they learn from it changed;
- the JobBench, LAB and WorkBuddy benchmarks are not ported, nor what only they use: the
  `tts` prompts, the names-only deliverables and the mixed selection pool.
