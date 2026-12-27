"""Read-only, Windows-only TransGUI comparison. Never persist RPC data or credentials."""
import argparse
import base64
import configparser
import ctypes as c
from ctypes import wintypes as w
import gzip
import hashlib
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import ipaddress
import json
from pathlib import Path
import secrets
import socket
import statistics
import subprocess
import tempfile
import threading
import time

from gui_benchmark import windows, cpu, clock, u, main_window

ROOT = Path(__file__).resolve().parents[1]
PROFILE = Path.home() / "AppData/Local/Transmission Remote GUI/transgui.ini"
BUILD = {"installed": Path("C:/Program Files/Transmission Remote GUI/transgui.exe"),
         "b3": ROOT / "Release/TransGUI-5.19.0b3-win32/transgui.exe",
         "b8": ROOT / "Release/TransGUI-5.19.0b8-win32/transgui.exe",
         "b4": ROOT / "Release/TransGUI-5.19.0b4-win32/transgui.exe"}
ALLOWED = {"session-get", "session-stats", "torrent-get", "free-space"}


def read_profile():
    cfg = configparser.RawConfigParser(strict=False)
    cfg.optionxform = str
    cfg.read(PROFILE, encoding="utf-8-sig")
    conn = cfg["Connection." + cfg["Hosts"]["CurHost"]]
    if conn.getboolean("UseSSL") or conn.getboolean("UseProxy") or conn.get("Password") == "-":
        raise RuntimeError("This benchmark requires a direct LAN HTTP connection with saved credentials")
    addresses = socket.gethostbyname_ex(conn["Host"])[2]
    if len(addresses) != 1 or not ipaddress.ip_address(addresses[0]).is_private:
        raise RuntimeError("Expected one private LAN address")
    if conn.get("RpcPath") not in (None, "", "/transmission/rpc"):
        raise RuntimeError("Unexpected RPC path")
    return cfg, conn, addresses[0]


def temp_profile(cfg, srv):
    out = configparser.RawConfigParser()
    out.optionxform = str
    for name in ("MainForm", "TorrentsList", "FilesList", "PeerList", "TrackersList", "PeersList",
                 "StatusBarPanels", "Translation", "Interface", "NetWork"):
        if name in cfg:
            out[name] = dict(cfg[name])
    ui = out["Interface"]
    for key in list(ui):
        if key.lower() not in ("refreshinterval", "refreshintervalmin", "calcavg", "scaling",
                               "translationfile", "lastrpcversion", "foldergrouping", "labelgrouping",
                               "trackergrouping", "ignorerightleft", "trayiconalways"):
            del ui[key]
    ui.update(dict(CheckNewVersion="0", AskCheckNewVersion="0", LinksFromClipboard="0",
                   TrayClose="0", TrayNotify="0", WatchLocalFolder="", DeleteTorrentFile="0"))
    out["MainForm"]["FirstRun"] = "0"
    out["Hosts"] = dict(Count="1", Host1="LocalTest", CurHost="LocalTest")
    out["Connection.LocalTest"] = dict(Host="127.0.0.1", Port=str(srv.server_port),
                                        UserName="test", Password=base64.b64encode(srv.token).decode())
    text = io.StringIO()
    out.write(text, space_around_delimiters=False)
    return text.getvalue()


