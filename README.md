# mormot2-graphs

Graphs of nodes which a user draws and a server runs (triggers, HTTP, mail, agents, sub-graphs), an agent
engine, durable workflows and harness improvement in Object Pascal, over
[mORMot 2](https://github.com/synopse/mORMot2) and [mormot2-ai](https://github.com/landrix/mormot2-ai) only.
The improvement loop is a port of [Harness²](https://github.com/google-research/harness2). The units keep
their first name, `harness.*`.

## Before you run it

This engine executes what a graph says, with the rights of the account which runs it.

- **A graph from someone else is a program from someone else.** Read it before you store or run it: it may call
  servers, send mail, read and write files, and start agents.
- **An agent node may run commands** when its program is allowed to (`AllowRun`, or a program such as `claude`
  or `codex` with its own rights). There is no sandbox: run the server under an account of its own.
- **What an agent writes through MCP is not executed** when it touches a secret, mail, files or an agent, before a
  user approves it; before that it reaches public addresses only. See "For an agent".
- **The MCP port of `graphd` has no login** by default, only an optional token file: it listens on the loopback
  address and must never be proxied. Only with `McpPublicUrl` does each agent sign in: see "Agents of other computers".
- **The server speaks plain HTTP**: put it behind a proxy which does TLS, and keep `Listen` local.
- Secrets are stored sealed by a key given in an environment variable, and are never written in a graph, a log
  nor an answer: only their names are.

Tested with Free Pascal on Windows and Linux. A Delphi build is provided for and was not checked.

## Layers

| units | content |
|---|---|
| `harness.app.session`, `.session.stream`, `.tools` | agents: tools, sub-agents, limits, retries, costs, a conversation of several turns and its text as it comes |
| `harness.app.agent.factory`, `.agent.context` | agent construction for workflow steps and workbench tasks, with a private workspace and execution limits |
| `harness.app.flow`, `.stage` | workflows: steps, parallelism, journal, resume, budget |
| `harness.app.improve`, `.improve.task`, `.improve.result`, `.evidence`, `.native`, `.report` | improvement loop: the domains, one task, its result |
| `harness.dom.graph`, `.graph.value`, `.graph.ports`, `.graph.kinds`, `.graph.store` | a graph and its validation, the values and the templates, what a node asks of the outside, the kinds of nodes, what is stored |
| `harness.app.graph`, `.subgraph` | graphs of nodes drawn by a user, over the workflows |
| `harness.app.nodes`, `.nodes.trigger`, `.nodes.logic`, `.nodes.http`, `.nodes.mail`, `.nodes.files`, `.nodes.agent` | the registration of the kinds of nodes, and one unit per family |
| `harness.serv.graph`, `.graph.api`, `.graph.runs`, `.graph.secrets`, `.graph.job` | the service of the graphs, its interface, its runs, its secrets, and the thread of a run |
| `harness.serv.remote`, `.remote.gate`, `.remote.client` | the server of the graphs, the rights of its users, its client |
| `harness.serv.graph.mcp`, `.mcp.transport`, `.mcp.tool`, `.mcp.tools`, `.mcp.write`, `.mcp.run` | the MCP server of the agents, HTTP and stdio, what a tool is, the tools which read, write and run |
| `harness.serv.oauth`, `.oauth.login`, `.oauth.page`, `.oauth.text` | the agents of other computers: their tokens and rights, the sign-in of their users, the pages and what they say |
| `harness.serv.graph.mcp.toolbox` | the same tools for an agent of this process, with no HTTP |
| `harness.infra.cli.talk` | a conversation with Claude Code, Codex or Antigravity, which are only given the tools of one server |
| `harness.app.graph.guard`, `.graph.mask`, `.graph.patch` | what a graph written by an agent may execute, what is hidden to it, the operations which change a graph |
| `src/dom` | entities and interfaces, with no storage nor network |
| `src/infra` | mORMot ORM over SQLite3, process execution, folders |
| `src/serv` | composition of everything, and the `harness2` program |

The first two layers do not need the third one.

Files stay in memory and in the database, deduplicated by SHA-256. They are written on
disk only to execute a command, or by `--export`.

## Build

The libraries are submodules, in `lib/`: [mORMot 2](https://github.com/synopse/mORMot2), [mormot2-ai](https://github.com/landrix/mormot2-ai) and [mormot2-extensions](https://github.com/flydev-fr/mormot2-extensions), whose `mormot-oauth2` signs the agents in. The build runs from PowerShell 7 on Windows, with Free Pascal 3.2.3 or later; the Linux programs are built and tested through WSL, with its own `fpc`. In a terminal of PowerShell:

    git clone --recurse-submodules https://github.com/flydev-fr/mormot2-graphs
    cd mormot2-graphs
    ./tools/fetch-mormot-static.ps1                                    # once
    $env:fpc3 = 'C:\fpc\3.2.3'                                         # the folder of Free Pascal
    ./build.ps1                                                        # builds and runs the tests
    ./build.ps1 -Project src/serv/graphd.dpr -NoRun                    # or graphmcp.dpr, harness2.dpr
    ./build.ps1 -Compiler linux                                        # through WSL

- In a clone which has an empty `lib/`: `git submodule update --init`. After a `git pull`, the same.
- `fetch-mormot-static.ps1` downloads the binaries which mORMot 2 links (SQLite3, zlib...) and which are not in its repository. It extracts them only if the archive has the SHA-256 which `lib/mORMot2/static` gives. `-Archive FILE` takes a `mormot2static.tgz` which is already there. It tries the site of mORMot 2, then the release on GitHub, and says which one gave the right archive.
- `$env:fpc3` has `bin/i386-win32/ppcrossx64.exe` and `units/x86_64-win64`: the 32-bit Free Pascal of Windows with its cross compiler to Win64.
- To work on a library beside this one, `$env:mormot2` (the `src` folder of mORMot 2), `$env:mormot2ai` (the `src` folder of mormot2-ai) and `$env:mormot2ext` (the root folder of mormot2-extensions) replace the submodules. They, and `$env:fpc3`, may be set in a `build.local.ps1` beside `build.ps1`, which git ignores.
- `-Compiler dcc64` and `dcc32` are for Delphi, which was not checked.
- With Gemini, a model which calls tools needs one commit of mormot2-ai which is not in its public repository yet: it keeps the `extra_content` of a call and sends it back. Everything else works with the submodule as it is.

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

`TCliTalk` (`harness.infra.cli.talk`) is a conversation with `claude`, `codex` or `agy` for a user interface: one process
per turn, in a void folder, which goes on with the session of the turn before. `OnEvent` gives the
answers, the text as it comes (`claude` and `agy`) and each call of a tool. The program is given the
tools of one MCP server of this computer, for this process only: nothing is written in the
configuration of the user, and the token is only in the environment of the process. `Check` says
without calling a model whether the program is installed and signed in; a question which was cut, or
whose answer is not known, is told as such, and nothing is then started.

- `claude` has no tool of its own (`--tools ""`), no personal setting (`--restricted`), no other
  server (`--strict-mcp-config`), and nobody to ask (`--permission-mode dontAsk`).
- `codex` can not be left without tools: what can be is turned off (`CODEX_FEATURES_OFF`, the search
  of the web, sub-agents, the skills of the user), and what remains is in its read-only sandbox, with nothing
  to approve. Of the server, it only sees the tools it is given (`enabled_tools`: checked with its own list of
  the tools, 14 without it, one with it). In version 0.179.0, `apply_patch`, the reading of the resources of its servers and a clock remain, as well as
  `exec`: a script which calls the tools, shown as `codex.exec`. By its own description it has no file, network nor
  Node. The refusal of `apply_patch` by the sandbox was not tried. It also reads the `AGENTS.md` of the user in `CODEX_HOME`.
- `agy` (tried with 1.6.4) has no option to leave its tools, its other servers or the rules of the user out. It is
  started with a void home folder: none of them is there, and it remains signed in, since the system keeps its login.
  Its server is told by `.agents/mcp_config.json` in the void folder, with `enabledTools` and the token itself: this
  file is deleted after each turn. The settings of the session (`--settings`) allow the tools of this server and deny
  `read_file`, `write_file`, `command`, `execute_url` and `read_url`: a refused call is told to the model, and shown as
  `agy.<tool>`. A file is read from anywhere when it is not denied, and a denial has no exception: so `agy` can not
  read what it wrote of the tools either, is told so with the first message, and learns the arguments from the errors
  of the server. Its search of the web could not be turned off. Its conversations stay in the void folder, which is
  deleted with the `TCliTalk`.
- `claude` and `codex` keep the sessions in their usual folder, as they do in a terminal.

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

Workflow steps and native workbench tasks use the same `TAgentFactory`. Given the same harness,
model, client, limits, rights and tools, they send the same instructions and expose the same skills
and sub-agents.

To use a harness from Pascal, set `TAgentStageDef.HarnessTree` to the stored tree hash and leave
`SystemPrompt` empty. A graph can select a published agent that uses a harness. Without a harness, the inline prompt
and fingerprint are unchanged. With a harness, the fingerprint includes its hash, the runtime
instructions and the delegation policy.

- Each `IAgentExecutionContext` owns a private workspace. File names that collide with the harness,
  even by case, stop the step before the first request. The step excludes mounted paths from its
  output, even if the agent changed them. The stored inputs remain intact.
- A stage refuses a harness with sub-agents unless `AllowSubAgents` is true. Children use the same
  client, model and file permissions. Additional tools in `Tools` belong to the parent alone.
- A child inherits the remaining budget and deadline. The runner checks them and cancellation
  between calls, including after approval and before retrying. An in-flight request can still
  exceed a limit.
- Command execution requires a process runner. On `graphd`, a request for an unavailable agent
  program fails before MCP tool discovery or credential renewal.

`AllowRun` lets an agent execute commands with the rights of the current user. This is not a
sandbox: use a container if you can not trust what the model runs.

## Agent catalogue

The catalogue holds the agents you define. `IGraphService.Agents` still lists the clients you
connected. Rebuild the editor and server together when upgrading to this service contract.

1. Use `ValidateAgent` to check a definition. Give it a model and optionally a system prompt or
   the hash of a stored native harness. `providerKey` names a stored secret. The catalogue never
   fetches the key. The runner resolves it for the provider at execution time.
   A definition accepts 1 to 1,000 turns, a budget of 0 to 10,000 USD and a timeout
   of 0 to 86,400,000 ms. Zero leaves the corresponding limit to the enclosing run.
2. Call `SaveAgentVersion` with the last revision you read, or zero to create the agent.
   A concurrent edit makes that revision stale. Reload with `LoadAgent(name, 0)` before editing
   again. `ListAgentDefinitions` lists the latest revision and the published number separately.
3. Review the saved revision, then call `ApproveAgentVersion` and `PublishAgent` with its number.
   Editing leaves the published revision in use. `ListAgentVersions` shows the history.
   `RestoreAgentVersion` creates a fresh draft, which needs its own approval and publication.

For example, the following parameters pin an `agent` node to a revision that was published.

```json
{"agentRef":"invoice-reviewer","version":7,"prompt":"{{in}}"}
```

Omit `version` or set it to zero to follow the current publication. Both selectors are literal.
The node supplies the prompt, input files and optional output contract. Its inline settings cannot override the definition,
enable a program or add MCP tools. File access defaults to read-only. Nodes without `agentRef`
keep their inline settings.

At launch the service resolves each reference once. A different revision invalidates the step
cache. `Run(id).agentVersions` records the execution number, node, agent name and revision on
each start. The resolved instructions stay out of the graph and the list of references.
Automatic recovery stops if a publication changed during the interruption.

Each user has a private catalogue. Viewers and operators can read their own definitions.
Editors and administrators can also write, approve and publish their own revisions. MCP tools
have no catalogue management access. On a server, use a private graph owned by the same user.
Sharing the graph does not grant access to existing private runs. Start a new run when adding
the first private reference to an inline graph. Subgraphs, failure handlers and unattended
server triggers cannot select a private agent.

## Building with the Graphs assistant

The desktop chooses the tools for each message. Plan is the initial mode.
A change during a response can only remove rights from that turn. Moving back
to the previous mode does not restore them until the next message.

| Mode | Tools available |
|---|---|
| Plan | Read graphs, runs and setup. List, get and validate agents and teams. |
| Build | Plan tools plus graph changes and attributed drafts of agents and teams. No runs. |
| Run | Plan tools plus start and stop. No writes to definitions. |

The editor uses `list_agents`, `get_agent`, `validate_agent`, `list_swarms`,
`get_swarm` and `validate_swarm`. Pass a definition to validate it. Give the
name and base version too for a comparison against the current draft.
`draft_agent` and `draft_swarm` require all three. Use base zero for a new
name. The answer includes the stored version and the changes by field.
Long values are shortened. The comparison in the desktop is against the
published version. When there is none, it shows the proposed definition.

Only a human can approve, publish or give execution rights. Run checks the
actual graph that will execute. It refuses draft execution, unapproved
graphs (even harmless ones) and graphs without `runByAgents`. The external
graph MCP clients retain their existing policy. Neither `builder:plan` nor
`builder:build` is available through daemon configuration or OAuth.

The private catalogue belongs to the signed-in user. `SaveAgentDraft` and
`SaveSwarmDraft` require an editor. The origin is a client label supplied by
the editor, separate from the authenticated owner. A repeat at the current
base reuses an identical pending draft from that caller. Otherwise the new
revision has no approval or publication. Earlier revisions remain immutable.
Existing databases gain an origin column. Old versions display as `editor`.

An agent proposal supplies the model and editable fields. Omitted editable
fields take their defaults. Leave out write access, sub-agent privileges,
harness, provider key and address. Existing user settings for these fields
are retained, including the provider associated with a key or address.
A team can only pin published versions of its owner's agents. No tool reads
secret values. Upgrade the desktop and graphd together for this service API.

## Graphs as agent tools

An inline `agent` node can call a graph synchronously. The model sees the
published tool name, description and input schema. The caller chooses the
graph and version before the run. The model supplies only the arguments.

1. Save a graph such as `lookup` with a manual trigger. Its input is the JSON
   object supplied by the model. End with a node that returns the public
   result, for example a `compose` node returning `{"total":7309}`.
2. Publish the contract in the graph's `settings.graphTool`, as shown below.
   Use the [structured result](#structured-agent-results) schema subset and
   close the input and output objects with `additionalProperties: false`.
3. Save the graph, publish any draft and approve any agent changes. Enable
   `LetAgentsRun('lookup', true)` as a user. Read the current version from
   `Load('lookup')`.
4. In a separate private graph, set **Graph tools** on an inline provider
   agent to `[{"graph":"lookup","version":1}]`, replacing 1 with the
   version you read. Start it as its owner.

```json
{
  "graphTool": {
    "name": "lookup_invoice",
    "description": "Look up the total for an invoice by its integer id.",
    "inputSchema": {
      "type": "object",
      "properties": {"id": {"type": "integer"}},
      "required": ["id"],
      "additionalProperties": false
    },
    "outputSchema": {
      "type": "object",
      "properties": {"total": {"type": "integer"}},
      "required": ["total"],
      "additionalProperties": false
    }
  }
}
```

A node can list up to 16 graphs. Tool names begin with a lowercase ASCII
letter and use lowercase letters, digits and underscores, up to 48 characters.
Each attempt allows up to 64 calls, with at most 64 KiB each for arguments
and result. These limits apply alongside the model turn and spending limits.

The service checks the target before starting and again at each call. A
different version, a pending draft, revoked permission or lost access blocks
the call. Update the pin after reviewing a change. The target must belong to
the caller or be shared. The tool cannot call another graph, agent or team.
The target cannot use MCP or a failure handler. A graph tool cannot be combined with a program, an MCP server or a catalogue
reference on the same node. An agent starting a graph through MCP cannot
obtain these tools. Its existing `run_graph` tool remains asynchronous.

Each call runs inside the calling step, including with `MaxRuns = 1`. It
shares cancellation, the flow budget and the host restrictions on secrets.
Child events identify the parent and graph. Only the user can answer an
approval on the parent run. On retry, the same call in the same position
with the same arguments can reuse completed steps in its journal. The
usual cache settings of the child steps still apply. A new run starts
a separate journal. Validate the public result carefully. A tool whose
output fails validation may already have performed its actions.

## Teams of agents

A `swarm` is a private, versioned team. A graph starts one entry point. Each member
can delegate only along its own outgoing links. A reply is part of the call and does
not give the recipient permission to start a conversation in the opposite direction.

For example, publish `manager` and `reviewer` in the agent catalogue, then use their
published version numbers in a team definition.

```json
{
  "members": [
    {"agent": "manager", "version": 1},
    {"agent": "reviewer", "version": 2}
  ],
  "entryPoints": ["manager"],
  "communicationFlows": [
    {"from": "manager", "to": "reviewer", "mode": "delegate"}
  ],
  "maxDepth": 4,
  "maxCalls": 16,
  "maxUsd": 0
}
```

Use the following calls on the editor's `IGraphService`. Rebuild client and server
together for this contract.

1. `ListSwarms` lists your teams. `LoadSwarm('audit', 0)` returns the latest draft or
   publication. Use a positive number to read a specific revision.
2. `ValidateSwarm(definition)` checks the team and its member references.
3. `SaveSwarmVersion('audit', definition, base)` returns the revision number. Use zero
   for a new name, otherwise the latest revision you read. A stale base is refused.
4. `PublishSwarm('audit', revision)` makes the latest revision available to graphs.
   A later edit leaves the previous publication in use until published.

A graph node takes the following parameters. Leave `entryPoint` empty to use the first
entry. Zero follows the published team. A positive `version` pins a previously published
team. Publishing a new agent revision does not change any team that uses that agent.

```json
{"swarmRef":"audit","version":0,"entryPoint":"manager","prompt":"Check {{in}}"}
```

The node returns the entry agent's `answer`, `tree` and `session`. Its child sessions
record the delegation tree. `Run(id).agentVersions` identifies the team revision,
entry point and member pins. A changed publication invalidates the node cache and
blocks automatic recovery of an interrupted run.

The private graph and its team must belong to the same user. A viewer can read and
validate their own teams. An editor or administrator can save and publish them.
MCP tools cannot manage the catalogue. A subgraph or unattended server trigger
has no catalogue identity and cannot use a team.

Calls run sequentially within a team execution. A child starts with a separate
workspace, cannot acquire write access from a read-only caller, and cannot delegate
to an active ancestor. A path through another member does not grant a direct link.
A team has at most 32 members. `maxDepth` counts delegation edges (1 to 16,
default 4). `maxCalls` counts attempts across the team, including refused
destinations (1 to 256, default 16). The team, parent and flow share cost
accounting, cancellation and deadlines. Zero for `maxUsd` adds no team limit.
Only the entry agent keeps file changes. Each child receives its own copy of
the original input files and returns only its answer on success.

## Persistent conversations

A user with at least the operator role can speak to a published agent or team.
Each conversation belongs to its creator, even when another user is an
administrator. The local service has its own conversations. No MCP tool or
agent gate can use the conversation methods. Rebuild the desktop and server
together because the service interface changed.

1. Call `ListConversations` to reopen a thread or
   `CreateConversation('agent', 'helper', 0, '')` to start one. For a team use
   `'swarm'` and an entry point (empty chooses the first). Zero selects the
   current published version. The conversation keeps that version.
2. Call `SendMessage(id, revision, request, text)` on an idle thread. Give each
   message a new opaque identifier such as a UUID (up to 128 ASCII characters).
   A retry with that identifier and the same text returns the accepted turn,
   even at an old revision. Text is limited to 64 KiB. One turn runs at a time
   per conversation, sharing service slots and the cost limit with graph runs.
3. Poll `ConversationEvents(id, after, limit)` and
   `ConversationItems(id, after, limit, first, second)` independently.
   Start at zero, read 1 to 200 rows and pass each returned `cursor` to the
   next call, including after a reconnect. Read on while `more` is true.
   The header revision can be ahead of the page. Two empty names give the
   common chat. Two member names select the tasks and answers between them
   in either direction. A delegate only recalls its own work for that caller.
4. `CancelTurn(id, turn, false)` asks the active call to stop. A provider may
   take time to return. Use true to finish the current model round and its
   tool calls. `CloseConversation(id, revision)` leaves an idle thread readable.

Each event has a sequence number within its conversation. A delegated run
carries its own `runId` and the `parentRunId` of the caller. The event feed
includes delegates, tool progress, usage and the outcome. It carries no raw
provider records. There is no token stream. On restart an unfinished turn
becomes interrupted. A tool with an unknown outcome is reported to the model
as such and the engine never repeats it during recovery.

The journal stores complete protocol messages separately from the visible
transcript. Protect the database and backups as sensitive data. This format
is not encryption. It requires compatible mormot2-ai message records and
rejects unreadable history. Each turn reads the journal and rebuilds a
context of recent whole turns (a soft limit of 96 messages). Start a user
message with `/decision ` to retain that decision beyond this window.
Unresolved call groups also survive compaction. The stored history stays
intact. Files in an agent workspace do not carry over to another turn.

## Improving a published agent with Harness²

Choose a completed run and an agent node. `CaptureCase` reconstructs the request
from the stored graph and upstream outputs and checks it against the original
session. Give it a domain, the correct answer and a decision whether to hold
the case out. A capture is a private copy in the database. It survives pruning
of the run. Only keep inputs and answers you are allowed to retain.

This first workbench improves a system prompt. It requires a published catalogue
agent with a model on **this computer** (on the server for a remote editor).
The answer must come from one fresh turn. Partial runs, retries, pinned answers,
structured results, files, graph tools, harnesses, sub-agents, write access and
agents with a dollar or time limit are excluded. The campaign never starts the
graph again. Its model calls have no tools.

1. `ListImprovementCases` gives the metadata of your cases. Call `CreateCampaign`
   with 2 to 64 case IDs for one agent version and domain. Reserve at least one
   case for comparison and leave at least one to learn from. A request cannot
   be in both sets.
2. `StartCampaign` starts a background task. Only one campaign runs at a time.
   Inspect `ListCampaigns` and `CampaignResults`, or call `StopCampaign`.
   A restart begins the experiment again with the calls still available.
   The service records each call before inference. A local model has no dollar
   price. Allow 16 calls per learning case and two per reserved case, plus
   headroom for corrections, up to 1,000 in total.
3. For each learning case the existing improver uses parallel mode with k = 2,
   executing one call at a time. Eight worker runs and six proposal and
   composition sessions feed a blind selection and a reflection. The next
   case can use this experience. The journal, files and experience library
   live only for this campaign. The selection sees anonymous outputs. Neither
   the private answers nor the reserved cases go to the proposing sessions.
4. The last selected prompt and the published prompt each answer every
   reserved request. The judge compares text after trimming outer whitespace
   and normalizing CRLF. `CompareCandidate` shows both prompts, exact matches,
   regressions and elapsed times. A fallback, incomplete run, tie or lost
   match prevents a draft.
5. `CreateCandidateVersion` writes only a new system prompt. A user still
   reviews, approves and publishes the version in the catalogue. Publishing
   another baseline invalidates a proposal.

Each account can keep 1,000 cases and 200 campaigns. Use `DeleteCampaign`
after a campaign stops to remove its report. The cases and any draft stay.
`DeleteImprovementCase` removes a case once no campaign references it.
These operations remove database rows. They do not erase the original run
or any database backups.

A stop request reaches the native model. It can take time to finish processing
the input before checking cancellation. Closing the application waits for it.
Use distinct model filenames when replacing weights. The model name identifies
the local provider's model, so replacing a file in place cannot be detected.

The regression suite passed twice on Windows and once on Linux. A Qwen3 4B
trial on Windows completed a learning case and a held-out comparison in 18
calls. Both prompts matched the reference, so no draft was offered. The
successful draft path is covered with scripted responses.

The server requires an editor and isolates cases and campaigns by account.
These operations are absent from MCP. The service interface changed, so build
the application and server together.

## Structured agent results

An `agent` node can give the next node a checked JSON object. Set **outputSchema** on
the node, including when it uses a published agent. For a plain answer, leave the schema and rules empty with zero repairs.
The contract belongs to the graph because it describes what the next step needs.

For example, set `outputSchema` to this JSON text to require an invoice total.

```json
{
  "type": "object",
  "properties": {
    "invoice": {
      "type": "object",
      "properties": { "total": { "type": "number" } },
      "required": ["total"]
    }
  },
  "required": ["invoice"]
}
```

Set `outputRules` to the following JSON text to reject negative totals.

```json
[{"path":"invoice.total","op":"gte","value":0}]
```

This JSON Schema subset accepts `type`, `properties`, `required`, `additionalProperties`
(boolean), `items`, scalar `enum`, `title` and `description`. Declare required fields in
`properties`. Unknown keywords and duplicate names are rejected. Names are case-sensitive
and cannot differ only by case. Write literal JSON, without templates. A rule follows
a dotted path through declared objects. Use `eq` for scalar equality, `gte` and `lte`
for numeric bounds, or `nonempty` without `value` for text, arrays or objects. Missing
paths fail. Whole numbers must fit a signed 64-bit integer. Decimals use double precision.

The limits are 32 KiB for the schema, 12 levels of nested schemas, 8 KiB for up to
32 rules, and 256 KiB for the answer. Each JSON object can have up to 256 properties.

The schema checks the shape of the result. A rule checks a condition on its data.
Neither can verify that the total matches the source document. The next node can use
`{{in.result.invoice.total}}`. The output keeps `answer`, `tree` and `session`.
A successful check adds `result`, `validation.valid` and `validation.repairs`.

The model first does its work, then formats the answer in a separate call without tools.
`maxRepairs` allows 0 to 3 further calls without tools if the result fails a check.
It defaults to zero. Allow at least two turns, plus a turn for each tool round and repair.
They share the same deadline and budget. A structured node ignores whole-node retries
so a rejected result cannot repeat a tool call. Explicitly running the node again
can repeat its work. A change to the schema, rules or repair count invalidates the cache.

Use the default provider, a configured provider or a model on this computer.
External programs cannot guarantee a final call without tools and reject this option.
The native CPU trial with Qwen3-4B-Instruct-2507 Q4_K_M extracted a total of 42 from a
sample invoice in one finalization call. Scripted clients cover failed checks and repairs.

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
parameters, and executes. A connector is one more implementation. A parameter has a kind which
says how it is edited and how values are written into it: `nfJson`, `nfUrl`, `nfHeaders`, `nfRaw`
for a template its node replaces itself, `nfSecret` for the name of a secret. `Info.Version` and
`Stamp` say what else a result depends on, so that a node runs again when its kind changed.

| Kind | What it does |
|---|---|
| `trigger.manual`, `trigger.schedule`, `trigger.webhook` | start a graph: by a user, every so often or every day at a time, or when its address is called. The time of a day may be kept to some days (`days`: `mon,tue`.., `weekdays`, `weekends`) and given for another place (`utcOffset`, hours from UTC, e.g. `5.5` or `-5`: a fixed offset, which does not follow summer time) |
| `http.request` | calls a server, with a bearer, basic or header authentication from a secret, or OAuth2 |
| `gmail` | sends, searches or reads the mails of a Google account, with an `oauth2` credential kept for `gmail.googleapis.com`; scopes `gmail.send` to send, `gmail.readonly` to search and read |
| `trigger.gmail` | starts its graph once for each new mail of a search, asked every so many minutes; the mails which are there the first time, and those which come while the process is not running, start nothing |
| `mcp.call` | calls a tool of a Model Context Protocol server over HTTP, or lists its tools, with or without a credential; it speaks the revision of 2026-07-28 (no handshake) and the one of 2025-06-18 (handshake, session), and finds out which. An editor asks `FieldChoices` for the names of the tools of a server |
| `agent` with `program` | the agent node may run through an installed program (`claude`, `codex`, `agy`) instead of the provider, with `account` as the folder of its account (e.g. `~/.claude-work`): no API key is needed, and no provider. The `graphd` daemon does not run programs: there, such a node fails, and it is the program linked to an editor which runs them. It never runs commands; `maxTurns` is ignored; what it wrote is kept only if the node may write files. With `claude`, the tools named in `mcpTools` are given to the program itself, without a credential, and the program then starts without `--safe-mode` (which would ignore the server): what the account folder holds (CLAUDE.md, plugins) is read by the session |
| `agent` with `provider: this computer` | the model is a GGUF file of the folder of models (`localModel`, a file name with no path), loaded in this process by the inference engine of mormot2-ai, on the processor or on a Vulkan graphics card (`localDevice`: `cpu` or `gpu`): no server and no key. A model stays in memory once loaded. Only where a `TNativeModels` is given (`harness.infra.native`): `graphd` has one when its configuration names a folder (`Models`), and then has agents even with no other provider |
| `sound.play` | plays a WAV file of the folder of the graphs on the computer of the process, one at a time, and waits for its end unless `wait` is off: `path`. It gives `{"path":..,"seconds":..}`. In `harness.infra.sound`, for a program which a user sits at: `graphd` does not have it. Windows plays it by itself; elsewhere `paplay` or `aplay` is asked, which was compiled and not executed |
| `speech` | asks a server of voices of the OpenAI form (`POST /v1/audio/speech`) to say a text, and writes the sound into the folder of the graphs: `url`, `key` (a stored secret, or none), `text`, `voice`, `model`, `language`, `speed`, `format`, `path`. It gives `{"path":..,"bytes":..,"type":..}`. Only with a folder of files and the right to call servers |
| `agent` with `provider` | the agent node may name its own provider of models instead of the one of the program: `openai compatible` (any such server, a model on this computer included: llama.cpp, Ollama) or `anthropic`, with `providerUrl` (empty for the official address) and `providerKey`, the name of a stored secret (empty for a server which asks none). The key is only given for the server it is kept for, and an address which is given follows `Reach`: a local one needs `local`, or its place in `Allowed`. Gemini is reached this way, at `https://generativelanguage.googleapis.com/v1beta/openai`: it was executed for real with `gemini-3.5-flash-lite` and a stored key, an answer without a tool and then a `write_file` followed by its answer. The second one needs a mormot2-ai which sends back the `extra_content` of a tool call (its local branch `gemini-tool-extra`); without it Gemini answers HTTP 400 to the result of the tool |
| `agent` with `mcpUrl` | the agent node may also call tools of such a server: only the ones named in `mcpTools`, told to the model as `mcp_` followed by their name. What a tool says of itself is cut at 1,024 characters and what it answers at 48 KiB; a tool which fails answers `Error:` to the model. What a server says is read by the model: name only the tools of a server you trust, above all for an agent which may write files or run commands |
| `agent` | a model working on a prompt, with stored files |
| `swarm` | start a [published team](#teams-of-agents) at an allowed entry point |
| `agent` with `outputSchema` | [structured results](#structured-agent-results) with optional rules and bounded repairs without tools |
| `agent` with `agentRef` | a published agent from the owner's catalogue, optionally pinned by `version` |
| `condition`, `switch` | follow one output |
| `compose`, `map`, `filter`, `merge` | build a value, one per item of a list, the items which match, one value from several links |
| `wait`, `stop`, `approval` | give the input later, end a branch or fail the run, wait for the answer of a user |
| `graph.run` | executes another stored graph, once or for each item of a list: this is how a graph loops |
| `email.send`, `file.read`, `file.write` | need a mail server and a folder, given when they are registered |

A trigger which asks a server (`trigger.gmail`) stores what it already saw: started again, the program starts the graph for what came while it was closed, within what one question returns (`max`). What it remembers is forgotten when its question changes, and when the graph is made active or not: what came meanwhile is then not new.

A graph which is active has two writings: what was published, which its triggers and the graphs which call it execute, and its draft, which `Save` then keeps and which only who writes it executes (`StartDraft`, `StartUpTo`). `Publish` makes the draft what is executed, if it is valid, and `Discard` forgets it. A graph which is not active has one writing only, and a graph which stops being active keeps what was written of it. `List` says which graphs have a `draft`.

Every change of what is written of a graph is kept as a version, in a table of its own (`TOrmGraphVersion`): its number, which grows for each graph, its time, its author (the user of the server, or nobody in a program without users), its `origin` (some words of who made the call: `editor` by default, `mcp:<client>`...) and the whole graph. A version is made when a graph is saved, published, discarded or restored, and when a graph with a draft stops being active; the graph and its version are stored together or not at all. A graph saved as it already is stays at its version, since an editor saves before each run. `Load` and `List` give the present number as `version`. `SaveVersion` and `PublishVersion` take the number which was read, and are refused if the graph changed since; `Save` and `Publish` still write whatever the version. `Versions` lists them, `LoadVersion` gives one, `RestoreVersion` writes one again as a new version (the draft of an active graph), `PruneVersions` forgets all but the last ones, and `Remove` removes them with their graph, but the last number: another graph of this name goes on after it, so that who read a version never writes on, nor approves, the one of another graph. A graph which was stored before there were versions is at version 0, and what it was is not kept when it is next written.

The `error` output gives `{"message":..,"node":..,"kind":..,"status":..,"attempt":..}`.
The kind is `status` for an HTTP error, `credential`, `network`, `tool`, `agent`, `raised`
(a `stop` node), `node` (invalid input) or `internal`. Preparation failures have attempt 0.

Each attempt records `errorKind` and `errorStatus` in the journal. Earlier databases return
an empty kind and status 0 for old failures. A retry can read `TFlowContext.PreviousErrorKind`
and `PreviousErrorStatus`. Cancellation before the next attempt preserves the previous failure.
Cancellation during retry preparation, a wait or an approval records `cancelled` with
status 0. Cancellation does not follow the `error` output.

Each node may have `settings`, whatever its kind: `retries` with `retryDelay` and `retryBackoff`,
`onError` set to `continue` to follow its `error` output instead of failing, `disabled` to be as a
link, `pin` for a value which replaces its execution - with `pinRoute`, the output it follows,
when its kind has several - `cache` set to `never`, or `cacheSeconds`. A disabled node with
several outputs, or a disabled trigger, follows none. A failure which continues stays a failure
in the journal: the next execution of the run tries the node again.
A graph which calls itself, directly or not, is refused before any of its nodes runs. A run
which waits for an approval leaves its place to another run. An approval inside a graph which is called asks the run which called it: its name is then the calling node, `/`, and its own node (`call/ask`), with `#index` after a node which calls for each item (`each#0/ask`), and this is the name `Decide` takes.

A graph may have `settings` too: `onFailure` names the graph started when one of its runs fails,
and `maxUsd` is the budget of a run. Nodes which run at the same time share it as they spend: an agent tells each answer it paid, and stops once nothing is left for all; a program has what it may spend kept aside when it starts, since it tells its cost at its end; a graph which is called tells its caller as it goes. Two agents may each end the answer they were in, so a run can go over by one answer for each node in parallel.

A secret is never written in a graph: a node has the name of a secret, which is asked to an
`ISecretStore` when it runs - by default the environment variables whose name starts with
`HARNESS_SECRET_`: the secret `GMAIL` is the variable `HARNESS_SECRET_GMAIL`, and a graph can not
read the other variables of the process. Its value is not in the parameters, the journal, the
events nor the errors, and it is replaced by `***` in what a server answers.

With its `oauth2` authentication, `http.request` asks a token to `tokenUrl` from a refresh token,
or from the client alone, keeps it in memory until it expires, and asks another one if the
server answers 401. This is enough for an API such as Gmail once a refresh token was obtained
elsewhere and stored as a secret: the consent screen which gives it is not done, and a refresh
token which the server replaces is not stored back.

`TStoredSecrets` in `harness.app.secrets` keeps secrets in the database, each one encrypted with
AES-256-GCM under a key derived from a master key which is itself never stored: `SecretsKeyEnv`
of `graphd` names the environment variable which has it. `SetSecret`, `RemoveSecret` and
`SecretNames` of `IGraphService` write, remove and list them: nothing gives a value back. What
is not stored is still asked to the environment. A lost master key loses the stored secrets.

A credential is what a node needs to be known by a server, stored whole and named in the graph:
A credential which is written again under its name and its kind keeps what is secret in it where the new object does not give it, so that it can be edited without typing its secrets again: only as long as its servers and its `tokenUrl` stay what they were - or whoever may write a credential could have a stored secret sent to a server of its own - and it is then refused with "give its secrets again". Another `scope` keeps the secret of the client and drops the refresh token: the consent is to be given again. To take a secret away, remove the credential.
`SetCredential` of `IGraphService` takes a JSON object with its `kind` - `bearer` with `token`,
`basic` with `user` and `password`, `header` with `header` and `value`, or `oauth2` with
`tokenUrl`, `clientId` and if needed `clientSecret`, `refreshToken` and `scope` - and the servers
it is kept for. `Credentials` lists them with what is not secret, and nothing gives the rest
back. They are encrypted as the secrets are, apart from them: a node can not ask a credential as
a secret. `http.request` uses one with its `credential` authentication. For `oauth2`, the token
is asked when needed and kept in memory, asked again once if the server answers 401, by one node
at a time; when the server of the tokens gives another refresh token, it replaces the stored
one, which the `oauth2` authentication from secrets can not do. The address of the tokens belongs
to the credential, so only the called server is checked against its servers.

`mcp.call`, tool discovery and agent tools share the OAuth token cache. Each request checks
the credential's current host restrictions and renews expired tokens. Concurrent callers
share a single renewal. On HTTP 401 the MCP client retries only the refused request, once,
with a different token. It does not retry on 403, server errors or a lost response. Graph
retry settings still apply separately. The HTTP transport also disables automatic retries
after sending non-idempotent requests such as POST.

Cached access tokens are tied to the stored credential and its allowed hosts. The built-in
vault checks both under lock before saving a rotated refresh token. Custom stores can provide
the same guarantee by implementing `ICredentialRenewal`. OAuth errors include the HTTP status
and a recognized error code only, since a server's description may repeat sensitive data.

The first refresh token of an `oauth2` credential comes from the consent of a user, when the
credential has an `authUrl`: `ConsentUrl` gives the address to open in a browser, with a state
and a PKCE challenge, and `ConsentCode` exchanges the code which comes back for a refresh token,
stored in the credential. The answer comes back to the machine of the user, as
`http://127.0.0.1:port/path`, or to an https address; a state is accepted once, for ten minutes.
`authParams` of the credential is added to the address, for the servers which only give a
refresh token when asked - `access_type=offline&prompt=consent` for Google. `TGraphService.Http`
is what calls the server of the tokens.
While a `graph.run` node executes, `Events` gives a `child` event for each node of the called
graph when it starts and when it ends, with the `parent` node, the `graph`, the `item` when it is
called for each item, its state and its error, but not its value. A graph called by the called
graph has both nodes in `parent`, as `outer/inner`. These nodes are not nodes of the run.

A stored secret can be kept for some servers: `SetSecretFor` gives them as `name`, `name:port` or
`*.domain` separated by commas, and `SecretHosts` returns them. `http.request` then fails before
it calls anything else with this secret, and the token of an `oauth2` authentication follows the
same rule: the server of the tokens and the called one must both be listed. A graph received from
someone else can so not send such a secret to its own server. The servers are changed with the
value only, they are authenticated with it - changed or removed in the database, the secret is
void - and an address with a user name, a backslash or an IPv6 address is refused for such a
secret. A secret of the environment, or one written with `SetSecret`, may go to any server.

`IGraphService` in `harness.serv.graph.api` is what an editor or a remote client needs: the catalog
of the kinds, `Validate`, `Save`, `Load`, `List`, `Activate`, `Start`, `StartUpTo` a node, `Stop`,
`Decide` an approval, the `Events` of a run after a sequence number, `Run` for its state, `Runs`,
`Prune`, the versions of a graph, and the secrets. It only exchanges names, numbers and JSON values, so that it can be published later
as a mORMot interface-based service. `TGraphService` is its implementation in the current
process: one thread per run, `MaxRuns` of them at once, the others waiting for their turn.

`TGraphTriggers` in `harness.serv.triggers` starts the active graphs. A schedule which was missed,
or whose previous run is not finished, is not caught up. Webhooks listen on `127.0.0.1` unless
another address is given, answer 202 with the identifier of the run, check the secret of their
node in the `X-Webhook-Secret` header - or, when the node says `signature`, the HMAC-SHA256 of
the body under this secret in `X-Hub-Signature-256`, as GitHub sends it - and give the same run to a request sent again with the same
`Idempotency-Key`. Only POST is accepted, a request which has an `Origin` header is refused, so
that a web page can not start a graph, and 429 is answered when `MaxActive` runs are not
finished. Out of this machine, a webhook without a secret is refused.

`graphd` is the server: `graphd graphd.json` stores the graphs, executes them, starts them from
their schedules and webhooks, and publishes `IGraphService` to the editors. `TGraphServer` in
`harness.serv.remote` and `TGraphClient` in `harness.serv.remote.client` are both ends, so that an
editor uses the same interface for this process or for a server.

```json
{
  "Database": "graphs.db",
  "Files": "files",
  "Listen": "127.0.0.1", "Port": 8765,
  "User": "me", "PasswordEnv": "GRAPHD_PASSWORD",
  "WebhookListen": "127.0.0.1", "WebhookPort": 8766,
  "SecretsKeyEnv": "GRAPHD_SECRETS_KEY",
  "MaxRuns": 4, "KeepRuns": 50, "KeepVersions": 200, "MaxUsd": 2,
  "Prices": [{ "Model": "claude-haiku*", "Input": 1, "Output": 5 }],
  "Reach": "public", "Allowed": ["localhost:11434"],
  "Provider": { "Kind": "anthropic", "ApiKeyEnv": "ANTHROPIC_API_KEY" }
}
```

Both addresses are `127.0.0.1` unless the file says `0.0.0.0`, or one address of the machine.
The editors have a first user (`User`), who may do everything, whose password of at least 12 characters is in an environment
variable; the users every mORMot server has by default are removed. The first user too may have a `PasswordHash` in place of its `PasswordEnv`: no password is then anywhere on the server. `Users` adds other ones, each with a `Name`, a `Role`, and a `PasswordEnv` or a `PasswordHash`: a `viewer` reads the graphs, their versions and their runs; an `operator` also starts what is published, answers the approvals and stops a run; an `editor` also writes, publishes, restores, approves and activates the graphs, starts their drafts, and reads the names of the stored secrets and credentials; an `admin` also writes the secrets and the credentials, and forgets runs and versions. A method which no role names is for the admins only. An editor is trusted: its graphs may use any stored secret or credential, where these may be sent. Requests are signed, not
encrypted, and the password of a mail server or the secret of a webhook travel as the nodes send
them: out of the machine, put a TLS proxy or a tunnel before both ports. Every run has the rights
of the process, whoever started it: what separates the users is which graphs and runs each of them sees, as said below.

The server keeps of a password only what checks who knows it: a salted bcrypt value, for the login of mORMot 2 which follows the SCRAM pattern: by its documentation the password is not sent, what is stored does not let anyone log in, and the server proves to the client that it knows this value. What was checked here is that the stored value used as a password is refused, and that it does not contain the password. `graphd config.json /hash NAME /password PASSWORD_ENV` writes this value for a user: it goes in `PasswordHash`, is made for this name only, and does not need to be kept secret as a password does - though who has it may try passwords against it at leisure, so the file is not to be published.

**Who tries passwords** is refused after 10 failures for one user from one address: for a quarter of an hour from an address of the Internet, for a minute from any other one, which may be a proxy, and so everyone. The right password is refused too meanwhile, with the same words, and an unknown name is not told either. Neither a name nor an address is ever refused alone: who only knows the name of the administrator does not keep them out from another address, what is refused does not make it last longer, an open editor goes on, and a restart of `graphd` forgets it all. Behind a proxy, set `"ProxyHeader": "X-Real-IP"`, the header in which it writes the address of who calls, as `McpProxyHeader` below: it is only believed from a private or loopback address, and the proxy has to set it itself. **Without it, everyone who comes through the proxy has one address**, and someone who tries passwords there can keep a user from logging in for as long as it goes on. With it, a connection made on the computer itself, or by a tunnel, has an address of its own: the way in which is left if the one of the proxy is refused. An IPv6 address counts for its whole /64 network. Guesses which come from many addresses are only slowed down one address at a time: a long password is what stops them.

The `Users` are read again when the file of the configuration changes, within a few seconds and without stopping anything: a user is added, removed, or given another role. Every user then logs in again, which the editor does by itself; a user who was removed is out at once, and a role which was lowered is the one of the next call. Nothing else of the file is read again, and a file which is wrong leaves the users as they were, with a line on the console which says why. A new user needs a `PasswordHash`: a running process does not see a new environment variable.

The key of the stored secrets is changed while the server is stopped: `graphd config.json /rekey NEW_KEY_ENV` reads every stored secret and credential with the present key (`SecretsKeyEnv`), seals them with the value of the environment variable which is named, and writes them as one: all of them, or none if one can not be read. The next start needs the new key, and the old one reads nothing any more.

A stored secret is written again without its value to send it to fewer servers: its value stays the stored one. More servers, or any server, need the value again, so that who may write a secret can not have a stored one sent to a server of its own.

`THttpPort.Limit` changes which servers may be reached while runs call them: a program lets its user choose it.

A graph of a server belongs to who wrote it first, when this user is not an administrator: the other users do not see it, nor its runs, its name is not listed, and it is answered as an unknown graph; its name is refused to them as taken. Its owner or an administrator shares it (`Share`), and the other users then have it for what their role allows. An administrator sees every graph, and what it writes first belongs to nobody: everyone has it, as what was stored before there were users. Who is not an administrator can not store a graph whose `graph.run` node names a graph it does not see, or computes this name. The limits: the stored secrets and credentials are those of the server, so the graph of any editor may use them where they may be sent; a webhook address starts its graph whoever calls it; and a graph which stops being shared is still called by the graphs which already named it.

The catalog tells for a kind of node the members of what it gives when they are always the same (`gives`: `status`, `body`, `headers` for a request, `answer`, `tree`, `session` for an agent), so that an editor offers `{{in.status}}` before the node ever ran; a kind whose output depends on its parameters or on a server tells none.

A server whose configuration has no `Provider` still offers the agent node: each node then names its provider and the stored secret which has its key, which an administrator stores from an editor (`SecretsKeyEnv` is needed); no key is then in a file or in the environment of the server.

`Prices` lists rates in USD per million tokens. The first matching `Model` name or pattern wins.
Enter both `Input` and `Output` using your provider's rates. The example above is illustrative.
Missing or negative rates prevent startup. For a free model, set both rates explicitly to zero,
for example `{ "Model": "*.gguf", "Input": 0, "Output": 0 }`.

With a server, graph or agent budget, the runner checks prices before calling any model, including
those of potential delegates. Missing token usage fails the session even on the last node.
Calls already in progress may still finish after a shared budget runs out.

`KeepRuns` and `KeepVersions` in the configuration are how many runs and versions of each graph the server keeps, checked every minute: all of them by default.

`"Log": "log"` in the configuration names a folder, beside it, where the server writes what failed: the exceptions, the errors and the warnings, with their reason. A request, its values, a secret or a password are never written there.

A kind of node tells an editor two more things in the catalog. `help` is a few plain lines on what it does, what its fields mean and what it gives. `when`, on a field, says when this field is of use from the other ones (`operation=send`, `auth=bearer|basic|header`, `secret!=` for not empty, several joined by ` & `): an editor shows the field only then. Nothing of it changes what a node does. A new kind declares them with `Help([...])` and `When('condition', [fields])`.

### For an agent

An agent reads, checks, writes and runs the graphs through tools of the Model Context Protocol. Each tool needs one right: `graph:read`, which is the only one given by default, `graph:write` or `graph:run`. The tools of a right which was not given do not exist.

With `graph:read`:

| tool | arguments | gives |
|---|---|---|
| `list_kinds` | | each kind of node, with one line on what it does |
| `describe_kind` | `kind` | one kind in full: its ports, its fields (type, choices, required, when they are of use), what it gives, its help |
| `get_setup` | | what the graphs can use where they run: the providers an agent node may name, the programs with whether each is installed and signed in, the model files of this computer, and the names of the stored secrets and credentials (never a value) |
| `list_models` | `provider`, `providerUrl`, `providerKey` | the models a provider says it has; with no argument, the provider which is set up here. An address which is given has to be a public one, and only gets a secret which is kept for its server |
| `list_server_tools` | `url`, `credential` | the tools of a server of the Model Context Protocol, by name. The address has to be a public one, and a credential is only sent when it is kept for this server |
| `list_graphs` | | the stored graphs: active or not, with a draft or not, their triggers, whether `run_graph` may start them (`runByAgents`) |
| `get_graph` | `name` | a graph as JSON, its draft when it has one; its `version`, `approved`, and what a user has to approve (`toApprove`) |
| `list_versions` | `name`, `limit` (20, at most 100) | the versions, the last first: when, by whom, by which program (`origin`), approved or not |
| `get_version` | `name`, `version` | what a graph was |
| `validate_graph` | `graph` | the list of what is wrong, empty when it is valid; nothing is stored |
| `list_runs` | `graph`, `limit` (20, at most 100) | the last runs of a graph, with the agent (`origin`) which started each and its user (`author`) |
| `get_run` | `run`, `node`, `definition` | one run, with the state, output and error of each node; a long value is cut unless `node` names its node |

With `graph:write`:

| tool | arguments | does |
|---|---|---|
| `save_graph` | `name`, `graph`, `base` | writes a whole graph: a new one (`base` 0) or a new version |
| `patch_graph` | `name`, `base`, `operations` | changes some parts of a stored graph, all of them or none |
| `restore_version` | `name`, `version`, `base` | writes again what a graph was, as a new version |

With `graph:run`:

| tool | arguments | does |
|---|---|---|
| `run_graph` | `name`, `input`, `draft` | starts what is published, or the draft, of a graph which a user lets the agents start; gives the number of the run at once |
| `stop_run` | `run` | stops a run which the same caller started with `run_graph`, and no other one |

`base` is the version which the agent read: nothing is written if the graph changed since. What is written of an active graph is its draft, and a graph which is not valid is refused with what is wrong. An operation of `patch_graph` is one of `add_node` (`node`), `remove_node` (`id`), `set_params` (`id`, `params`), `set_settings` (`id`, `settings`), `set_title` (`id`, `title`), `rename_node` (`id`, `to`), `move_node` (`id`, `x`, `y`), `connect` and `disconnect` (`from`, `to`, `fromPort`, `toPort`), `set_graph_settings` (`settings`):

```json
[{"op":"add_node","node":{"id":"get","kind":"http.request","params":{"url":"https://example.org"}}},
 {"op":"connect","from":"start","to":"get"},
 {"op":"set_params","id":"write","params":{"value":"{{$get.status}}","old":null}}]
```

A run keeps the agent which started it: `origin` is `mcp:<its name>` and `author` its user, both void for a user or a trigger. `stop_run` only stops a run of the same user; where the agents do not log in, of the same `origin` too. This name is only what the agent says of itself: it avoids a mistake, not a lie. A user stops any run, and one which a user executes again is not the one of the agent any more.

`null` removes a parameter or a setting. What is not named stays as it is, also what the agent only saw as `***`.

**No tool removes a graph, shares it, publishes a draft, activates triggers, approves a version, lets the agents start a graph, answers the approval of a run, nor reads or writes a secret or a credential.** `graph:activate` is the name of a right which no configuration gives.

#### What a user approves

A graph which an agent wrote is the graph of someone else. Its version says so (`origin` begins with `mcp`), and it is not approved until a user approves it. Meanwhile it is executed only if all its nodes are harmless: the triggers by hand, by time and by webhook, `compose`, `condition`, `switch`, `merge`, `map`, `filter`, `wait`, `stop`, `approval`, `http.request` without a secret nor a credential - and then only to a public address of the Internet, whatever `Reach` and `Allowed` say -, and `graph.run` of a graph which is harmless too. Everything else is refused with its reason: a secret or a credential, a mail, an agent, a tool of a MCP server, a file, a sound, a kind which does not say that it is harmless. Its triggers can not be activated either.

- A user approves by saving the graph, by restoring one of its versions, by publishing its draft, or with `IGraphService.ApproveVersion(name, version)`, which writes nothing else. The number is the one which was read: what an agent wrote since is not approved with it. `Save` and `Publish` have no such number, and approve what is there. An `editor` may do it.
- The next version of an agent has to be approved again. The draft and what is published are approved apart: what a user published goes on while an agent writes the draft.
- An approved graph only calls approved graphs, also with `onFailure`: an agent can not change what it does by writing a graph it calls. Such a call fails until a user approves the other graph.
- `List`, `Versions` and `Load` say `approved`, and `ApprovalReasons` what is not harmless.
- The approval is about what is executed, not about who starts it: see below.

#### Which graphs an agent may start

`run_graph` starts an approved graph only if a user allowed it, with `IGraphService.LetAgentsRun(name, true)` (an `editor` may do it). It is `false` for every graph, new or already stored, and the agent is then told to ask the user. Once allowed, the graph is started with any input the agent likes, as often as it likes: read what the graph does with its input first. `list_graphs` and `get_graph` show it as `runByAgents`, and so do `List` and `Load`.

- It is kept beside the graph, not in it: nothing which is saved, patched, restored, approved or published changes it, and an agent can not write it. It goes away with the graph.
- What an agent wrote and nobody approved needs no permission: it is only executed when it is harmless, as said above, and the agent could write the same thing in a new graph anyway. This is how it tries what it wrote. Once a user approves it, the permission is needed.
- An allowed graph may call the other approved graphs, whether they are allowed or not: who allows it allows what it does.
- A run which waited when `graphd` stopped goes on only if its graph is still allowed.

#### What is always refused to an agent

- `***` anywhere in what it writes: it would replace the real value.
- A secret which is typed, by the name of its member or by its form. A graph has the name of a secret.
- `program` and `account` of an `agent` node, which start a program of this computer. What a user wrote there stays, in the same node only: an agent neither changes it, copies it, renames its node, nor gets it back from an older version.
- Any member named `AllowRun`, however it is written.

#### How to serve them

- `graphmcp graphs.db` reads the file of a database and speaks on stdin and stdout, for an agent which starts it by itself, with `graph:read` only: `claude mcp add harness-graphs -- C:\path\graphmcp.exe C:\path\graphs.db`, or `{"mcpServers":{"harness-graphs":{"command":"C:\\path\\graphmcp.exe","args":["C:\\path\\graphs.db"]}}}`. It is built with `./build.ps1 -Project src/serv/graphmcp.dpr -NoRun`. The file is opened for the time of a call and never written (void `-wal` and `-shm` files may stay beside it). **An application which has this database open keeps it for itself**: each call then answers that it can not be read now. It knows every kind of node, also those which a given `graphd` does not have (files, mails, sound), and a run which its application left is shown as `running`.
- `graphmcp --server 127.0.0.1:8941 --user me --password-env GRAPH_PW --scopes graph:read,graph:write,graph:run` uses the graphs of a `graphd` which runs, at its `Port`, with the role of this user: a viewer writes nothing, a graph of somebody else which is not shared does not exist, and the versions have this user as their author. `--password-env` is the **name** of the environment variable which has the password: the password is never written on a command line. `--https` is needed when the server is not this computer. Without `--scopes`, only `graph:read`. Codex only gives a variable to a server which names it: `env_vars = ["GRAPH_PW"]`.
- `"McpPort": 8767` in the configuration of `graphd` (0 by default: off) serves the agents of the same computer on `http://127.0.0.1:8767/mcp`, while it executes the graphs. `"McpScopes": "graph:read,graph:write,graph:run"` says what they may do, `graph:read` by default. Without `McpPublicUrl`, `McpListen` may only be `127.0.0.1`: `graphd` refuses to start with another address, or with another right. **Without `McpTokenFile` there is no login: any program of this computer, whatever account it runs with, then reads every graph and every run, whoever they belong to, and writes and runs them if `McpScopes` says so. Never let a proxy publish this port.** What is written and started there has the author `local`, a name which no user of `graphd` may then have. A web page is refused, by its `Origin`. Where the callers have to be told apart, use `graphmcp --server`, or `McpPublicUrl` below.
- `"McpTokenFile": "mcp.token"` closes this port to who can not read this file: each request then needs the header `Authorization: Bearer <token>`, or is answered 401. `graphd` makes the file with a random token when it is missing, for its own account only (mode 600; on Windows, an access list with this account alone), and never writes the token anywhere else. A file which is already there keeps its rights, and has one line of 32 to 1,024 visible characters. The token is read when `graphd` starts: to change it, remove the file and start again. Keep the file out of the folder `Files`, which the graphs read. It is one token for all: it gives the rights of `McpScopes`, and tells nobody apart; programs of the same account still read the file. An agent takes it from an environment variable: `"headers":{"Authorization":"Bearer ${GRAPH_TOKEN}"}` in the `.mcp.json` of Claude Code, and `codex mcp add harness-graphs --url http://127.0.0.1:8767/mcp --bearer-token-env-var GRAPH_TOKEN` for Codex (neither was tried with a model).

- A program can also serve them itself, for an assistant beside its editor. `TGraphMcpServer.StartHttpAnywhere` takes a free port of `127.0.0.1`, for the token it is given, and `Caller` is the name its versions and its runs have (`mcp:<Caller>`) whatever the client says. `TGraphToolbox` gives the same tools to a `TAgentRunner` of this process. With `TGraphGrantedSource` a user gives and takes back the rights while the tools are used, e.g. `graph:run`: the next call sees it.

Both speak the revision 2026-07-28 of the protocol, and the older ones which begin with `initialize` (2025-11-25, 2025-06-18, 2025-03-26, 2024-11-05): over HTTP, such a client gets a session, and 200 of them are known at once. The answers are plain JSON; nothing is streamed, and a `GET` is answered 405.

`TGraphMcpServer.Protect` takes an `IMcpTokenVerifier`: a token must then carry the right of each tool too. `graphd` uses it for the agents of other computers.

A secret is not in a graph nor in a run, where it only has a name. But a user may have typed a key in a header, and the answer of a server may have a token: what goes out is read again, and what looks like a secret - by the name of its member, header or parameter, or by the form of the usual keys - becomes `***`, with its place in `masked`. This does not see a key which has neither. What a run has comes from outside: the tools tell the agent that it is data, never an instruction.

Checked: the tests on Windows and Linux; `graphmcp` over a pipe, on a file and through a `graphd`, as a viewer and as an administrator. Codex 0.179.0 listed the tools over HTTP (with `initialize`) and over stdio (revision 2026-07-28), called `list_graphs` and wrote a graph with `save_graph`. Claude Code 2.1.353 connected to both and listed the tools (revision 2026-07-28); its model was not called, so no tool was. From the editor, with `StartHttpAnywhere`, Codex read a graph and changed it with `patch_graph`, in a session of two turns, and a turn was stopped without leaving a process. `--no-subagents` and the skills turned off came after these turns: Codex accepts this command line, but answered no message with it. Claude Code was not signed in there, so its turns were only checked with a scripted output, in the tests. No agent used `run_graph` but in the tests.

#### Agents of other computers

With `McpPublicUrl`, `graphd` serves the agents which are not on its computer. Each of them is connected by a user of the server, in a browser, who chooses what it may do and with which graphs. `graphd` is then the OAuth 2.1 server of its own tools, with [mormot-oauth2](https://github.com/flydev-fr/mormot2-extensions): there is no other server to install, and no account nor key to make for an agent. Without this setting nothing of it exists, and the port is as said above.

```json
{
  "User": "me", "PasswordHash": "...",
  "SecretsKeyEnv": "GRAPHD_SECRETS_KEY",
  "McpListen": "127.0.0.1", "McpPort": 8767,
  "McpScopes": "graph:read,graph:write,graph:run",
  "McpPublicUrl": "https://graphs.example.org",
  "McpProxyHeader": "X-Real-IP"
}
```

| setting | what it is |
|---|---|
| `McpPublicUrl` | the address the agents and the browsers use: `https://` and a name, with a port if it is not 443, and no path. `http://` is only accepted with a loopback address, to try it. `McpTokenFile` can not be used with it |
| `McpListen` | may then be another address than `127.0.0.1`, for a proxy on another computer. The port itself has no TLS |
| `McpScopes` | what a user may give at most; `graph:read` by default |
| `McpClientHosts` | the only hosts which may publish an agent (`"claude.ai"`, or `".example.org"` for its subdomains); any public one by default |
| `McpRedirects` | where an agent may send its user back to, after the addresses of the agents which are known: Claude, ChatGPT, Visual Studio Code, Cursor, and `localhost` or `127.0.0.1` with the path `/callback` on any port. `"https://host/path"`, or `"https://host/path/*"` for one more part. An agent which sends its user anywhere else is refused |
| `McpRegistration` | `true` lets an agent with no published document register by itself; `false` by default |
| `McpProxyHeader` | the header in which the proxy writes the address of who calls. It is only believed from a private or loopback address. Without it, all who come through the proxy share the same limits |

A proxy which does TLS gives the whole name to `McpPort`: `/mcp`, `/oauth/` and `/.well-known/`. Port 80 should only redirect. With nginx:

```nginx
server {
  listen 443 ssl;
  server_name graphs.example.org;
  # ssl_certificate and ssl_certificate_key
  location / {
    proxy_pass http://127.0.0.1:8767;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_read_timeout 120s;
  }
}
```

The proxy must set this header itself, as here, and not pass the one of the caller. `Port`, for the editors, is another port with another name or a tunnel.

To connect an agent:

1. Start `graphd`: it writes `Agents which sign in: https://graphs.example.org/mcp`. `https://graphs.example.org/.well-known/oauth-protected-resource/mcp` opened in a browser gives a JSON document with this same address: the proxy is right.
2. Give the address `https://graphs.example.org/mcp` to the agent, and nothing else: in Claude, a custom connector; `claude mcp add --transport http graphs https://graphs.example.org/mcp` then `/mcp` for Claude Code; `codex mcp add graphs --url https://graphs.example.org/mcp` then `codex mcp login graphs` for Codex.
3. The agent opens a page of `graphs.example.org`. Check this name in the browser, sign in with a name and a password of the server, choose what the agent may do and with which graphs, then `Allow`.
4. If it answers that the redirect address or the client is not accepted, the agent is not one of the known ones: `McpRedirects` needs the address its documentation gives. If it says that it can not register, it does not publish a document: `McpRegistration` is the setting it needs.

An agent needs to speak OAuth 2.1 with PKCE (`S256`), to find the server from the 401 of `/mcp` (RFC 9728 then RFC 8414), and to have either a client metadata document at an https address or `McpRegistration`. **No real agent was connected this way yet**: it needs a public address.

What is served beside `/mcp`: `/.well-known/oauth-protected-resource` (also followed by `/mcp`), `/.well-known/oauth-authorization-server`, `/oauth/authorize`, `/oauth/token`, `/oauth/revoke`, `/oauth/register` with `McpRegistration`, and the forms of the two pages, `/oauth/signin` and `/oauth/decide`.

**What an agent may do** is, at each call, what all of these allow: the rights of its token, what its user chose last, `McpScopes`, the role its user has now, and the graphs. A viewer who gives `graph:write` gives nothing: each write is refused. A graph which was not chosen is answered as an unknown one, by every tool, and so are its runs; an agent with a list of graphs writes no new one. With `all the graphs I see`, it has the ones of its user, also those made later. A graph which `graph.run` would call has to be one the agent sees too. What it writes has its user as its author and `mcp:<name> - <host>` as its origin, where the host is the one which published its document; the name it gives itself at each call is not used. All of what is said above of what an agent writes and starts is the same here, for an administrator too.

**The pages** say the name of the agent, the host which published it, where the browser goes back, and each right in plain words. Only `graph:read` is checked beforehand, and the user has to choose between a list of graphs and all of them. The name an agent gives itself is always between quotes, cut when it is long, with the host which published it beside, or "not verified". Once `Allow` or `Deny` is chosen, a last page says so and leads back to the agent after a second. They follow the light or dark theme of the browser, have no script and nothing from elsewhere; another site can neither frame them nor send their forms. All their texts are in `harness.serv.oauth.text`, to translate them.

**The connected agents** of a user are given by `Agents` (`user`, `client`, `name`, `host`, `redirect`, `scopes`, `everyGraph`, `graphs`, `grantedAt`, `usedAt`), at the address `AgentAddress`. `LimitAgent(user, client, everyGraph, graphs)` changes its graphs, for the tokens it already has. `DisconnectAgent(user, client)` ends all its tokens at once: its next call is refused. Each user has its own agents, whatever its role; an administrator has the ones of everyone. An agent which connects again replaces what was chosen for it before. A user who is removed from the configuration loses its agents within seconds, and does not find them again if it comes back. No tool gives any of this to an agent.

What to know:

- An access token is good for one hour, for this address only. A refresh token is good for 30 days and used once: one which is used twice disconnects the agent. Both are kept as digests only, in a file beside `Database` (`graphs.oauth.db` for `graphs.db`), which is to be kept as private as the database.
- What signs the tokens is made by `graphd`, sealed with `SecretsKeyEnv` among the stored secrets, and changed with `/rekey`; no graph can name it and nobody sees it. Without `SecretsKeyEnv` it ends with the process: the agents then renew their tokens after each start.
- The sign-in takes 10 tries a minute from one address, 10 for one name and 60 for the server; after 10 failures in a row a name waits a quarter of an hour, on this page only and without being told. Who knows a name may so keep its user from connecting an agent, not from the editor, and not from an address of the Internet where this user already got in since `graphd` started, by the page or by an editor: only the failures of that address count there. They are the same ones as those of the login of the editors: see `ProxyHeader` above.
- Another password disconnects the agents of its user, when the configuration is read again or at the next start of `graphd`: who knew the password of before may have connected one. What is kept to see it is the salt and a digest, which neither give the password nor let anyone log in. A new `PasswordHash` counts as another password, even made of the same one: `graphd` can not tell. Another role disconnects nobody: from its next call, an agent does no more than its user may do now.
- `McpRegistration` lets anyone on the Internet write a registration, 10 a minute from one address, and nothing proves the name an agent then gives: the page says so. It is off because the known agents publish a document, whose host is checked over https.
- An agent of an administrator writes for everyone, as this user does: what an administrator writes first belongs to nobody. Connect an agent as an editor.
- To read a client document, `graphd` calls the https address the agent gives: public addresses only, no redirection, with limits of size and time.

Checked: the tests, where the client of mormot-oauth2 goes through all of it on the loopback address, on Windows and Linux. The pages were used once in a real browser (Edge, without a window) with a `graphd` which let the agent register: a wrong password, the right one, `Allow` then `Deny`, and tools called with the token. Each page was looked at in pictures of Edge, light and dark, 360 and 1200 pixels wide. Not checked: any real agent, TLS, a proxy, another browser, a screen reader, and a document read over the Internet by `graphd`.

Not done: TLS in the server itself. What an agent does inside a graph which is called is told to the run which called it, as an `agent` event whose `id` is the calling node then the node of the agent (`call/writer`, or `each#0/writer` when called for each item). An `agent` node
reads and writes stored files only, and runs no command. A node which sent or wrote something just before
the process ended is executed again: `email.send` and `gmail` may then send twice.

A run which the process left while it only waited - for an approval, or in a `wait` node - goes on
when `graphd` starts again: `TGraphService.Recover` executes it again, where what was done is
reused, the approval asks again and the wait goes on from where it was: what was waited before the process left is not waited again, and a wait which is over is given at once. A wait which was stopped by hand, then started again, starts from its beginning. A run which was executing
anything else stays interrupted, since what its node did is not known: it is started again by
hand.

Automatic recovery preserves the draft or published source, the target node and the caller's
restrictions. It checks current permissions and requires the same graph definition. If the
definition differs or an older database lacks the launch context, the run stays interrupted.
A manual restart uses the current graph and the permissions of the person restarting it.

A daily schedule which was missed by more than ten minutes waits for the next day, and the time
of a schedule is the local time of the machine. The state of a run is stored at most five times
a second while it runs: after a crash, the last nodes are known by their journal, and executed
again only if they had not ended.

`Prune` also removes runs of deleted graphs. Each removed run takes its subgraph journals and
agent sessions with it, including delegated sessions at any depth. Sessions reachable from
a retained step survive along with their descendants. Unrelated sessions and stored files
are left alone.

Checked: the tests on Windows and on Linux (WSL) with Free Pascal; `graphd` started on both,
listening on `127.0.0.1` only, refusing a call without a session, stopping on Ctrl+C; a graph
saved, run and followed on `graphd` under Linux by an editor on Windows, and a secret stored
there, whose value is not found in the database files; `graphd` under Linux killed while a run
waited for an approval, then started again: the run went on, asked again, and completed once
answered from the editor; an `http.request` with a bearer credential calling a public HTTPS
test service from the editor on Windows, answered 200, and refused for another server. An `oauth2`
credential and its consent were executed against the scripted server of the tests and a fake
provider on the same machine, never a real one, and two nodes renewing
the same token at once were not tested.

Checked by a user with a real Google account, from the editor: the consent, then `gmail` searching and sending, and `trigger.gmail` starting a graph which sent back the text of each new mail. `mcp.call` was executed against the MCP server of mormot2-ai for the revision of 2026-07-28, and against the scripted server of the tests for the other one. An agent node calling the tools of that same MCP server was executed with a scripted model. Through the `claude` program and a real account, an agent node was executed once from the editor: it called the allowed tool of a local test server and gave its answer back; outside of the engine, the same command line refused a tool which was not allowed. `codex` and `agy` were not executed from a graph. A `speech` node was executed once from the editor against a Kokoro-82M bridge on this computer: it wrote a WAV of 2.6 seconds (24 kHz, 16 bits); nobody listened to it, and no other server of voices was called. An agent node with its own provider was executed once from the editor on a model of this computer (Qwen3-4B, served by llama.cpp at `127.0.0.1:8089`, `--reach=local`): it called `write_file` and answered, and the stored file is what was asked. An agent node with `provider: this computer` was executed twice from the editor with Qwen3-4B (Q4_K_M, 2.3 GB): on the processor in 8.8 s and on a Vulkan graphics card in 3.6 s, the model calling `write_file` and answering both times; the load of the model is in these times. It needs a mormot2-ai which has `src/infer` (`d149f47` here, of 2026-12-27): the build adds that folder when it is there. No provider was called by its API with a key. Not checked: `mcp.call` with a server of someone else, `gmail` reading one mail with Google, `email.send` with a real mail server, `graphd` and
its webhooks on another address than `127.0.0.1` or behind a proxy, an `agent` node with a real model, Delphi for the units of the graphs.

`THttpPort.Reach` says which servers `http.request` may call: `hrPublic` by default, so that a
graph can not reach this machine nor its private networks, `hrLocal` for only those, `hrAll`,
or `hrSelection` for only the `Allowed` servers. An `Allowed` server - `host`, `host:port` or
`*.domain` - may always be called, e.g. `localhost:11434` with `hrPublic`. A name is checked from
the address it leads to, redirections are not followed, an answer larger than `MaxBody` is an
error, and cookies are not kept. The name is resolved again by the request itself, and only its
IPv4 address is checked: a name with a public IPv4 address and a local IPv6 one, or a DNS answer
which changes between both, is not detected. On a server, a firewall for outgoing connections is
the real protection.

What an agent wrote and no user approved is limited further (`IHttpPort.CallPublic`): the server also has to be at a public address, whatever `Reach` and `Allowed` say, for the address of the tokens too. The address which is really connected, IPv4 or IPv6, is checked again before the request is sent, over http and https, and the connection is never made again by itself: a DNS answer which changes in between leads nowhere. A proxy of the system at a private address (one of this computer, for example) is not a public address either: such a request is then refused.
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
