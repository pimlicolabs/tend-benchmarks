"""Build the results web app: web/src/ copied to web/dist/, plus data.json
made from every run in results/, each with the cases, notes and judgements as
they were when it ran.

  ./bench site                      # then: python3 -m http.server -d web/dist
"""
import datetime
import difflib
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

from . import static
from .paths import CASES, RESULTS, ROOT, config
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
    for dirpath, dirs, files in os.walk(d):
        if "__pycache__" in dirs:
            dirs.remove("__pycache__")
        for f in sorted(files):
            p = os.path.join(dirpath, f)
            rel = os.path.relpath(p, d)
            out.append({"path": rel, "kind": kinds.get(rel, "asset"), "content": _read(p, "(binary)")})
    # entry point first, then code, templates, assets
    order = {"code": 0, "template": 1, "asset": 2}
    entry = {"playbook.yml", "deploy.py", "main.hcl", "fleet.hcl"}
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


def _git(*args, repo=ROOT):
    p = subprocess.run(["git", "-C", os.path.expanduser(repo), *args], text=True, capture_output=True)
    return p.stdout.strip() if p.returncode == 0 else None


def _notes_commit(commit):
    """The newest commit whose cases/ is the one at commit: notes and
    judgements are often corrected after a run, and still describe its code."""
    tree = _git("rev-parse", f"{commit}:cases")
    for sha in (_git("rev-list", "HEAD") or "").split():
        if _git("rev-parse", f"{sha}:cases") == tree:
            return sha
    return commit


def _snapshot(commit, stat):
    """The cases at a commit, with the notes and judgements about them."""
    if not re.fullmatch(r"[0-9a-f]{7,40}", commit):
        raise ValueError(f"invalid benchmark commit: {commit}")
    notes = _notes_commit(commit)
    with tempfile.TemporaryDirectory() as d:
        archive = subprocess.check_output(["git", "-C", ROOT, "archive", commit, "cases"])
        subprocess.run(["tar", "-x", "-C", d], input=archive, check=True)
        return _cases(stat, os.path.join(d, "cases"),
                      json.loads(_git("show", f"{notes}:notes.json") or "{}"),
                      json.loads(_git("show", f"{notes}:judgements.json") or "{}"))


def _tend_name(version):
    """How the site names a tend build: its release tag, or main and the
    commit. version is what a run records: "<commit> (<ref>)"."""
    sha = (version or "").split(" ")[0]
    tag = sha and _git("describe", "--tags", "--exact-match", sha, repo=config()["tools"]["tend"]["repo"])
    return tag or (f"main {sha[:7]}, unreleased" if sha else "unknown")


def _cases(stat, root, notes_all, judge):
    out = []
    for c in sorted(os.listdir(root)):
        meta = _json(os.path.join(root, c, "case.json"))
        if meta is None:
            continue
        entry = {"id": c, **meta, "spec": _read(os.path.join(root, c, "spec.md"), ""), "tools": {}}
        if "fleet_of" not in meta:
            for t in TOOL_NAMES:
                s = stat.get(c, {}).get(t)
                if not s:
                    continue
                kinds = {f["path"]: f["kind"] for f in s["v1"]["files"]}
                kinds2 = {f["path"]: f["kind"] for f in (s["v2"] or {"files": []})["files"]}
                v1 = _files(os.path.join(root, c, t, "v1"), kinds)
                v2 = _files(os.path.join(root, c, t, "v2"), kinds2)
                entry["tools"][t] = {
                    "static": s,
                    "v1": v1,
                    "diff": _diff(v1, v2),
                    "notes": notes_all.get(c, {}).get(t),
                    "judge": judge.get(c, {}).get(t),
                }
        entry["verify"] = _read(os.path.join(root, c, "verify.sh"), "")
        entry["drift"] = _read(os.path.join(root, c, "drift.sh"), "")
        out.append(entry)
    return out


def _agg(values):
    if not values:
        return None
    return {"median": round(statistics.median(values), 2), "min": round(min(values), 2),
            "max": round(max(values), 2), "n": len(values)}


