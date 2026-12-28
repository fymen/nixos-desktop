"""Offline checks for Symphony's pre-run authorization hook."""

import runpy
from pathlib import Path
from unittest import TestCase, main

gate = Path(__file__).resolve().parents[1] / "scripts/symphony_ready.py"
module = runpy.run_path(str(gate))
authorized, review = module["authorized"], module["review"]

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


if __name__ == "__main__":
    main()
