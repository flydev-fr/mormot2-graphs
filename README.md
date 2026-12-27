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
| `harness.app.graph`, `.nodes` | graphs of nodes drawn by a user, over the workflows |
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

## Claude Code, Codex and Antigravity

The `Proposer` and the `Selector` can use an installed program with its own login, instead of
the `Provider`. The `Worker` and the `Judge` always use the `Provider`.

    "Proposer": { "Cli": "claude", "ConfigDir": "~/.claude-work", "Model": "opus" }

- `Cli` is `claude`, `codex` or `agy`. A `Selector` with no `Cli` nor `Model` uses the same one.
- `ConfigDir` selects the account: it is set as `CLAUDE_CONFIG_DIR` or `CODEX_HOME`. `agy` has
  no such option. The default is the usual folder of the program. It can be changed between two
  runs: finished work is not executed again.
- `Model` is optional, `TimeoutSeconds` is 1800 by default, `MaxUsd` is only for `claude`.
- `claude` returns its cost. The others need a `Prices` entry for their `Model`, or `MaxTaskUsd`
  stops the task; cached tokens are then counted at full price.
- the program works in a temporary folder and ignores the personal settings where it can.
  `claude` edits files but runs no command, unless `AllowRun` is set. `codex` runs its commands in
  its own sandbox. Other environment variables, e.g. API keys, are not transmitted.

## From a user interface

`harness.serv.job` executes a configuration in a background thread. `THarnessJob.Create` raises
any configuration error at once, then `Start` returns immediately. Each start and end of a step,
log line and agent action is queued as an event: `OnWake` is called from the background thread,
and `Poll` returns the events from any thread. `Stop` starts no new step, and the same
configuration can be started again later to resume. `CreateDemo` needs no model.

`harness.serv.monitor` gives what is needed to display a run: `TaskPlan` is the boxes of one task
with their place and inputs, `JournalSteps` is the state of a previous run, and `SessionList` is
the sessions without their transcript.
An improved harness can be used in any program with `CreateHarnessAgent()`.

`AllowRun` lets an agent execute commands with the rights of the current user. This is not a
sandbox: use a container if you can not trust what the model runs.

## Graphs of nodes

A graph is drawn by a user instead of being written in pascal: nodes, and links between their
ports, stored as JSON.

```json
{
  "nodes": [
    { "id": "start", "kind": "trigger.manual", "params": { "payload": "{\"city\":\"Paris\"}" } },
    { "id": "weather", "kind": "http.request",
      "params": { "url": "https://example.org/weather?q={{in.city}}" } },
    { "id": "cold", "kind": "condition",
      "params": { "value": "{{in.body.celsius}}", "operator": "less than", "operand": "5" } },
    { "id": "advice", "kind": "agent",
      "params": { "model": "small-model", "prompt": "It is {{in.body.celsius}} C in {{$start.city}}. What should I wear?" } }
  ],
  "links": [
    { "from": "start", "fromPort": "out", "to": "weather", "toPort": "in" },
    { "from": "weather", "fromPort": "out", "to": "cold", "toPort": "in" },
    { "from": "cold", "fromPort": "true", "to": "advice", "toPort": "in" }
  ]
}
```

A node receives one JSON value per input port, and produces one JSON value. A text parameter may
contain `{{port.path}}` for a value of its inputs, `{{$node.path}}` for the output of a node which
is before it, and `{{$run.path}}` for what was given at start.

A value never changes the structure of what it is written into. In a JSON parameter, as a body or
a payload, the templates are replaced in its text members once it is parsed, and a member made of
one template receives the value itself, with its type. In an URL, a value written after the
question mark is encoded. In headers, a value with a line feed is refused. Each node receives its
own copy of its inputs, so it may change them.

A run keeps the graph of its last execution and what each of its nodes became, so `Run` reads a
state and does not rebuild it from the journal. The numbers of its events never restart, and a
reader which is late receives a `lost` event: it should then read the state again.

`harness.app.graph` executes a graph over a `TFlow`: each node is a durable step, whose key is the
node identifier, and whose fingerprint is its parameters and inputs. So a graph executed again
only runs the nodes which changed, failed or were not reached, and the nodes after them. Nodes
whose inputs are known run together, then the next ones are computed. A node whose incoming links
are all dead is skipped: their source was skipped, or chose another output. A node is blocked, and
the run does not complete, when one of its sources failed or was blocked, or when the run was
cancelled or went out of budget before it: a node never runs with a part of its inputs.

A kind of node is an `INodeKind` registered into a `TNodeRegistry`: it declares its ports and
parameters, and executes. A connector is one more implementation. `harness.app.nodes` has the
kinds which need none: `trigger.manual`, `http.request`, `agent` and `condition`.

`IGraphService` in `harness.serv.graph` is what an editor or a remote client needs: the catalog
of the kinds, `Validate`, `Save`, `Load`, `Start`, `Stop`, the `Events` of a run after a sequence
number, and `Run` for its state from the journal. It only exchanges names, numbers and JSON
values, so that it can be published later as a mORMot interface-based service. `TGraphService`
is its implementation in the current process.

Not done: loops, triggers other than a user, stored credentials, a server. A graph can not
contain a loop. An `agent` node reads and writes stored files only, and runs no command.
`MaxUsd` is checked before a node starts, so nodes running together may exceed it.

`THttpPort.Reach` says which servers `http.request` may call: `hrPublic` by default, so that a
graph can not reach this machine nor its private networks, `hrLocal` for only those, `hrAll`,
or `hrSelection` for only the `Allowed` servers. An `Allowed` server - `host`, `host:port` or
`*.domain` - may always be called, e.g. `localhost:11434` with `hrPublic`. A name is checked from
the address it leads to, and redirections are not followed. The name is resolved again by the
request itself: a DNS answer which changes between both is not detected.
## Compared to the original

`tests/fixtures/harness2.py` executes the original code to produce the reference values.
Prompts, seeded shuffles, diffs, validation messages and task order are the same, and so are
the mission and evidence of each session of the demo.

Differences:

- the worker runs in process, not in an opencode nor codex command line. Their file layouts
  are supported, and our own agents use the `native` one;
- the experience library is computed from the journal, so a modified early task executes
  the later ones again if what they learn from it changed;
- the JobBench, LAB and WorkBuddy benchmarks are not ported, nor what only they use: the
  `tts` prompts, the names-only deliverables and the mixed selection pool.