def _measurements(release):
    """Keep local comparisons, but publish only the newest benchmarked release."""
    if not os.path.isdir(RESULTS):
        return []
    records = []
    for rid in sorted(os.listdir(RESULTS)):
        r = _json(os.path.join(RESULTS, rid, "results.json"))
        if not r:
            continue
        # A run being provisioned doesn't have a tool version yet. Refuse
        # it before selecting a tag so we can't silently publish older data.
        if release and (r.get("bench_dirty") or not r.get("expected") or r.get("completed") != r["expected"]):
            raise ValueError(f"cannot publish dirty or incomplete run {rid}")
        r["tend_name"] = _tend_name(r["tools"].get("tend", {}).get("version"))
        records.append(r)
    if not release:
        return records

    # Select before loading snapshots so only the chosen run's files ship.
    tagged = [r for r in records if re.fullmatch(r"v\d+\.\d+\.\d+", r["tend_name"])]
    if not tagged:
        return []

    def key(r):
        return tuple(map(int, r["tend_name"][1:].split("."))), r["id"]

    return [max(tagged, key=key)]


def _runs(release):
    """Selected runs, and by commit the cases the runs used."""
    runs, snapshots = [], {}
    for r in _measurements(release):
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
                errors = sum(1 for sc in scen if sc.get("error"))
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
        # Keep machine addresses and installation logs out of the public data.
        runs.append({k: r.get(k) for k in ("id", "label", "tend_name", "bench_commit", "bench_dirty", "reps",
                                            "reused", "completed", "expected")}
                    | {"cases": cases, "static": stat, "lanes": len(r["lanes"]),
                       "environment": {k: r["environment"][k] for k in ("target_size", "region", "image")},
                       "tools": {t: {"version": info["version"]} for t, info in r["tools"].items()}})
        if r["bench_commit"] not in snapshots:
            snapshots[r["bench_commit"]] = _snapshot(r["bench_commit"], r.get("static") or {})
    return runs, snapshots


def build(release=False):
    runs, snapshots = _runs(release)
    dirty_cases = _git("status", "--porcelain", "cases")
    if release:
        if not _git("tag", "--list", "v*", repo=config()["tools"]["tend"]["repo"]):
            raise ValueError("the release site needs a tend checkout with tags (see bench.json)")
        if not runs:
            raise ValueError("no benchmark run for a tagged tend release to publish")
        if dirty_cases:
            raise ValueError("commit changes under cases/ before publishing the site")
    if not runs:
        snapshots["current"] = _cases(static.collect(), CASES, _json(os.path.join(ROOT, "notes.json"), {}),
                                      _json(os.path.join(ROOT, "judgements.json"), {}))
    elif dirty_cases or _git("rev-parse", "HEAD:cases") != _git("rev-parse", f"{runs[-1]['bench_commit']}:cases"):
        # Only Configs uses this snapshot. Notes and scores belong to the measured files.
        snapshots["current"] = _cases(static.collect(), CASES, {}, {})
        print("note: cases/ has changed since the newest run; the Configs page shows it as it is now, "
              "the other pages each run's own cases", file=sys.stderr)
    data = {
        "generated": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "tools": TOOL_NAMES,
        "steps": STEPS,
        "snapshots": snapshots,
        "runs": runs,
        "method": _read(os.path.join(ROOT, "README.md"), "") + "\n\n" + _read(os.path.join(ROOT, "JUDGING.md"), ""),
    }
    shutil.rmtree(DIST, ignore_errors=True)
    shutil.copytree(SRC, DIST)
    with open(os.path.join(DIST, "data.json"), "w") as f:
        json.dump(data, f, separators=(",", ":"))
    if release:
        overview = subprocess.check_output(["node", "app.js"], cwd=DIST, text=True)
        page = os.path.join(DIST, "index.html")
        template = _read(page)
        if "<!-- overview -->" not in template or not overview:
            raise ValueError("missing benchmark overview or insertion point")
        with open(page, "w", encoding="utf-8") as f:
            f.write(template.replace("<!-- overview -->", overview))
    return data


def main(a):
    data = build(release=a.release)
    size = os.path.getsize(os.path.join(DIST, "data.json"))
    print(f"web/dist/ built: {len(data['runs'])} runs, data.json {size // 1024} KB")
    print("view: python3 -m http.server -d web/dist 8000")
