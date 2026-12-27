"""Reference values of the regression tests, from the original Python code.

  python3 harness2.py <folder of google-research/harness2> > harness2.json
"""
import contextlib
import hashlib
import json
import random
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, sys.argv[1])
import difflib

from harness2.core import prompts, recursion, runmark, schedule, selection, tree
from harness2.core.library import Library, _inventory
from harness2.core.spec import BenchPrompts
from harness2.demo import DemoAdapter, DemoProposer
from harness2.substrate.codex import CODEX_SURFACE
from harness2.substrate.opencode import OPENCODE_SURFACE

SURFACES = {"opencode": OPENCODE_SURFACE, "codex": CODEX_SURFACE}


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def prompt_values():
    full = dict(
        work="  draft \u201cgood\u201d contracts\n",
        domain_word="Pr\u00e9fecture",
        deliverable_word="memo",
        inv_levers="\n- lever one @@k@@\n",
        dom_levers="- lever two",
        yardstick="read twice\n\n\n\nthen write",
        domain_guidance="mind the dates",
        selection_checks="totals match",
        selection_lead=" safety first ",
    )
    out = {}
    for name, bp in (
        ("min", BenchPrompts(work="reconcile")),
        ("full", BenchPrompts(**full, selection_conformance="value_only")),
    ):
        for s, surface in SURFACES.items():
            for dim in ("INV", "DOM"):
                for k, i, t in ((1, 1, None), (3, 2, None), (2, 1, 1), (2, 2, 2)):
                    out[f"{name}.{s}.propose.{dim}.{k}.{i}.{t or 0}"] = prompts.propose(
                        bp, dim, surface, k=k, index=i, round_t=t
                    )
            for k in (1, 2, 5):
                out[f"{name}.{s}.aggregate.{k}"] = prompts.aggregate(bp, surface, k=k)
            for t, k in ((1, 2), (2, 2), (2, 3)):
                out[f"{name}.{s}.round.{t}.{k}"] = prompts.compose_round(bp, surface, t=t, k=k)
        out[f"{name}.select"] = prompts.select(bp, 4, "finals", "")
        out[f"{name}.select.assets"] = prompts.select(bp, 2, "finals", "    some/  file\n")
        out[f"{name}.experience"] = prompts.experience(bp)
    return {key: sha(text) for key, text in out.items()}


def shuffles():
    out = []
    for n in (1, 2, 5, 30, 700):
        for seed in (0, 1, 2**32 - 1, 2**32, 123456789012345, "0:__domains__", "7:Droit \u00e9", ""):
            items = [f"i{i}" for i in range(n)]
            random.Random(seed).shuffle(items)
            out.append({"n": n, "seed": seed, "sha": sha(",".join(items))})
    return out


def diffs():
    rnd = random.Random(42)
    pairs = [
        ("", "a\n"), ("a\n", ""), ("a", "a\n"), ("a\nb\nc", "a\nx\nc"), ("a\r\nb\u2028c\x0cd", "a\nb\u2028c"),
    ]
    for n, alphabet in ((8, 3), (40, 6), (40, 60), (260, 4), (260, 300), (420, 30)):
        for _ in range(4):
            a = [f"line {rnd.randrange(alphabet)}\n" for _ in range(n)]
            b = list(a)
            for _ in range(rnd.randrange(1, 9)):
                i = rnd.randrange(len(b) + 1)
                b[i : i + rnd.randrange(4)] = [f"line {rnd.randrange(alphabet)}\n"] * rnd.randrange(4)
            pairs.append(("".join(a), "".join(b)))
    return [
        {
            "a": a,
            "b": b,
            "sha": sha("".join(difflib.unified_diff(
                a.splitlines(keepends=True), b.splitlines(keepends=True), "current/f", "x/f"))),
        }
        for a, b in pairs
    ]


