"""Manual Doona policy snapshots. Never persist the authenticated API response."""

import argparse
from collections import Counter
import fcntl
import difflib
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import time
import urllib.error
import urllib.request

from honk_dns import TOKEN, with_listener

FILES = ("dns.dae", "routing.dae")
BIND = "    bind: 'tcp+udp://127.0.0.1:53'"
LISTENER = "dns {\n" + BIND + "\n}"
INCLUDE = re.compile(
    r"(?m)^include \{\n    (nix-rules-[a-f0-9]{16})/dns\.dae\n    \1/routing\.dae\n\}\n"
)
MODE = re.compile(r"(?m)^[ \t]*l4proto\(tcp, udp\) -> [\w.-]+ # doona: outbound mode[ \t]*\n")
BLANK_INDENT = re.compile(r"(?m)^[ \t]+$")
AUTO = re.compile(r"(?m)^[ \t]*# \[Auto:NodeDomains\][^\n]*\n[ \t]*(qname|domain)\((full:[\w.-]+(?:, *full:[\w.-]+)*)\) -> ")
RELAY = re.compile(r"(?m)^[ \t]*pname\(yamabiko\)\s*&&\s*l4proto\(udp\)\s*&&\s*dip\(([\da-fA-F.:, ]+)\)\s*&&\s*dport\(")
# Capture just the private arguments. All other policy text remains reviewable.
PRIVATE = {
    "dns": {
        "@tailnetSuffix@": re.compile(r"qname\(suffix: ([\w.-]+\.ts\.net)\) -> tailscale\b"),
    },
    "routing": {
        "@relayIPs@": RELAY,
        "@localIPv6@": re.compile(r"dip\(([\da-fA-F:', ]+)\) && !dport\(53\) -> direct\(must\)"),
        "@sshIPs@": re.compile(r"pname\(ssh\) && dip\(([\da-fA-F.:', ]+)\) -> direct\(must\)"),
        "@hkSuffixes@": re.compile(r"domain\(suffix: gate\.com, (suffix: [\w.-]+(?:, suffix: [\w.-]+)*)\) -> hk\b"),
        "@proxySuffix@": re.compile(r"domain\(suffix: ([\w.-]+)\) -> proxy\b"),
    },
}
PUBLIC_UPSTREAMS = (
    "udp://100.100.100.100:53",
    "https://223.6.6.6:443/dns-query?tls_server_name=dns.alidns.com",
    "https://1.12.12.12:443/dns-query?tls_server_name=doh.pub",
    "https://1.1.1.1:443/dns-query",
    "https://dns.alidns.com:443/dns-query",
    "https://doh.pub:443/dns-query",
)
PUBLIC_DOMAINS = {
    "local", "lan", "home.arpa", "ts.net", "in-addr.arpa", "ip6.arpa",
    "ssrdog.com", "gate.com", "dmit.io", "dns.alidns.com", "doh.pub",
}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sections(text):
    """Locate only top-level blocks, respecting strings, comments and nested DNS."""
    found = {}
    depth = 0
    prev = start = None
    for token in TOKEN.finditer(text):
        if token.lastgroup == "comment":
            continue
        require(token.lastgroup != "invalid", "Bad token")
        if token[0] == "{":
            if not depth:
                start = prev
            depth += 1
        elif token[0] == "}":
            depth -= 1
            require(depth >= 0, "Unbalanced braces")
            if not depth and start and start[0] in ("dns", "routing"):
                require(start[0] not in found, "Duplicate section")
                found[start[0]] = (start.start(), token.end())
        prev = token
    require(not depth, "Unbalanced configuration")
    return found


def parts(text):
    spans = sections(text)
    require(set(spans) == {"dns", "routing"}, "Expected inline DNS and routing")
    return [text[slice(*spans[k])] + "\n" for k in ("dns", "routing")]


def merge(text, blocks):
    spans = sections(text)
    parts(text)
    for (a, b), block in sorted(zip([spans["dns"], spans["routing"]], blocks, strict=True), reverse=True):
        text = text[:a] + block.rstrip("\n") + text[b:]
    return text


def inline(text, sources):
    """Undo only the old, hash-verified Nix include. Keep private includes."""
    match = INCLUDE.match(text)
    if not match:
        parts(text)
        return text
    blocks = [sources[match[1] + "/" + name] for name in FILES]
    digest = hashlib.sha256("\0".join(blocks).encode()).hexdigest()
    require(match[1] == "nix-rules-" + digest[:16], "Managed files changed")
    rest = text[match.end():]
    require(set(sections(rest)) == {"dns"} and rest.count(LISTENER) == 1, "Unexpected layout")
    dns, routing = blocks
    result = rest.replace(LISTENER, with_listener(dns).rstrip("\n") + "\n" + routing.rstrip("\n"))
    require(parts(result) == [with_listener(dns), routing], "Incomplete migration")
    return result


