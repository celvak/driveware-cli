#!/usr/bin/env python3
"""DriveWare local dashboard — serves UI + read-only JSON API on localhost.

Bound to 127.0.0.1 by default. No auth (local-only) but supports a one-shot
token via DW_DASHBOARD_TOKEN for shared workstations.
"""
from __future__ import annotations
import base64
import json
import os
import secrets
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse, parse_qs

REPO_DIR = Path(__file__).resolve().parent.parent
BIN_DIR = REPO_DIR / "bin"
LIB = BIN_DIR / "lib" / "driveware-common.sh"
STATIC_DIR = Path(__file__).resolve().parent / "static"

HOST = os.environ.get("DW_DASHBOARD_HOST", "127.0.0.1")
PORT = int(os.environ.get("DW_DASHBOARD_PORT", "7777"))
TOKEN = os.environ.get("DW_DASHBOARD_TOKEN", "")  # if set, every request must include ?t=TOKEN


def sh(cmd: list[str], timeout: float = 30.0) -> tuple[int, str, str]:
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"
    except FileNotFoundError as e:
        return 127, "", str(e)


def lib_eval(snippet: str, timeout: float = 5.0) -> str:
    """Evaluate a snippet in a bash that has sourced common.sh; return stdout."""
    full = f'source "{LIB}"; DW_REPO_DIR="{REPO_DIR}"; {snippet}'
    rc, out, _ = sh(["bash", "-c", full], timeout=timeout)
    return out.strip() if rc == 0 else ""


def os_paths():
    return {
        "data": lib_eval("dw_data_dir"),
        "log": lib_eval("dw_log_dir"),
        "config": lib_eval("dw_config_dir"),
    }


def mount_state() -> dict:
    js = lib_eval("dw_mount_state_json")
    try:
        return json.loads(js)
    except Exception:
        return {"mount_point": "", "mounted": False, "nfs_server": False, "fuse_mount": False, "os": ""}


def bucket_info() -> dict:
    bf = REPO_DIR / ".driveware-bucket"
    if not bf.exists():
        return {"configured": False, "bucket": None, "remote": None}
    bucket = bf.read_text().strip()
    return {"configured": True, "bucket": bucket, "remote": f"driveware:{bucket}"}


def stats_counters() -> dict:
    db_path = lib_eval("dw_stats_db")
    if not db_path or not Path(db_path).exists():
        return {"counters": [], "totals": {}}
    try:
        con = sqlite3.connect(db_path)
        cur = con.cursor()
        rows = cur.execute("SELECT event, count, last_at FROM counters ORDER BY count DESC").fetchall()
        totals = {}
        for ev in ("archive.bytes", "docker.snapshot.bytes"):
            r = cur.execute("SELECT SUM(value), COUNT(*) FROM events WHERE event=?", (ev,)).fetchone()
            totals[ev] = {"sum": r[0] or 0, "n": r[1] or 0}
        con.close()
        return {
            "counters": [{"event": e, "count": c, "last_at": la} for (e, c, la) in rows],
            "totals": totals,
        }
    except Exception as e:
        return {"error": str(e), "counters": [], "totals": {}}


def audit_recent(limit: int = 50) -> list[dict]:
    log_dir = lib_eval("dw_log_dir")
    if not log_dir:
        return []
    f = Path(log_dir) / "audit.log"
    if not f.exists():
        return []
    out = []
    try:
        lines = f.read_text().splitlines()[-limit:]
    except Exception:
        return []
    for line in lines:
        parts = line.split("|")
        if len(parts) < 6:
            continue
        ts, actor, action, subject, b64, hsh = parts[0], parts[1], parts[2], parts[3], parts[4], parts[-1]
        try:
            details = base64.b64decode(b64).decode("utf-8", errors="replace")
        except Exception:
            details = ""
        out.append({"ts": ts, "actor": actor, "action": action, "subject": subject, "details": details, "hash": hsh})
    return out[::-1]  # newest first


def audit_verify() -> dict:
    rc, out, err = sh(["bash", "-c", f'source "{LIB}"; dw_audit_verify'], timeout=10)
    text = (out or err or "").strip()
    return {"ok": rc == 0 and text.startswith("OK"), "result": text}


