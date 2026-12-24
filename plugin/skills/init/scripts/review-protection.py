"""Report installed merge-on-PASS workflows and warn about branch protection."""

import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import quote


def merge_checks(root):
    workflows = root / ".github/workflows"
    checks = set()
    for path in sorted(workflows.glob("*.y*ml")):
        if path.suffix not in (".yml", ".yaml") or not path.is_file():
            continue
        content = path.read_text(errors="replace")
        jobs = ("\n" + content).partition("\njobs:")[2]
        jobs = re.split(r"\n(?=\S)", jobs, maxsplit=1)[0]
        parts = re.split(r"^  ([\w-]+):[ \t]*(?:#.*)?$", jobs, flags=re.M)
        workflow_checks = set()
        for job_id, job in zip(parts[1::2], parts[2::2]):
            name = re.search(r"^    name:[ \t]*([^\n#]+)", job, re.M)
            for line in job.replace("\\\n", " ").splitlines():
                command = re.search(r"""gh-review\.sh['"]?\s+(.*)""", line.partition("#")[0])
                if command and re.search(r"""(?<!\S)(['"]?)--merge-on-pass\1(?=\s|$)""", command[1]):
                    workflow_checks.add(name[1].strip().strip("'\"") if name else job_id)
                    break
        if workflow_checks:
            checks.update(workflow_checks)
            print(path.relative_to(root))
    return checks


def warn(root, checks):
    target = subprocess.run(
        ["git", "symbolic-ref", "--quiet", "--short", "HEAD"], cwd=root,
        capture_output=True, text=True,
    ).stdout.strip()
    if not target:
        print("Warning: Check out the target branch to verify protection for --merge-on-pass.",
              file=sys.stderr)
        return
    origin = subprocess.run(
        ["git", "remote", "get-url", "origin"], cwd=root, capture_output=True, text=True,
    ).stdout.strip()
    repo = re.fullmatch(
        r"(?:https?://(?:[^/]+@)?|ssh://(?:[^/]+@)?|git@)"
        r"([\w.-]+)[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?", origin,
    )
    endpoint = "repos/{owner}/{repo}/branches/" + quote(target, safe="") + "/protection"
    try:
        if not repo:
            raise ValueError("unrecognized origin")
        host, slug = repo.groups()
        env = dict(os.environ, GH_HOST=host, GH_REPO=f"{host}/{slug}")
        result = subprocess.run(["gh", "api", endpoint], cwd=root, env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True, timeout=10)
        status = json.loads(result.stdout).get("required_status_checks") or {}
        required = set(status.get("contexts", []))
        required.update(check.get("context") for check in status.get("checks", []))
    except (OSError, ValueError, AttributeError, TypeError, subprocess.SubprocessError):
        reason = "could not verify branch protection"
    else:
        blocking = checks & required
        if blocking:
            reason = ", and ".join(f"requiring `{name}` blocks its own merge" for name in sorted(blocking))
        elif not required:
            reason = "no status check is required"
        else:
            return

    print(f"Warning: --merge-on-pass is enabled for PRs targeting {target}, but {reason}.\n"
          f"In GitHub Settings → Branches → Branch protection rules, add or edit the rule for {target}. "
          "Require CI checks that finish before the merging job, using `ci / <name>` for CI called from "
          "the review workflow or the plain check name for separate CI. Keep the merging job's check "
          "out of the required checks. Set required approvals to zero and turn off the requirement for "
          "branches to be up to date. Read the PR verdict comment before merging by hand.",
          file=sys.stderr)


root = Path(sys.argv[1])
checks = merge_checks(root)
if checks:
    warn(root, checks)
