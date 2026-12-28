"""Offline checks for Symphony's pre-run authorization hook."""

import io
import json
import runpy
import tempfile
from types import SimpleNamespace
from pathlib import Path
from unittest import TestCase, main

gate = Path(__file__).resolve().parents[1] / "scripts/symphony_ready.py"
module = runpy.run_path(str(gate))
authorized, review = module["authorized"], module["review"]
usage = runpy.run_path(str(gate.with_name("symphony_usage.py")))

ISSUE = dict(number=5, title="task", state="open", labels=[{"name": "ready"}],
             repository_url="https://api.github.com/repos/fymen/nixos-desktop")
OWNER = dict(login="fymen", id=15723862, type="User")
READY = dict(id=1, created_at="2026-01-01T00:00:00Z", event="labeled",
             actor=OWNER, label={"name": "ready"}, performed_via_github_app=None)


class ReadyTest(TestCase):
    def allowed(self, events, issue=ISSUE, final=None):
        def request(path):
            if path == "/issues/5":
                return next(snapshots)
            page = int(path.removeprefix("/issues/5/events?per_page=100&page="))
            return events[100 * (page - 1):100 * page]

        snapshots = iter((issue, issue if final is None else final))
        return authorized(5, request)

    def test_actor_not_author_or_text(self):
        self.assertTrue(self.allowed([READY], dict(ISSUE, user={"login": "reporter"})))
        for actor in (None, dict(OWNER, id=42), dict(OWNER, login="someone"),
                      dict(OWNER, type="Bot")):
            self.assertFalse(self.allowed([dict(READY, actor=actor)],
                                          dict(ISSUE, user=OWNER, body="approved by fymen")))
        self.assertFalse(self.allowed([dict(READY, performed_via_github_app={"id": 1})]))
        self.assertFalse(self.allowed([]))

    def test_latest_transition_across_pages(self):
        history = [READY] + [{"event": "commented"}] * 99 + [dict(READY, id=2, event="unlabeled")]
        self.assertFalse(self.allowed(history))
        self.assertFalse(self.allowed(history + [dict(READY, id=3, actor=dict(OWNER, id=42))]))
        self.assertTrue(self.allowed(history + [dict(READY, id=3)]))
        self.assertFalse(self.allowed(history + [READY]))

    def test_only_stable_open_issues(self):
        for change in (dict(state="closed"), dict(pull_request={}), dict(labels=[]),
                       dict(number=6), dict(repository_url="https://api.github.com/repos/other")):
            self.assertFalse(self.allowed([READY], dict(ISSUE, **change)))
        self.assertFalse(self.allowed([READY], final=dict(ISSUE, labels=[])))

    def test_incomplete_history_is_an_error(self):
        def fail_second_page(path):
            if path == "/issues/5":
                return ISSUE
            if path.endswith("page=1"):
                return [READY] + [{"event": "commented"}] * 99
            raise TimeoutError

        with self.assertRaises(TimeoutError):
            authorized(5, fail_second_page)


