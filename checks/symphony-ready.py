"""Offline checks for Symphony's pre-run authorization hook."""

import runpy
from pathlib import Path
from unittest import TestCase, main

gate = Path(__file__).resolve().parents[1] / "scripts/symphony_ready.py"
authorized = runpy.run_path(str(gate))["authorized"]

ISSUE = dict(number=5, state="open", labels=[{"name": "ready"}],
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


if __name__ == "__main__":
    main()
