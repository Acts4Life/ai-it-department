"""Web chat with your AI team. Serves a small chat page and talks to Paperclip through the board API.
Runs OUTSIDE the Paperclip container. Python standard library only.

A message becomes a Paperclip task titled "Chat: ..." assigned to the chosen agent; follow-ups are comments on the
same task. Agents get no new access: they answer the task like any other.

Settings (environment variables):
  PAPERCLIP_URL        default http://127.0.0.1:3100
  PAPERCLIP_BOARD_KEY  required; never logged or sent to the page
  PAPERCLIP_COMPANY    company name to use (default: the first company)
  CHAT_TOKEN           required; every request needs it in the X-Chat-Token header (the page asks for it once)
  CHAT_AGENTS          comma-separated agent names people may talk to (default: IT Manager)
  CHAT_BIND, CHAT_PORT default 127.0.0.1 and 3199 (bind to a LAN address only if you also firewall it)
"""
import hmac
import json
import os
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
PAPERCLIP = os.environ.get("PAPERCLIP_URL", "http://127.0.0.1:3100").rstrip("/")
KEY = os.environ.get("PAPERCLIP_BOARD_KEY", "").strip()
TOKEN = os.environ.get("CHAT_TOKEN", "").strip()
COMPANY = os.environ.get("PAPERCLIP_COMPANY", "")
AGENTS = [a.strip() for a in os.environ.get("CHAT_AGENTS", "IT Manager").split(",") if a.strip()]
PORT = int(os.environ.get("CHAT_PORT", "3199"))
BIND = os.environ.get("CHAT_BIND", "127.0.0.1")
PREFIX = "Chat: "
INTRO = "Chat message from the owner. Answer conversationally and briefly in one comment. No report format needed.\n\n"

_lock = threading.Lock()
_cache = {"company": None, "agents": {}, "t": 0}


