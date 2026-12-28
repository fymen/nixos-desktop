"""Drive the laptop's real decision loop with a fake clock and Tailscale CLI."""
from subprocess import CompletedProcess
from unittest import TestCase
from unittest.mock import call, patch

from scripts import tailscale_exit_failover as exit_node


DESKTOP = "192.0.2.10"
NODE_ID = "test-desktop"


class FailoverTests(TestCase):
    def setUp(self):
        self.router = exit_node.Failover(DESKTOP, NODE_ID)
        self.prefs = {"ExitNodeID": NODE_ID, "ExitNodeAllowLANAccess": True}
        peer = {"ID": NODE_ID, "TailscaleIPs": [DESKTOP], "ExitNodeOption": True}
        status = {"BackendState": "Running", "Peer": {"desktop": peer}}
        self.enterContext(patch.object(exit_node, "read_json",
                                      side_effect=lambda cmd, *_: status if cmd == "status" else self.prefs))
        self.clock = self.enterContext(patch.object(exit_node.time, "monotonic"))
        self.cli = self.enterContext(patch.object(exit_node, "tailscale"))
        self.cli.return_value = CompletedProcess([], 1, f'ping "{DESKTOP}" timed out')

    def tick(self, *times):
        for now in times:
            self.clock.return_value = now
            self.router.check()

    def changes(self):
        return [c for c in self.cli.call_args_list if c.args[0] == "set"]

    def test_only_restore_our_own_fallback_and_lan_preference(self):
        self.tick(0, 59)
        self.assertEqual(self.changes(), [])
        # A successful set follows the last failed ping.
        self.cli.side_effect = [self.cli.return_value, CompletedProcess([], 0)]
        self.tick(60)
        direct = call("set", "--exit-node=", "--exit-node-allow-lan-access=false")
        self.assertEqual(self.changes(), [direct])
        self.prefs = {"ExitNodeID": ""}
        self.cli.side_effect = None
        self.cli.return_value = CompletedProcess([], 0)
        self.tick(65, 94)
        self.assertEqual(self.changes(), [direct])
        self.tick(95)
        self.assertEqual(self.changes(), [
            direct, call("set", "--exit-node=" + DESKTOP, "--exit-node-allow-lan-access=true")
        ])

    def test_unknown_ping_result_interrupts_outage(self):
        self.tick(0)
        self.cli.return_value = CompletedProcess([], 1, "local daemon unavailable")
        self.tick(60)
        self.cli.return_value = CompletedProcess([], 1, f'ping "{DESKTOP}" timed out')
        self.tick(65)
        self.assertEqual(self.changes(), [])

    def test_leave_manual_choices_alone(self):
        for selected in ("", "another-node"):
            self.prefs = {"ExitNodeID": selected}
            self.tick(0, 90)
        self.cli.assert_not_called()
