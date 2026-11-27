"""Talk to the IT Manager from Telegram. Python standard library only.

Your Telegram message -> a Paperclip task for the IT Manager (Codex on a ChatGPT subscription) -> its reply back to
Telegram. Outbound connections only (Telegram and Paperclip). The agent gets NO new access: it stays read-only and
can only answer in words. This bridge never runs anything the agent writes.

Only the owner's private chat (TELEGRAM_CHAT_ID) is answered; everyone else is ignored. Nothing secret is logged.
Messages within 30 minutes continue the same conversation. Commands: /new (fresh conversation), /status.

Settings (environment variables): TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID, PAPERCLIP_BOARD_KEY,
PAPERCLIP_URL (default http://127.0.0.1:3100), PAPERCLIP_COMPANY, AGENT_NAME (default IT Manager).
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
STATE = os.environ.get("BRIDGE_STATE", os.path.join(HERE, "bridge-state.json"))
PAPERCLIP = os.environ.get("PAPERCLIP_URL", "http://127.0.0.1:3100").rstrip("/")
KEY = os.environ.get("PAPERCLIP_BOARD_KEY", "").strip()
TOKEN = os.environ.get("TELEGRAM_BOT_TOKEN", "").strip()
OWNER = os.environ.get("TELEGRAM_CHAT_ID", "").strip()
COMPANY = os.environ.get("PAPERCLIP_COMPANY", "")
AGENT = os.environ.get("AGENT_NAME", "IT Manager")
POLL = float(os.environ.get("BRIDGE_POLL_SECONDS", "4"))
PREFIX = "Chat: "
INTRO = ("Chat message from the owner via Telegram. Answer conversationally and briefly in one comment. "
         "No report format needed. You can read and analyse but not change anything.\n\n")
CONTINUE_MINUTES = 30
MAX_WAIT = 600  # seconds to wait for the agent before saying it is still working


def log(m):
    with open(os.path.join(HERE, "bridge.log"), "a", encoding="utf-8") as f:
        f.write("%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), m))


def tg(method, **params):
    data = urllib.parse.urlencode(params).encode()
    try:
        with urllib.request.urlopen("https://api.telegram.org/bot%s/%s" % (TOKEN, method), data, timeout=45) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:  # never echo the exception text: it holds the URL with the token
        raise RuntimeError("telegram HTTP %s" % e.code)
    except Exception as e:
        raise RuntimeError("telegram %s" % type(e).__name__)


def send(text):
    text = re.sub(r"[–—]", "-", text or "(empty)")
    for i in range(0, len(text), 3900):
        tg("sendMessage", chat_id=OWNER, text=text[i:i + 3900])


def api(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(PAPERCLIP + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        raw = r.read()
    return json.loads(raw) if raw else None


def lst(r):
    if isinstance(r, list):
        return r
    for n in ("items", "data", "issues", "agents", "comments", "companies"):
        if isinstance(r, dict) and n in r:
            return r[n]
    return [r] if r else []


def load_state():
    try:
        with open(STATE, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {"offset": 0, "thread": "", "at": 0}


def save_state(s):
    with open(STATE, "w", encoding="utf-8") as f:
        json.dump(s, f)


def ask(text, st, typing=None):
    """Post the message (new task, or a comment on the recent one) and wait for the agent's reply."""
    cs = lst(api("GET", "/api/companies"))
    co = next((c for c in cs if c.get("name") == COMPANY), cs[0])
    ag = next(a for a in lst(api("GET", "/api/companies/%s/agents" % co["id"])) if a.get("name") == AGENT)
    if st.get("thread") and time.time() - st.get("at", 0) < CONTINUE_MINUTES * 60:
        tid = st["thread"]
        before = len(lst(api("GET", "/api/issues/%s/comments" % tid)))
        api("POST", "/api/issues/%s/comments" % tid, {"body": text})
        api("PATCH", "/api/issues/%s" % tid, {"status": "todo", "assigneeAgentId": ag["id"]})
    else:
        i = api("POST", "/api/companies/%s/issues" % co["id"],
                {"title": PREFIX + text[:50].replace("\n", " ") + " " + time.strftime("%H%M%S"),
                 "description": INTRO + text, "status": "todo", "priority": "medium", "assigneeAgentId": ag["id"]})
        tid, before = i["id"], 0
    st["thread"], st["at"] = tid, time.time()
    save_state(st)
    t0 = time.time()
    while time.time() - t0 < MAX_WAIT:
        time.sleep(POLL)
        if typing:
            typing()
        iss = api("GET", "/api/issues/%s" % tid)
        cms = sorted(lst(api("GET", "/api/issues/%s/comments" % tid)), key=lambda c: c.get("createdAt", ""))
        new = [c for c in cms[before:] if c.get("authorAgentId")]
        if new and iss.get("status") not in ("todo", "in_progress"):
            return new[-1].get("body", "")
    return "%s is still working on it (over %d minutes). Send /new to start fresh." % (AGENT, MAX_WAIT // 60)


def handle_text(text, st):
    """Returns the reply to send for one message from the owner."""
    t = text.strip()
    if t.lower().startswith("/new"):
        st["thread"] = ""
        save_state(st)
        return "New conversation with %s." % AGENT
    if t.lower().startswith("/status"):
        return "Bridge up. Talking to %s through Paperclip (read-only)." % AGENT
    if t.lower().startswith("/start"):
        return "%s here. Ask me anything about your systems; I can read and analyse but not change things. /new starts fresh." % AGENT

    def typing():
        try:
            tg("sendChatAction", chat_id=OWNER, action="typing")
        except Exception:
            pass
    try:
        return ask(t, st, typing)
    except Exception as e:
        log("ask failed: %s" % type(e).__name__)
        return "Could not reach %s through Paperclip (%s). Try again in a minute." % (AGENT, type(e).__name__)


def main():
    if not TOKEN or not OWNER or not KEY:
        print("Set TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID and PAPERCLIP_BOARD_KEY first.")
        return 2
    st = load_state()
    log("bridge started")
    while True:
        try:
            for u in tg("getUpdates", offset=st["offset"], timeout=30).get("result", []):
                st["offset"] = u["update_id"] + 1
                save_state(st)
                m = u.get("message") or {}
                if str((m.get("chat") or {}).get("id")) != OWNER or not m.get("text"):
                    if m:
                        log("ignored message from another chat")
                    continue
                log("message received (%d chars)" % len(m["text"]))
                send(handle_text(m["text"], st))
        except Exception as e:
            log("poll error: %s" % type(e).__name__)
            time.sleep(15)


if __name__ == "__main__":
    sys.exit(main())
