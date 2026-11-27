"""Chat relay and Telegram bridge against a fake Paperclip. No network, no real tokens."""
import importlib.util
import json
import os
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

from tests.fake_paperclip import make_server

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
KEY = "test-board-key"


def load(name, filename, env):
    os.environ.update(env)
    spec = importlib.util.spec_from_file_location(name, os.path.join(ROOT, "chat", filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class ChatTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.srv, cls.state = make_server(KEY)
        cls.url = "http://127.0.0.1:%d" % cls.srv.server_address[1]
        cls.tmp = tempfile.TemporaryDirectory()
        env = {"PAPERCLIP_URL": cls.url, "PAPERCLIP_BOARD_KEY": KEY, "PAPERCLIP_COMPANY": "Example Co",
               "CHAT_TOKEN": "chat-secret", "CHAT_AGENTS": "IT Manager", "BRIDGE_POLL_SECONDS": "0.05",
               "BRIDGE_STATE": os.path.join(cls.tmp.name, "state.json")}
        cls.relay = load("chat_relay", "chat-relay.py", env)
        cls.bridge = load("telegram_bridge", "telegram-bridge.py", env)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.tmp.cleanup()

    # --- web relay -----------------------------------------------------------------------------------
    def test_relay_new_thread_and_reply_reach_the_agent(self):
        tid = self.relay.start_thread("IT Manager", "Is the NAS healthy?")
        view = self.relay.thread_view(tid)
        self.assertEqual(view["messages"][0]["body"], "Is the NAS healthy?")
        self.assertEqual(view["messages"][-1]["body"], "Echo: Is the NAS healthy?")
        self.assertTrue(view["messages"][-1]["agent"])
        self.relay.reply(tid, "And the backups?")
        view = self.relay.thread_view(tid)
        self.assertEqual(view["messages"][-1]["body"], "Echo: And the backups?")
        self.assertEqual(view["agent"], "IT Manager")

    def test_relay_refuses_unknown_agent_and_non_chat_tasks(self):
        with self.assertRaises(ValueError):
            self.relay.start_thread("Researcher", "hi")          # not in CHAT_AGENTS
        c, ag = self.relay.company_and_agents()
        iid = self.relay.api("POST", "/api/companies/%s/issues" % c["id"],
                             {"title": "Daily health check", "description": "x", "assigneeAgentId": ag["IT Manager"]["id"]})["id"]
        with self.assertRaises(PermissionError):
            self.relay.thread_view(iid)

    def test_relay_http_needs_the_chat_token(self):
        from http.server import ThreadingHTTPServer
        srv = ThreadingHTTPServer(("127.0.0.1", 0), self.relay.Handler)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        base = "http://127.0.0.1:%d" % srv.server_address[1]
        try:
            with self.assertRaises(urllib.error.HTTPError) as e:
                urllib.request.urlopen(base + "/api/agents", timeout=5)
            self.assertEqual(e.exception.code, 401)
            req = urllib.request.Request(base + "/api/agents", headers={"X-Chat-Token": "chat-secret"})
            self.assertEqual(json.load(urllib.request.urlopen(req, timeout=5)), {"agents": ["IT Manager"]})
            page = urllib.request.urlopen(base + "/", timeout=5).read().decode()
            self.assertIn("Talk to the team", page)                  # the page itself needs no token
        finally:
            srv.shutdown()

    # --- telegram bridge (chat only) -------------------------------------------------------------------
    def test_bridge_ask_starts_then_continues_a_conversation(self):
        st = {"offset": 0, "thread": "", "at": 0}
        self.assertEqual(self.bridge.ask("Any failed tasks?", st), "Echo: Any failed tasks?")
        first = st["thread"]
        self.assertEqual(self.bridge.ask("Which one?", st), "Echo: Which one?")
        self.assertEqual(st["thread"], first)                      # within 30 minutes: same thread

    def test_bridge_commands_do_not_reach_the_agent(self):
        st = {"offset": 0, "thread": "x", "at": 0}
        before = len(self.state.issues)
        self.assertIn("New conversation", self.bridge.handle_text("/new", st))
        self.assertEqual(st["thread"], "")
        self.assertIn("read-only", self.bridge.handle_text("/status", st))
        self.assertEqual(len(self.state.issues), before)

    def test_bridge_has_no_action_executor(self):
        src = open(os.path.join(ROOT, "chat", "telegram-bridge.py"), encoding="utf-8").read()
        for word in ("subprocess", "os.system", "import hands", "callback_query"):
            self.assertNotIn(word, src)


if __name__ == "__main__":
    unittest.main()
