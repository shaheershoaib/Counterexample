"""Exercise the real checker boundary using disposable Git histories only."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
LIVE = "Sources/Engine/WorkEvidence.swift"
FETCH = "model." + "fetch" + "All()"
PROBE = """
import json, pathlib, sys
with pathlib.Path(sys.argv[1]).open('a') as calls:
    calls.write('called\\n')
if sys.argv[2] == 'exit':
    sys.exit(1)
sample = dict(checks=dict(records=0 if sys.argv[2]=='missing' else 6),
              ms=20 if sys.argv[2]=='slow' else 2, bytes=30, trips=1)
print(json.dumps(dict(typed=dict(volume=dict(rows=6), distribution=dict(sparse=5),
                                concurrency=1, first=sample, warm=[sample]*20))))
"""


class ScopeTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name)
        self.root, self.calls, self.report = base / "repo", base / "calls", base / "report"
        self.root.mkdir()
        self.git("init", "-q", "-b", "main")
        self.write(LIVE, "let title = \"Ready\"")
        self.commit()
        self.base = self.git("rev-parse", "HEAD")

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "user.name=Fixture", "-c",
            "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
            "-c", "core.hooksPath=/dev/null", *args], cwd=self.root, text=True).strip()

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text + "\n")

    def commit(self):
        self.git("add", ".")
        self.git("commit", "-qm", "fixture")

    def policy(self, mode="ok"):
        case = dict(volume=dict(rows=6), distribution=dict(sparse=5), concurrency=1,
                    checks=dict(records=6), sql=False, limits=dict(median_ms=10, bytes=40, trips=1))
        command = [sys.executable, "-I", "-c", PROBE, str(self.calls), mode]
        self.write(".performance-at-scale.json", json.dumps(dict(
            version=1, source="scope test", command=command, cases=dict(typed=case))))

    def check(self, status, count, message=""):
        self.report.unlink(missing_ok=True)
        self.calls.unlink(missing_ok=True)
        args = ["ci", "--base", self.base, "--out", str(self.report)]
        for tool in ["scale.py", "swift_scope.py"]:
            result = subprocess.run([sys.executable, "-I", str(HERE / tool), *args],
                                    cwd=self.root, text=True, capture_output=True, timeout=20)
            if result.returncode or self.report.exists():
                break
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, status, output)
        self.assertIn(message, output)
        self.assertEqual(self.calls.read_text().count("called") if self.calls.exists() else 0, count, output)
        self.assertEqual(self.report.exists(), status != 2 and count == 1)

    def test_swift_and_shared_scope(self):
        self.policy()
        self.commit()
        self.base = self.git("rev-parse", "HEAD")
        for name, line in [
            (LIVE, 'let history = git(name, ["log","-512"])'),
            (LIVE, 'for repo in repositories { inspect(repo) }'),
            ("Sources/Engine/Meeting.swift", 'let context = turns.suffix(300)'),
            ("Sources/Engine/ModelReview.swift", 'let input = evidence.joined(separator:" ")'),
            ("Sources/Counterexample/Desk.swift", 'let scope = repositories.filter { allowed($0) }'),
            ("Sources/Counterexample/ModelReviewView.swift", 'let facts = await investigate()'),
            ("Sources/Engine/ReviewSearch.swift", 'for doc in documents { search(doc) }'),
            ("Sources/Engine/Coach.swift", 'let score = hits.map(score)'),
            ("Sources/Engine/Feed.swift", f'let result = {FETCH}')]:
            with self.subTest(line=line):
                self.git("reset", "--hard", "-q", self.base)
                self.write(name, line)
                self.commit()
                self.check(0, 1)
        self.write(LIVE, "let values = repositories.map(transform)")
        self.commit()
        self.check(0, 1)  # generic and Swift, just once
        self.base = self.git("rev-parse", "HEAD")
        self.write(LIVE, 'let title = "No sources"')
        self.commit()
        self.check(0, 1)  # removal

    def test_existing_scan_limits(self):
        self.policy()
        for before, after in [
                ("guard candidates.count <= 12 else { return index }", "guard candidates.count <= 120 else { return index }"),
                ("guard (1...12).contains(names.count), active else {", "guard (1...120).contains(names.count), active else {"),
                ("guard matches <= 6 else { break }", "guard matches <= 60 else { break }"),
                ("guard active, data.count + bytes.count <= 384_000 else { return nil }",
                 "guard active, data.count + bytes.count <= 3_840_000 else { return nil }")]:
            with self.subTest(before=before):
                self.write(LIVE, before)
                self.commit()
                self.base = self.git("rev-parse", "HEAD")
                self.write(LIVE, after)
                self.commit()
                self.check(0, 1)

    def test_single_record_and_styling(self):
        self.policy()
        for before, after in [
                ('Button("Investigate") { investigate() }.padding(8)', 'Button("Investigate") { investigate() }.padding(12)'),
                ('if WorkEvidence.external(value) {', 'if WorkEvidence.external(value.trimmingCharacters(in: .whitespaces)) {')]:
            with self.subTest(before=before):
                name = "Sources/Counterexample/Desk.swift"
                self.write(name, before)
                self.commit()
                self.base = self.git("rev-parse", "HEAD")
                self.write(name, after)
                self.commit()
                self.check(0, 0)

    def test_skip_non_volume(self):
        self.policy()
        self.write(LIVE, '// for repo in repositories\nlet title = "evidence.filter { example }"\n'
                         '// guard candidates.count <= 120 else { return index }')
        self.write("Sources/Counterexample/Desk.swift", 'self.project = project')
        self.write("Sources/Counterexample/Workspace.swift", 'Text("Join").font(.caption)\nlet compact = candidates.count <= 3')
        self.write("Tests/EngineTests/Example.swift", 'let values = turns.suffix(300)')
        self.write("README.md", FETCH)
        self.commit()
        self.check(0, 0)

    def test_advisory_and_deletion(self):
        self.write(LIVE, "let selected = repositories.prefix(12)")
        self.commit()
        self.check(0, 0, "advisory")
        self.policy()
        self.commit()
        self.base = self.git("rev-parse", "HEAD")
        (self.root / ".performance-at-scale.json").unlink()
        self.write(LIVE, "let selected = repositories.prefix(15)")
        self.commit()
        self.check(2, 0, "policy")

    def test_failures_stay_distinct(self):
        self.write(LIVE, "let selected = repositories.prefix(12)")
        for mode, status, message in [("slow", 1, "median_ms"), ("missing", 2, "typed: incorrect result"),
                                      ("exit", 2, "probe exited 1")]:
            self.policy(mode)
            self.commit()
            self.check(status, 1, message)
        self.write(LIVE, "let selected = repositories.prefix(20)")
        self.check(2, 0, "stage all")


if __name__ == "__main__":
    unittest.main()
