"""Unit tests for auto_merge_and_package.py and auto-merge-and-package.yml."""

from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import auto_merge_and_package as subject


REPO = "azurekiln2333/qflistudio-core"
WORKFLOWS_DIR = Path(__file__).resolve().parents[1] / "workflows"


def make_pr(**overrides):
    pr = {
        "number": 42,
        "title": "fix(ci): update workflow",
        "url": f"https://github.com/{REPO}/pull/42",
        "state": "OPEN",
        "isDraft": False,
        "baseRefName": "main",
        "headRefName": "stitch/example-branch",
        "headRefOid": "a" * 40,
        "mergeable": "MERGEABLE",
        "mergeStateStatus": "CLEAN",
        "author": {"login": "app/google-labs-stitch"},
        "labels": [],
    }
    pr.update(overrides)
    return pr


def make_check_run(
    name: str,
    *,
    run_id: int = 100,
    status: str = "completed",
    conclusion: str | None = "success",
    app_slug: str = "github-actions",
    details_url: str = "",
):
    return {
        "id": run_id,
        "name": name,
        "status": status,
        "conclusion": conclusion,
        "app": {"slug": app_slug},
        "details_url": details_url,
    }


class EligibilityFilterTest(unittest.TestCase):
    def test_allows_stitch_bot_rest_login(self):
        pr = make_pr(
            author={"login": "google-labs-stitch[bot]"},
            headRefName="feat/something",
            labels=[],
        )
        ok, reason = subject.check_auto_merge_eligibility(pr)
        self.assertTrue(ok, reason)

    def test_allows_stitch_bot_graphql_login(self):
        pr = make_pr(
            author={"login": "app/google-labs-stitch"},
            headRefName="feat/something",
            labels=[],
        )
        ok, reason = subject.check_auto_merge_eligibility(pr)
        self.assertTrue(ok, reason)

    def test_allows_stitch_branch_prefix(self):
        pr = make_pr(
            author={"login": "contributor"},
            headRefName="stitch/fix-something",
            labels=[],
        )
        ok, reason = subject.check_auto_merge_eligibility(pr)
        self.assertTrue(ok, reason)

    def test_allows_auto_merge_label_case_insensitive(self):
        pr = make_pr(
            author={"login": "contributor"},
            headRefName="feat/manual-branch",
            labels=[{"name": "Auto-Merge"}],
        )
        ok, reason = subject.check_auto_merge_eligibility(pr)
        self.assertTrue(ok, reason)

    def test_rejects_unmatched_pr(self):
        pr = make_pr(
            author={"login": "contributor"},
            headRefName="feat/manual-branch",
            labels=[{"name": "enhancement"}],
        )
        ok, reason = subject.check_auto_merge_eligibility(pr)
        self.assertFalse(ok)
        self.assertIn("does not match", reason)


class CheckDeduplicationTest(unittest.TestCase):
    def test_keeps_latest_attempt_and_excludes_self(self):
        runs = [
            make_check_run("test (0)", run_id=10, conclusion="failure"),
            make_check_run("test (0)", run_id=25, conclusion="success"),
            make_check_run("screenshots", run_id=30, conclusion="failure"),
            make_check_run(
                "other-self",
                run_id=40,
                status="in_progress",
                conclusion=None,
                details_url="https://github.com/azurekiln2333/qflistudio-core/actions/runs/9999/job/1",
            ),
            make_check_run(
                "Check PR, merge to main, and trigger packaging",
                run_id=41,
                status="queued",
                conclusion=None,
            ),
        ]
        blocking, advisory, failures = subject.evaluate_checks(
            runs, [], "a" * 40, run_id="9999"
        )
        self.assertEqual([r["name"] for r in blocking], ["test (0)"])
        self.assertEqual(blocking[0]["id"], 25)
        self.assertEqual([r["name"] for r in advisory], ["screenshots"])
        self.assertEqual(failures, [])

    def test_reports_pending_and_failed_blocking_checks(self):
        runs = [
            make_check_run("check", run_id=10, conclusion="success"),
            make_check_run("consumer (ohos)", run_id=11, status="in_progress", conclusion=None),
            make_check_run("portable-consumer", run_id=12, conclusion="failure"),
        ]
        _, _, failures = subject.evaluate_checks(
            runs,
            [{"context": "external/lint", "state": "pending"}],
            "a" * 40,
            run_id="9999",
        )
        self.assertEqual(len(failures), 3)
        self.assertTrue(any("consumer (ohos)" in f for f in failures))
        self.assertTrue(any("portable-consumer" in f for f in failures))
        self.assertTrue(any("external/lint" in f for f in failures))