def network_status() -> dict:
    cfg = REPO_DIR / ".driveware-network"
    raw = cfg.read_text() if cfg.exists() else ""
    cfg_dict = {}
    for line in raw.splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            cfg_dict[k.strip()] = v.strip()
    rc, out, err = sh(["bash", "-c", f'source "{LIB}"; DW_REPO_DIR="{REPO_DIR}"; dw_network_gate_check && echo PASS || echo "BLOCK: $DW_NETWORK_REASON"'], timeout=10)
    return {"config": cfg_dict, "check": (out or err).strip(), "pass": rc == 0}


def storage_size(remote: str | None) -> dict:
    if not remote:
        return {"bytes": 0, "count": 0, "note": "not configured"}
    if not shutil.which("rclone"):
        return {"bytes": 0, "count": 0, "note": "rclone not found"}
    rc, out, _ = sh(["rclone", "size", "--json", remote], timeout=20)
    if rc != 0:
        return {"bytes": 0, "count": 0, "note": "size query failed"}
    try:
        d = json.loads(out)
        return {"bytes": int(d.get("bytes", 0)), "count": int(d.get("count", 0))}
    except Exception:
        return {"bytes": 0, "count": 0, "note": "parse error"}


def archives(remote: str | None) -> list[dict]:
    if not remote or not shutil.which("rclone"):
        return []
    rc, out, _ = sh(["rclone", "lsd", remote], timeout=20)
    if rc != 0:
        return []
    items = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 5:
            name = " ".join(parts[4:])
            items.append({"name": name})
    return items


def telemetry_status() -> dict:
    enabled = lib_eval("dw_telemetry_enabled && echo true || echo false") == "true"
    anon = lib_eval("dw_anon_uuid")
    return {"enabled": enabled, "anon_id": anon, "posthog_key_set": bool(os.environ.get("DW_POSTHOG_KEY"))}


# ------------- HTTP -------------

class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # silence default access log

    def _check_token(self) -> bool:
        if not TOKEN:
            return True
        qs = parse_qs(urlparse(self.path).query)
        return qs.get("t", [""])[0] == TOKEN

    def _json(self, code: int, payload):
        body = json.dumps(payload, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _file(self, path: Path, ctype: str):
        try:
            data = path.read_bytes()
        except Exception:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        u = urlparse(self.path)
        path = u.path
        qs = parse_qs(u.query)

        if path != "/healthz" and not self._check_token():
            self._json(401, {"error": "token required"})
            return

        if path in ("/", "/index.html"):
            self._file(STATIC_DIR / "index.html", "text/html; charset=utf-8")
        elif path == "/styles.css":
            self._file(STATIC_DIR / "styles.css", "text/css")
        elif path == "/app.js":
            self._file(STATIC_DIR / "app.js", "application/javascript")
        elif path == "/healthz":
            self._json(200, {"ok": True, "ts": time.time()})
        elif path == "/api/status":
            b = bucket_info()
            self._json(200, {
                "mount": mount_state(),
                "bucket": b,
                "paths": os_paths(),
                "telemetry": telemetry_status(),
                "ts": time.time(),
            })
        elif path == "/api/stats":
            self._json(200, stats_counters())
        elif path == "/api/audit":
            limit = int(qs.get("limit", ["100"])[0])
            self._json(200, {"entries": audit_recent(limit)})
        elif path == "/api/audit/verify":
            self._json(200, audit_verify())
        elif path == "/api/network":
            self._json(200, network_status())
        elif path == "/api/storage":
            b = bucket_info()
            self._json(200, storage_size(b.get("remote")))
        elif path == "/api/archives":
            b = bucket_info()
            self._json(200, {"items": archives(b.get("remote"))})
        else:
            self.send_error(404)


def main():
    if not STATIC_DIR.exists():
        print(f"!! static dir missing: {STATIC_DIR}", file=sys.stderr)
        sys.exit(1)
    srv = ThreadingHTTPServer((HOST, PORT), Handler)
    url = f"http://{HOST}:{PORT}/"
    if TOKEN:
        url += f"?t={TOKEN}"
    print(f"DriveWare dashboard listening on {url}")
    print("(Ctrl-C to stop)")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.shutdown()


if __name__ == "__main__":
    main()
