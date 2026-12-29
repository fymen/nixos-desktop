"""Exercise the installed snapshot format with synthetic private values."""

from pathlib import Path
import sys
import unittest

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "scripts"))
import honk_rules as rules


def config(label):
    return f"""dns {{
    {rules.BIND.strip()}
    upstream {{
        tailscale: 'udp://100.100.100.100:53' -> direct
        ali: 'https://223.6.6.6:443/dns-query?tls_server_name=dns.alidns.com' -> direct
        tencent: 'https://1.12.12.12:443/dns-query?tls_server_name=doh.pub' -> direct
    }}
    routing {{
        request {{
            qname(suffix: {label}.ts.net) -> tailscale
            # [Auto:NodeDomains]
            qname(full:{label}.example) -> ali
        }}
    }}
}}
routing {{
  pname(yamabiko) && l4proto(udp) && dip(192.0.2.1) && dport(15300-15303) -> direct(must)
  dip('2001:db8::1', '2001:db8::2') && !dport(53) -> direct(must)
  pname(ssh) && dip(192.0.2.1, '2001:db8::3') -> direct(must)
  # [Auto:NodeDomains]
  domain(full:{label}.example) -> direct(must)
  domain(suffix: gate.com, suffix: {label}.one, suffix: {label}.two) -> hk
  domain(suffix: {label}.three) -> proxy
  fallback: racknerd
}}
"""


class Snapshots(unittest.TestCase):
    def test_round_trip_uses_local_values(self):
        text = config("private")
        blocks = rules.snapshot(text)[0]
        for secret in ("private", "192.0.2.1", "2001:db8"):
            self.assertNotIn(secret, "".join(blocks))
        self.assertEqual(rules.render(text, blocks), text)
        other = config("another").replace("192.0.2.1", "192.0.2.9").replace("db8", "db9")
        self.assertEqual(rules.render(other, blocks), other)
        self.assertEqual(rules.snapshot(other)[0], blocks)

    def test_refuse_leaks(self):
        for extra in ("# private.ts.net", "# private.three", "# 192.0.2.1",
                      "# 2001:db8::1", "dip(203.0.113.45) -> direct",
                      "domain(suffix:other.example) -> proxy",
                      "domain(full: hidden.example) -> proxy",
                      "domain(hidden.example) -> proxy", "# hidden.example"):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                rules.snapshot(config("private").replace("fallback:", extra + "\n  fallback:"))

    def test_only_approved_upstreams(self):
        for old, new in [("100.100.100.100:53", "192.0.2.4:53"),
                         ("100.100.100.100:53", "100.100.100.100:53?key=x"),
                         ("dns.alidns.com", "dns.alidns.com&key=x"),
                         ("doh.pub", "private.example")]:
            with self.subTest(new=new), self.assertRaises(ValueError):
                rules.snapshot(config("private").replace(old, new))

    def test_missing_and_duplicate_placeholders(self):
        text = config("private")
        dns, route = rules.snapshot(text)[0]
        for replacement in ("", "@sshIPs@, @sshIPs@", "@localIPv6@"):
            with self.subTest(replacement=replacement), self.assertRaises(ValueError):
                rules.render(text, [dns, route.replace("@sshIPs@", replacement)])

    def test_temporary_mode_and_group_stay_outside_snapshot(self):
        mode = "  l4proto(tcp, udp) -> proxy # doona: outbound mode\n"
        group = "group {\n  ai {\n    filter: name('private-node')\n  }\n}\n"
        text = config("private") + group
        live = text.replace("  fallback:", mode + "  fallback:")
        blocks, _, _, modes = rules.snapshot(live)
        self.assertEqual(modes, 1)
        self.assertNotIn("group", "".join(blocks))
        self.assertEqual(rules.render(live, blocks), text)

    def test_blank_line_indentation(self):
        text = config("private").replace("    upstream {", "\n    upstream {")
        live = text.replace("\n\n", "\n        \n")
        blocks = rules.snapshot(live)[0]
        self.assertEqual(rules.render(live, blocks), text)


if __name__ == "__main__":
    unittest.main()