class WorkflowRunResolutionTest(unittest.TestCase):
    def test_skips_non_success_main_or_unsupported_event(self):
        pr, reason = subject.resolve_pr_workflow_run(
            REPO,
            {"conclusion": "failure", "event": "pull_request", "head_branch": "stitch/x"},
        )
        self.assertIsNone(pr)
        self.assertIn("failure", reason)

        pr, reason = subject.resolve_pr_workflow_run(
            REPO,
            {"conclusion": "success", "event": "push", "head_branch": "main"},
        )
        self.assertIsNone(pr)
        self.assertIn("main", reason)

        pr, reason = subject.resolve_pr_workflow_run(
            REPO,
            {"conclusion": "success", "event": "workflow_dispatch", "head_branch": "stitch/x"},
        )
        self.assertIsNone(pr)
        self.assertIn("workflow_dispatch", reason)

    def test_resolves_from_workflow_run_pull_requests_first(self):
        expected = make_pr(number=77)
        calls = []

        def fake_gh(args):
            calls.append(args)
            if args[:3] == ["pr", "view", "77"]:
                return json.dumps(expected)
            raise AssertionError(f"Unexpected gh call: {args}")

        wf_run = {
            "conclusion": "success",
            "event": "pull_request",
            "head_branch": "stitch/example-branch",
            "head_sha": "a" * 40,
            "pull_requests": [
                {"number": 76, "base": {"ref": "feat/other"}},
                {"number": 77, "base": {"ref": "main"}},
            ],
        }
        pr, reason = subject.resolve_pr_workflow_run(REPO, wf_run, gh_runner=fake_gh)
        self.assertIsNone(reason)
        self.assertEqual(pr["number"], 77)
        self.assertEqual(len(calls), 1)

    def test_falls_back_to_commit_pulls_api_when_pull_requests_empty(self):
        expected = make_pr(number=88)

        def fake_gh(args):
            if args == ["api", f"repos/{REPO}/commits/{'a' * 40}/pulls"]:
                return json.dumps([{"number": 88, "base": {"ref": "main"}}])
            if args[:3] == ["pr", "view", "88"]:
                return json.dumps(expected)
            raise AssertionError(f"Unexpected gh call: {args}")

        wf_run = {
            "conclusion": "success",
            "event": "pull_request",
            "head_branch": "stitch/example-branch",
            "head_sha": "a" * 40,
            "pull_requests": [],
        }
        pr, reason = subject.resolve_pr_workflow_run(REPO, wf_run, gh_runner=fake_gh)
        self.assertIsNone(reason)
        self.assertEqual(pr["number"], 88)

    def test_falls_back_to_head_branch_pr_list(self):
        expected = make_pr(number=91, headRefName="stitch/fallback-branch")

        def fake_gh(args):
            if args == ["api", f"repos/{REPO}/commits/{'a' * 40}/pulls"]:
                return "[]"
            if args[:2] == ["pr", "list"]:
                return json.dumps([expected])
            raise AssertionError(f"Unexpected gh call: {args}")

        wf_run = {
            "conclusion": "success",
            "event": "push",
            "head_branch": "stitch/fallback-branch",
            "head_sha": "a" * 40,
            "pull_requests": [],
        }
        pr, reason = subject.resolve_pr_workflow_run(REPO, wf_run, gh_runner=fake_gh)
        self.assertIsNone(reason)
        self.assertEqual(pr["number"], 91)

    def test_already_merged_pr_skips_idempotently(self):
        merged = make_pr(number=99, state="MERGED")

        def fake_gh(args):
            if args[:3] == ["pr", "view", "99"]:
                return json.dumps(merged)
            raise AssertionError(f"Unexpected gh call: {args}")

        wf_run = {
            "conclusion": "success",
            "event": "pull_request",
            "head_branch": "stitch/example-branch",
            "head_sha": "a" * 40,
            "pull_requests": [{"number": 99, "base": {"ref": "main"}}],
        }
        pr, reason = subject.resolve_pr_workflow_run(REPO, wf_run, gh_runner=fake_gh)
        self.assertIsNone(pr)
        self.assertIn("already MERGED", reason)


class EndToEndRunCheckTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.summary = self.dir / "summary.md"
        self.output = self.dir / "output.txt"
        self.event = self.dir / "event.json"

    def parse_outputs(self) -> dict[str, str]:
        if not self.output.exists():
            return {}
        out = {}
        for line in self.output.read_text(encoding="utf-8").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                out[k] = v
        return out

    def base_env(self, event_name: str) -> dict[str, str]:
        return {
            "GITHUB_REPOSITORY": REPO,
            "GITHUB_RUN_ID": "12345",
            "GITHUB_EVENT_NAME": event_name,
            "GITHUB_EVENT_PATH": str(self.event),
            "GITHUB_STEP_SUMMARY": str(self.summary),
            "GITHUB_OUTPUT": str(self.output),
        }

    def test_workflow_run_passes_eligible_green_pr(self):
        pr = make_pr(number=55, headRefOid="b" * 40)
        self.event.write_text(
            json.dumps(
                {
                    "workflow_run": {
                        "conclusion": "success",
                        "event": "pull_request",
                        "head_branch": pr["headRefName"],
                        "head_sha": pr["headRefOid"],
                        "pull_requests": [{"number": 55, "base": {"ref": "main"}}],
                    }
                }
            ),
            encoding="utf-8",
        )

        def fake_gh(args):
            if args[:3] == ["pr", "view", "55"]:
                return json.dumps(pr)
            if "check-runs" in args[-1]:
                return json.dumps(
                    [
                        {
                            "check_runs": [
                                make_check_run("check", run_id=1),
                                make_check_run("screenshots", run_id=2, conclusion="failure"),
                            ]
                        }
                    ]
                )
            if args[-1].endswith("/status"):
                return json.dumps({"statuses": []})
            raise AssertionError(f"Unexpected gh call: {args}")

        rc = subject.run_check(
            self.base_env("workflow_run"),
            gh_runner=fake_gh,
            sleep_fn=lambda _: None,
        )
        self.assertEqual(rc, 0)
        outputs = self.parse_outputs()
        self.assertEqual(outputs["should_merge"], "true")
        self.assertEqual(outputs["pr_number"], "55")
        self.assertEqual(outputs["head_sha"], "b" * 40)

    def test_workflow_run_skips_cleanly_for_ineligible_draft_or_pending_checks(self):
        for label, pr_overrides, check_runs in [
            (
                "ineligible",
                {"author": {"login": "human"}, "headRefName": "feat/x", "labels": []},
                [make_check_run("check")],
            ),
            (
                "draft",
                {"isDraft": True},
                [make_check_run("check")],
            ),
            (
                "not_mergeable",
                {"mergeable": "CONFLICTING"},
                [make_check_run("check")],
            ),
            (
                "pending_check",
                {},
                [
                    make_check_run("check", run_id=1, status="completed", conclusion="success"),
                    make_check_run("consumer", run_id=2, status="in_progress", conclusion=None),
                ],
            ),
            (
                "stale_sha",
                {"headRefOid": "c" * 40},
                [make_check_run("check")],
            ),
        ]:
            with self.subTest(case=label):
                self.output.unlink(missing_ok=True)
                self.summary.unlink(missing_ok=True)
                pr = make_pr(number=60, **pr_overrides)
                self.event.write_text(
                    json.dumps(
                        {
                            "workflow_run": {
                                "conclusion": "success",
                                "event": "pull_request",
                                "head_branch": pr["headRefName"],
                                "head_sha": "a" * 40,
                                "pull_requests": [{"number": 60, "base": {"ref": "main"}}],
                            }
                        }
                    ),
                    encoding="utf-8",
                )

                def fake_gh(args, _pr=pr, _runs=check_runs):
                    if args[:3] == ["pr", "view", "60"]:
                        return json.dumps(_pr)
                    if "check-runs" in args[-1]:
                        return json.dumps([{"check_runs": _runs}])
                    if args[-1].endswith("/status"):
                        return json.dumps({"statuses": []})
                    raise AssertionError(f"Unexpected gh call: {args}")

                rc = subject.run_check(
                    self.base_env("workflow_run"),
                    gh_runner=fake_gh,
                    sleep_fn=lambda _: None,
                )
                self.assertEqual(rc, 0)
                self.assertEqual(self.parse_outputs().get("should_merge"), "false")

    def test_workflow_dispatch_preserves_manual_behavior_without_eligibility_filter(self):
        pr = make_pr(
            number=70,
            author={"login": "maintainer"},
            headRefName="feat/manual",
            labels=[],
        )

        def fake_gh(args):
            if args[:3] == ["pr", "view", "70"]:
                return json.dumps(pr)
            if "check-runs" in args[-1]:
                return json.dumps([{"check_runs": [make_check_run("check")]}])
            if args[-1].endswith("/status"):
                return json.dumps({"statuses": []})
            raise AssertionError(f"Unexpected gh call: {args}")

        env = self.base_env("workflow_dispatch")
        env["INPUT_PR_NUMBER"] = "70"
        rc = subject.run_check(env, gh_runner=fake_gh, sleep_fn=lambda _: None)
        self.assertEqual(rc, 0)
        self.assertEqual(self.parse_outputs()["should_merge"], "true")

    def test_workflow_dispatch_still_fails_on_pending_check(self):
        pr = make_pr(number=71)

        def fake_gh(args):
            if args[:3] == ["pr", "view", "71"]:
                return json.dumps(pr)
            if "check-runs" in args[-1]:
                return json.dumps(
                    [
                        {
                            "check_runs": [
                                make_check_run("check", status="in_progress", conclusion=None)
                            ]
                        }
                    ]
                )
            if args[-1].endswith("/status"):
                return json.dumps({"statuses": []})
            raise AssertionError(f"Unexpected gh call: {args}")

        env = self.base_env("workflow_dispatch")
        env["INPUT_PR_NUMBER"] = "71"
        rc = subject.run_check(env, gh_runner=fake_gh, sleep_fn=lambda _: None)
        self.assertEqual(rc, 1)


