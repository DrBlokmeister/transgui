"""Instrument isolated copies of the beta sources for synthetic RPC 15 trials."""
from pathlib import Path
import json
import re
import statistics
import subprocess
import threading
import zipfile
import tempfile
import sys
import ctypes
from http.server import ThreadingHTTPServer

import gui_benchmark as gui

root = Path(__file__).resolve().parents[1]
folder = root / "Release" / "sparse-diagnostics"
folder.mkdir(parents=True, exist_ok=True)
freq = ctypes.c_longlong()
ctypes.windll.kernel32.QueryPerformanceFrequency(ctypes.byref(freq))


def prepare(v):
    target = Path(tempfile.mkdtemp(dir=folder, prefix=v+"-paint-"))
    with zipfile.ZipFile(root / f"Release/TransGUI-5.19.0{v}-source.zip") as src:
        src.extractall(target)
    repo = target / "transgui"
    perf = repo / "performance.pas"
    code = perf.read_text().replace("  LCLProc;", "  Windows, LazLogger;").replace("  LazLogger;", "  Windows, LazLogger;")
    code = code.replace("procedure TimingLog(const MessageText: string);\nbegin",
                        "{$ifdef TRANSGUI_TIMING}\nfunction Stamp: Int64;\nbegin QueryPerformanceCounter(Result); end;\n{$endif}\n\nprocedure TimingLog(const MessageText: string);\nbegin")
    code = code.replace("  DebugLn('[timing] ' + MessageText);", "  DebugLn('[qpc] ' + IntToStr(Stamp) + ' ' + MessageText);")
    perf.write_text(code, newline="\n")
    rpc = repo / "rpc.pas"
    s = rpc.read_text()
    for old, new in [
        ("      FDelta:=Default(TTorrentDelta);", "      TimingLog('compare_start');\n      FDelta:=Default(TTorrentDelta);"),
        ("      SynchronizeStarted:=TimingStart;", "      TimingLog('compare_end ' + IntToStr(FDelta.Count));\n      SynchronizeStarted:=TimingStart;"),
        ("    FApplied:=MainForm.FillTorrentsList(ResultData as TJSONArray, FDelta);",
         "    begin\n      TimingLog('fill_start');\n      FApplied:=MainForm.FillTorrentsList(ResultData as TJSONArray, FDelta);\n      TimingLog('fill_end');\n    end;"),
        ("        FPrevious.Free;", "        TimingLog('dispose_start');\n        FPrevious.Free;\n        TimingLog('dispose_end');"),
        ("            ParseStarted:=TimingStart;", "            TimingLog('parse_start');\n            ParseStarted:=TimingStart;"),
        ("            obj:=jp.Parse;", "            obj:=jp.Parse;\n            TimingLog('parse_end');"),
        ("        Http.Document.Position:=0;", "        Http.Document.Position:=0;\n        TimingLog('body');"),
    ]:
        if s.count(old) != 1:
            raise ValueError(old)
        s = s.replace(old, new)
    rpc.write_text(s, newline="\n")
    grid = repo / "vargrid.pas"
    g = grid.read_text().replace("uses Variants, Math, GraphType,", "uses Performance, Variants, Math, GraphType,")
    g = g.replace("    procedure DrawRow(aRow: Integer); override;", "    procedure Paint; override;\n    procedure DrawRow(aRow: Integer); override;")
    g = g.replace("procedure TVarGrid.DrawRow(aRow: Integer);", """procedure TVarGrid.Paint;
begin
  if Name = 'gTorrents' then TimingLog('paint_start');
  inherited Paint;
  if Name = 'gTorrents' then TimingLog('paint_end');
end;

procedure TVarGrid.DrawRow(aRow: Integer);""")
    g = g.replace("procedure TVarGrid.Paint;\nbegin", "var PaintedRows: Integer;\nprocedure TVarGrid.Paint;\nbegin\n  PaintedRows:=0;")
    g = g.replace("  // Draw columns in this row", "  Inc(PaintedRows);\n  // Draw columns in this row")
    g = g.replace("TimingLog('paint_end');", "TimingLog(Format('paint_end rows %d top %d clip %d of %d', [PaintedRows,TopRow,Canvas.ClipRect.Bottom-Canvas.ClipRect.Top,ClientHeight]));")
    g = g.replace("procedure TVarGrid.RefreshDataRow(Index: Integer);\nbegin", "procedure TVarGrid.RefreshDataRow(Index: Integer);\nbegin\n  if Name='gTorrents' then TimingLog('patch ' + IntToStr(Index));")
    g = g.replace("    c:=FSortColumn;", "    if Name='gTorrents' then TimingLog('grid_sort');\n    c:=FSortColumn;")
    grid.write_text(g, newline="\n")
    if "--region" in sys.argv:
        main = repo / "main.pas"
        code = main.read_text(encoding="utf-8")
        i = code.index("function TMainForm.FillTorrentsList")
        j = code.index("procedure TMainForm.FillPeersList", i)
        part = code[i:j]
        for marker in ["OldId:=RpcObj.CurTorrentId;", "gTorrents.Enabled:=True;", "lvFilter.Enabled:=True;",
                       "gTorrents.Color:=clWindow;", "lvFilter.Color:=clWindow;", "edSearch.Color:=clWindow;",
                       "    PatchGrid;", "    if Resort then gTorrents.Sort;", "  CheckStatus;",
                       "  StatusBar.Panels[2].Text:=Format(sUpSpeed, [GetHumanSize(UpSpeed, 1)]) + ' (' + ss + ')';",
                       "  Result:=True;\n  DetailsUpdated;"]:
            part = part.replace(marker, marker + "\n  TimingLog('region " + marker.strip().split(";")[0].split(":")[0] +
                                " ' + BoolToStr(Windows.GetUpdateRect(gTorrents.Handle, nil, False), True));")
        main.write_text(code[:i] + part + code[j:], encoding="utf-8", newline="\n")
    if "--guard" in sys.argv:
        main = repo / "main.pas"
        code = main.read_text(encoding="utf-8")
        assert code.count("  gTorrents.Color:=clWindow;") == 1
        code = code.replace("  gTorrents.Color:=clWindow;", "  if gTorrents.Color <> clWindow then gTorrents.Color:=clWindow;")
        main.write_text(code, encoding="utf-8", newline="\n")
    return repo


