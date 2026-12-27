"""Windows GUI benchmark. Use disposable profiles and synthetic loopback RPC only."""
import argparse
import ctypes as c
from ctypes import wintypes as w
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import statistics
import subprocess
import tempfile
import threading
import time

u = c.WinDLL("user32")
k = c.WinDLL("kernel32")
clock = time.perf_counter
enum_proc = c.WINFUNCTYPE(w.BOOL, w.HWND, w.LPARAM)
k.GetProcessTimes.argtypes = [w.HANDLE] + [c.POINTER(c.c_ulonglong)] * 4


def main_window(pid):
    candidates = []
    @enum_proc
    def visit(hwnd, _):
        owner = w.DWORD()
        u.GetWindowThreadProcessId(hwnd, c.byref(owner))
        if owner.value == pid and u.IsWindowVisible(hwnd) and not u.IsIconic(hwnd):
            r = w.RECT()
            name = c.create_unicode_buffer(128)
            u.GetClassNameW(hwnd, name, 128)
            if name.value in ("TMainForm", "Window") and u.GetWindowRect(hwnd, c.byref(r)):
                if r.right-r.left > 300 and r.bottom-r.top > 180:
                    candidates.append(((r.right-r.left)*(r.bottom-r.top), hwnd))
        return True

    u.EnumWindows(visit, 0)
    return max(candidates)[1] if candidates else None


def windows(pid):
    result = {}

    @enum_proc
    def visit(hwnd, _):
        owner = w.DWORD()
        u.GetWindowThreadProcessId(hwnd, c.byref(owner))
        if owner.value == pid and u.IsWindowVisible(hwnd):
            name = c.create_unicode_buffer(128)
            u.GetClassNameW(hwnd, name, 128)
            result[name.value] = hwnd
        return True

    u.EnumWindows(visit, 0)
    return result


def cpu(proc):
    times = [c.c_ulonglong() for _ in range(4)]
    if not k.GetProcessTimes(int(proc._handle), *[c.byref(t) for t in times]):
        raise c.WinError()
    return (times[2].value + times[3].value) / 10000


def data(n, active, phase, table):
    rows = []
    for i in range(1, n + 1):
        changing = i <= active
        tracker = dict(announce=f"http://tracker{i % 12}.invalid/announce",
                       announceState=1, hasAnnounced=True, lastAnnounceSucceeded=True,
                       lastAnnounceResult="Success", seederCount=12, leecherCount=4)
        rows.append(dict(id=i, name=f"Sample {n-i:05} — episode {i % 20}", status=4 if changing else 6,
                         totalSize=2000000000, sizeWhenDone=2000000000,
                         leftUntilDone=900000000 - phase * 10000 if changing else 0,
                         rateDownload=10000 + phase * 500 if changing else 0, rateUpload=0,
                         errorString="", announceResponse="Success", recheckProgress=0,
                         trackerStats=[tracker], metadataPercentComplete=1, peersSendingToUs=0,
                         peersGettingFromUs=0, eta=500, uploadRatio=1.5, downloadedEver=1000000000,
                         uploadedEver=1500000000, addedDate=1700000000+i, doneDate=1700001000,
                         activityDate=1700002000, downloadDir=f"/data/{i % 15}", bandwidthPriority=0,
                         queuePosition=i, secondsSeeding=100, isPrivate=False, labels=[f"group{i % 5}"]))
    if table:
        rows = [list(rows[0])] + [list(r.values()) for r in rows]
    return response(dict(torrents=rows))


def response(args):
    return json.dumps(dict(result="success", arguments=args), separators=(",", ":")).encode()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        srv = self.server
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        method = req["method"]
        args = req.get("arguments", {})
        main = False
        custom = getattr(srv, "command_reply", None)
        if custom and (reply := custom(method, args)) is not None:
            body = reply
        elif method == "session-get":
            body = response({"rpc-version": srv.version, "version": "bench", "download-dir": "/data",
                             "alt-speed-enabled": False, "blocklist-enabled": False,
                             "speed-limit-up-enabled": False, "speed-limit-down-enabled": False})
        elif method == "free-space":
            if args.get("path") == "/slow":
                time.sleep(0.35)
            size = 9876543210 if args.get("path") == "/latest" else 5000000000
            body = response({"size-bytes": size})
        elif method == "torrent-get" and "ids" not in args:
            main = True
            body = srv.payloads[args.get("format") == "table"][len(srv.events) % 2]
        elif method == "torrent-get":
            body = response({"torrents": [[]] if args.get("format") == "table" else []})
        else:
            srv.unexpected.add(method)
            body = response({})
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if main:
            srv.events.append((clock(), cpu(srv.proc) if srv.proc else 0, len(body)))
        self.wfile.write(body)