def safe(blocks):
    for name, block in zip(("dns", "routing"), blocks, strict=True):
        require(sections(block) == {name: (0, len(block)-1)} and block.endswith("\n"),
                "Expected a single rule section")
        require(block.count("@nodeDomains@") == 1 and "# doona:" not in block,
                "Missing node placeholder or temporary mode present")
        stripped = block
        if name == "dns":
            for uri in PUBLIC_UPSTREAMS:
                for quote in ("'", '"'):
                    stripped = stripped.replace(quote + uri + quote, "")
        stripped = stripped.replace("&&", "").replace("@nodeDomains@", "")
        for marker in PRIVATE[name]:
            require(block.count(marker) <= 1, "Repeated private placeholder")
            stripped = stripped.replace(marker, "")
        # Cover bare names, full/suffix matchers and accidental copies in comments.
        domains = re.findall(r"(?i)(?:[\w-]+\.)+[a-z][\w-]*", stripped)
        suffixes = re.findall(r"(?i)\bsuffix\s*:\s*([^,\s)]+)", stripped)
        require(set(domains + suffixes) <= PUBLIC_DOMAINS, "Unrecognized domain")
        # Reject unrecognized address rules, including changed formatting and
        # values copied into comments. Only these shared policy ranges are public.
        for address in ("100.64.0.0/10", "fd7a:115c:a1e0::/48", "224.0.0.0/3",
                        "ff00::/8", "fe80::/10", "fc00::/7", "1.1.1.1"):
            stripped = re.sub(r"(?<![\w.:])" + re.escape(address) + r"(?![\w.:/])", "", stripped)
        require(not re.search(r"(?i)\.ts\.net\b|(?:\d+\.){3}\d+|::|(?:[a-f0-9]{1,4}:){3}", stripped),
                "Unexpected address or private tailnet name")
        require(not re.search(r"(?i)://|@|[?&]|\b(?:token|secret|password|uuid|subscription|node|include|group|bind)\s*[:={]|[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}|[a-f0-9]{32,}", stripped),
                "Unrecognized URL, sensitive data or non-policy setting")


def snapshot(text):
    dns, route = parts(text)
    require(with_listener(text) == text and dns.count(BIND + "\n") == 1, "Check DNS listener")
    dns = dns.replace(BIND + "\n", "")
    route, modes = MODE.subn("", route)
    require(modes <= 1, "Multiple overrides")
    blocks = []
    values = []
    private = {}
    for name, block, kind in [("dns", dns, "qname"), ("routing", route, "domain")]:
        require("@" not in block, "Unexpected placeholder in live policy")
        matches = list(AUTO.finditer(block))
        require(len(matches) == 1 and matches[0][1] == kind and block.count("[Auto:NodeDomains]") == 1,
                "Expected one marked node exception per section")
        m = matches[0]
        values.append(m[2])
        block = block[:m.start(2)] + "@nodeDomains@" + block[m.end(2):]
        for marker, pattern in PRIVATE[name].items():
            matches = list(pattern.finditer(block))
            require(len(matches) <= 1, "Ambiguous private rule")
            if matches:
                match, = matches
                private[marker] = match[1]
                block = block[:match.start(1)] + marker + block[match.end(1):]
        blocks.append(BLANK_INDENT.sub("", block))
    require(blocks[1].count("pname(yamabiko)") == int("@relayIPs@" in private), "Unexpected relay rule")
    safe(blocks)
    for value in private.values():
        for item in value.split(","):
            literal = item.strip().removeprefix("suffix: ").strip("'")
            require(literal and all(literal.lower() not in b.lower() for b in blocks),
                    "Private value repeated in policy")
    for value in values:
        for domain in re.findall(r"full:([\w.-]+)", value):
            require(all(domain.lower() not in b.lower() for b in blocks), "Private node repeated in policy")
    return blocks, values, private, modes


