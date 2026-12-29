"""Static metrics of every implementation, from its files alone.

Per case, tool and version:
  lines        non-blank, non-comment lines, split into code (the tool's own
               language), templates and assets (static files copied as is)
  chars        non-whitespace characters of code and templates, a check on
               lines that could be traded for longer ones
  units        resources (tend), tasks and handlers (Ansible), operations
               (pyinfra): the steps a reader has to follow
  escapes      units that run arbitrary shell: tend exec, Ansible
               command/shell/raw/script, pyinfra server.shell/script
  removals     units whose job is to remove something: Ansible state: absent
               or delete: true, pyinfra present=False, a tend removed block
               that deletes, and in every tool a shell escape hatch whose
               command removes something (tend's resources remove themselves
               when they leave the config)
and per case and tool: the size of the v1 -> v2 edit (lines added + removed)
and removal_steps_added, the removal units v2 has beyond v1's.

Files in subdirectories (a tend module or a fleet's config directories, an
Ansible role, a pyinfra package) count as those at the top do. Two things are
no units, in any tool: the call of a reusable unit (a tend module block, an
Ansible include_role or include_tasks, a call of a Python function), since
the steps to read are inside it and are counted there, once; and what lists
hosts (the blocks of a tend fleet file, an inventory).
"""
import ast
import difflib
import io
import json
import os
import re
import subprocess
import tokenize

from .paths import CASES, TOOLS, list_cases, case_meta, config
from .tools import TOOL_NAMES

# Python in an Ansible implementation is an inventory script or a plugin: code
# as pyinfra's inventory.py is.
CODE_EXT = {"tend": {".hcl"}, "ansible": {".yml", ".yaml", ".py"}, "pyinfra": {".py"}}
TEMPLATE_EXT = {".j2", ".jinja", ".jinja2", ".tmpl", ".tftpl", ".tpl"}


def _py_lines(text):
    """Lines of Python that hold a token other than a comment, docstrings
    excluded: tokenize finds them, ast finds the docstrings."""
    lines = text.splitlines()
    try:
        toks = list(tokenize.generate_tokens(io.StringIO(text).readline))
        tree = ast.parse(text)
    except (tokenize.TokenError, SyntaxError, IndentationError):
        return [l.strip() for l in lines if l.strip() and not l.strip().startswith("#")]
    skip = {tokenize.COMMENT, tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT,
            tokenize.ENCODING, tokenize.ENDMARKER}
    keep = set()
    for t in toks:
        if t.type not in skip:
            keep.update(range(t.start[0], t.end[0] + 1))
    for node in ast.walk(tree):
        body = getattr(node, "body", None)
        if isinstance(body, list) and body and isinstance(body[0], ast.Expr) \
                and isinstance(body[0].value, ast.Constant) and isinstance(body[0].value.value, str):
            keep -= set(range(body[0].lineno, body[0].end_lineno + 1))
    return [lines[i - 1].strip() for i in sorted(keep) if 0 < i <= len(lines) and lines[i - 1].strip()]


def _strip(lines, kind, ext):
    """Non-blank, non-comment lines."""
    if kind == "code" and ext == ".py":
        return _py_lines("\n".join(lines))
    out, in_block, in_doc = [], False, None
    for raw in lines:
        line = raw.strip()
        if not line:
            continue
        if kind == "code" and ext == ".hcl":
            if in_block:
                if "*/" in line:
                    in_block = False
                continue
            if line.startswith("/*"):
                in_block = "*/" not in line
                continue
            if line.startswith("#") or line.startswith("//"):
                continue
        elif kind == "code" and ext in (".yml", ".yaml"):
            if line.startswith("#") or line == "---":
                continue
        elif kind == "template":
            if line.startswith("{#") and line.endswith("#}"):
                continue
        out.append(line)
    return out


def _kind(tool, rel, templated):
    """Where a file sits decides first (files/ holds static files, templates/
    templates, at the top or in a role or module), then what references it,
    then its extension."""
    ext = os.path.splitext(rel)[1]
    dirs = rel.split("/")[:-1]
    if "files" in dirs:
        return "asset"
    if "templates" in dirs or rel in templated:
        return "template"
    if ext in CODE_EXT[tool]:
        return "code"
    if ext in TEMPLATE_EXT:
        return "template"
    return "asset"


def _files(d):
    out = []
    for dirpath, dirs, files in os.walk(d):
        if "__pycache__" in dirs:
            dirs.remove("__pycache__")  # left by a run of pyinfra
        for f in sorted(files):
            p = os.path.join(dirpath, f)
            out.append(os.path.relpath(p, d))
    return sorted(out)


def _read(p):
    try:
        with open(p, encoding="utf-8") as f:
            return f.read()
    except UnicodeDecodeError:
        return ""


# --- units and escapes per tool -------------------------------------------

# A resource, or an import or removed block, which has no name of its own.
TEND_BLOCK = re.compile(r'^(?:([a-z_]+)\s+"([^"]+)"|(import|removed))\s*\{', re.M)
TEND_NON_RESOURCES = {"variable", "output", "provider", "module"}


