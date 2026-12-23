import importlib.util
import json
import os
import socket
import subprocess
import sys
import tempfile
import unittest
from importlib.machinery import SourceFileLoader

PATH = os.path.join(os.path.dirname(__file__), "..", "bin", "port-peeker")
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_loader("collector", SourceFileLoader("collector", PATH))
c = importlib.util.module_from_spec(spec)
spec.loader.exec_module(c)


class Parsing(unittest.TestCase):
    def test_ss(self):
        rows = c.parse_ss('tcp LISTEN 0 512 [::1]:5173 [::]:* users:(("node (x)",pid=12,fd=3),("node",pid=9,fd=3)) uid:1000 ino:1 cgroup:/user.slice/a.scope <->\n'
                          'tcp LISTEN 0 128 *:22 *:* ino:2 cgroup:/system.slice/sshd.service v6only:1 <->\nnonsense\n')
        self.assertEqual([(r["port"], r["scope"], r["pids"], r["uid"]) for r in rows], [(5173, "local", [9, 12], 1000), (22, "any", [], 0)])
        self.assertEqual(c.unit_of(rows[1]["cgroup"]), "sshd")

    def test_scope(self):
        for address, scope in {"127.0.0.53%lo": "local", "[::ffff:127.0.0.1]": "local", "0.0.0.0": "any", "[::]": "any",
                               "100.64.0.1%tailscale0": "tailnet", "100.1.1.1": "lan", "224.0.0.251": "multicast", "[fe80::1]%eth0": "lan"}.items():
            self.assertEqual(c.scope_of(address), scope, address)

    def test_tool(self):
        for argv, tool in {
            ("node", "/r/node_modules/.pnpm/vite@5/node_modules/vite/bin/vite.js", "--port", "1"): "vite",
            ("node", "/r/node_modules/.bin/sst", "dev"): "sst",
            ("node", "--import", "tsx", "/r/api/src/index.ts"): "api",
            ("python3", "-m", "http.server", "80"): "http.server",
            ("/usr/bin/python3.14", "manage.py"): "manage",
            ("next-server (v15)",): "next-server",
            ("node", "-e", "secret()"): "node",
        }.items():
            self.assertEqual(c.tool_of(list(argv), "node"), tool, argv)


class Remote(unittest.TestCase):
    def test_refuses_anything_but_hosts_and_ports(self):
        for args in [("-oProxyCommand=x", "", "80", "8080"), ("a b", "", "80", "8080"), ("a", "$(id)", "80", "8080"),
                     ("a", "", "0", "8080"), ("a", "", "80", "80"), ("a", "", "80", "x")]:
            self.assertEqual(c.connect(*args), {"error": "invalid"}, args)
        self.assertEqual(c.disconnect("*"), {"error": "invalid"})
        self.assertEqual(c.scan_remote("x", "-oProxyCommand=x")["error"], "invalid")

    def test_bounds_what_a_machine_sends(self):
        self.assertEqual(c.tidy({"a": "x\x1b" * 1000, "b": [1] * 9999})["a"][:2], "x ")
        self.assertEqual(len(c.tidy([1] * 9999)), c.MAX_LISTENERS)

    def test_this_machine_is_not_remote(self):
        self.assertTrue(c.is_here("other@localhost") and c.is_here(os.uname().nodename))
        self.assertFalse(c.is_here("me@studio"))


class Projects(unittest.TestCase):
    def test_monorepo_and_worktree(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = os.path.realpath(tmp)
            repo, tree = f"{tmp}/repo", f"{tmp}/feature"
            os.makedirs(f"{repo}/.git/worktrees/feature")
            os.makedirs(f"{repo}/apps/auth/src")
            os.makedirs(f"{tree}/apps/auth")
            open(f"{repo}/apps/auth/package.json", "w").close()
            with open(f"{tree}/.git", "w") as f:
                f.write(f"gitdir: {repo}/.git/worktrees/feature\n")
            self.assertEqual(c.project_of(f"{repo}/apps/auth/src"), (repo, "apps/auth/src", ""))
            self.assertEqual(c.package_dir(repo, "apps/auth/src"), "apps/auth")
            self.assertEqual(c.project_of(f"{tree}/apps/auth"), (repo, "apps/auth", "feature"))
            self.assertIsNone(c.project_of(tmp))
        self.assertIsNone(c.project_of(c.HOME))


class Live(unittest.TestCase):
    def test_finds_and_stops_a_server(self):
        child = subprocess.Popen([sys.executable, "-c", "import socket,time;s=socket.create_server(('127.0.0.1',0));print(s.getsockname()[1],flush=True);time.sleep(60)"],
                                 stdout=subprocess.PIPE, text=True)
        try:
            port = int(child.stdout.readline())
            row = next(r for r in c.scan()["listeners"] if r["port"] == port)
            self.assertEqual((row["pid"], row["scope"], row["mine"]), (child.pid, "local", True))
            self.assertEqual(c.stop_process(f"{child.pid}:1", False), "gone")
            self.assertIsNone(child.poll())
            self.assertEqual(c.stop_process(f"{child.pid}:{row['start']}", False), "sent")
            self.assertEqual(child.wait(5), -15)
        finally:
            child.kill()
            child.stdout.close()
            child.wait()

    def test_never_connects(self):
        """The decoy: listed by name and port, and never spoken to."""
        self.assertNotRegex(c.read(PATH, 1 << 20), r"(?m)^\s*(import|from) (socket|http|urllib|ssl|asyncio)")
        with socket.create_server(("127.0.0.1", 0)) as decoy:
            decoy.settimeout(0.5)
            for _ in range(3):
                out = subprocess.run([PATH, "scan"], capture_output=True, text=True, check=True).stdout
                self.assertIn(decoy.getsockname()[1], [r["port"] for r in json.loads(out)["listeners"]])
            with self.assertRaises(TimeoutError):
                decoy.accept()

    def test_refuses_nonsense(self):
        self.assertEqual(c.stop(["1:1", "0:0", "x", "container:$(id)"], False),
                         {"1:1": "invalid", "0:0": "invalid", "x": "invalid", "container:$(id)": "denied"})


if __name__ == "__main__":
    unittest.main()