def profile(port):
    return f"""[Hosts]
Count=1
CurHost=Benchmark
Host1=Benchmark
[Connection.Benchmark]
Host=127.0.0.1
Port={port}
[MainForm]
FirstRun=0
InfoPane=0
Width=1024
Height=700
[Interface]
RefreshInterval=1
RefreshIntervalMin=1
TrayClose=0
TrayMinimize=0
TrayIconAlways=0
CheckNewVersion=0
LinksFromClipboard=0
CalcAvg=1
[TorrentsList]
SortColumn=0
SortOrder=0
"""


def run(exe, srv, samples, make_profile=profile):
    srv.events = []
    srv.unexpected = set()
    with tempfile.TemporaryDirectory(prefix="transgui-bench-") as home:
        (Path(home) / (exe.stem + ".ini")).write_text(make_profile(srv.server_port))
        command = [str(exe), "--home=" + home]
        if srv.debug:
            command.append("--debug-log=" + str(srv.debug.resolve()))
        proc = srv.proc = subprocess.Popen(command, cwd=exe.parent)
        probes = []
        hwnd = None
        try:
            deadline = clock() + 15 + samples * 3
            while len(srv.events) < samples + 3:
                if proc.poll() is not None or clock() > deadline:
                    raise RuntimeError((proc.poll(), windows(proc.pid), len(srv.events), srv.unexpected))
                if not hwnd:
                    hwnd = main_window(proc.pid)
                    if hwnd and getattr(srv, "background", False):
                        u.SetWindowPos(hwnd, 1, 0, 0, 0, 0, 0x13)
                if hwnd:
                    start = clock()
                    if not u.SendMessageTimeoutW(hwnd, 0, 0, 0, 2, 3000, None):
                        raise RuntimeError("WM_NULL timeout")
                    probes.append((start, (clock() - start) * 1000))
                time.sleep(0.002)
            if set(windows(proc.pid)) - {"TMainForm", "TApplication", "Window"} or srv.unexpected:
                raise RuntimeError((windows(proc.pid), srv.unexpected))
            if not hwnd or u.IsIconic(hwnd) or not u.IsWindowVisible(hwnd):
                raise RuntimeError("Missing or minimized benchmark window")
            rect = w.RECT()
            if not u.GetWindowRect(hwnd, c.byref(rect)):
                raise RuntimeError("Could not read window geometry")
            results = []
            for (start, before, size), (end, after, _) in zip(srv.events[2:], srv.events[3:]):
                peak = max(((ms, t) for t, ms in probes if start <= t < end))
                results.append(dict(width=rect.right-rect.left, height=rect.bottom-rect.top,
                                    peak_start=round((peak[1]-start)*1000, 3), cpu_ms=after-before, interval_ms=(end-start)*1000,
                                    stall_ms=max(ms for t, ms in probes if start <= t < end),
                                    probes=sum(start <= t < end for t, _ in probes),
                                    bytes=size))
        finally:
            if hwnd:
                u.PostMessageW(hwnd, 0x10, 0, 0)
            try:
                proc.wait(timeout=6)
            except subprocess.TimeoutExpired:
                proc.terminate()
                proc.wait()
                raise
            if proc.returncode:
                raise RuntimeError(f"Exit code {proc.returncode}")
        return results


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("executables", type=Path, nargs="+")
    parser.add_argument("--rows", type=int, default=1765)
    parser.add_argument("--active", type=int, nargs="+", default=[0, 10])
    parser.add_argument("--samples", type=int, default=8)
    parser.add_argument("--rpc", type=int, default=15)
    parser.add_argument("--out", type=Path)
    parser.add_argument("--debug-log", type=Path)
    opt = parser.parse_args()
    reports = []
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as srv:
        srv.debug = opt.debug_log
        srv.version = opt.rpc
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        for active in opt.active:
            srv.payloads = {table: [data(opt.rows, active, p, table) for p in (0, 1)]
                            for table in (False, True)}
            for exe in opt.executables:
                samples = run(exe.resolve(), srv, opt.samples)
                summary = {k: round(statistics.median(r[k] for r in samples), 2) for k in samples[0]}
                print(exe, active, summary, flush=True)
                reports.append(dict(build=exe.parent.name, rows=opt.rows, active=active,
                                    rpc=opt.rpc, medians=summary, samples=samples))
                if opt.out:
                    opt.out.write_text(json.dumps(reports, indent=2) + "\n")
        srv.shutdown()


if __name__ == "__main__":
    main()
