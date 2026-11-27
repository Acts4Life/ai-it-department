#!/usr/bin/env python3
"""Read-only: per-automation detail for the Automation Tracker. Runs ON the Home Assistant server (piped over ssh by
automation-tracker-feed.ps1). Reads HA_URL and HA_TOKEN from the environment and never prints the token. GET requests only.

For each automation: id, name, state, days since last triggered, the description written in HA, mode, and compact
summaries of its triggers, conditions and actions (service names plus targets). Text fields are truncated and anything
that looks like a key or token is dropped, so the output is safe to hand to an agent.
"""
import datetime
import json
import os
import re
import sys
import urllib.request

BASE = os.environ.get("HA_URL", "http://127.0.0.1:8123").rstrip("/") + "/api"
TOKEN = os.environ.get("HA_TOKEN", "").strip()

SECRETISH = re.compile(r"(?i)(api[_-]?key|token|secret|password|passwd|authorization|bearer)")
LONG = re.compile(r"\b[A-Za-z0-9]{32,}\b")


def get(path):
    req = urllib.request.Request(BASE + path, headers={"Authorization": "Bearer " + TOKEN})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def clean(s, n):
    s = SECRETISH.sub("<x>", str(s))
    s = LONG.sub("<x>", s)
    return s if len(s) <= n else s[: n - 1] + "~"


def compact(o, n):
    return clean(json.dumps(o, separators=(",", ":"), ensure_ascii=False), n)


def age_days(ts, now):
    try:
        t = datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
        return round((now - t).total_seconds() / 86400, 1)
    except Exception:
        return None


def targets(x):
    t = x.get("target") or {}
    e = t.get("entity_id") or (x.get("data") or {}).get("entity_id") or (x.get("service_data") or {}).get("entity_id")
    if e is None:
        e = t.get("area_id") or t.get("device_id")
    if isinstance(e, list):
        e = ",".join(str(i) for i in e)
    return e


def actions(a, out):
    """Flatten an HA action tree into short lines like 'light.turn_on(light.kitchen)'."""
    for x in (a if isinstance(a, list) else [a]):
        if not isinstance(x, dict):
            continue
        svc = x.get("action") or x.get("service")
        if svc:
            e = targets(x)
            out.append(f"{svc}({e})" if e else str(svc))
        if "delay" in x:
            out.append("delay " + compact(x["delay"], 40))
        if "wait_for_trigger" in x or "wait_template" in x:
            out.append("wait")
        if "event" in x:
            out.append("fire event " + str(x["event"]))
        if "scene" in x:
            out.append("scene " + str(x["scene"]))
        for k in ("choose", "if", "then", "else", "sequence", "repeat", "parallel", "default"):
            if k not in x:
                continue
            v = x[k]
            if k == "choose":
                for c in v:
                    actions(c.get("sequence", []), out)
            elif isinstance(v, dict):
                actions(v.get("sequence", v), out)
            elif k in ("then", "else", "sequence", "parallel", "default"):
                actions(v, out)


def summarize(state, cfg, now):
    a = state["attributes"]
    row = {"id": state["entity_id"], "name": a.get("friendly_name"), "state": state["state"],
           "days_since_last_triggered": age_days(a["last_triggered"], now) if a.get("last_triggered") else None,
           "mode": a.get("mode")}
    if cfg:
        if cfg.get("description"):
            row["ha_description"] = clean(cfg["description"], 400)
        tr = cfg.get("triggers") or cfg.get("trigger") or []
        co = cfg.get("conditions") or cfg.get("condition") or []
        ac = cfg.get("actions") or cfg.get("action") or []
        row["triggers"] = [compact({k: v for k, v in t.items() if k != "id"}, 220) for t in (tr if isinstance(tr, list) else [tr])][:8]
        row["conditions"] = [compact(c, 200) for c in (co if isinstance(co, list) else [co])][:8]
        out = []
        actions(ac, out)
        row["actions"] = out[:20]
    else:
        row["detail"] = "config not readable (YAML-defined or no id); use state and name only"
    return row


def main():
    if not TOKEN:
        print(json.dumps({"error": "HA_TOKEN not set"}))
        return 1
    now = datetime.datetime.now(datetime.timezone.utc)
    autos = []
    for s in get("/states"):
        if not s["entity_id"].startswith("automation."):
            continue
        cfg = None
        cfg_id = s["attributes"].get("id")
        if cfg_id:
            try:
                cfg = get("/config/automation/config/" + str(cfg_id))
            except Exception:
                cfg = None
        autos.append(summarize(s, cfg, now))
    print(json.dumps({"collected_utc": now.isoformat(), "automations": autos}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