class ReviewTest(TestCase):
    def setUp(self):
        repo = {"id": 1514574864}
        self.pr = dict(number=10, state="open", draft=True, user=OWNER,
                       head=dict(sha="a" * 40, ref="codex/GH-5", repo=repo),
                       base=dict(sha="b" * 40, ref="main", repo=repo))
        self.release = (1, "task", None)
        self.events = [READY]
        self.posts = []

    def request(self, path, payload=None):
        if payload:
            self.assertEqual(path, "/pulls/10/reviews")
            self.assertEqual(payload["event"], "COMMENT")
            self.assertEqual(payload["commit_id"], self.pr["head"]["sha"])
            self.posts.append(dict(payload, user=OWNER, state="COMMENTED"))
        elif path.startswith("/pulls?state=open"):
            return [self.pr]
        elif path == "/pulls/10/reviews?per_page=100&page=1":
            return self.posts
        elif path == "/issues/5":
            return ISSUE
        elif path == "/issues/5/events?per_page=100&page=1":
            return self.events
        else:
            self.fail(path)

    def check(self, inspect):
        review(5, self.release, self.request, inspect)

    def test_review_fix_review_and_limit(self):
        def fix(*args):
            return dict(verdict="rework", summary="missing test")

        self.check(fix)
        self.check(self.fail)
        self.assertIn("symphony-review 1 " + "b" * 40 + " " + "a" * 40, self.posts[0]["body"])
        for char in "cd":
            self.pr["head"]["sha"] = char * 40
            self.check(fix)
        self.pr["head"]["sha"] = "e" * 40
        self.check(self.fail)
        self.assertEqual(len(self.posts), 3)

    def test_head_changed_or_release_withdrawn(self):
        def changed(*args):
            self.pr["head"]["sha"] = "c" * 40
            return dict(verdict="pass", summary="ok")

        with self.assertRaises(SystemExit):
            self.check(changed)
        self.events.append(dict(READY, event="unlabeled", id=2))
        with self.assertRaises(SystemExit):
            self.check(changed)
        self.assertEqual(self.posts, [])

    def test_no_pr_fork_unsafe_or_invalid_verdict(self):
        review(5, self.release, lambda path: [], self.fail)
        for verdict, summary in [("approve", "ok"), ("pass", "@mention"), ("pass", "")]:
            with self.assertRaises(ValueError):
                self.check(lambda *args: dict(verdict=verdict, summary=summary))
        self.pr["head"]["repo"] = {"id": 42}
        with self.assertRaises(ValueError):
            self.check(self.fail)
        self.assertFalse(self.posts)


class UsageTest(TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.directory = Path(tmp.name) / "usage"
        self.start = dict(id=2, result=dict(thread=dict(id="thread1"), model="actual",
                          reasoningEffort="medium", sandbox=dict(type="readOnly", networkAccess=False)))

    def test_totals_are_snapshots_and_no_content_is_logged(self):
        u = usage["Usage"]("developer", "GH-7", self.directory)
        u.observe(self.start)
        for thread, total in [("thread1", 3), ("thread1", 9), ("other", 42)]:
            u.observe(dict(method="thread/tokenUsage/updated", params=dict(threadId=thread,
                tokenUsage=dict(total=dict(totalTokens=total, cachedInputTokens=2, extra="private")))))
        u.observe(dict(method="model/rerouted", params=dict(threadId="thread1", toModel="fallback")))
        u.observe(dict(method="turn/completed", params=dict(threadId="thread1",
                       turn=dict(status="completed", items=["private"]))))
        path, = self.directory.iterdir()
        data = json.loads(path.read_text())
        self.assertNotIn("private", path.read_text())
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(data["tokens"]["totalTokens"], 9)
        self.assertEqual(data["tokens"]["cachedInputTokens"], 2)
        self.assertEqual((data["initialModel"], data["model"]), ("actual", "fallback"))

    def test_review_requires_read_only_and_completed_turn(self):
        answer = '{"verdict":"pass","summary":"private"}'
        messages = [dict(id=1, result={}), self.start,
                    dict(method="item/completed", params=dict(threadId="thread1",
                         item=dict(type="agentMessage", text=answer))),
                    dict(method="turn/completed", params=dict(threadId="thread1",
                         turn=dict(status="completed")))]

        def invoke():
            proc = SimpleNamespace(stdin=io.StringIO(), stdout=map(json.dumps, messages))
            u = usage["Usage"]("reviewer", "GH-7", self.directory)
            result = usage["review"](proc, u, "private", {"type": "object"})
            calls = [json.loads(line) for line in proc.stdin.getvalue().splitlines()]
            self.assertTrue(calls[2]["params"]["ephemeral"])
            self.assertEqual(calls[3]["params"]["outputSchema"], {"type": "object"})
            return result

        self.assertEqual(invoke(), answer)
        record = json.loads((self.directory / "thread1.json").read_text())
        self.assertEqual((record["role"], record["effort"]), ("reviewer", "medium"))
        self.assertIsNone(record["tokens"])
        self.assertNotIn("private", str(record))
        messages[-1]["params"]["turn"]["status"] = "failed"
        with self.assertRaises(RuntimeError):
            invoke()
        messages[-1]["params"]["turn"]["status"] = "completed"
        self.start["result"]["sandbox"]["networkAccess"] = True
        with self.assertRaises(RuntimeError):
            invoke()


if __name__ == "__main__":
    main()
