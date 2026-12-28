"""Check the owner of the current ready transition before Symphony starts Codex."""

import json
import os
import re
from http.client import HTTPSConnection
from pathlib import Path

REPO = "/repos/fymen/nixos-desktop"
OWNER_ID = 15723862


def get(path):
    # Fixed origin, no redirects. Never expose the token or API payload in hook logs.
    conn = HTTPSConnection("api.github.com", timeout=12)
    try:
        conn.request("GET", REPO + path, headers={
            "User-Agent": "nixos-desktop-symphony",
            "Authorization": "Bearer " + os.environ["GITHUB_TOKEN"],
            "Cache-Control": "no-cache",
        })
        response = conn.getresponse()
        if response.status != 200:
            raise RuntimeError("GitHub request failed")
        return json.load(response)
    finally:
        conn.close()


def authorized(number, request=get):
    path = f"/issues/{number}"
    issue = request(path)
    if (issue["number"] != number or "pull_request" in issue or issue["state"] != "open"
            or issue["repository_url"] != "https://api.github.com" + REPO
            or not any(label["name"] == "ready" for label in issue["labels"])):
        return False

    latest = None
    page = 1
    while True:
        events = request(f"{path}/events?per_page=100&page={page}")
        if not isinstance(events, list):
            return False
        for event in events:
            if event["event"] not in ("labeled", "unlabeled") or event["label"]["name"] != "ready":
                continue
            # Do not reuse an old approval after removal or a later re-label.
            if latest and (event["created_at"], event["id"]) <= (latest["created_at"], latest["id"]):
                return False
            latest = event
        if len(events) < 100:
            break
        page += 1

    if not latest or latest["event"] != "labeled" or latest["performed_via_github_app"] is not None:
        return False
    actor = latest["actor"] or {}
    if (actor.get("id"), actor.get("login"), actor.get("type")) != (OWNER_ID, "fymen", "User"):
        return False
    # Reject a concurrent change while reading history, including a revoked label.
    return request(path) == issue


if __name__ == "__main__":
    try:
        match = re.fullmatch(r"GH-([1-9][0-9]*)", Path.cwd().name)
        allowed = match and authorized(int(match[1]))
    except Exception:
        raise SystemExit("Cannot verify ready event; refusing to start Codex") from None
    if not allowed:
        raise SystemExit("No current owner ready event; refusing to start Codex")
