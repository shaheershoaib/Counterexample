"""Measure local Live with fictional Git histories and a provider double."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def git(repo, *args, data=None):
    # Use the same system Git and isolated environment as Live, including on hosted Macs.
    env = dict(PATH="/usr/bin:/bin", GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
               GIT_ALLOW_PROTOCOL="", GIT_TERMINAL_PROMPT="0", GIT_ATTR_NOSYSTEM="1")
    return subprocess.run(["/usr/bin/git", "-C", repo, *args], input=data, text=True, env=env,
                          stdout=subprocess.PIPE, check=True, timeout=30).stdout.strip()


def fixture(repo, files, count=1):
    repo.mkdir()
    start = time.monotonic()
    git(repo, "init", "-q", "-b", "main")
    if count > 1:
        print(f"First system Git init during fixture setup: {(time.monotonic()-start)*1000:.1f} ms", file=sys.stderr)
    git(repo, "remote", "add", "origin", f"https://github.com/Example/{repo.name}.git")
    stream = []
    for i in range(count):
        edit = count > 1 and i >= count - 2
        author = "Sam Green" if edit else "Dana Green"
        stream += ["commit refs/heads/main", f"committer {author} <dev@example.invalid> {1700000000+i} +0000",
                   "data 4", "test"]
        paths = files if not i else {}
        if count > 1:
            path = "demo/prototype/features/bookings/grid.tsx" if edit else f"other/note-{i}.md"
            paths[path] = ("import type { Booking } from '@/lib/api/bookings';" if edit else "") + f" // {i}"
        for path, text in paths.items():
            stream += [f"M 100644 inline {path}", f"data {len(text.encode())}", text]
        stream.append("")
    git(repo, "fast-import", "--quiet", data="\n".join(stream) + "\n")
    git(repo, "update-ref", "refs/remotes/origin/main", "HEAD")
    git(repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")


with tempfile.TemporaryDirectory(dir="/private/tmp") as temp:
    root = Path(temp)
    fixture(root / "orchid-studio", {
        "demo/prototype/lib/api/bookings.ts": "// Prototype fakes. Viewing as simulates a role. The real app uses signed-in permissions.",
        ".github/workflows/demo-check.yml": "run: npm run check",
        ".github/workflows/demo-deploy.yml": "name: deploy"
    }, 512)
    fixture(root / "orchid-web", {"app/api/bookings/route.ts": "export async function GET() { return call({path: `/api/bookings/`}) }"})
    fixture(root / "orchid-api", {"core/views_booking.py": "# Read-only. GET /api/booking/ returns tasks."})
    for i in range(9):
        fixture(root / f"other-{i}", {"app/api/bookings/route.ts": "// unrelated"})
    counts = {p.name: int(git(p, "rev-list", "--count", "HEAD")) for p in root.iterdir()}
    ui = git(root / "orchid-studio", "log", "--format=%H", "--author=Sam Green", "--", "*.tsx")
    output = root / ".measurements"
    env = dict(os.environ, CX_MEASURE_DIR=temp, CX_HISTORY=json.dumps(counts), CX_UI=str(len(ui.splitlines())))
    subprocess.run(["swift", "test", "--filter", "LivePerformanceTests/testLiveScale"],
                   env=env, stdout=sys.stderr, check=True, timeout=1200)
    print(output.read_text())
