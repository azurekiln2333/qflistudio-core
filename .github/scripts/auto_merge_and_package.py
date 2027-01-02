"""PR resolution, eligibility filtering, and CI readiness gate for auto-merge-and-package.

Supports both manual ``workflow_dispatch`` invocations (preserving strict failure
semantics with no eligibility filter) and automated ``workflow_run`` triggers
(cleanly skipping ineligible, already-merged, stale, or not-yet-ready PRs).
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
from typing import Any, Callable

# In core-check.yml, the `screenshots` job sets `continue-on-error: true`
# and is explicitly non-blocking advisory evidence.
ADVISORY_CHECK_NAMES = frozenset({"screenshots"})
SELF_CHECK_NAMES = frozenset({"Check PR, merge to main, and trigger packaging"})
PASSING_CONCLUSIONS = frozenset({"success", "skipped", "neutral"})
BLOCKING_MERGE_STATES = frozenset({"DIRTY", "BLOCKED", "DRAFT"})
FAILING_COMMIT_STATES = frozenset({"pending", "failure", "error"})
ELIGIBLE_AUTHORS = frozenset({"google-labs-stitch[bot]", "app/google-labs-stitch"})
ELIGIBLE_BRANCH_PREFIX = "stitch/"
ELIGIBLE_LABEL = "auto-merge"
ALLOWED_WORKFLOW_RUN_EVENTS = frozenset({"pull_request", "push"})

PR_FIELDS = (
    "number,title,url,state,isDraft,baseRefName,"
    "headRefName,headRefOid,mergeable,mergeStateStatus,author,labels"
)


class GateError(RuntimeError):
    """Raised when a workflow_dispatch run fails validation."""

    def __init__(self, message: str, summary_lines: list[str] | None = None):
        super().__init__(message)
        self.summary_lines = summary_lines


def run_gh(args: list[str]) -> str:
    proc = subprocess.run(
        ["gh", *args],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        stderr = proc.stderr.strip() or proc.stdout.strip()
        raise RuntimeError(f"gh {' '.join(args)} failed: {stderr}")
    return proc.stdout


def write_summary(summary_path: str, lines: list[str]) -> None:
    if not summary_path:
        return
    with open(summary_path, "a", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")


def write_output(output_path: str, key: str, value: Any) -> None:
    if not output_path:
        return
    with open(output_path, "a", encoding="utf-8") as fh:
        clean = str(value).replace("\r", " ").replace("\n", " ")
        fh.write(f"{key}={clean}\n")


def load_event_payload(event_path: str) -> dict[str, Any]:
    if not event_path or not os.path.isfile(event_path):
        return {}
    with open(event_path, encoding="utf-8") as fh:
        data = json.load(fh)
    return data if isinstance(data, dict) else {}


def fetch_pr_view(
    repo: str,
    pr_number: int | str,
    gh_runner: Callable[[list[str]], str] = run_gh,
) -> dict[str, Any]:
    raw = gh_runner(["pr", "view", str(pr_number), "--repo", repo, "--json", PR_FIELDS])
    return json.loads(raw)


def resolve_pr_dispatch(
    repo: str,
    raw_pr_number: str,
    raw_branch: str,
    gh_runner: Callable[[list[str]], str] = run_gh,
) -> dict[str, Any]:
    if raw_pr_number:
        pr_num = raw_pr_number.lstrip("#")
        if not re.fullmatch(r"[0-9]+", pr_num):
            raise GateError(
                f"Invalid pr_number input '{raw_pr_number}'. "
                "Provide a positive integer PR number."
            )
        return fetch_pr_view(repo, pr_num, gh_runner=gh_runner)

    if raw_branch:
        raw = gh_runner(
            [
                "pr",
                "list",
                "--repo",
                repo,
                "--state",
                "open",
                "--base",
                "main",
                "--head",
                raw_branch,
                "--json",
                PR_FIELDS,
            ]
        )
        prs = json.loads(raw)
        if not prs:
            raise GateError(
                f"No open PR targeting 'main' was found for branch '{raw_branch}'."
            )
        if len(prs) > 1:
            nums = ", ".join(f"#{p['number']}" for p in prs)
            raise GateError(
                f"Multiple open PRs targeting 'main' matched branch "
                f"'{raw_branch}': {nums}. Specify pr_number explicitly."
            )
        return prs[0]

    raise GateError("Provide at least one of 'pr_number' or 'branch'.")


def _select_best_pr(
    candidates: list[dict[str, Any]],
    head_sha: str,
) -> tuple[dict[str, Any] | None, str | None]:
    """Select an open PR targeting main, or report an already-merged PR / skip reason."""
    if not candidates:
        return None, None

    main_prs = [p for p in candidates if (p.get("baseRefName") or "") == "main"]
    if not main_prs:
        bases = sorted({p.get("baseRefName") or "<unknown>" for p in candidates})
        nums = ", ".join(f"#{p['number']}" for p in candidates)
        return None, (
            f"Associated PR(s) {nums} target {', '.join(bases)} instead of 'main'."
        )

    open_prs = [p for p in main_prs if (p.get("state") or "") == "OPEN"]
    if open_prs:
        if head_sha:
            exact = [p for p in open_prs if (p.get("headRefOid") or "") == head_sha]
            if len(exact) == 1:
                return exact[0], None
            if len(exact) > 1:
                nums = ", ".join(f"#{p['number']}" for p in exact)
                return None, (
                    f"Multiple open PRs targeting 'main' matched head SHA "
                    f"{head_sha}: {nums}."
                )
        if len(open_prs) == 1:
            return open_prs[0], None
        nums = ", ".join(f"#{p['number']}" for p in open_prs)
        return None, (
            f"Multiple open PRs targeting 'main' matched workflow_run: {nums}."
        )

    merged_prs = [p for p in main_prs if (p.get("state") or "") == "MERGED"]
    if merged_prs:
        nums = ", ".join(f"#{p['number']}" for p in merged_prs)
        return None, f"PR {nums} is already MERGED; skipping duplicate auto-merge."

    states = ", ".join(f"#{p['number']} ({p.get('state') or 'UNKNOWN'})" for p in main_prs)
    return None, f"No open PR targeting 'main' found (matched: {states})."


def resolve_pr_workflow_run(
    repo: str,
    workflow_run: dict[str, Any],
    gh_runner: Callable[[list[str]], str] = run_gh,
) -> tuple[dict[str, Any] | None, str | None]:
    """Resolve the open PR targeting main for a workflow_run event.

    Returns ``(pr_dict, None)`` when an open PR targeting ``main`` is found, or
    ``(None, skip_reason)`` when the run should exit cleanly without merging.
    """
    if not workflow_run:
        return None, "Missing workflow_run payload in event."

    conclusion = (workflow_run.get("conclusion") or "").strip().lower()
    if conclusion != "success":
        return None, (
            f"Triggering workflow_run concluded with '{conclusion or 'unknown'}', "
            "expected 'success'."
        )

    trigger_event = (workflow_run.get("event") or "").strip().lower()
    if trigger_event not in ALLOWED_WORKFLOW_RUN_EVENTS:
        return None, (
            f"Triggering workflow_run event '{trigger_event or 'unknown'}' "
            "is not a PR or push event."
        )

    head_branch = (workflow_run.get("head_branch") or "").strip()
    head_sha = (workflow_run.get("head_sha") or "").strip()
    if head_branch == "main":
        return None, "Triggering workflow_run ran on 'main'; skipping."

    # 1. Check workflow_run.pull_requests first.
    wf_prs = workflow_run.get("pull_requests") or []
    candidate_numbers: list[int] = []
    seen_numbers: set[int] = set()
    for item in wf_prs:
        if not isinstance(item, dict):
            continue
        num = item.get("number")
        if num is None:
            continue
        try:
            num_int = int(num)
        except (TypeError, ValueError):
            continue
        base_ref = ((item.get("base") or {}).get("ref") or "").strip()
        if base_ref and base_ref != "main":
            continue
        if num_int not in seen_numbers:
            seen_numbers.add(num_int)
            candidate_numbers.append(num_int)

    if candidate_numbers:
        detailed = [
            fetch_pr_view(repo, num, gh_runner=gh_runner) for num in candidate_numbers
        ]
        pr, reason = _select_best_pr(detailed, head_sha)
        if pr is not None or reason is not None:
            return pr, reason

    # 2. Fallback lookup by head_sha via commits/{sha}/pulls API.
    if head_sha:
        try:
            raw_commit_prs = gh_runner(
                ["api", f"repos/{repo}/commits/{head_sha}/pulls"]
            )
            commit_prs = json.loads(raw_commit_prs) if raw_commit_prs.strip() else []
        except RuntimeError:
            commit_prs = []

        if isinstance(commit_prs, list) and commit_prs:
            sha_numbers: list[int] = []
            seen_sha_nums: set[int] = set()
            for item in commit_prs:
                if not isinstance(item, dict):
                    continue
                base_ref = ((item.get("base") or {}).get("ref") or "").strip()
                if base_ref and base_ref != "main":
                    continue
                num = item.get("number")
                if num is None:
                    continue
                try:
                    num_int = int(num)
                except (TypeError, ValueError):
                    continue
                if num_int not in seen_sha_nums:
                    seen_sha_nums.add(num_int)
                    sha_numbers.append(num_int)

            if sha_numbers:
                detailed = [
                    fetch_pr_view(repo, num, gh_runner=gh_runner) for num in sha_numbers
                ]
                pr, reason = _select_best_pr(detailed, head_sha)
                if pr is not None or reason is not None:
                    return pr, reason

    # 3. Fallback lookup by head_branch via gh pr list.
    if head_branch:
        raw_branch_prs = gh_runner(
            [
                "pr",
                "list",
                "--repo",
                repo,
                "--state",
                "open",
                "--base",
                "main",
                "--head",
                head_branch,
                "--json",
                PR_FIELDS,
            ]
        )
        branch_prs = json.loads(raw_branch_prs) if raw_branch_prs.strip() else []
        if isinstance(branch_prs, list) and branch_prs:
            pr, reason = _select_best_pr(branch_prs, head_sha)
            if pr is not None or reason is not None:
                return pr, reason

    return None, (
        f"No open PR targeting 'main' found for workflow_run "
        f"(branch='{head_branch or '<unknown>'}', sha='{head_sha or '<unknown>'}')."
    )


def check_auto_merge_eligibility(pr: dict[str, Any]) -> tuple[bool, str]:
    """Return ``(is_eligible, reason)`` for automated workflow_run merging."""
    author_login = ((pr.get("author") or {}).get("login") or "").strip().lower()
    if author_login in ELIGIBLE_AUTHORS:
        return True, f"PR author '{author_login}' is allowlisted"

    head_ref = (pr.get("headRefName") or "").strip()
    if head_ref.startswith(ELIGIBLE_BRANCH_PREFIX):
        return True, f"PR head branch '{head_ref}' starts with '{ELIGIBLE_BRANCH_PREFIX}'"

    raw_labels = pr.get("labels") or []
    label_names: list[str] = []
    for lbl in raw_labels:
        if isinstance(lbl, dict):
            name = (lbl.get("name") or "").strip()
        else:
            name = str(lbl).strip()
        if name:
            label_names.append(name.lower())

    if ELIGIBLE_LABEL in label_names:
        return True, f"PR carries label '{ELIGIBLE_LABEL}'"

    return False, (
        f"PR does not match auto-merge eligibility rules "
        f"(author='{author_login or '<unknown>'}', branch='{head_ref}', "
        f"labels={label_names})."
    )


def fetch_pr_with_mergeability(
    repo: str,
    pr: dict[str, Any],
    gh_runner: Callable[[list[str]], str] = run_gh,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> dict[str, Any]:
    pr_num = str(pr["number"])
    for attempt in range(5):
        if pr.get("mergeable") != "UNKNOWN" or pr.get("state") != "OPEN":
            return pr
        if attempt < 4:
            print(
                f"Mergeability for PR #{pr_num} is UNKNOWN; "
                f"retrying ({attempt + 1}/4)..."
            )
            sleep_fn(3)
            pr = fetch_pr_view(repo, pr_num, gh_runner=gh_runner)
    return pr


def fetch_check_runs(
    repo: str,
    head_sha: str,
    gh_runner: Callable[[list[str]], str] = run_gh,
) -> list[dict[str, Any]]:
    raw = gh_runner(
        [
            "api",
            "--paginate",
            "--slurp",
            f"repos/{repo}/commits/{head_sha}/check-runs?per_page=100",
        ]
    )
    payload = json.loads(raw) if raw.strip() else []
    pages = payload if isinstance(payload, list) else [payload]
    runs: list[dict[str, Any]] = []
    for page in pages:
        if isinstance(page, dict):
            runs.extend(page.get("check_runs", []))
    return runs


def fetch_commit_statuses(
    repo: str,
    head_sha: str,
    gh_runner: Callable[[list[str]], str] = run_gh,
) -> list[dict[str, Any]]:
    raw = gh_runner(["api", f"repos/{repo}/commits/{head_sha}/status"])
    payload = json.loads(raw) if raw.strip() else {}
    return payload.get("statuses", [])


def is_self_check_run(check_run: dict[str, Any], run_id: str) -> bool:
    name = (check_run.get("name") or "").strip()
    if name in SELF_CHECK_NAMES:
        return True
    if not run_id:
        return False
    marker = f"/actions/runs/{run_id}/"
    for field in ("details_url", "html_url"):
        url = check_run.get(field) or ""
        if marker in url or url.endswith(f"/actions/runs/{run_id}"):
            return True
    return False


def deduplicate_check_runs(
    check_runs: list[dict[str, Any]],
    run_id: str,
) -> list[dict[str, Any]]:
    """Keep the latest attempt (highest numeric id) per (app, check name)."""
    latest: dict[tuple[str, str], dict[str, Any]] = {}
    for run in check_runs:
        if is_self_check_run(run, run_id):
            continue
        app_slug = (run.get("app") or {}).get("slug") or ""
        key = (app_slug, run.get("name") or "")
        prev = latest.get(key)
        if prev is None or (run.get("id") or 0) > (prev.get("id") or 0):
            latest[key] = run
    return sorted(
        latest.values(),
        key=lambda item: (item.get("name") or "", item.get("id") or 0),
    )


def evaluate_checks(
    check_runs: list[dict[str, Any]],
    commit_statuses: list[dict[str, Any]],
    head_sha: str,
    run_id: str,
) -> tuple[list[dict[str, Any]], list[dict[str, Any]], list[str]]:
    """Partition deduplicated check runs into blocking/advisory and collect failures."""
    deduped_runs = deduplicate_check_runs(check_runs, run_id)
    blocking_runs: list[dict[str, Any]] = []
    advisory_runs: list[dict[str, Any]] = []
    for run in deduped_runs:
        if (run.get("name") or "") in ADVISORY_CHECK_NAMES:
            advisory_runs.append(run)
        else:
            blocking_runs.append(run)

    failures: list[str] = []
    completed_blocking = [
        r for r in blocking_runs if r.get("status") == "completed"
    ]
    if not completed_blocking:
        failures.append(
            "At least one completed blocking check run is required on "
            f"{head_sha}, but none were found."
        )

    for run in blocking_runs:
        name = run.get("name") or "<unnamed>"
        status = run.get("status") or "unknown"
        conclusion = run.get("conclusion") or "none"
        if status != "completed":
            failures.append(
                f"Blocking check '{name}' is not completed (status={status})."
            )
        elif conclusion not in PASSING_CONCLUSIONS:
            failures.append(
                f"Blocking check '{name}' concluded with '{conclusion}'."
            )

    for st in commit_statuses:
        context = st.get("context") or "<unnamed>"
        state = (st.get("state") or "unknown").lower()
        if state in FAILING_COMMIT_STATES:
            failures.append(f"Commit status '{context}' is '{state}'.")

    return blocking_runs, advisory_runs, failures


def build_summary(
    *,
    mode_label: str,
    event_name: str,
    pr: dict[str, Any],
    blocking_runs: list[dict[str, Any]],
    advisory_runs: list[dict[str, Any]],
    commit_statuses: list[dict[str, Any]],
    eligibility_note: str | None = None,
) -> list[str]:
    pr_number = str(pr["number"])
    pr_title = pr.get("title") or ""
    pr_url = pr.get("url") or ""
    pr_state = pr.get("state") or ""
    is_draft = bool(pr.get("isDraft"))
    base_ref = pr.get("baseRefName") or ""
    head_ref = pr.get("headRefName") or ""
    head_sha = pr.get("headRefOid") or ""
    mergeable = pr.get("mergeable") or "UNKNOWN"
    merge_state = pr.get("mergeStateStatus") or "UNKNOWN"

    summary = [
        f"## Auto-merge and Package ({mode_label})",
        "",
        f"- **Trigger**: `{event_name}`",
        f"- **PR**: [#{pr_number}]({pr_url}) — {pr_title}",
        f"- **Branch**: `{head_ref}` -> `{base_ref}`",
        f"- **Head SHA**: `{head_sha}`",
        f"- **State**: `{pr_state}` | **Draft**: `{is_draft}` | **Mergeable**: `{mergeable}` (`{merge_state}`)",
    ]
    if eligibility_note:
        summary.append(f"- **Eligibility**: {eligibility_note}")
    summary.extend(["", "### Blocking Check Runs", ""])

    if blocking_runs:
        summary.append("| Check | Status | Conclusion |")
        summary.append("| --- | --- | --- |")
        for run in blocking_runs:
            name = run.get("name") or "<unnamed>"
            status = run.get("status") or "unknown"
            conclusion = run.get("conclusion") or "-"
            summary.append(f"| `{name}` | `{status}` | `{conclusion}` |")
    else:
        summary.append("_No blocking check runs found._")

    summary.extend(["", "### Advisory Check Runs (Non-blocking)", ""])
    if advisory_runs:
        summary.append(
            "_Per `core-check.yml`, `screenshots` runs with `continue-on-error: true` "
            "as non-blocking advisory evidence._"
        )
        summary.append("")
        summary.append("| Check | Status | Conclusion |")
        summary.append("| --- | --- | --- |")
        for run in advisory_runs:
            name = run.get("name") or "<unnamed>"
            status = run.get("status") or "unknown"
            conclusion = run.get("conclusion") or "-"
            summary.append(f"| `{name}` | `{status}` | `{conclusion}` |")
    else:
        summary.append("_No advisory check runs reported on this commit._")

    summary.extend(["", "### Legacy Commit Statuses", ""])
    if commit_statuses:
        summary.append("| Context | State | Description |")
        summary.append("| --- | --- | --- |")
        for st in commit_statuses:
            context = st.get("context") or "<unnamed>"
            state = st.get("state") or "unknown"
            desc = (st.get("description") or "").replace("|", "\\|")
            summary.append(f"| `{context}` | `{state}` | {desc} |")
    else:
        summary.append("_No legacy commit statuses reported on this commit._")

    return summary


def run_check(
    env: dict[str, str],
    gh_runner: Callable[[list[str]], str] = run_gh,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> int:
    repo = env["GITHUB_REPOSITORY"]
    run_id = env.get("GITHUB_RUN_ID", "")
    event_name = env.get("GITHUB_EVENT_NAME", "workflow_dispatch").strip()
    event_path = env.get("GITHUB_EVENT_PATH", "")
    summary_path = env.get("GITHUB_STEP_SUMMARY", "")
    output_path = env.get("GITHUB_OUTPUT", "")
    raw_pr_number = env.get("INPUT_PR_NUMBER", "").strip()
    raw_branch = env.get("INPUT_BRANCH", "").strip()
    dry_run = env.get("INPUT_DRY_RUN", "false").strip().lower() == "true"

    is_workflow_run = event_name == "workflow_run"
    wf_head_sha = ""
    if is_workflow_run:
        dry_run = False
        payload = load_event_payload(event_path)
        workflow_run = payload.get("workflow_run") or {}
        wf_head_sha = (workflow_run.get("head_sha") or "").strip()
        pr, skip_reason = resolve_pr_workflow_run(
            repo, workflow_run, gh_runner=gh_runner
        )
        if pr is None:
            write_summary(
                summary_path,
                [
                    "## Auto-merge and Package (SKIPPED)",
                    "",
                    f"- **Trigger**: `{event_name}`",
                    f"- **Reason**: {skip_reason}",
                    "",
                ],
            )
            write_output(output_path, "should_merge", "false")
            print(f"Skipping auto-merge: {skip_reason}")
            return 0
    else:
        try:
            pr = resolve_pr_dispatch(
                repo, raw_pr_number, raw_branch, gh_runner=gh_runner
            )
        except GateError as exc:
            if exc.summary_lines:
                write_summary(summary_path, exc.summary_lines)
            print(f"::error::{exc}", file=sys.stderr)
            return 1

    pr = fetch_pr_with_mergeability(repo, pr, gh_runner=gh_runner, sleep_fn=sleep_fn)
    pr_number = str(pr["number"])
    pr_title = pr.get("title") or ""
    pr_url = pr.get("url") or ""
    pr_state = pr.get("state") or ""
    is_draft = bool(pr.get("isDraft"))
    base_ref = pr.get("baseRefName") or ""
    head_ref = pr.get("headRefName") or ""
    head_sha = pr.get("headRefOid") or ""
    mergeable = pr.get("mergeable") or "UNKNOWN"
    merge_state = pr.get("mergeStateStatus") or "UNKNOWN"

    eligibility_note: str | None = None
    skip_reasons: list[str] = []
    if is_workflow_run:
        if pr_state == "MERGED":
            skip_reasons.append(
                f"PR #{pr_number} is already MERGED; skipping duplicate auto-merge."
            )
        elif pr_state != "OPEN":
            skip_reasons.append(f"PR #{pr_number} is '{pr_state}', expected 'OPEN'.")
        if is_draft:
            skip_reasons.append(f"PR #{pr_number} is a draft.")
        if base_ref != "main":
            skip_reasons.append(
                f"PR #{pr_number} targets '{base_ref}', expected 'main'."
            )
        if wf_head_sha and head_sha and wf_head_sha != head_sha:
            skip_reasons.append(
                f"Triggering workflow_run head SHA '{wf_head_sha}' is stale "
                f"(current PR head SHA is '{head_sha}')."
            )
        eligible, eligibility_note = check_auto_merge_eligibility(pr)
        if not eligible:
            skip_reasons.append(eligibility_note)
        if mergeable != "MERGEABLE":
            skip_reasons.append(
                f"PR #{pr_number} mergeable status is '{mergeable}', "
                "expected 'MERGEABLE'."
            )
        if merge_state in BLOCKING_MERGE_STATES:
            skip_reasons.append(
                f"PR #{pr_number} mergeStateStatus is '{merge_state}' "
                "(conflicts or branch protection block)."
            )

        if skip_reasons:
            summary = build_summary(
                mode_label="SKIPPED",
                event_name=event_name,
                pr=pr,
                blocking_runs=[],
                advisory_runs=[],
                commit_statuses=[],
                eligibility_note=eligibility_note,
            )
            summary.extend(["", "### Gate Result: SKIPPED", ""])
            for item in skip_reasons:
                summary.append(f"- {item}")
            write_summary(summary_path, summary)
            write_output(output_path, "should_merge", "false")
            print(f"Skipping auto-merge for PR #{pr_number}: " + " ".join(skip_reasons))
            return 0

    failures: list[str] = []
    if not is_workflow_run:
        if pr_state != "OPEN":
            failures.append(f"PR #{pr_number} is '{pr_state}', expected 'OPEN'.")
        if is_draft:
            failures.append(f"PR #{pr_number} is a draft.")
        if base_ref != "main":
            failures.append(
                f"PR #{pr_number} targets '{base_ref}', expected 'main'."
            )
        if mergeable != "MERGEABLE":
            failures.append(
                f"PR #{pr_number} mergeable status is '{mergeable}', "
                "expected 'MERGEABLE'."
            )
        if merge_state in BLOCKING_MERGE_STATES:
            failures.append(
                f"PR #{pr_number} mergeStateStatus is '{merge_state}' "
                "(conflicts or branch protection block)."
            )

    check_runs = fetch_check_runs(repo, head_sha, gh_runner=gh_runner)
    commit_statuses = fetch_commit_statuses(repo, head_sha, gh_runner=gh_runner)
    blocking_runs, advisory_runs, check_failures = evaluate_checks(
        check_runs, commit_statuses, head_sha, run_id
    )
    failures.extend(check_failures)

    mode_label = "DRY RUN" if dry_run else ("AUTO" if is_workflow_run else "LIVE")
    summary = build_summary(
        mode_label=mode_label,
        event_name=event_name,
        pr=pr,
        blocking_runs=blocking_runs,
        advisory_runs=advisory_runs,
        commit_statuses=commit_statuses,
        eligibility_note=eligibility_note,
    )

    if failures:
        if is_workflow_run:
            summary.extend(["", "### Gate Result: SKIPPED (Checks Not Ready)", ""])
            for item in failures:
                summary.append(f"- {item}")
            write_summary(summary_path, summary)
            write_output(output_path, "should_merge", "false")
            print(
                f"Skipping auto-merge for PR #{pr_number} ({head_sha}): "
                + " ".join(failures)
            )
            return 0

        summary.extend(["", "### Gate Result: FAILED", ""])
        for item in failures:
            summary.append(f"- {item}")
        write_summary(summary_path, summary)
        print(
            f"::error::PR #{pr_number} failed merge readiness checks "
            f"({len(failures)} issue(s)). " + " ".join(failures),
            file=sys.stderr,
        )
        return 1

    summary.extend(["", "### Gate Result: PASSED", ""])
    write_summary(summary_path, summary)

    write_output(output_path, "should_merge", "true")
    write_output(output_path, "pr_number", pr_number)
    write_output(output_path, "pr_url", pr_url)
    write_output(output_path, "pr_title", pr_title)
    write_output(output_path, "head_sha", head_sha)
    write_output(output_path, "head_ref", head_ref)
    print(f"PR #{pr_number} ({head_sha}) passed all merge readiness checks.")
    return 0


def main() -> None:
    sys.exit(run_check(dict(os.environ)))


if __name__ == "__main__":
    main()
