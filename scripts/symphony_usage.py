"""Observe Codex App Server v2 outside the sandbox. Never persist RPC bodies."""

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

TOKEN_FIELDS = ("inputTokens", "cachedInputTokens", "cacheWriteInputTokens",
                "outputTokens", "reasoningOutputTokens", "totalTokens")


class Usage:
    def __init__(self, role, issue, directory):
        self.directory = directory
        self.data = dict(role=role, issue=issue, status="started", tokens=None)
        if role == "reviewer":
            self.data["head"] = os.environ.get("REVIEW_HEAD")

    def observe(self, message):
        result = message.get("result")
        if isinstance(result, dict) and "thread" in result and "model" in result:
            self.data.update(thread=result["thread"]["id"], model=result["model"],
                             effort=result.get("reasoningEffort"))
            return
        method, params = message.get("method"), message.get("params")
        if not isinstance(params, dict) or "thread" not in self.data or params.get("threadId") != self.data["thread"]:
            return
        if method == "thread/tokenUsage/updated":
            # Each total already includes earlier requests and cache hits.
            total = params["tokenUsage"]["total"]
            self.data["tokens"] = {k: total.get(k) for k in TOKEN_FIELDS}
        elif method == "model/rerouted":
            self.data.setdefault("initialModel", self.data["model"])
            self.data["model"] = params["toModel"]
        elif method == "turn/completed":
            self.data["status"] = params["turn"]["status"]
        else:
            return
        self.save()

    def save(self):
        thread = self.data["thread"]
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,96}", thread):
            raise ValueError("invalid thread ID")
        self.directory.mkdir(mode=0o700, exist_ok=True)
        self.data["updated"] = datetime.now(timezone.utc).isoformat()
        with tempfile.NamedTemporaryFile(mode="w", dir=self.directory, delete=False) as f:
            json.dump(self.data, f)
            f.write("\n")
        os.replace(f.name, self.directory / (thread + ".json"))


def review(proc, usage, prompt, schema):
    # A single ephemeral turn gives the reviewer the same effective model and
    # usage telemetry as development. No dynamic tools or approval requests.
    def send(method, params, number=None):
        msg = dict(method=method, params=params)
        if number is not None:
            msg["id"] = number
        print(json.dumps(msg), file=proc.stdin, flush=True)

    send("initialize", {"clientInfo": {"name": "symphony_review", "version": "1"},
                        "capabilities": {"experimentalApi": True}}, 1)
    answer = None
    for line in proc.stdout:
        msg = json.loads(line)
        usage.observe(msg)
        if "error" in msg or ("method" in msg and "id" in msg):
            break
        if msg.get("id") == 1:
            send("initialized", {})
            send("thread/start", dict(cwd="/review", ephemeral=True, sandbox="read-only",
                approvalPolicy={"granular": dict(sandbox_approval=False, rules=False,
                    mcp_elicitations=False, request_permissions=False, skill_approval=False)}), 2)
        elif msg.get("id") == 2:
            result = msg["result"]
            policy = result["sandbox"]
            if policy["type"] != "readOnly" or policy.get("networkAccess"):
                break
            send("turn/start", dict(threadId=usage.data["thread"], outputSchema=schema,
                 input=[dict(type="text", text=prompt)]), 3)
        elif "thread" in usage.data and (msg.get("params") or {}).get("threadId") == usage.data["thread"]:
            if msg.get("method") == "item/completed":
                item = msg["params"]["item"]
                if item["type"] == "agentMessage":
                    answer = item["text"]
            elif msg.get("method") == "turn/completed":
                if usage.data["status"] == "completed" and answer:
                    return answer
                break
    raise RuntimeError("incomplete independent review")


def main():
    role, schema, *command = sys.argv[1:]
    issue = Path.cwd().name
    if not re.fullmatch(r"GH-[1-9][0-9]*", issue) or role not in ("developer", "reviewer"):
        raise SystemExit("Invalid Symphony invocation")
    usage = Usage(role, issue, Path.home() / "usage")
    is_review = role == "reviewer"
    with subprocess.Popen(command, stdin=subprocess.PIPE if is_review else None,
                          stdout=subprocess.PIPE, text=is_review) as proc:
        if is_review:
            answer = review(proc, usage, sys.stdin.read(), json.loads(Path(schema).read_text()))
            print(answer)
        else:
            # Preserve the exact stdout protocol and leave stdin connected directly.
            for line in proc.stdout:
                try:
                    usage.observe(json.loads(line))
                except (ValueError, KeyError, TypeError, AttributeError, OSError):
                    print("Symphony usage record unavailable", file=sys.stderr)
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
