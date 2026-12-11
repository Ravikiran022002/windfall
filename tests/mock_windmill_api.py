#!/usr/bin/env python3
"""Minimal stateful mock of the Windmill REST endpoints 02-seed-windmill.sh calls.

Tests the SCRIPT's control flow, JSON construction and fail-hard checks. It encodes
the repository's assumptions about the Windmill API; it cannot prove those
assumptions against a real 1.603.0 instance.
Usage: mock_windmill_api.py PORT [--broken-retire]
  --broken-retire  setpassword/delete are accepted but do nothing (negative test)
"""
import http.server, json, sys, secrets

BROKEN = "--broken-retire" in sys.argv
# --queue-cold N : the first N writes that touch the job queue fail exactly as a real
# 1.603.0 does while its v2 schema is still settling (I-25). Lets the suite prove the
# seed retries that transient and still finishes.
QUEUE_COLD = 0
if "--queue-cold" in sys.argv:
    QUEUE_COLD = int(sys.argv[sys.argv.index("--queue-cold") + 1])
queue_calls = {"n": 0}

def queue_cold_hit():
    """True while the queue should still be reported as not ready."""
    queue_calls["n"] += 1
    return queue_calls["n"] <= QUEUE_COLD
users = {"admin@windmill.dev": "changeme"}
tokens, workspaces, variables, scripts, schedules = {}, set(), set(), {}, set()
usernames = {}   # email -> workspace username, derived from the local-part like 1.603.0

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def _send(self, code, obj):
        body = (obj if isinstance(obj, str) else json.dumps(obj)).encode()
        self.send_response(code); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def _who(self):
        auth = self.headers.get("Authorization", "")
        return tokens.get(auth.removeprefix("Bearer "))

    def do_GET(self):
        p = self.path[4:] if self.path.startswith("/api") else self.path
        if p == "/version": return self._send(200, "CE v1.603.0")
        if not self._who(): return self._send(401, "unauthorized")
        # The seed asks the instance whether usernames are automated (I-10).
        # Report the 1.603.0 default so the mock matches the real server.
        if p == "/settings/global/automate_username_creation":
            return self._send(200, json.dumps(True))
        if p.endswith("/users/list"):
            return self._send(200, [{"email": e, "username": u} for e, u in usernames.items()])
        if p.endswith("/workspaces/get_settings"):
            ws = p.split("/")[2]
            return self._send(200, {}) if ws in workspaces else self._send(404, "no ws")
        if "/variables/get/" in p:
            return self._send(200, {}) if p.split("/variables/get/")[1] in variables else self._send(404, "x")
        if "/scripts/exists/p/" in p:
            return self._send(200, json.dumps(p.split("/scripts/exists/p/")[1] in scripts))
        if "/schedules/get/" in p:
            return self._send(200, {}) if p.split("/schedules/get/")[1] in schedules else self._send(404, "x")
        self._send(404, "no route " + p)

    def do_POST(self):
        p = self.path[4:]; b = self._body()
        if p == "/auth/login":
            if users.get(b.get("email")) == b.get("password"):
                t = secrets.token_hex(8); tokens[t] = b["email"]; return self._send(200, t)
            return self._send(401, "Invalid credentials")
        who = self._who()
        if not who: return self._send(401, "unauthorized")
        if p == "/users/create":
            assert {"email", "password", "super_admin"} <= b.keys()
            # Real 1.603.0 rejects a duplicate account (I-11). The seed reaches this
            # on a re-run after a run that died before retiring the vendor login,
            # and must fall back to the cached password instead of aborting.
            if b["email"] in users:
                return self._send(400, "an account with the email %s already exists" % b["email"])
            users[b["email"]] = b["password"]
            base = b["email"].split("@")[0]; name = base; n = 1
            while name in usernames.values() or (base == "admin" and "admin@windmill.dev" in users and name == "admin"):
                n += 1; name = "%s%d" % (base, n)
            usernames[b["email"]] = name
            return self._send(201, "created")
        if p.startswith("/users/rename/"):
            e = p.split("/users/rename/")[1]
            if e not in users: return self._send(404, "no such user")
            new = b["new_username"]
            if new in [v for k, v in usernames.items() if k != e]: return self._send(400, "username taken")
            usernames[e] = new; return self._send(200, "ok")
        if p == "/users/setpassword":
            if not BROKEN: users[who] = b["password"]
            return self._send(200, "ok")
        if p == "/schedules/preview":
            f = b["schedule"].split()
            if len(f) != 6: return self._send(400, "invalid cron")   # mock assumes 6-field
            return self._send(200, ["2026-11-18T03:00:00Z", "2026-11-19T03:00:00Z"])
        if p == "/workspaces/create":
            assert b["id"] and b["name"]
            # Real 1.603.0 behaviour (I-10): with automate_username_creation=true
            # (the shipped default, which this mock reports) an explicit username
            # is a hard 400, so the seed must omit it.
            if "username" in b:
                return self._send(400, "username is not allowed when username creation is automated")
            workspaces.add(b["id"]); return self._send(200, "ok")
        if p.endswith("/variables/create"):
            variables.add(b["path"]); return self._send(201, "ok")
        if p.endswith("/scripts/create"):
            assert b["language"] == "bash" and b["content"]; scripts[b["path"]] = b; return self._send(201, "hash")
        if p.endswith("/schedules/create"):
            assert b["script_path"] in scripts and set(b) >= {"path","schedule","timezone","script_path","is_flow","args"}
            # enabled:true enqueues the next run, so this is a job-queue write (I-25).
            if queue_cold_hit():
                return self._send(400, 'SqlErr: error returned from database: null value in '
                                       'column "__job_kind" of relation "v2_job_queue" '
                                       'violates not-null constraint @jobs.rs:5155:5')
            schedules.add(b["path"]); return self._send(201, "ok")
        if "/jobs/run/p/" in p:
            if queue_cold_hit():
                return self._send(400, 'SqlErr: error returned from database: null value in '
                                       'column "__job_kind" of relation "v2_job_queue" '
                                       'violates not-null constraint @jobs.rs:5155:5')
            return self._send(201, "job-uuid")
        self._send(404, "no route " + p)

    def do_DELETE(self):
        p = self.path[4:]
        if not self._who(): return self._send(401, "unauthorized")
        if p.startswith("/users/delete/"):
            if not BROKEN: users.pop(p.split("/users/delete/")[1], None)
            return self._send(200, "ok")
        self._send(404, "no route")

http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
