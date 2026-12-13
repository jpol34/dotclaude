"""Apply exact text replacements to a large document, all or nothing.

Usage: py -I apply_edits.py <document> <edits.json>

edits.json is a list of {"old": "...", "new": "..."} objects, applied in order. Each "old" must
occur exactly once in the document as it stands when that edit is applied. If any edit fails, the
document is left unchanged and every failure is printed with its match count.
"""
import json
import sys


def main(doc_path: str, edits_path: str) -> int:
    text = open(doc_path, encoding="utf-8").read()
    edits = json.load(open(edits_path, encoding="utf-8"))
    failures = []
    for i, edit in enumerate(edits):
        old, new = edit["old"], edit["new"]
        count = text.count(old)
        if count != 1:
            failures.append(f"edit {i}: {count} matches for: {old[:100]!r}")
            continue
        text = text.replace(old, new, 1)
    if failures:
        print("\n".join(failures))
        print(f"{len(failures)} of {len(edits)} edits failed; document unchanged")
        return 1
    open(doc_path, "w", encoding="utf-8").write(text)
    print(f"applied {len(edits)} edits")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__.strip())
        sys.exit(2)
    sys.exit(main(sys.argv[1], sys.argv[2]))