def build_file(v):
    variant = "guard" if "--guard" in sys.argv else "region" if "--region" in sys.argv else "timed"
    return folder / f"{v}-{variant}-folder.txt"


def build(v):
    repo = prepare(v)
    with (folder / f"{v}-build.log").open("w") as log:
        subprocess.run([r"C:\lazarus\lazbuild.exe", "-B", "transgui.lpi", r"--lazarusdir=C:\lazarus",
                        r"--opt=-O2 -Xs -g- -dTRANSGUI_TIMING -o.\transgui.exe"], cwd=repo,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
    build_file(v).write_text(repo.parent.name)


def collect(label, seq, srv, n):
    version = label[:2]
    instrumented = label.endswith("-trace")
    if instrumented:
        exe = folder / build_file(version).read_text() / "transgui/transgui.exe"
        suffix = "-fixed" if "--fixed-rate" in sys.argv else ""
        if "--region" in sys.argv:
            suffix = "-region"
        if "--guard" in sys.argv:
            suffix = "-guard"
        srv.debug = folder / f"{label}-paint-{seq}{suffix}.log"
        if not exe.exists():
            exe = exe.parent / "units" / "transgui.exe"
    else:
        exe = root / f"Release/TransGUI-5.19.0{version}-win32/transgui.exe"
        srv.debug = None
    samples = gui.run(exe, srv, n)
    if instrumented:
        marks = [(int(t)/freq.value, tag) for t, tag in
                 re.findall(r"\[qpc\] (\d+) (\w+)", srv.debug.read_text(errors="ignore"))]
        for i, sample in enumerate(samples, 2):
            start = srv.events[i][0]
            m = {}
            paints = []
            for t, key in marks:
                if start <= t < start + 0.9:
                    ms = (t-start)*1000
                    m.setdefault(key, ms)
                    if key == "paint_start":
                        begin = ms
                    elif key == "paint_end":
                        paints.append((begin, ms))
            a, b = max(paints, key=lambda p:p[1]-p[0], default=(0, 0))
            peak = sample["peak_start"]
            overlap = max(0, min(b, peak+sample["stall_ms"]) - max(a, peak))
            sample.update(paints=len(paints), paint_start=round(a, 3), paint_ms=round(b-a, 3), overlap_ms=round(overlap, 3))
            for name in ("parse", "compare", "fill", "dispose"):
                sample[name+"_ms"] = round(m[name+"_end"]-m[name+"_start"], 3)
                sample[name+"_start"] = round(m[name+"_start"], 3)
    print(label, {k: round(statistics.median(x[k] for x in samples), 3) for k in samples[0]}, flush=True)
    return dict(build=label, samples=samples)


if __name__ == "__main__":
    if ("--guard" in sys.argv or "--region" in sys.argv) and not ({"--build", "--trace"} & set(sys.argv)):
        sys.exit("Use --build or --trace for diagnostic copies")
    if "--build" in sys.argv:
        for version in (("b3",) if "--region" in sys.argv else ("b2", "b3")):
            build(version)
        sys.exit()
    with ThreadingHTTPServer(("127.0.0.1", 0), gui.Handler) as srv:
        srv.background = True
        srv.version = 15
        srv.payloads = {False: [gui.data(1765, 10, p, False) for p in (0, 1)]}
        if "--fixed-rate" in sys.argv:
            # Progress still changes on ten rows. Keep aggregate speed and its display constant.
            srv.payloads[False][1] = srv.payloads[False][1].replace(b'"rateDownload":10500', b'"rateDownload":10000')
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        results = []
        try:
            order = ["b2-trace", "b3-trace"] if "--trace" in sys.argv else ["b3", "b2", "b2", "b3"]
            filename = "traces.json" if "--trace" in sys.argv else "results.json"
            if "--trace" in sys.argv and "--reverse" in sys.argv:
                order.reverse()
                filename = "traces-reverse.json"
            if "--fixed-rate" in sys.argv:
                filename = "fixed-" + filename
            if "--region" in sys.argv:
                order = ["b3-trace"]
                filename = "region.json"
            if "--guard" in sys.argv:
                filename = "guard.json"
            for seq, label in enumerate(order):
                results.append(collect(label, seq, srv, 8))
                (folder / filename).write_text(json.dumps(results, indent=2))
        finally:
            srv.shutdown()