# A shell command whose job is to remove something, in any tool.
REMOVAL_PATTERN = (r"\b(rm|rmdir|userdel|deluser|delgroup|groupdel|gpasswd\s+-d|apt-get\s+(remove|purge)|"
                   r"remove|purge|delete|drop|disable)\b")
REMOVAL_CMD = re.compile(REMOVAL_PATTERN, re.I)


def _tend_blocks(text):
    """(type, body) of each top-level block, the body up to the closing brace
    at the start of a line."""
    out = []
    for m in TEND_BLOCK.finditer(text):
        end = re.compile(r"^\}", re.M).search(text, m.end())
        out.append((m.group(1) or m.group(3), text[m.end():end.start() if end else len(text)]))
    return out


def _tend_units(texts):
    units = escapes = removals = 0
    for t in texts:
        for typ, body in _tend_blocks(t):
            if typ in TEND_NON_RESOURCES:
                continue
            units += 1
            if typ == "exec":
                escapes += 1
                # tend's resources remove themselves when they leave the config;
                # an exec whose command removes something is the exception
                cmd = re.search(r"^\s*command\s*=\s*(.+?)(?=^\s*\w+\s*=|\Z)", body, re.M | re.S)
                if cmd and REMOVAL_CMD.search(cmd.group(1)):
                    removals += 1
            elif typ == "removed" and re.search(r'^\s*on_remove\s*=\s*"delete"', body, re.M):
                # the config says what to delete, as state: absent does
                removals += 1
    return {"units": units, "escapes": escapes, "removals": removals}


ANSIBLE_SCRIPT = r"""
import json, re, sys, yaml
REMOVAL_CMD = re.compile(sys.argv[1], re.I)
KEYWORDS = {"name","when","loop","with_items","with_dict","with_fileglob","register","notify","become",
  "become_user","vars","tags","changed_when","failed_when","no_log","ignore_errors","until","retries",
  "delay","loop_control","environment","args","listen","check_mode","diff","delegate_to","run_once",
  "block","rescue","always","throttle","timeout","any_errors_fatal","module_defaults","collections",
  "with_together","with_subelements","with_nested","debugger","async","poll"}
ESC = {"command","shell","raw","script"}
CALLS = {"include_role","import_role","include_tasks","import_tasks"}
def module(task):
    for k in task:
        if k not in KEYWORDS and not k.startswith("with_"):
            return k
    return None
def walk(tasks, acc):
    for t in tasks or []:
        if not isinstance(t, dict):
            continue
        if "block" in t:
            walk(t["block"], acc); walk(t.get("rescue"), acc); walk(t.get("always"), acc)
            continue
        m = module(t)
        if m is None:
            continue
        short = m.split(".")[-1]
        if short in CALLS:
            continue
        acc["units"] += 1
        if short in ESC:
            acc["escapes"] += 1
            if REMOVAL_CMD.search(json.dumps(t[m])):
                acc["removals"] += 1
        args = t[m] if isinstance(t[m], dict) else {}
        if (str(args.get("state", "")).lower() in ("absent", "removed") or args.get("delete") is True
                or re.search(r"(^|_)(remove|delete|absent)($|_)", short)):
            acc["removals"] += 1
        acc["modules"][m] = acc["modules"].get(m, 0) + 1
acc = {"units": 0, "escapes": 0, "removals": 0, "modules": {}}
for path in sys.argv[2:]:
    docs = yaml.safe_load(open(path)) or []
    for play in docs if isinstance(docs, list) else []:
        if not isinstance(play, dict):
            continue
        for sec in ("pre_tasks", "tasks", "post_tasks", "handlers"):
            walk(play.get(sec), acc)
        if "hosts" not in play and "import_playbook" not in play:
            walk([play], acc)
print(json.dumps(acc))
"""


def _ansible_units(paths):
    py = os.path.join(TOOLS, f"ansible-{config()['tools']['ansible']['version']}", "bin", "python")
    p = subprocess.run([py, "-c", ANSIBLE_SCRIPT, REMOVAL_PATTERN, *paths], text=True, capture_output=True)
    if p.returncode != 0:
        return {"units": None, "escapes": None, "removals": None, "error": p.stderr[-500:]}
    return json.loads(p.stdout)


PYINFRA_ESC = {("server", "shell"), ("server", "script"), ("server", "script_template")}


