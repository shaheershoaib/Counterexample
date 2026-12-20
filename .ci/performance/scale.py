#!/usr/bin/env python3
"""Portable performance acceptance. Explicit run/ci measure, check only reads evidence."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

POLICY = ".performance-at-scale.json"
TTL = 86400


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "duplicate JSON key")
    return obj


def decode(raw):
    return json.loads(raw, object_pairs_hook=unique,
                      parse_constant=lambda value: require(False, "non-finite number"))


def digest(data):
    return hashlib.sha256(data).hexdigest()


def git(root, *args, optional=False):
    result = subprocess.run(["git", "-C", str(root), *args], stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, timeout=8)
    if result.returncode and optional:
        return ""
    require(not result.returncode, "cannot resolve git " + args[0] + " in " + str(root))
    return os.fsdecode(result.stdout).rstrip("\n")


def repository(cwd):
    return Path(git(cwd, "rev-parse", "--show-toplevel")).resolve()


def common(root):
    return (root / git(root, "rev-parse", "--git-common-dir")).resolve()


def candidate(root, committed=False):
    dirty = git(root, "status", "--porcelain", "--no-renames", "-z", "--untracked-files=normal")
    require(all(row[1:2] == " " for row in dirty.split("\0") if row),
            "stage all intended files and remove unstaged or untracked changes before measuring")
    tree = git(root, "write-tree")
    if committed:
        require(tree == git(root, "rev-parse", "HEAD^{tree}"), "measure the committed tree")
    return tree


def changed(root, base=None, staged=False):
    if staged:
        args = ["diff", "--cached"]
    elif base:
        target = git(root, "rev-parse", "--verify", "--end-of-options", base + "^{commit}")
        start = git(root, "merge-base", target, "HEAD")
        args = ["diff", start, "HEAD"]
    else:
        args = ["diff-tree", "--root", "-m", "-r", "--no-commit-id", "HEAD"]
    files = git(root, *args, "--no-renames", "--name-only", "-z", "--")
    return [p for p in files.split("\0") if p]


def required(files):
    # A language-agnostic default. Never rely on repo opt-in or filename keywords.
    return any(not (p.lower().endswith((".md", ".rst", ".adoc")) or
                    Path(p).name in {"LICENSE", "NOTICE"}) for p in files)


def number(x, key, zero=False, integer=False):
    require(type(x) in (int, float) and math.isfinite(x) and (x >= 0 if zero else x > 0)
            and (not integer or type(x) is int), "invalid " + key)
    return x


def mapping(obj, key):
    require(isinstance(obj, dict) and obj and all(k.strip() for k in obj), "missing or invalid " + key)
    return obj


def policy_for(path, root):
    require(path.is_file() and not path.is_symlink(), "missing regular policy " + str(path))
    raw = path.read_bytes()
    p = mapping(decode(raw), "policy")
    require(type(p["version"]) is int and p["version"] == 1, "unknown policy version")
    require(isinstance(p["source"], str) and p["source"].strip(), "describe workload source")
    cmd = p["command"]
    require(isinstance(cmd, list) and cmd and all(isinstance(a, str) and a for a in cmd), "command needs argv")
    for name, spec in mapping(p["cases"], "cases").items():
        for field in ("volume", "distribution"):
            for k, v in mapping(spec[field], field).items():
                number(v, k)
        require(not set(spec["volume"]).intersection(spec["distribution"]), "use distinct distribution metrics")
        number(spec["concurrency"], "concurrency", integer=True)
        mapping(spec["checks"], "checks")
        require(type(spec["sql"]) is bool, "declare SQL use")
        limits = mapping(spec["limits"], "limits")
        require({"median_ms", "bytes", "trips"} <= set(limits) <=
                {"median_ms", "bytes", "trips", "first_ms", "p95_ms"}, "missing or unknown limits for " + name)
        for k, v in limits.items():
            number(v, k, zero=k == "trips", integer=k in ("bytes", "trips"))
    # An external replay policy can never issue a shipping receipt.
    if path == root / POLICY:
        require(git(root, "ls-files", "--error-unmatch", "--", POLICY) == POLICY, "stage the project policy")
        scope = b"project"
    else:
        scope = os.fsencode(path.resolve())
    return p, digest(scope + b"\0" + raw)


def assess(policy, cases):
    require(set(mapping(cases, "results")) == set(policy["cases"]), "missing or extra scenario")
    failures, summary = [], {}
    for name, spec in policy["cases"].items():
        result = cases[name]
        for field in ("volume", "distribution"):
            observed = mapping(result[field], field)
            for k, minimum in spec[field].items():
                require(number(observed[k], k) >= minimum, f"{name}: insufficient {field}.{k}")
        require(number(result["concurrency"], "concurrency", integer=True) == spec["concurrency"],
                name + ": wrong concurrency")
        if spec["sql"]:
            plans = result["plans"]
            require(isinstance(plans, list) and plans, name + ": missing EXPLAIN")
            for row in plans:
                require(all(isinstance(row[k], str) and row[k].strip() for k in ("relation", "access")),
                        name + ": invalid plan")
                number(row["rows"], "plan rows", zero=True)
        warm = result["warm"]
        limits = spec["limits"]
        require(isinstance(warm, list) and len(warm) >= (20 if "p95_ms" in limits else 5),
                name + ": insufficient warm samples")
        samples = [result["first"], *warm]
        for sample in samples:
            require(json.dumps(sample["checks"], sort_keys=True, allow_nan=False) ==
                    json.dumps(spec["checks"], sort_keys=True, allow_nan=False), name + ": incorrect result")
            number(sample["ms"], "elapsed ms")
            number(sample["bytes"], "bytes", integer=True)
            number(sample["trips"], "trips", zero=True, integer=True)
        times = sorted(x["ms"] for x in warm)
        metrics = {k: max(s[k] for s in samples) for k in ("bytes", "trips")}
        metrics.update(first_ms=samples[0]["ms"], median_ms=statistics.median(times))
        if len(times) >= 20:
            metrics["p95_ms"] = times[math.ceil(len(times) * .95) - 1]
        summary[name] = metrics
        for k, limit in limits.items():
            if metrics[k] > limit:
                failures.append(f"{name} {k} {metrics[k]} > {limit}")
    return summary, failures


def identity(root, tree, policy_hash):
    return dict(project=digest(os.fsencode(common(root))), tree=tree, policy=policy_hash,
                checker=digest(Path(__file__).read_bytes()))


def validate(report, binding, policy):
    for k, expected in binding.items():
        require(report[k] == expected, "evidence mismatch: " + k)
    require(0 <= time.time() - number(report["at"], "timestamp") <= TTL, "expired or future evidence")
    require(type(report["exit"]) is int and report["exit"] == 0, "probe failed")
    return assess(policy, report["cases"])


def save(path, report):
    path.parent.mkdir(mode=0o700, exist_ok=True, parents=True)
    data = json.dumps(report, indent=2, allow_nan=False) + "\n"
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as f:
        f.write(data)
    os.replace(f.name, path)


def receipt(root, tree, policy_hash):
    return common(root) / "performance-at-scale" / (tree + "-" + policy_hash + ".json")


def check(root, committed=False, path=None):
    path = path or root / POLICY
    tree = candidate(root, committed)
    policy, fingerprint = policy_for(path, root)
    saved = receipt(root, tree, fingerprint)
    require(saved.is_file() and not saved.is_symlink(), "no scale evidence for current tree")
    return validate(decode(saved.read_bytes()), identity(root, tree, fingerprint), policy)


def measure(root, path, out):
    tree = candidate(root)
    policy, fingerprint = policy_for(path, root)
    binding = identity(root, tree, fingerprint)
    saved = receipt(root, tree, fingerprint)
    saved.unlink(missing_ok=True)
    cmd = [part.replace("{policy}", str(path.parent)) for part in policy["command"]]
    probe = subprocess.run(cmd, cwd=root, stdout=subprocess.PIPE, timeout=3600)
    require(probe.returncode == 0, f"probe exited {probe.returncode}")
    require(candidate(root) == tree and policy_for(path, root)[1] == fingerprint and
            identity(root, tree, fingerprint) == binding, "tree, policy or checker changed during measurement")
    report = dict(binding, at=time.time(), exit=probe.returncode, cases=decode(probe.stdout))
    result = validate(report, binding, policy)
    if out:
        save(out, report)
    save(saved, report)
    return result


def compare(root, path, old, new):
    policy, fingerprint = policy_for(path, root)
    baseline, result = [decode(f.read_bytes()) for f in (old, new)]
    for report in (baseline, result):
        tree = report["tree"]
        require(isinstance(tree, str) and len(tree) in (40, 64) and
                all(ch in "0123456789abcdef" for ch in tree) and
                git(root, "cat-file", "-t", tree) == "tree", "unknown control or candidate tree")
        saved = receipt(root, tree, fingerprint)
        require(saved.is_file() and not saved.is_symlink() and
                json.dumps(decode(saved.read_bytes()), sort_keys=True) == json.dumps(report, sort_keys=True),
                "export no longer matches its recorded run")
    before = validate(baseline, identity(root, baseline["tree"], fingerprint), policy)
    after = validate(result, identity(root, candidate(root), fingerprint), policy)
    require(baseline["tree"] != result["tree"] and before[1], "need a different, measured failing control")
    require(baseline["at"] <= result["at"], "capture the control before the candidate")
    for key, case in baseline["cases"].items():
        require(all(case[k] == result["cases"][key][k] for k in ("volume", "distribution", "concurrency")),
                "control workload differs for " + key)
    return {"control_failures": before[1], "candidate": after[0]}, after[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["run", "check", "compare", "ci"])
    parser.add_argument("reports", nargs="*", type=Path)
    parser.add_argument("--policy", type=Path)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--base")
    args = parser.parse_args()
    root = repository(Path.cwd())
    path = args.policy.absolute() if args.policy else root / POLICY
    if args.action == "ci":
        require(args.base, "CI needs an explicit merge base")
        candidate(root, committed=True)
        if not required(changed(root, args.base)):
            print("No executable changes in the pull request.")
            return 0
    if args.action in ("run", "ci"):
        summary, failures = measure(root, path, args.out)
    elif args.action == "compare":
        require(len(args.reports) == 2, "compare requires OLD NEW")
        summary, failures = compare(root, path, *args.reports)
    else:
        summary, failures = check(root, path=path)
    print(json.dumps({"summary": summary, "failures": failures}, indent=2))
    return int(bool(failures))


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, KeyError, TypeError, OSError, OverflowError, subprocess.SubprocessError) as exc:
        print("performance-at-scale:", exc, file=sys.stderr)
        sys.exit(2)
