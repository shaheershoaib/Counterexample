"""Supplement the trusted bundle after a successful CI run without a report."""
import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile
import zipfile

# Only the app's production Swift code. Match the work, including changes
# to its bounds, rather than treating every edit to a large file as volume.
COLLECTION = r"(?:repositories|repos|catalog|turns|history|conversation|documents|hits|reviewHits|evidence|passages|sources|records|changes|commits|paths|files|projects)"
TRAVERSAL = re.compile(
    rf"\b{COLLECTION}\b[?!]?(?:\.lazy)?\.(?:map|compactMap|flatMap|filter|reduce|forEach|sorted|sort|"
    r"prefix|suffix|dropFirst|dropLast|joined|contains|firstIndex|removeFirst|removeAll)\b"
    rf"|\bfor\s+.+?\s+in\s+.*\b{COLLECTION}\b"
    rf"|\b{COLLECTION}\.count\s*[<>!=]=?\s*\d+"
)
GIT_WORK = re.compile(r"\b(?:git|gitExecutable|revision|tree|trace|markupDelta|architecture|discover|evidence)"
                      r"\s*\(|\bnames\.count\b|\b(?:matches|bytes\.count|candidates\.count)\s*[<>]=?\s*\d+"
                      r"|\bdeadline\b|-(?:512|max-count)|\bfor\s+\w+\s+in\b")
LIVE_WORK = re.compile(r"\b(?:await\s+investigate|liveWork|reviewExample|inspectWork|prepareIndex)\s*\("
                       r"|\b(?:WorkEvidence\.(?:prepare|snapshot)|ReviewSearch\.find)\(")
LITERAL = re.compile(r'"(?:[^"\\]|\\[^(])*"')


def swift_change(patch):
    source = ""
    old, new = [], []
    for line in [*patch.splitlines(), "@@"]:
        if line.startswith(("diff --git ", "@@")):
            if old != new and any(TRAVERSAL.search(s) or LIVE_WORK.search(s) or
                                  (source == "WorkEvidence.swift" and GIT_WORK.search(s))
                                  for s in old + new):
                return True
            old, new = [], []
            if line.startswith("diff --git "):
                name = line.rsplit(" b/", 1)[-1]
                source = Path(name).name if name.startswith("Sources/") and name.endswith(".swift") else ""
        elif source and line.startswith(("+", "-")) and not line.startswith(("+++", "---")):
            text = line[1:].strip()
            if text.startswith(("//", "/*", "*", "import ")):
                continue
            # Keep Git arguments, including revision limits. Ignore display copy.
            if source != "WorkEvidence.swift" or "git(" not in text:
                text = LITERAL.sub('""', text)
            code = text.split("//", 1)[0].strip()
            if code:
                (new if line[0] == "+" else old).append(code)
    return False


def ci():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["ci"])
    parser.add_argument("--base", required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    # Load only the three reviewed files adjacent to this trusted script.
    # Reuse the shared policy, clean-tree checks and validator without patching them.
    with tempfile.TemporaryDirectory() as temp, zipfile.ZipFile(Path(__file__).with_name("scale.py")) as bundle:
        for name in ("performance_scope.py", "performance-gate.py", "scale.py"):
            (Path(temp) / name).write_bytes(bundle.read(name))
        scope = runpy.run_path(str(Path(temp) / "performance_scope.py"))
        scale = scope["scale"]
        root = scale.repository(Path.cwd())
        target = scale.git(root, "rev-parse", "--verify", "--end-of-options", args.base + "^{commit}")
        start = scale.git(root, "merge-base", target, "HEAD")
        patch = scale.git(root, "diff", "--no-ext-diff", "--no-textconv", "--no-renames",
                          "--unified=0", "--no-color", "-w", start, "HEAD", "--", "Sources")
        if not swift_change(patch):
            print("Counterexample: no additional Swift volume work")
            return 0
        if not any(scope["committed"](root, ref) for ref in ("HEAD", target, start)):
            print("Counterexample advisory: no committed root policy")
            return 0
        scale.candidate(root, committed=True)
        summary, failures = scale.measure(root, root / scale.POLICY, args.out)
        print(json.dumps(dict(summary=summary, failures=failures), indent=2))
        return int(bool(failures))


if __name__ == "__main__":
    try:
        sys.exit(ci())
    except (ValueError, KeyError, TypeError, OSError, OverflowError, subprocess.SubprocessError, RuntimeError) as exc:
        print("Counterexample Swift check:", exc, file=sys.stderr)
        sys.exit(2)
