"""Build the results web app: web/src/ copied to web/dist/, plus data.json
made from every run in results/ and the cases as they are in the repository.

  ./bench site                      # then: python3 -m http.server -d web/dist
"""
import datetime
import difflib
import json
import os
import shutil
import statistics

from . import static
from .paths import CASES, RESULTS, ROOT, case_meta, list_cases
from .tools import TOOL_NAMES

SRC = os.path.join(ROOT, "web", "src")
DIST = os.path.join(ROOT, "web", "dist")
STEPS = ["check_fresh", "apply_v1", "noop_v1", "check_clean", "drift_check", "drift_fix", "apply_v2", "noop_v2"]
PROPS = ["apply_v1", "idempotent_v1", "check_fresh", "clean_check_empty", "drift_detected", "drift_fixed",
         "apply_v2", "idempotent_v2"]


def _counts(st):
    """Whether a step's time counts: an apply must have produced a verified
    state, a no-op must have changed nothing. Otherwise it timed something
    other than what the step means."""
    if not st.get("ok"):
        return False
    if "verify" in st and not st["verify"].get("ok"):
        return False
    if st["name"].startswith("noop") and st.get("changes") != 0:
        return False
    return True


def _read(p, default=None):
    try:
        with open(p, encoding="utf-8") as f:
            return f.read()
    except (FileNotFoundError, UnicodeDecodeError):
        return default


def _json(p, default=None):
    t = _read(p)
    return json.loads(t) if t else default


def _files(d, kinds):
    out = []
    if not os.path.isdir(d):
        return out
    for dirpath, _, files in os.walk(d):
        for f in sorted(files):
            p = os.path.join(dirpath, f)
            rel = os.path.relpath(p, d)
            out.append({"path": rel, "kind": kinds.get(rel, "asset"), "content": _read(p, "(binary)")})
    # entry point first, then code, templates, assets
    order = {"code": 0, "template": 1, "asset": 2}
    entry = {"playbook.yml", "deploy.py", "main.hcl"}
    return sorted(out, key=lambda x: (x["path"] not in entry, order.get(x["kind"], 3), x["path"]))


def _diff(a, b):
    """Unified diff of two implementation directories."""
    fa = {f["path"]: f["content"] for f in a}
    fb = {f["path"]: f["content"] for f in b}
    out = []
    for path in sorted(set(fa) | set(fb)):
        la = (fa.get(path) or "").splitlines()
        lb = (fb.get(path) or "").splitlines()
        if la == lb:
            continue
        out.extend(difflib.unified_diff(la, lb, f"v1/{path}", f"v2/{path}", lineterm="", n=2))
    return "\n".join(out)


def _cases(stat):
    notes_all = _json(os.path.join(ROOT, "notes.json"), {})
    judge = _json(os.path.join(ROOT, "judgements.json"), {})
    out = []
    for c in list_cases():
        meta = case_meta(c)
        entry = {"id": c, **meta, "spec": _read(os.path.join(CASES, c, "spec.md"), ""), "tools": {}}
        if "fleet_of" not in meta:
            for t in TOOL_NAMES:
                s = stat.get(c, {}).get(t)
                if not s:
                    continue
                kinds = {f["path"]: f["kind"] for f in s["v1"]["files"]}
                kinds2 = {f["path"]: f["kind"] for f in (s["v2"] or {"files": []})["files"]}
                v1 = _files(os.path.join(CASES, c, t, "v1"), kinds)
                v2 = _files(os.path.join(CASES, c, t, "v2"), kinds2)
                entry["tools"][t] = {
                    "static": s,
                    "v1": v1,
                    "diff": _diff(v1, v2),
                    "notes": notes_all.get(c, {}).get(t),
                    "judge": judge.get(c, {}).get(t),
                }
        entry["verify"] = _read(os.path.join(CASES, c, "verify.sh"), "")
        entry["drift"] = _read(os.path.join(CASES, c, "drift.sh"), "")
        out.append(entry)
    return out


def _agg(values):
    if not values:
        return None
    return {"median": round(statistics.median(values), 2), "min": round(min(values), 2),
            "max": round(max(values), 2), "n": len(values)}


def _runs():
    runs = []
    if not os.path.isdir(RESULTS):
        return runs
    for rid in sorted(os.listdir(RESULTS)):
        r = _json(os.path.join(RESULTS, rid, "results.json"))
        if not r:
            continue
        per = {}
        for s in r.get("scenarios", []):
            per.setdefault(s["case"], {}).setdefault(s["tool"], []).append(s)
        cases = {}
        for case, by_tool in per.items():
            cases[case] = {}
            for tool, scen in by_tool.items():
                steps = {}
                for name in STEPS:
                    all_ = [st for sc in scen for st in sc.get("steps", []) if st["name"] == name]
                    secs = [st["seconds"] for st in all_ if _counts(st)]
                    if secs:
                        steps[name] = _agg(secs) | {"excluded": len(all_) - len(secs)}
                    elif all_:
                        steps[name] = {"median": None, "n": 0, "excluded": len(all_)}
                props = {}
                for p in PROPS:
                    vals = [sc.get("summary", {}).get(p) for sc in scen if p in sc.get("summary", {})]
                    if vals:
                        props[p] = round(sum(bool(v) for v in vals) / len(vals), 2)
                fails = sorted({f for sc in scen for st in sc.get("steps", [])
                                for f in st.get("verify", {}).get("failures", [])})
                errors = [sc.get("error", "")[-800:] for sc in scen if sc.get("error")]
                changes = {}
                for name in STEPS:
                    ch = [st.get("changes") for sc in scen for st in sc.get("steps", [])
                          if st["name"] == name and st.get("changes") is not None]
                    if ch:
                        changes[name] = statistics.median(ch)
                cases[case][tool] = {"reps": len(scen), "steps": steps, "props": props,
                                     "changes": changes, "verify_failures": fails[:20], "errors": errors}
        stat = {c: {t: {"lines": m["v1"]["lines_total"], "units": m["v1"]["units"],
                        "escapes": m["v1"]["escapes"], "v2_diff": m["v2_diff_lines"],
                        "removals": m.get("removal_steps_added")}
                    for t, m in tools.items()}
                for c, tools in (r.get("static") or {}).items()}
        steal = {}
        for sc in r.get("scenarios", []):
            v = [x for x in (sc.get("steal_pct") or {}).get("targets", []) if x is not None]
            if v:
                steal.setdefault(sc["tool"], []).extend(v)
        runs.append({k: r.get(k) for k in ("id", "label", "started", "finished", "bench_commit",
                                            "bench_dirty", "environment", "reps", "tools", "design",
                                            "completed", "expected", "missing", "lanes")}
                    | {"cases": cases, "static": stat,
                       "steal_pct": {t: round(statistics.mean(v), 2) for t, v in steal.items()}})
    return runs


def build():
    stat = static.collect()
    data = {
        "generated": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "tools": TOOL_NAMES,
        "steps": STEPS,
        "cases": _cases(stat),
        "runs": _runs(),
        "method": _read(os.path.join(ROOT, "README.md"), "") + "\n\n" + _read(os.path.join(ROOT, "JUDGING.md"), ""),
    }
    shutil.rmtree(DIST, ignore_errors=True)
    shutil.copytree(SRC, DIST)
    with open(os.path.join(DIST, "data.json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    return data


def main(a):
    data = build()
    size = os.path.getsize(os.path.join(DIST, "data.json"))
    print(f"web/dist/ built: {len(data['cases'])} cases, {len(data['runs'])} runs, data.json {size // 1024} KB")
    print("view: python3 -m http.server -d web/dist 8000")
