"""Check a contract-form plan for interface drift.

Usage: py -I contract_lint.py <contract.md>

Reports:
  - a function declared with more than one distinct signature anywhere in the document;
  - a task that uses a `## Interfaces` name before the task that owns it, in `## Execution order`.

Exit code 1 when anything is reported, 0 otherwise.
"""
import re
import sys
from collections import defaultdict

DECL = re.compile(r"^(?:export\s+)?(?:async\s+)?(?:function\s+)?([A-Za-z_][\w.]*)\((.*)\)\s*:\s*(.+)$")
TASK_HEADING = re.compile(r"^###\s+(T\d+\.\d+[a-z]?)\b", re.M)
OWNER = re.compile(r"\((T\d+\.\d+[a-z]?)\)")


def norm(sig: str) -> str:
    return re.sub(r"\s+", "", sig)


def sections(text: str) -> dict:
    out, name, buf = {}, None, []
    for line in text.splitlines():
        if line.startswith("## "):
            if name:
                out[name] = "\n".join(buf)
            name, buf = line[3:].strip(), []
        elif name:
            buf.append(line)
    if name:
        out[name] = "\n".join(buf)
    return out


def task_bodies(text: str) -> dict:
    marks = list(TASK_HEADING.finditer(text))
    bodies = {}
    for i, m in enumerate(marks):
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        nxt = text.find("\n## ", m.end())
        if 0 <= nxt < end:
            end = nxt
        bodies[m.group(1)] = text[m.start():end]
    return bodies


def declarations(text: str):
    for lineno, line in enumerate(text.splitlines(), 1):
        for span in re.findall(r"`([^`]+)`", line):
            span = span.strip()
            m = DECL.match(span)
            if m:
                yield m.group(1), norm(span[span.index(m.group(1)):]), lineno


def execution_order(order_text: str, heading_order: list) -> dict:
    seq = []
    tokens = re.findall(r"T\d+\.\d+[a-z]?|\bto\b", order_text)
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if tok == "to":
            i += 1
            continue
        if i + 2 < len(tokens) and tokens[i + 1] == "to" and tok in heading_order and tokens[i + 2] in heading_order:
            a, b = heading_order.index(tok), heading_order.index(tokens[i + 2])
            seq.extend(heading_order[a:b + 1])
            i += 3
            continue
        seq.append(tok)
        i += 1
    position = {}
    for t in seq:
        position.setdefault(t, len(position))
    return position


def main(path: str) -> int:
    text = open(path, encoding="utf-8").read()
    problems = []

    seen = defaultdict(dict)
    for name, sig, lineno in declarations(text):
        seen[name].setdefault(sig, lineno)
    for name, sigs in sorted(seen.items()):
        if len(sigs) > 1:
            where = ", ".join(f"line {ln}" for ln in sigs.values())
            problems.append(f"{name}: {len(sigs)} different signatures ({where})")

    secs = sections(text)
    index = secs.get("Interfaces")
    if index:
        owners = {}
        for line in index.splitlines():
            decl = next(iter(declarations(line)), None)
            owner = OWNER.search(line)
            if decl and owner:
                owners[decl[0]] = owner.group(1)
        heading_order = [m.group(1) for m in TASK_HEADING.finditer(text)]
        position = execution_order(secs.get("Execution order", ""), heading_order)
        for task, body in task_bodies(text).items():
            for name, owner in owners.items():
                if task == owner or task not in position or owner not in position:
                    continue
                if re.search(r"`" + re.escape(name) + r"\b", body) and position[task] < position[owner]:
                    problems.append(f"{task} uses {name} before its owner {owner} in the execution order")

    for p in problems:
        print(p)
    if not problems:
        print("contract-lint: no interface drift found")
    return 1 if problems else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__.strip())
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
