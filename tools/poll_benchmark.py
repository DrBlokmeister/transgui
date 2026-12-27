"""Compare client CPU and list traffic with synthetic, field-aware loopback RPC."""
import argparse
import gzip
import hashlib
import json
import random
import statistics
import threading
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from gui_benchmark import clock, cpu, data, profile, response, run


def fixture(count):
    rng = random.Random(2312)
    rows = json.loads(data(count, 3, 0, False))["arguments"]["torrents"]
    for row in rows:
        i = row["id"]
        row.update(seeders=12, leechers=4, secondsSeeding=rng.randint(1, 2000000),
                   uploadedEver=rng.randrange(100_000, 20_000_000_000),
                   addedDate=rng.randrange(1600000000, 1700000000),
                   uploadRatio=round(rng.random() * 4, 3))
        # Exercise a large set of stable warnings and one intermittent change.
        if 1100 <= i < 1200:
            row["errorString"] = "Persistent tracker warning"
        if i > 550:
            row["status"] = 0
        trackers = row["trackerStats"]
        trackers.append(dict(trackers[0]))
        for j, t in enumerate(trackers):
            stamp = 1700000000 + rng.randrange(2000)
            host = f"tracker{rng.randrange(100)}.invalid"
            t.update(id=i * 2 + j, announce=f"https://{host}/announce", host=host, tier=j,
                     lastScrapeResult="Success", lastScrapeSucceeded=True, hasScraped=True,
                     announceState=1, downloadCount=rng.randrange(600), isBackup=bool(j),
                     lastAnnouncePeerCount=rng.randrange(30), lastAnnounceTime=stamp,
                     lastAnnounceStartTime=stamp - 1, lastAnnounceTimedOut=False, scrapeState=1,
                     lastScrapeStartTime=stamp - 500, lastScrapeTime=stamp - 499,
                     lastScrapeTimedOut=False, nextAnnounceTime=stamp + 1800,
                     nextScrapeTime=stamp + 300, seederCount=rng.randrange(500),
                     leecherCount=rng.randrange(20), scrape=f"https://{host}/scrape")
    return rows


def project(rows, fields, phase, table):
    result = [list(fields)] if table else []
    for row in rows:
        values = {k: row[k] for k in fields}
        if phase and row["id"] <= 550:
            if "secondsSeeding" in values:
                values["secondsSeeding"] += 1
            if row["id"] == 10 and "errorString" in values:
                values["errorString"] = "Temporary tracker warning"
            if row["id"] <= 3:
                values["rateDownload"] += 500
                values["leftUntilDone"] -= 10000
        result.append(list(values.values()) if table else values)
    return response({"torrents": result})


class FixtureHandler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        srv = self.server
        req = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        method, args = req["method"], req.get("arguments", {})
        compressed = False
        if method == "session-get":
            body = response({"rpc-version": 17, "version": "loopback", "download-dir": "/data",
                             "alt-speed-enabled": False, "blocklist-enabled": False,
                             "speed-limit-up-enabled": False, "speed-limit-down-enabled": False})
        elif method == "free-space":
            body = response({"size-bytes": 5000000000})
        elif method == "torrent-get":
            fields = tuple(args["fields"])
            table = args.get("format") == "table"
            compressed = "gzip" in self.headers.get("Accept-Encoding", "")
            if "ids" in args:
                rows = [srv.rows[i - 1] for i in args["ids"]]
                raw = project(rows, fields, 0, table)
                size = len(raw)
                body = gzip.compress(raw, mtime=0) if compressed else raw
                srv.trace[-1]["extra_decoded"] += size
                srv.trace[-1]["extra_wire"] += len(body)
            else:
                body, size = srv.payload(fields, len(srv.events) % 2, table, compressed)
                srv.trace.append(dict(full="trackerStats" in fields, decoded=size,
                                      wire=len(body), extra_decoded=0, extra_wire=0))
                srv.events.append((clock(), cpu(srv.proc), len(body)))
        else:
            srv.unexpected.add(method)
            body = response({})
        self.send_response(200)
        if compressed:
            self.send_header("Content-Encoding", "gzip")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def benchmark(exe, srv, n, adaptive):
    def make_profile(port):
        ini = profile(port).replace("[Interface]", f"[Interface]\nAdaptiveTrackerRefresh={int(adaptive)}")
        for i in (10, 11, 12, 13, 14, 15, 17, 22):
            ini += f"Id{i}={i}\nVisible{i}=1\nWidth{i}=100\n"
        return ini

    srv.trace = []
    samples = run(exe.resolve(), srv, n, make_profile)
    if srv.unexpected:
        raise RuntimeError(srv.unexpected)
    for sample, trace in zip(samples, srv.trace[2:]):
        sample.update(trace)
        sample["decoded"] += trace["extra_decoded"]
        sample["wire"] += trace["extra_wire"]
    if not adaptive and any(not s["full"] for s in samples):
        raise RuntimeError("Fallback profile unexpectedly sent slim polls")
    fields = ("cpu_ms", "decoded", "wire", "stall_ms", "interval_ms")
    means = {k: round(statistics.mean(s[k] for s in samples), 2) for k in fields}
    peaks = sorted(s["stall_ms"] for s in samples)
    summary = dict(means, full=sum(s["full"] for s in samples),
                   median_peak_ms=round(statistics.median(peaks), 2), max_peak_ms=round(max(peaks), 2))
    print(exe.parent.name, "adaptive" if adaptive else "full", summary, flush=True)
    return dict(build=exe.parent.name, sha256=hashlib.sha256(exe.read_bytes()).hexdigest(),
                adaptive=adaptive, summary=summary, samples=samples)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", nargs="+", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--paired", action="store_true",
                        help="Measure two adaptive-capable builds in both modes, then in reverse order.")
    parser.add_argument("--samples", type=int, default=12)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if args.samples < 6 or args.samples % 6:
        parser.error("Use a multiple of six intervals to include complete refresh cycles.")
    if args.paired and (len(args.baseline) != 1 or not args.candidate):
        parser.error("--paired requires one baseline and one --candidate.")
    reports = []
    with ThreadingHTTPServer(("127.0.0.1", 0), FixtureHandler) as srv:
        srv.rows, srv.debug, srv.background = fixture(1877), None, True

        @lru_cache(maxsize=24)
        def payload(fields, phase, table, compress):
            raw = project(srv.rows, fields, phase, table)
            return (gzip.compress(raw, compresslevel=5, mtime=0) if compress else raw), len(raw)

        srv.payload = payload
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        try:
            runs = [(exe, False) for exe in args.baseline]
            if args.paired:
                runs.extend([(args.candidate, False), (args.candidate, True), (args.baseline[0], True)])
                runs += runs[::-1]
            elif args.candidate:
                runs.extend([(args.candidate, False), (args.candidate, True)])
            for exe, adaptive in runs:
                report = benchmark(exe, srv, args.samples, adaptive)
                if adaptive and report["summary"]["full"] != args.samples // 6:
                    raise RuntimeError("Unexpected tracker refresh cadence")
                reports.append(report)
                args.out.write_text(json.dumps(reports, indent=2) + "\n")
        finally:
            srv.shutdown()


if __name__ == "__main__":
    main()