def harnesses():
    skill = "---\nname: {0}\ndescription: Checks {0}...\n---\nrun python3 scripts/sum.py\n"
    oc = {
        "ok": {"systemprompt.md": "Load the `sum` skill.", "scripts/sum.py": "x = 1\n",
               "skills/sum/SKILL.md": skill.format("sum")},
        "trigger": {"guardrails.md": "Be nice.\n\n", "skills/sum/SKILL.md": skill.format("sum"),
                    "skills/other/SKILL.md": "no front matter"},
        "bad": {"systemprompt.md": "\u00e9" * 24_100,
                "skills/a-b/SKILL.md": "---\nname: ab\n---\npython skills/a-b/scripts/x.y.py -q "
                "python3  scripts/read_doc.py; python3 scripts/zz.py.bak",
                "skills/c/SKILL.md": "name:\n  c  \ndescription:\n\n  next line\n",
                "sub_agents/bob/AGENT.md": "mode: subagent x\nmode: subagent\n",
                "sub_agents/al/AGENT.md": "description: d"},
        "plugin": {"plugin/p.ts": "x", "LongTermMEMORY.md": "m"},
        "far": {"systemprompt.md": "s", "skills/k/SKILL.md": "x" * 590 + "\ndescription: too far"},
    }
    hook = lambda e: json.dumps({"hooks": e})
    cx = {
        "void": {"scripts/a.py": "a = 1"},
        "names": {"AGENTS.md": "use one and two and python3 .agents/skills/one/scripts/go.py",
                  ".agents/skills/one/SKILL.md": "description: x\nname: 1",
                  ".agents/skills/two/SKILL.md": "description: x\nname: two words",
                  ".agents/skills/one/scripts/go.py": "ok = 1"},
        "nohooks": {"AGENTS.md": "a", ".codex/hooks.json": "{}"},
        "hooks": {"AGENTS.md": "a", ".codex/hooks.json": hook({
            "Nope": [], "Stop": {}, "PreToolUse": [1, {"hooks": [{"type": "x"}, 5,
            {"type": "command", "command": " "}, {"type": "command", "command": "ls"}]}]})},
    }
    out = []
    for kind, trees in (("opencode", oc), ("codex", cx)):
        surface = SURFACES[kind]
        for name, t in trees.items():
            t = dict(sorted(t.items(), key=lambda x: x[0].split("/")))
            row = {"surface": kind, "name": name, "tree": dict(t)}
            row["inventory"] = _inventory(surface, t)
            for sub in (True, False):
                try:
                    row[f"error{int(sub)}"] = ""
                    row["census"] = tree.validate(surface, t, allow_subagents=sub)
                except ValueError as exc:
                    row[f"error{int(sub)}"] = str(exc)
            row["triggered"] = tree.autotrigger(surface, t)
            row["after"] = sha(tree.always_on_text(surface, t))
            out.append(row)
    return out


def allowed():
    paths = ["systemprompt.md", "AGENTS.md", "skills/a/SKILL.md", "skills/A/SKILL.md", "skills/_a/SKILL.md",
             "skills/a/b/SKILL.md", "skills/a/scripts/X-1.sh", "skills/a/scripts/b/c.py", "skills/a/run.py",
             "scripts/a.py", "scripts/A.py", "scripts/a-b.py", "scripts/_a.py", "scripts/.py", "scripts/a.py.bak",
             "sub_agents/x/AGENT.md", "sub_agents/AGENT.md", "plugin/a.ts", "plugin/.ts", "plugin/a/b.ts",
             ".codex/hooks.json", ".agents/skills/a/SKILL.md", ".agents/skills/a/scripts/b.py",
             "tool_descriptions/tool_guidance.md", "README.md", "scripts/README.md"]
    return {k: [p for p in paths if tree.is_allowed(s, p)] for k, s in SURFACES.items()} | {"paths": paths}


def workflow():
    """every model session of the demo: its mission and its evidence"""
    calls = {}
    rows = {}
    with tempfile.TemporaryDirectory() as tmp:
        for k in (1, 2):
            root = Path(tmp) / str(k)
            adapter = DemoAdapter(root)
            (adapter.task_files("ledger-1") / "reference_answer.txt").write_text("secret")

            class Recorder(DemoProposer):
                def call(self, mission, context_dir, label, **kwargs):
                    ctx = Path(context_dir)
                    parts = ctx.relative_to(root / "runs").parts
                    key = f"{parts[0]}/{parts[1]}/{label}"
                    calls[key] = {
                        "mission": sha(mission),
                        "evidence": runmark.inputs_fingerprint("", ctx),
                        "files": len([p for p in ctx.rglob("*") if p.is_file()]),
                    }
                    return super().call(mission, context_dir, label, **kwargs)

            prop = Recorder(adapter.spec.channels["proposer"])
            schedule.run_domain("accounting", adapter.tasks(), k, adapter=adapter, prop=prop,
                                runs_root=adapter.spec.runs_root, library_root=root / "library")
            for task in adapter.tasks():
                s = json.loads((root / f"runs/demo-oc-agg{k}/{task}/summary.json").read_text())
                for mode in ("agg", "seq"):
                    ledger, sel = s["modes"][mode]["ledger"], s["selections"][mode]
                    rows[f"{k}/{task}/{mode}"] = {
                        "rollouts": ledger["rollouts"],
                        "sessions": ledger["sessions"],
                        "id_map": sel["id_map"],
                        "chosen": sel["chosen_label"],
                        "similarity": s["modes"][mode]["similarity"],
                        "library": sha((root / f"library/{mode}/accounting/INDEX.md").read_text()),
                    }
    return {"calls": dict(sorted(calls.items())), "results": rows}


def streams():
    by_domain = {"b": ["b2", "b1", "b10"], "a": ["x", "z", "y"], "Droit \u00e9": ["d1"]}
    order = schedule._default_reference_domain_order(by_domain)
    return [
        {"seed": seed, "stream": [f"{d}/{t}" for d, t in schedule.stream_order(by_domain, seed, order)]}
        for seed in (None, 0, 1, 12345)
    ]


with contextlib.redirect_stdout(sys.stderr):
    values = {
        "prompts": prompt_values(),
        "shuffles": shuffles(),
        "diffs": diffs(),
        "harnesses": harnesses(),
        "allowed": allowed(),
        "streams": streams(),
        "workflow": workflow(),
    }
sys.stdout.buffer.write(json.dumps(values, indent=1, ensure_ascii=False).encode())