def render(text, blocks):
    safe(blocks)
    _, values, private, _ = snapshot(text)
    rendered = []
    for name, block, value in zip(("dns", "routing"), blocks, values, strict=True):
        block = block.replace("@nodeDomains@", value)
        for marker in PRIVATE[name]:
            require((marker in private) == (marker in block), "Private exceptions differ")
            if marker in private:
                block = block.replace(marker, private[marker])
        rendered.append(block)
    rendered[0] = with_listener(rendered[0])
    result = merge(text, rendered)
    require(snapshot(result)[0] == blocks, "Snapshot does not round-trip")
    return result


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def api(path, method="GET", body=None, headers=None):
    token = (Path.home() / ".config/honk/doona-token").read_text().strip()
    request = urllib.request.Request(
        "http://127.0.0.1:9090/api/v1/" + path, method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json", **(headers or {})})
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    with client.open(request, timeout=20) as response:
        return json.load(response)


def live():
    sources = api("config")["sources"]
    main, = [s for s in sources if s["path"] == "config.dae"]
    require(main["writable"] and hashlib.sha256(main["content"].encode()).hexdigest() == main["content_sha256"],
            "Main config redacted or read-only")
    return main, inline(main["content"], {s["path"]: s["content"] for s in sources})


def validate(text):
    r = api("config/validate", "POST", {"mode": "full", "sources": [
        {"id": "main", "path": "config.dae", "content": text}]})
    require(r["valid"] and not any(x["code"] == "restart-required" for x in r["diagnostics"]),
            "Honk rejected candidate or requires restart")


def apply(main, text):
    validate(text)
    if main["content"] == text:
        print("Already current")
        return
    r = api("config/sources/" + main["id"], "PUT", {"content": text},
            {"If-Match": '"' + main["content_sha256"] + '"'})
    for _ in range(60):
        op = api("operations/" + r["operation_id"])
        if op["status"] == "succeeded":
            require(live()[0]["content"] == text, "Reloaded content differs")
            print("Saved and reloaded")
            return
        require(op["status"] not in ("failed", "cancelled"), "Reload failed")
        time.sleep(0.5)
    raise ValueError("Reload pending; inspect Doona before retrying")


def exceptions(route, *, ordered):
    """Compare complete routing rules, ignoring only comments and spacing."""
    words = []
    for token in TOKEN.finditer(route):
        if token.lastgroup == "comment":
            continue
        if token[0].startswith(("'", '"', "`")):
            words.append(token[0])
        else:
            words.extend(re.findall(r"->|&&|[(),:]|(?:(?!->|&&)[^(),:\s])+", token[0]))
    must = Counter()
    start = 2  # routing {
    ordinary = False
    for i, word in enumerate(words):
        if word != "->":
            continue
        if words[i+1:i+5] == ["direct", "(", "must", ")"]:
            require(not ordered or not ordinary, "Place direct(must) exceptions before ordinary rules")
            must[tuple(words[start:i])] += 1
            start = i + 5
        else:
            ordinary = True
            start = i + 2
    return must


def protect_exceptions(current, saved):
    original = exceptions(current, ordered=False)
    proposed = exceptions(saved, ordered=True)
    require(not original - proposed, "Restore would remove a direct(must) exception")


def export(paths, blocks):
    with tempfile.TemporaryDirectory(dir=paths[0].parent) as tmp:
        for p, b in zip(paths, blocks, strict=True):
            (Path(tmp)/p.name).write_text(b)
        backups = {}
        for p in paths:
            if p.exists():
                require(p.is_file() and not p.is_symlink(), "Expected a regular snapshot")
                backups[p] = Path(tmp) / (p.name + ".bak")
                os.link(p, backups[p])
        published = []
        try:
            for p in paths:
                os.replace(Path(tmp)/p.name, p)
                published.append(p)
        except BaseException:
            for p in reversed(published):
                if p in backups:
                    os.replace(backups[p], p)
                else:
                    p.unlink(missing_ok=True)
            raise


def run(command, directory):
    if command == "migrate":
        return run_locked(command, directory)
    fd = os.open(directory, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return run_locked(command, directory)
    finally:
        os.close(fd)


def run_locked(command, directory):
    main, text = live()
    current, _, _, modes = snapshot(text)
    if command == "migrate":
        apply(main, text)
        return 0
    paths = [directory / name for name in FILES]
    require(not directory.is_symlink() and not any(p.is_symlink() for p in paths), "Unexpected symlink")
    if command == "export":
        validate(text)
        exceptions(current[1], ordered=True)
        original = [BLANK_INDENT.sub("", b) for b in parts(text)]
        original[1] = MODE.sub("", original[1])
        require(parts(render(text, current)) == original, "Export changed live rule content")
        export(paths, current)
        print("Exported DNS and routing snapshots")
        return 0
    saved = [p.read_text() for p in paths]
    safe(saved)
    if command == "diff":
        for name, a, b in zip(FILES, saved, current, strict=True):
            sys.stdout.writelines(difflib.unified_diff(a.splitlines(True), b.splitlines(True),
                                                      "repo/"+name, "live/"+name))
        return int(current != saved)
    protect_exceptions(current[1], saved[1])
    candidate = render(text, saved)
    if command == "restore":
        require(main["content"] == text and not modes, "Migrate first and switch to rule mode")
        apply(main, candidate)
    else:
        validate(text)
        validate(candidate)
        print("Live and snapshot valid" + (" (temporary mode excluded)" if modes else ""))
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["diff", "export", "check", "restore", "migrate"])
    parser.add_argument("--dir", type=Path, default=Path.home() / "codes/nixos-desktop/config/honk")
    args = parser.parse_args()
    try:
        sys.exit(run(args.command, args.dir))
    except urllib.error.HTTPError as exc:
        print(f"Honk API HTTP {exc.code}; check permissions or refresh stale config", file=sys.stderr)
        sys.exit(2)
    except (ValueError, OSError, KeyError, TypeError, StopIteration) as exc:
        print(str(exc) if type(exc) is ValueError else type(exc).__name__, file=sys.stderr)
        sys.exit(2)
