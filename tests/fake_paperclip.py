"""A tiny in-memory stand-in for the Paperclip API, enough for the chat tests.

When a task is created or set back to 'todo' for an agent, the fake 'agent' answers at once with a comment
"Echo: <last message>" and marks the task done, the way a real agent finishes a chat turn.
"""
import itertools
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

COMPANY = {"id": "00000000-0000-0000-0000-000000000c01", "name": "Example Co"}
AGENTS = [
    {"id": "00000000-0000-0000-0000-00000000a001", "name": "IT Manager", "status": "idle"},
    {"id": "00000000-0000-0000-0000-00000000a002", "name": "Researcher", "status": "idle"},
]


class State:
    def __init__(self):
        self.issues, self.comments, self.ids = {}, {}, itertools.count(1)
        self.clock = itertools.count(1)
        self.auto_answer = True

    def stamp(self):
        return "2026-03-10T07:%02d:%02dZ" % divmod(next(self.clock), 60)

    def answer(self, iid, text):
        if not self.auto_answer:
            return
        self.comments[iid].append({"id": "c%d" % next(self.ids), "createdAt": self.stamp(),
                                   "authorAgentId": self.issues[iid]["assigneeAgentId"], "body": "Echo: " + text})
        self.issues[iid]["status"] = "done"


def make_server(key):
    st = State()

    class H(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _out(self, code, obj):
            b = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)

        def _body(self):
            n = int(self.headers.get("Content-Length", "0"))
            return json.loads(self.rfile.read(n) or b"{}")

        def _ok(self):
            if self.path == "/api/health":
                return True
            if self.headers.get("Authorization") != "Bearer " + key:
                self._out(401, {"error": "auth"})
                return False
            return True

        def do_GET(self):
            if not self._ok():
                return
            p = self.path.split("?")[0].rstrip("/").split("/")
            if self.path == "/api/health":
                return self._out(200, {"status": "ok"})
            if p[1:] == ["api", "companies"]:
                return self._out(200, [COMPANY])
            if p[1:3] == ["api", "companies"] and p[4] == "agents":
                return self._out(200, AGENTS)
            if p[1:3] == ["api", "companies"] and p[4] == "issues":
                return self._out(200, list(st.issues.values()))
            if p[1:3] == ["api", "issues"] and len(p) == 4:
                return self._out(200, st.issues[p[3]])
            if p[1:3] == ["api", "issues"] and p[4] == "comments":
                return self._out(200, st.comments[p[3]])
            self._out(404, {})

        def do_POST(self):
            if not self._ok():
                return
            p = self.path.rstrip("/").split("/")
            b = self._body()
            if p[1:3] == ["api", "companies"] and p[4] == "issues":
                iid = "00000000-0000-0000-0000-%012d" % next(st.ids)
                st.issues[iid] = dict(b, id=iid, createdAt=st.stamp())
                st.comments[iid] = []
                st.answer(iid, b.get("description", "").split("\n\n")[-1])
                return self._out(200, st.issues[iid])
            if p[1:3] == ["api", "issues"] and p[4] == "comments":
                st.comments[p[3]].append({"id": "c%d" % next(st.ids), "createdAt": st.stamp(),
                                          "authorAgentId": None, "body": b["body"]})
                return self._out(200, {})
            self._out(404, {})

        def do_PATCH(self):
            if not self._ok():
                return
            p = self.path.rstrip("/").split("/")
            b = self._body()
            iss = st.issues[p[3]]
            iss.update(b)
            if b.get("status") == "todo":
                last = [c for c in st.comments[p[3]] if not c.get("authorAgentId")][-1]["body"]
                st.answer(p[3], last)
            self._out(200, iss)

    srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, st