def _pyinfra_units(texts):
    units = escapes = removals = 0
    ops = {}
    for t in texts:
        try:
            tree = ast.parse(t)
        except SyntaxError:
            continue
        modules = set()
        for n in ast.walk(tree):
            if isinstance(n, ast.ImportFrom) and (n.module or "").startswith("pyinfra.operations"):
                modules.update(a.asname or a.name for a in n.names)
        for n in ast.walk(tree):
            if (isinstance(n, ast.Call) and isinstance(n.func, ast.Attribute)
                    and isinstance(n.func.value, ast.Name) and n.func.value.id in modules):
                units += 1
                key = (n.func.value.id, n.func.attr)
                ops[".".join(key)] = ops.get(".".join(key), 0) + 1
                if key in PYINFRA_ESC:
                    escapes += 1
                    # a shell command whose job is to remove something
                    strs = [x.value for x in ast.walk(n) if isinstance(x, ast.Constant) and isinstance(x.value, str)]
                    if any(REMOVAL_CMD.search(x) for x in strs):
                        removals += 1
                for kw in n.keywords:
                    if kw.arg == "present" and isinstance(kw.value, ast.Constant) and kw.value.value is False:
                        removals += 1
    return {"units": units, "escapes": escapes, "removals": removals, "modules": ops}


# --- per implementation ----------------------------------------------------

def impl_metrics(case, tool, version):
    d = os.path.join(CASES, case, tool, version)
    if not os.path.isdir(d):
        return None
    rels = _files(d)
    texts = {r: _read(os.path.join(d, r)) for r in rels}
    templated = set()
    if tool == "tend":
        for r, t in texts.items():
            if r.endswith(".hcl"):
                # a path is relative to the directory of the file that names it
                for m in (re.findall(r'templatefile\(\s*"([^"$]+)"', t)
                          + re.findall(r'templatefile\(\s*"\$\{path\.module\}/([^"]+)"', t)):
                    templated.add(os.path.normpath(os.path.join(os.path.dirname(r), m)))
    files, totals, chars = [], {"code": 0, "template": 0, "asset": 0}, 0
    for r in rels:
        kind = _kind(tool, r, templated)
        lines = _strip(texts[r].splitlines(), kind, os.path.splitext(r)[1])
        totals[kind] += len(lines)
        if kind != "asset":
            chars += sum(len(re.sub(r"\s", "", l)) for l in lines)
        files.append({"path": r, "kind": kind, "lines": len(lines)})
    code = [f["path"] for f in files if f["kind"] == "code"]
    if tool == "tend":
        # the blocks of a fleet file name hosts and groups, not resources
        fleet = {"fleet.hcl"} if "fleet" in case_meta(case) else set()
        u = _tend_units([texts[r] for r in code if r not in fleet])
    elif tool == "ansible":
        u = _ansible_units([os.path.join(d, r) for r in code if not r.endswith(".py")])
    else:
        u = _pyinfra_units([texts[r] for r in code])
    return {"files": files, "lines": totals, "lines_total": totals["code"] + totals["template"],
            "chars": chars, **u}


def diff_size(case, tool):
    """Lines added plus removed from v1 to v2, comments and blanks ignored."""
    a, b = (os.path.join(CASES, case, tool, v) for v in ("v1", "v2"))
    if not (os.path.isdir(a) and os.path.isdir(b)):
        return None
    total = 0
    for r in sorted(set(_files(a)) | set(_files(b))):
        ext = os.path.splitext(r)[1]
        kind = "code" if ext in CODE_EXT[tool] else "template"
        la = _strip(_read(os.path.join(a, r)).splitlines(), kind, ext) if os.path.exists(os.path.join(a, r)) else []
        lb = _strip(_read(os.path.join(b, r)).splitlines(), kind, ext) if os.path.exists(os.path.join(b, r)) else []
        for line in difflib.unified_diff(la, lb, lineterm="", n=0):
            if line.startswith(("+++", "---", "@@")):
                continue
            total += 1
    return total


def collect():
    out = {}
    for case in list_cases():
        if "fleet_of" in case_meta(case):
            continue
        out[case] = {}
        for tool in TOOL_NAMES:
            v1 = impl_metrics(case, tool, "v1")
            if v1 is None:
                continue
            v2 = impl_metrics(case, tool, "v2")
            added = None
            if v2 and v1.get("removals") is not None and v2.get("removals") is not None:
                added = max(0, v2["removals"] - v1["removals"])
            out[case][tool] = {"v1": v1, "v2": v2, "v2_diff_lines": diff_size(case, tool),
                               "removal_steps_added": added}
    return out


def main(a):
    data = collect()
    if a.out:
        with open(a.out, "w") as f:
            json.dump(data, f, indent=2)
        return
    print(f"{'case':16} {'tool':8} {'lines':>6} {'code':>5} {'tmpl':>5} {'chars':>6} {'units':>5} {'esc':>4} {'v2Δ':>4} {'rm':>3}")
    for case, tools in data.items():
        for tool, m in tools.items():
            v1, v2 = m["v1"], m["v2"] or {}
            print(f"{case:16} {tool:8} {v1['lines_total']:>6} {v1['lines']['code']:>5} {v1['lines']['template']:>5} "
                  f"{v1['chars']:>6} {str(v1['units']):>5} {str(v1['escapes']):>4} "
                  f"{str(m['v2_diff_lines']):>4} {str(m['removal_steps_added']):>3}")