class Relay(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        srv = self.server
        try:
            if self.path != "/transmission/rpc" or self.headers.get("Authorization") != srv.local_auth:
                self.send_error(401)
                return
            request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            method = request["method"]
            args = request.get("arguments", {})
            if method not in ALLOWED or not isinstance(args, dict):
                raise ValueError("blocked")
            payload = json.dumps(dict(method=method, arguments=args)).encode()
            start = clock()
            body, encoding = srv.forward(payload, self.headers.get("Accept-Encoding", ""))
            received = clock()
            raw = gzip.decompress(body) if encoding == "gzip" else body
            if method == "session-get":
                srv.version = json.loads(raw)["arguments"]["rpc-version"]
            if method == "torrent-get" and "ids" in args and args.get("fields") == ["id", "trackerStats"]:
                if json.loads(raw).get("result") != "success":
                    raise RuntimeError("Tracker read failed")
                srv.probe_sizes.append((start, len(body), len(raw)))
            if method == "torrent-get" and "ids" not in args:
                srv.events.append((received, cpu(srv.proc), start, raw, len(body),
                                   args.get("format", "objects"), sorted(args["fields"])))
            else:
                srv.aux.append((method, start, received))
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            if encoding:
                self.send_header("Content-Encoding", encoding)
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception as exc:
            srv.error = type(exc).__name__
            self.send_error(502)


class TestServer(HTTPServer):
    def __init__(self, conn, ip):
        super().__init__(("127.0.0.1", 0), Relay)
        self.token = secrets.token_hex(24).encode()
        self.local_auth = "Basic " + base64.b64encode(b"test:" + self.token).decode()
        self.ip, self.port = ip, int(conn["Port"])
        self.host = conn["Host"]
        user_pass = conn.get("UserName", "").encode() + b":" + base64.b64decode(conn.get("Password", ""))
        self.auth = "Basic " + base64.b64encode(user_pass).decode()
        self.sid = ""
        self.events, self.aux, self.error = [], [], None
        self.probe_sizes = []

    def forward(self, payload, encoding):
        for _ in range(2):
            headers = {"Host": f"{self.host}:{self.port}", "Content-Type": "application/json",
                       "Authorization": self.auth, "Accept-Encoding": encoding}
            if self.sid:
                headers["X-Transmission-Session-Id"] = self.sid
            upstream = http.client.HTTPConnection(self.ip, self.port, timeout=15)
            try:
                upstream.request("POST", "/transmission/rpc", payload, headers)
                reply = upstream.getresponse()
                if reply.status == 409:
                    self.sid = reply.getheader("X-Transmission-Session-Id")
                    continue
                if reply.status != 200:
                    raise RuntimeError("Unexpected upstream status")
                return reply.read(), reply.getheader("Content-Encoding")
            finally:
                upstream.close()
        raise RuntimeError("Session negotiation failed")


def summarize(srv, probes, interval):
    samples, prev = [], {}
    for i, (stamp, before, sent, body, size, fmt, fields) in enumerate(srv.events[:-1]):
        data = json.loads(body)
        if data.get("result") != "success":
            raise RuntimeError("List request failed")
        rows = data["arguments"]["torrents"]
        if fmt == "table":
            keys = rows[0]
            rows = [dict(zip(keys, row)) for row in rows[1:]]
        current = {r["id"]: r for r in rows}
        if i >= 2:
            end, after, next_sent = srv.events[i+1][:3]
            times = [ms for t, ms in probes if stamp <= t < end]
            aux = [(kind, (b-a)*1000) for kind, a, b in srv.aux if stamp <= a < next_sent]
            # Compare fields present in both polls. Alternating full/slim schemas
            # otherwise make every row look changed at each transition.
            for row in rows:
                old = prev.get(row["id"])
                if old is not None and ("trackerStats" in old) != ("trackerStats" in row):
                    if "trackerStats" in row:
                        old["trackerStats"] = row["trackerStats"]
                    else:
                        old.pop("trackerStats", None)
            targeted = [(wire, raw) for t, wire, raw in srv.probe_sizes if stamp <= t < next_sent]
            changes = [r for key, r in current.items() if r != prev.get(key)]
            changed_fields = sorted({field for r in changes for field in r
                                     if r[field] != prev.get(r["id"], {}).get(field)})
            def ms(n):
                return round(n * 1000, 3)
            seconds = sum(r.get("secondsSeeding") != prev.get(r["id"], {}).get("secondsSeeding") for r in changes)
            only_seconds = sum(all(k == "secondsSeeding" or prev.get(r["id"], {}).get(k) == v
                                   for k, v in r.items()) for r in changes)
            samples.append(dict(seeding_ticks=seconds, only_seeding_ticks=only_seconds, rows=len(rows), active=sum(bool(r.get("rateDownload") or r.get("rateUpload")) for r in rows),
                                changed=len(changes), changed_fields=changed_fields,
                                reply_bytes=size, raw_bytes=len(body), probes=len(times),
                                full="trackerStats" in fields, tracker_calls=len(targeted),
                                error_rows=sum(bool(r.get("errorString")) for r in rows),
                                list_wire_bytes=size+sum(wire for wire, _ in targeted),
                                list_decoded_bytes=len(body)+sum(raw for _, raw in targeted),
                                peak_ms=round(max(times), 3), stalls_50ms=sum(t > 50 for t in times),
                                cpu_ms=round(after-before, 3), server_ms=ms(stamp-sent),
                                to_next_request_ms=ms(next_sent-stamp), full_cycle_ms=ms(next_sent-sent),
                                aux_calls=[k for k, _ in aux], aux_ms=round(sum(t for _, t in aux), 3)))
        prev = current
    return dict(rpc=srv.version, interval=interval, format=fmt, fields=fields, samples=samples)


def collect(label, n):
    cfg, conn, ip = read_profile()
    interval = cfg["Interface"].getint("RefreshInterval", 5)
    exe = BUILD[label]
    with TestServer(conn, ip) as srv, tempfile.TemporaryDirectory(prefix="tg-live-") as home:
        (Path(home) / "transgui.ini").write_text(temp_profile(cfg, srv), encoding="utf-8")
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        proc = srv.proc = subprocess.Popen([str(exe), "--home=" + home], cwd=exe.parent)
        probes, hwnd = [], None
        try:
            start = clock()
            seen = 0
            print("Starting", label, flush=True)
            while len(srv.events) < n+3:
                if len(srv.events) > seen:
                    seen = len(srv.events)
                    print("response", seen, round(clock()-start,1), "visible", bool(hwnd and u.IsWindowVisible(hwnd)), "iconic", bool(hwnd and u.IsIconic(hwnd)), flush=True)
                if proc.poll() is not None or srv.error or clock()-start > (interval+3)*(n+3)+12:
                    raise RuntimeError((srv.error, proc.poll(), len(srv.events), list(windows(proc.pid))))
                if not hwnd:
                    hwnd = main_window(proc.pid)
                    if hwnd:
                        u.SetWindowPos(hwnd, 1, 0, 0, 0, 0, 0x13)  # behind other windows, unchanged size
                if hwnd:
                    t = clock()
                    if not u.SendMessageTimeoutW(hwnd, 0, 0, 0, 2, 6000, None):
                        raise RuntimeError("GUI timeout")
                    probes.append((t, (clock()-t)*1000))
                time.sleep(0.002)
            if not u.IsWindowVisible(hwnd) or u.IsIconic(hwnd):
                raise RuntimeError("benchmark window hidden")
            rect = w.RECT()
            if not u.GetWindowRect(hwnd, c.byref(rect)) or rect.right <= rect.left:
                raise RuntimeError("Invalid benchmark window")
            geometry = [rect.right-rect.left, rect.bottom-rect.top]
            if set(windows(proc.pid)) - {"Window", "TMainForm", "TApplication"}:
                raise RuntimeError("Unexpected dialog")
        finally:
            if hwnd and u.IsWindow(hwnd):
                u.PostMessageW(hwnd, 0x10, 0, 0)
            try:
                proc.wait(timeout=8)
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait()
                raise
            finally:
                srv.shutdown()
        if proc.returncode:
            raise RuntimeError("Test client did not exit cleanly")
        result = summarize(srv, probes, interval)
        result.update(build=label, window=geometry, sha256=hashlib.sha256(exe.read_bytes()).hexdigest())
        return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--confirm", action="store_true")
    group.add_argument("--b4", action="store_true", help="Compare installed, b3 and b4 in both orders")
    group.add_argument("--b8", action="store_true", help="Compare portable b4 and b8 read-only, including tracker probes")
    args = parser.parse_args()
    confirm = args.confirm
    reports = []
    digest = hashlib.sha256(PROFILE.read_bytes()).digest()
    order = ("installed", "b3") if confirm else ("installed", "b3", "b3", "installed")
    name = "live-main-windows.json" if confirm else "live-comparison.json"
    if args.b4:
        order = ("installed", "b3", "b4", "b4", "b3", "installed")
        name = "b4-live.json"
    if args.b8:
        order = ("b4", "b8", "b8", "b4")
        name = "b8-live.json"
    for label in order:
        if digest != hashlib.sha256(PROFILE.read_bytes()).digest():
            raise RuntimeError("The saved profile changed between runs")
        result = collect(label, 6 if (confirm or args.b8) else 4)
        reports.append(result)
        print(label, result["rpc"], result["window"], result["format"],
              {k: statistics.median(s[k] for s in result["samples"]) for k in
               ("rows", "active", "changed", "peak_ms", "cpu_ms", "server_ms", "full_cycle_ms")}, flush=True)
        (ROOT / "Release" / name).write_text(json.dumps(reports, indent=2))
    if digest != hashlib.sha256(PROFILE.read_bytes()).digest():
        raise RuntimeError("The saved profile changed during measurement")
    print("Original profile unchanged")
