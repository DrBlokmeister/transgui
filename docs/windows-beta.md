# TransGUI 5.19.0b9 for Windows

Download `TransGUI-5.19.0b9-win32.zip` from the
[GitHub pre-release](https://github.com/DrBlokmeister/transgui/releases/tag/v5.19.0-beta.9)
and extract it into a new writable folder. It contains the 32-bit Windows
executable, the project's Win32 SSL libraries, translations, flags, license,
history and a clean portable configuration. The build is unsigned.

## Running the portable build

Keep the entire folder together, including `transgui.ini`. Launch
`transgui.exe` from that folder when ready. Portable mode uses the adjacent
INI file, which starts without connections, watches or credentials. Clipboard
link detection and automatic update checks are off. Keep the clean ZIP as a
spare. A configured folder may contain passwords and private paths. Use a
writable location outside synced folders for private settings.

The installed app stays available. A separate local profile still controls
the same remote torrents if connected to the same daemon.

To verify either download, run `Get-FileHash .\TransGUI-5.19.0b9-win32.zip`
or `Get-FileHash .\TransGUI-5.19.0b9-source.zip` in PowerShell. Compare the
result with the matching line in `TransGUI-5.19.0b9-SHA256SUMS.txt`.

## Changes in b9

Switching torrents clears the previous file and tracker rows before the next
reply arrives. Reordered tracker results are matched by ID. The tracker sidebar
uses host names and omits credentials, paths and query strings. Incomplete
file lists cannot enable file actions. Empty lists avoid redundant polling.

This build also corrects keyboard selection in empty lists, saved views on
similarly named connections, label filters after edits and resizing with
hidden Classic details. Bulk label edits recheck the selection after preview.

## Using b9

The default is the compact grid. Go to **View > Appearance > Classic layout**
to restore the old toolbar, row spacing and bottom details pane. Uncheck it to
return to the modern grid. The choice survives a restart. In Dutch the menu
item is **Uiterlijk > Klassieke indeling**. The two layouts remember their
splitter positions separately. **Appearance** also offers a side inspector,
comfortable rows and system, light or dark colors. Enable the details pane
to see the inspector. Use **View > Pin name column** to keep names in view.
Windows controls the appearance of native tabs, dialogs and the status bar.

Press **Ctrl+F** to search the local list. Plain text matches part of a name.
Combine rules with spaces and quote values containing spaces. Examples include

| Search | Matches |
| --- | --- |
| `status:complete ratio:<1 size:>10GB` | Completed torrents over 10 GB with a known ratio below 1 |
| `idle:>30d path:archive` | Torrents in matching folders with a last activity over 30 days ago |
| `label:"my label"` | An exact label, including the space |
| `label:none` | Torrents with a known, empty label list |
| `health:partial` | At least one successful and one failed announce |
| `failed:example.org` | A failed announce on a host containing example.org |
| `status:trouble` | Torrent errors and tracker failures |

- **View > Saved views** includes search help. Press **Ctrl+Shift+S** to save
  a search, sidebar filters, column order, widths and sort for the current
  connection. A saved group that disappears stays restrictive until cleared.
  These preferences can include private paths and are kept in the local INI.
- **View > Column presets** offers General, Transfers, Seeding and Tracker
  health. Save your own column sets without changing the current filters.
- **View > Tracker hosts** groups the latest announce results across the
  connection. Select a host to filter by its exact name, optionally limiting
  results to failures. A torrent with several trackers contributes multiple
  results. Search matches host names only.
- On RPC 16 or newer the label editor supports adding, removing and replacing
  labels. It previews the changes and groups equal outcomes into requests.
  Bulk moves and removals show names, folders and total sizes before confirmation.
- **View > Transfer history** charts raw download and upload rates for all
  torrents or the selected torrent, including samples before it was selected.
  The client keeps up to 360 polls, fewer when many torrents transfer at once.
  **View > Activity log** shows up to 500 events for the current connection.
  Disconnecting clears the graphs and log. Neither is written to disk.

## How refreshes work

- b5 applies search and sidebar changes locally. File progress is patched
  in place and the pieces display is reused. Start, stop, verify, reannounce,
  priority, queue and move requests run on the RPC worker. A move checks only
  the captured IDs. The client discards stale details after selection changes.
- b6 requests the fields used for local search even when their columns are
  hidden. b7 adds the layout and appearance controls. b8 preserves the top
  visible torrent by ID across a membership refresh when possible.
- On RPC 16 and later, b8 usually omits the large tracker statistics arrays.
  It still requests transfer data, errors, paths and labels on every poll.
  A separate read updates trackers for the focused torrent and for status
  or error changes. Other tracker results, including unchanged warnings,
  can lag until the next full poll. The client requests a full list every
  sixth poll or at the first poll after 30 seconds, whichever comes first.
  It also reconciles after reconnects, commands, membership or schema changes,
  missing targets and changes involving more than 64 targets. Older RPC
  versions continue with full polling. To disable adaptive polling, close
  the app, put `AdaptiveTrackerRefresh=0` under `[Interface]` in its INI,
  and reopen it. The Classic switch affects layout independently.
- Initial connection, adding a paused torrent for file inspection, removal,
  rename and some property edits still use synchronous RPC. Slow replies can
  delay those operations. New UI strings have Dutch translations. Other
  language files can show the English fallback.

## Earlier changes

- b2 compares the complete torrent response on the RPC thread. Only accepted
  responses advance the comparison baseline. Reconnecting starts with a new
  baseline. The GUI patches changed cells, redraws changed rows and preserves
  the focused torrent when sorting. A change to the list structure, filters,
  group membership or status can trigger a full grid rebuild.
- The RPC worker also handles destination space checks. The newest request
  supersedes earlier ones. Closing the dialog unregisters its callback.
  Disconnect waits for the worker before freeing its HTTP connection.
- b3 compares response bytes before parsing, reuses identical list responses
  and transfers ownership of table values during conversion. It maintains
  totals incrementally and skips tracker and group processing for transfer-only
  updates to active downloads and seeds. Each poll still retrieves the list.
  Folder paths are requested so moves from other clients appear.
- b4 skips redundant grid color assignments that caused full repaints.
  Seeding-time-only changes update the model and grid counter directly.
  Hidden values remain current. A seeding-time sort still reorders the list,
  and pending speed samples continue through the usual averaging path.
- On RPC 16 and later, b4 compares list table cells with the cached objects by
  column position. It checks the header, row widths and IDs before transferring
  changed JSON values. A new projection, a reordered list or a full refresh
  takes the full conversion path. If the GUI declines a merged response, the
  worker discards both the object and byte baselines and rebuilds on retry.
  Other RPC calls keep their existing object interface.
- Ctrl-click combines individual filters. Shift-click selects a range. Values
  within a group are alternatives. Different groups and the search box narrow
  the result together. For example, two folders and one label show matching
  torrents from either folder. Select **All torrents** to clear the sidebar.
  Group selections follow their full values across refreshes.

## Local validation

Run these commands from the inner `transgui` repository in PowerShell.
The tested toolchain is Lazarus 4.8 and Free Pascal 3.2.2 for i386 Windows.
The GUI regression program needs the Lazarus-generated form resources.
The Python tools use the standard library on Windows.

```powershell
.\scripts\run-unit-tests.ps1
New-Item -ItemType Directory -Force Release\rebuild | Out-Null
& C:\lazarus\lazbuild.exe -B transgui.lpi --lazarusdir=C:\lazarus '--opt=-O2 -Xs -g- -oRelease\rebuild\transgui.exe'
python tools/gui_smoke.py
```

The smoke harness launches a separate program using the real forms and a
temporary profile. It tests both object and table RPC replies, Ctrl and Shift
selection, search, dynamic sort, hidden seeding counters, speed averaging,
a declined refresh and retry, worker-to-grid updates, changing labels,
tracker counts, verification progress, group insertion and removal, delayed
free-space replies, closing a form and reconnecting. It also checks saved
filters, tracker probes, UI layouts, history, a 1,000-file tree, delayed
commands, command failures and transfer-list changes. It saves synthetic
previews under `Release/TransGUI-5.19.0b9-screens/` and prints interaction
timings. To check the Windows download, put the ZIP and its
extracted folder under `Release/` and run `.\scripts\verify-windows-beta.ps1`.

The archive verifier checks the version, runtime files, language set and
clean portable settings. It compares all archived runtime files to the
staged copies and prints SHA-256 hashes. Publishing and signing are separate.

## Measuring b9

Run the following command with a local b8 reference and the b9 build.
The loopback fixture uses RPC 17, 1,877 torrents and two trackers per torrent.
One hundred stable warnings and one intermittent warning exercise the
difference between unchanged errors and changes requiring a tracker lookup.

```powershell
python tools/poll_benchmark.py Release/TransGUI-5.19.0b8-win32/transgui.exe --candidate Release/TransGUI-5.19.0b9-win32/transgui.exe --samples 12 --out Release/b9-polling.json
```

Both builds run with full polling before b9 runs with adaptive polling.
Add `--paired` to measure both modes for both builds in forward and
reverse order. The b8 baseline was a local test build. To compare b9
against itself in the two modes, pass the b9 executable in both positions.
Use the mean over complete cycles for bytes and CPU to account for the
occasional full poll. The list byte counts include targeted tracker probes
and exclude other RPCs and HTTP headers. Review the cadence for unexpected
pairs of partial and full requests before comparing results.

### Paired results on Windows

The following values cover two 12-interval runs per configuration, after
two warm-up intervals per launch. The test ran the sequence in both
directions. CPU time and compressed response bytes are means per interval.
The UI column shows the median of each interval's longest message delay.

| Build and mode | CPU time | Compressed bytes | UI delay |
| --- | ---: | ---: | ---: |
| b8 full | 222 ms | 265,483 | 25.9 ms |
| b9 full | 234 ms | 265,483 | 26.7 ms |
| b8 adaptive | 154 ms | 91,757 | 25.9 ms |
| b9 adaptive | 148 ms | 91,757 | 26.9 ms |

Adaptive polling in b9 sent four full requests over 24 measured intervals
and reduced compressed list response bytes by 65% relative to b9 full
polling. The two versions sent the same amount of data in each mode.
Full polling used about 6% more CPU time in b9 than in b8 in this run.
The longest observed delay in b9 adaptive mode was 69 ms. Timing varies
with background load. These measurements cover a synthetic Windows client
workload and say little about performance on other machines or networks.

## Earlier Windows comparisons

```powershell
python tools/gui_benchmark.py 'C:\Program Files\Transmission Remote GUI\transgui.exe' Release/TransGUI-5.19.0b3-win32/transgui.exe Release/TransGUI-5.19.0b4-win32/transgui.exe --samples 10 --active 10 0 1765 --out Release/repeat.json
```

The benchmark starts each program with a fresh `--home` pointed at a temporary
loopback server. It uses no existing profile or live server. It returns the
same synthetic RPC 15 object payload to every build, including optional
columns, one tracker per torrent and a label. The first two intervals warm
up the UI. Downloads alternate between two speed and remaining-byte values.
The unchanged workload has zero transfer rates. The name column is the sort
key, the detail pane is closed and the requested refresh interval is one second.

A Windows WM_NULL probe samples GUI responsiveness approximately every 2 ms.
For each response interval the report takes the slowest observed probe. The
headline pause is the median of those maxima. It is an estimate of UI stalls,
not a measurement of download throughput, network latency or frame time.
Process CPU is sampled from GetProcessTimes and has coarse resolution.
The interval includes the configured one-second wait. Synthetic timings
vary with machine load. The live daemon, saved settings, HTTPS, real torrent
actions, and long-running use remain outside this test.

For diagnostic builds add `-dTRANSGUI_TIMING` to the Lazarus options and
pass `--debug-log Release/gui-timing.log` to the benchmark with that build
alone. Normal builds omit diagnostic output.

## Optional read-only comparison for earlier builds

From the repository, run the following command only when a live comparison
is intended. It requires an installed 5.18 client, both portable builds,
and a saved direct LAN connection.

```powershell
python tools/live_gui_benchmark.py --b4
```

The command writes aggregate timing samples to `Release/b4-live.json`.
It runs installed, b3, b4, then b4, b3, installed. Each launch uses a
temporary profile with the saved list layout, sort, refresh and averaging
settings. Watch folders, clipboard handling and update checks are disabled.
A local authenticated relay permits only session-get, session-stats,
free-space and torrent-get. Do not copy the installed configuration into
a portable package. The harness keeps RPC replies and real credentials
out of the results. It drops two warm-up intervals per launch and reports
four measured intervals per launch. The clients run sequentially, so
background load and active transfers can vary between runs.
