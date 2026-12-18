"""Where things live. Everything is relative to the repository root, so the
same code runs on this machine and, synced, on a controller droplet."""
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STATE = os.path.join(ROOT, ".state")          # keys, droplet bookkeeping (gitignored)
TOOLS = os.path.join(ROOT, ".tools")          # installed tool versions (gitignored)
CASES = os.path.join(ROOT, "cases")
RESULTS = os.path.join(ROOT, "results")
KEY = os.path.join(STATE, "ssh", "id_ed25519")


def config():
    with open(os.path.join(ROOT, "bench.json")) as f:
        return json.load(f)


def case_dir(case):
    return os.path.join(CASES, case)


def impl_dir(case, tool, version):
    return os.path.join(CASES, case, tool, version)


def case_meta(case):
    with open(os.path.join(case_dir(case), "case.json")) as f:
        return json.load(f)


def list_cases():
    return sorted(
        d for d in os.listdir(CASES)
        if os.path.exists(os.path.join(CASES, d, "case.json"))
    )
