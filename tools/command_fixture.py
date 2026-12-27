"""Synthetic command responses for the disposable GUI smoke daemon."""
import json
import time
from pathlib import Path

from gui_benchmark import response


class CommandFixture:
    def __init__(self, home):
        self.home = Path(home)
        self.calls = []
        self.probes = 0

    def __call__(self, method, args):
        ids = args.get("ids")
        if method == "torrent-get" and ids and args.get("fields") == ["id", "downloadDir"]:
            self.probes += 1
            self.calls.append(("probe", ids))
            # A matching path on the wrong ID must not confirm the move.
            rows = [{"id": i, "downloadDir": "/new/"} for i in ([9, 3] if self.probes == 1 else [4, 3])]
            return response({"torrents": rows})
        if method == "torrent-get" and ids and "priorities" in args.get("fields", []):
            if ids == [6]:
                (self.home / "slow-files").touch()
                time.sleep(0.25)
            row = {"id": ids[0], "downloadDir": "/data", "priorities": [0], "wanted": [1],
                   "files": [{"name": "sample.bin", "length": 1000, "bytesCompleted": 500}]}
            if ids == [8]:
                row["priorities"] = []
                (self.home / "partial-files").touch()
            rows = [list(row), list(row.values())] if args.get("format") == "table" else [row]
            return response({"torrents": rows})
        if method in {"torrent-start", "torrent-stop", "torrent-set-location"}:
            self.calls.append((method, ids))
            if method == "torrent-start":
                time.sleep(0.3)
            if method == "torrent-stop":
                return json.dumps({"result": "synthetic rejection"}).encode()
            return response({})
        return None

    def check(self):
        expected = [("torrent-start", [2]), ("torrent-stop", [5]),
                    ("torrent-set-location", [3, 4]), ("probe", [3, 4]), ("probe", [3, 4])]
        if self.calls != expected:
            raise RuntimeError(f"Unexpected command sequence: {self.calls}")