def _load_yaml(path: Path):
    try:
        import yaml

        return yaml.safe_load(path.read_text(encoding="utf-8"))
    except ImportError:
        pass

    if shutil.which("ruby"):
        proc = subprocess.run(
            [
                "ruby",
                "-ryaml",
                "-rjson",
                "-e",
                "puts JSON.generate(YAML.load_file(ARGV[0], aliases: true))",
                str(path),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        return json.loads(proc.stdout)

    return None


class WorkflowYamlContractTest(unittest.TestCase):
    def test_workflow_run_names_match_existing_ci_workflows(self):
        auto_wf = _load_yaml(WORKFLOWS_DIR / "auto-merge-and-package.yml")
        if auto_wf is None:
            self.skipTest("Neither PyYAML nor ruby is available")

        # YAML 1.1 parsers decode bare `on` as boolean True (or "true" via JSON).
        triggers = auto_wf.get("on") or auto_wf.get(True) or auto_wf.get("true")
        self.assertIn("workflow_dispatch", triggers)
        self.assertIn("workflow_run", triggers)

        expected_inputs = {
            "pr_number",
            "branch",
            "merge_method",
            "platforms",
            "flutter_version",
            "trigger_package",
            "delete_branch",
            "dry_run",
        }
        self.assertEqual(set(triggers["workflow_dispatch"]["inputs"].keys()), expected_inputs)
        self.assertEqual(triggers["workflow_run"]["types"], ["completed"])

        existing_names = set()
        for wf_file in WORKFLOWS_DIR.glob("*.yml"):
            if wf_file.name == "auto-merge-and-package.yml":
                continue
            parsed = _load_yaml(wf_file)
            if parsed and "name" in parsed:
                existing_names.add(parsed["name"])

        configured = set(triggers["workflow_run"]["workflows"])
        self.assertTrue(configured, "workflow_run.workflows must not be empty")
        self.assertTrue(
            configured.issubset(existing_names),
            f"Unknown workflow names: {configured - existing_names}",
        )
        self.assertFalse(auto_wf["concurrency"]["cancel-in-progress"])

    def test_workflow_bash_steps_pass_bash_n(self):
        auto_wf = _load_yaml(WORKFLOWS_DIR / "auto-merge-and-package.yml")
        if auto_wf is None:
            self.skipTest("Neither PyYAML nor ruby is available")

        steps = auto_wf["jobs"]["auto-merge-and-package"]["steps"]
        checked = 0
        for step in steps:
            run_script = step.get("run")
            if not run_script:
                continue
            proc = subprocess.run(
                ["bash", "-n"],
                input=run_script,
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(
                proc.returncode,
                0,
                f"bash -n failed for step '{step.get('name')}': {proc.stderr}",
            )
            checked += 1
        self.assertGreaterEqual(checked, 3)


if __name__ == "__main__":
    unittest.main()
