"""Run the Lazarus GUI regression program with a disposable loopback daemon."""
import json
import shutil
import subprocess
import tempfile
import threading
from http.server import ThreadingHTTPServer
from pathlib import Path

from gui_benchmark import Handler, data, profile, response
from command_fixture import CommandFixture

root = Path(__file__).resolve().parents[1]
output = root / "units" / "gui-tests"
output.mkdir(parents=True, exist_ok=True)
laz = Path(r"C:\lazarus")
compiler = laz / r"fpc\3.2.2\bin\i386-win32\fpc.exe"
paths = ["lcl/units/i386-win32/win32", "lcl/units/i386-win32",
         "components/lazutils/lib/i386-win32", "packager/units/i386-win32",
         "components/freetype/lib/i386-win32"]
subprocess.run([compiler, "-MObjFPC", "-B", "-O2", "-gl", "-Sa", "-vw", "-dLCL", "-dLCLwin32",
                "-Fu.", "-Fusynapse/source/lib", "-Fi.", "-Fisynapse/source/lib",
                *["-Fu" + str(laz / p) for p in paths], "-FU" + str(output), "-FE" + str(output),
                "tests/test_gui.lpr"], cwd=root, check=True)
class PollReplies:
    """Let the real worker see a changed reply while the grid declines an update."""
    def __init__(self, home):
        self.home = Path(home)
        self.initial = {}
        self.probes = 0
        self.fallback = False
        self.changed = {}
        self.next_tick = {}
        for table in (False, True):
            self.initial[table] = data(30, 10, 0, table)
            reply = json.loads(self.initial[table])
            rows = reply["arguments"]["torrents"]
            if table:
                rows[30][rows[0].index("secondsSeeding")] = 777
            else:
                rows[29]["secondsSeeding"] = 777
            self.changed[table] = json.dumps(reply).encode()
            if table:
                rows[30][rows[0].index("secondsSeeding")] = 888
                rows[29][rows[0].index("uploadRatio")] = 4.25
            else:
                rows[29]["secondsSeeding"] = 888
                rows[28]["uploadRatio"] = 4.25
            self.next_tick[table] = json.dumps(reply).encode()

    def poll(self, method, args):
        if method != 'torrent-get' or srv.version < 16:
            return None
        fields = args.get('fields', [])
        if 'ids' in args and fields == ['id', 'trackerStats']:
            self.probes += 1
            if self.probes == 1:
                return response({'torrents': []})  # A missed target requires full reconciliation.
            rows = json.loads(self[False][0])['arguments']['torrents']
            selected = []
            for i in args['ids']:
                trackers = rows[i-1]['trackerStats']
                trackers[0]['seederCount'] = 481
                selected.append({'id': i, 'trackerStats': trackers})
            return response({'torrents': selected})
        if 'ids' not in args and 'rateDownload' in fields:
            if 'trackerStats' in fields:
                if self.probes == 1:
                    self.fallback = True
                return None
            rows = json.loads(self[True][0])['arguments']['torrents']
            omit = rows[0].index('trackerStats')
            for row in rows:
                del row[omit]
            return response({'torrents': rows})
        return None

    def __getitem__(self, table):
        if (self.home / "next-tick").exists():
            return [self.next_tick[table]] * 2
        if (self.home / "tick").exists():
            (self.home / "sent").touch()
            return [self.changed[table]] * 2
        return [self.initial[table]] * 2


with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as srv:
    srv.proc = None
    srv.events = []
    srv.unexpected = set()
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        for srv.version in (15, 16):
            with tempfile.TemporaryDirectory(prefix="transgui-smoke-") as home:
                srv.payloads = PollReplies(home)
                commands = CommandFixture(home)
                srv.command_reply = lambda method, args: srv.payloads.poll(method, args) or commands(method, args)
                print("RPC", srv.version, flush=True)
                settings = profile(srv.server_port)
                if srv.version == 15:
                    settings += "[Appearance]\nClassic=1\n"
                (Path(home) / "test_gui.ini").write_text(settings)
                subprocess.run([output / "test_gui.exe", "--home=" + home],
                               cwd=output, check=True, timeout=45)
                if srv.version == 16:
                    version = (root / "VERSION.txt").read_text().strip()
                    images = root / "Release" / ("TransGUI-" + version + "-screens")
                    images.mkdir(parents=True, exist_ok=True)
                    for sample in Path(home).glob("*.png"):
                        shutil.copyfile(sample, images / sample.name)
                commands.check()
                if srv.version == 16 and (not srv.payloads.fallback or srv.payloads.probes < 2):
                    raise RuntimeError("Missing recovery after incomplete tracker result")
                if srv.unexpected:
                    raise RuntimeError(srv.unexpected)
    finally:
        srv.shutdown()