def api(method, path, body=None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(PAPERCLIP + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        raw = r.read()
    return json.loads(raw) if raw else None


def as_list(r):
    if r is None:
        return []
    if isinstance(r, list):
        return r
    for n in ("items", "data", "issues", "agents", "comments", "companies"):
        if isinstance(r, dict) and n in r:
            return r[n]
    return [r]


def company_and_agents():
    with _lock:
        if _cache["company"] and time.time() - _cache["t"] < 300:
            return _cache["company"], _cache["agents"]
        cs = as_list(api("GET", "/api/companies"))
        c = next((x for x in cs if x.get("name") == COMPANY), cs[0])
        ag = {a["name"]: a for a in as_list(api("GET", "/api/companies/%s/agents" % c["id"])) if a.get("name") in AGENTS}
        _cache.update(company=c, agents=ag, t=time.time())
        return c, ag


def thread_view(issue_id):
    issue = api("GET", "/api/issues/%s" % issue_id)
    if not str(issue.get("title", "")).startswith(PREFIX):
        raise PermissionError("not a chat thread")
    _, ag = company_and_agents()
    by_id = {a["id"]: n for n, a in ag.items()}
    msgs = []
    if issue.get("description"):  # the opening message lives in the description
        d = issue["description"]
        msgs.append({"id": "d", "at": issue.get("createdAt"), "who": "You", "agent": False,
                     "body": d[len(INTRO):] if d.startswith(INTRO) else d})
    for c in sorted(as_list(api("GET", "/api/issues/%s/comments" % issue_id)), key=lambda c: c.get("createdAt", "")):
        aid = c.get("authorAgentId")
        msgs.append({"id": c.get("id"), "at": c.get("createdAt"), "who": by_id.get(aid, "agent") if aid else "You",
                     "agent": bool(aid), "body": c.get("body", "")})
    return {"id": issue_id, "title": issue.get("title", "")[len(PREFIX):], "status": issue.get("status"),
            "waiting": issue.get("status") in ("todo", "in_progress"),
            "agent": by_id.get(issue.get("assigneeAgentId"), ""), "messages": msgs}


def start_thread(agent_name, text):
    c, ag = company_and_agents()
    if agent_name not in ag:
        raise ValueError("unknown agent")
    title = PREFIX + text[:50].replace("\n", " ") + " " + time.strftime("%H%M%S")
    i = api("POST", "/api/companies/%s/issues" % c["id"],
            {"title": title, "description": INTRO + text, "status": "todo", "priority": "medium",
             "assigneeAgentId": ag[agent_name]["id"]})
    return i["id"]


def reply(thread_id, text):
    _, ag = company_and_agents()
    t = thread_view(thread_id)  # also checks it is a chat thread
    api("POST", "/api/issues/%s/comments" % thread_id, {"body": text})
    patch = {"status": "todo"}
    if t["agent"] in ag:
        patch["assigneeAgentId"] = ag[t["agent"]]["id"]
    api("PATCH", "/api/issues/%s" % thread_id, patch)
    return thread_id


class Handler(BaseHTTPRequestHandler):
    server_version = "TeamChat"

    def log_message(self, fmt, *a):
        pass

    def _send(self, code, obj, ctype="application/json"):
        b = obj if isinstance(obj, bytes) else json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b)

    def _authed(self):
        return bool(TOKEN) and hmac.compare_digest(self.headers.get("X-Chat-Token", ""), TOKEN)

    def do_GET(self):
        u = urlparse(self.path)
        if u.path in ("/", "/index.html"):
            with open(os.path.join(HERE, "index.html"), "rb") as f:
                return self._send(200, f.read(), "text/html")
        if not self._authed():
            return self._send(401, {"error": "token"})
        try:
            if u.path == "/api/agents":
                _, ag = company_and_agents()
                return self._send(200, {"agents": [n for n in AGENTS if n in ag]})
            if u.path == "/api/threads":
                c, _ = company_and_agents()
                iss = [i for i in as_list(api("GET", "/api/companies/%s/issues" % c["id"]))
                       if str(i.get("title", "")).startswith(PREFIX)]
                iss.sort(key=lambda i: i.get("createdAt", ""), reverse=True)
                return self._send(200, {"threads": [{"id": i["id"], "title": i["title"][len(PREFIX):],
                                                     "status": i.get("status")} for i in iss[:15]]})
            if u.path == "/api/thread":
                return self._send(200, thread_view(parse_qs(u.query)["id"][0]))
        except PermissionError as e:
            return self._send(403, {"error": str(e)})
        except Exception as e:
            return self._send(502, {"error": "paperclip: %s" % type(e).__name__})
        self._send(404, {"error": "not found"})

    def do_POST(self):
        if not self._authed():
            return self._send(401, {"error": "token"})
        try:
            n = int(self.headers.get("Content-Length", "0"))
            if n > 20000:
                return self._send(413, {"error": "too long"})
            d = json.loads(self.rfile.read(n) or b"{}")
            text = str(d.get("text", "")).strip()
            if not text:
                return self._send(400, {"error": "empty"})
            if self.path == "/api/send":
                return self._send(200, {"thread": start_thread(d.get("agent"), text)})
            if self.path == "/api/reply":
                return self._send(200, {"thread": reply(d.get("thread"), text)})
        except ValueError as e:
            return self._send(400, {"error": str(e)})
        except PermissionError as e:
            return self._send(403, {"error": str(e)})
        except Exception as e:
            return self._send(502, {"error": "paperclip: %s" % type(e).__name__})
        self._send(404, {"error": "not found"})


def main():
    if not KEY or not TOKEN:
        print("Set PAPERCLIP_BOARD_KEY and CHAT_TOKEN first.")
        return 2
    print("Team chat on http://%s:%d" % (BIND, PORT), flush=True)
    ThreadingHTTPServer((BIND, PORT), Handler).serve_forever()


if __name__ == "__main__":
    raise SystemExit(main())
