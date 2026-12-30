"""Run inside a disposable user/network namespace; never use the live firewall."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time

RULES = Path(__file__).resolve().parents[1] / "scripts/ai-box-discovery.sh"
HERE = "192.0.2.10"
TRUSTED = "192.0.2.2"
UNTRUSTED = "198.51.100.2"
PORT = 39755


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, capture_output=True, **kwargs)


# A fresh user namespace is mandatory even for an administrator.
uid_map = Path("/proc/self/uid_map").read_text().split()
if (os.geteuid() != 0 or len(uid_map) != 3 or uid_map[0] != "0"
        or uid_map[1] == "0" or uid_map[2] != "1"
        or [link["ifname"] for link in json.loads(run("ip", "-j", "link", "show").stdout)] != ["lo"]):
    sys.exit("Run with unshare --user --map-root-user --net --fork; unsafe namespace")

peer = subprocess.Popen(["unshare", "--net", "sleep", "120"])
try:
    peer_ns = Path(f"/proc/{peer.pid}/ns/net")
    for _ in range(100):
        if peer_ns.exists() and os.readlink(peer_ns) != os.readlink("/proc/self/ns/net"):
            break
        time.sleep(0.02)
    else:
        raise RuntimeError("Peer network namespace did not start")

    def box(*args):
        return run("nsenter", f"--net={peer_ns}", "--", *args)

    run("ip", "link", "set", "lo", "up")
    box("ip", "link", "set", "lo", "up")
    for i in range(2):
        run("ip", "link", "add", f"sta{i}", "type", "veth", "peer", "name", f"box{i}")
        run("ip", "link", "set", f"box{i}", "netns", str(peer.pid))
        run("ip", "link", "set", f"sta{i}", "up")
        box("ip", "link", "set", f"box{i}", "up")
    run("ip", "addr", "add", HERE + "/24", "dev", "sta0")
    run("ip", "addr", "add", "198.51.100.10/24", "dev", "sta0")
    run("ip", "addr", "add", "203.0.113.10/24", "dev", "sta1")
    box("ip", "addr", "add", TRUSTED + "/24", "dev", "box0")
    box("ip", "addr", "add", UNTRUSTED + "/24", "dev", "box0")
    box("ip", "addr", "add", "192.0.2.3/32", "dev", "box1")
    mac = json.loads(run("ip", "-j", "link", "show", "sta1").stdout)[0]["address"]
    box("ip", "neigh", "replace", HERE, "lladdr", mac, "nud", "permanent", "dev", "box1")

    run("iptables", "-N", "nixos-fw")
    run("iptables", "-N", "nixos-fw-accept")
    run("iptables", "-A", "nixos-fw-accept", "-j", "ACCEPT")
    run("iptables", "-A", "INPUT", "-j", "nixos-fw")
    run("bash", str(RULES), "start", "sta0", "192.0.2.0/24")
    run("iptables", "-A", "nixos-fw", "-j", "DROP")

    def dropped():
        # Count actual packets reaching the default DROP, not just lack of delivery.
        lines = run("iptables", "-L", "nixos-fw", "-n", "-v", "-x").stdout.splitlines()
        return sum(int(line.split()[0]) for line in lines if " DROP " in line)

    def send(sock, source=TRUSTED, srcport=PORT, deliver=True, other=False):
        before = dropped()
        if other:
            box("ip", "route", "replace", HERE + "/32", "dev", "box1", "src", "192.0.2.3")
        try:
            box(sys.executable, "-c",
                "import socket,sys; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
                "s.bind((sys.argv[1],int(sys.argv[2]))); s.sendto(b'reply',(sys.argv[3],int(sys.argv[4])))",
                source, str(srcport), HERE, str(sock.getsockname()[1]))
            try:
                data, addr = sock.recvfrom(128)
                assert deliver and data == b"reply" and addr == (source, srcport), (data, addr)
            except TimeoutError:
                assert not deliver, f"expected delivery from {source}:{srcport}"
                assert dropped() > before, "negative packet did not reach the firewall"
        finally:
            if other:
                box("ip", "route", "del", HERE + "/32", "dev", "box1")

    def station():
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind((HERE, 0))
        sock.settimeout(0.4)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, b"sta0")
        return sock

    with station() as a, station() as b, station() as unrelated:
        assert a.getsockname()[1] != b.getsockname()[1]
        send(a, deliver=False)
        for s in (a, b):
            # Receive the real broadcast on the synthetic box, then allow its reply.
            listener = subprocess.Popen(["nsenter", f"--net={peer_ns}", "--", sys.executable, "-u", "-c",
                "import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
                "s.bind(('',39755)); s.settimeout(3); print('ready',flush=True); "
                "print(s.recvfrom(128)[1],flush=True)"], stdout=subprocess.PIPE, text=True)
            assert listener.stdout.readline().strip() == "ready"
            s.sendto(b"discover", ("255.255.255.255", PORT))
            out, _ = listener.communicate(timeout=4)
            assert listener.returncode == 0 and str(s.getsockname()) in out, out
            send(s)
        send(a, source=UNTRUSTED, deliver=False)
        send(a, srcport=39756, deliver=False)
        send(a, source="192.0.2.3", deliver=False, other=True)
        send(unrelated, deliver=False)
        time.sleep(11)
        send(a, deliver=False)
        send(b, deliver=False)
        # Reinstall clears old tuples and leaves exactly one output hook.
        run("iptables", "-D", "nixos-fw", "-j", "DROP")
        run("bash", str(RULES), "start", "sta0", "192.0.2.0/24")
        run("iptables", "-A", "nixos-fw", "-j", "DROP")
        send(a, deliver=False)
        a.sendto(b"discover", ("255.255.255.255", PORT))
        send(a)
        run("bash", str(RULES), "stop")
        run("bash", str(RULES), "stop")
        send(a, deliver=False)
        assert subprocess.run(["ipset", "list", "ai_box_discovery_v4"], capture_output=True).returncode != 0
        assert "ai-box-discovery" not in run("iptables-save").stdout
    print("PASS: 2 dynamic ports; broadcast/reply; interface/source/port/tuple/expiry negatives; reload/stop")
finally:
    peer.terminate()
    peer.wait(timeout=5)
