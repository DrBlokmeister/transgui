procedure TestTrackerPoll;

  function Tracker(Seeds: Integer): TJSONObject;
  begin
    Result:=TJSONObject.Create(['announce', 'https://tracker.invalid/announce',
      'announceState', 1, 'hasAnnounced', True, 'lastAnnounceSucceeded', True,
      'lastAnnounceResult', 'Success', 'seederCount', Seeds, 'leecherCount', 1]);
  end;

var
  Prev, Table, Detail: TJSONArray;
  Probe: TTrackerProbe;
  D: TTorrentDelta;
  I: Integer;
  Cached: TJSONData;
begin
  Prev:=TJSONArray.Create;
  Table:=TJSONArray.Create;
  Detail:=TJSONArray.Create;
  Probe:=TTrackerProbe.Create;
  try
    Table.Add(TJSONArray.Create(['id', 'errorString', 'status', 'secondsSeeding', 'downloadDir']));
    for I:=1 to 5 do begin
      Prev.Add(TJSONObject.Create(['id', I, 'errorString', '', 'status', 6, 'trackerStats',
        TJSONArray.Create([Tracker(I)]), 'secondsSeeding', 60, 'downloadDir', '/a']));
      Table.Add(TJSONArray.Create([I, '', 6, 61, '/a']));
    end;
    Cached:=Prev.Objects[4].Arrays['trackerStats'];
    Prev.Objects[2].Strings['errorString']:='cleared';
    Table.Arrays[2].Strings[1]:='new error';
    Table.Arrays[4].Integers[2]:=0;
    Table.Arrays[5].Strings[4]:='/b';
    Check(Probe.Prepare(Prev, Table, 1) and (Probe.Ids.Count = 4), 'selected, new/old errors and status change');
    Check(not Probe.Matches(Detail), 'incomplete tracker probe');
    for I:=4 downto 1 do
      Detail.Add(TJSONObject.Create(['id', I, 'trackerStats', TJSONArray.Create([Tracker(10 + I)])]));
    Detail.Objects[0].Integers['id']:=7;
    Check(not Probe.Matches(Detail), 'unexpected tracker id');
    Detail.Objects[3].Integers['id']:=4;
    Check(Probe.Matches(Detail), 'unordered tracker result');
    Detail.Objects[0].Arrays['trackerStats'].Add(42);
    Check(not Probe.Matches(Detail), 'non-object tracker accepted');
    Detail.Objects[0].Arrays['trackerStats'].Delete(1);
    Detail.Objects[0].Arrays['trackerStats'].Objects[0].Delete('announceState');
    Check(not Probe.Matches(Detail), 'incomplete tracker accepted');
    Detail.Objects[0].Arrays['trackerStats'].Clear;
    Check(Probe.Matches(Detail), 'trackerless torrent rejected');
    Detail.Objects[0].Arrays['trackerStats'].Add(Tracker(11));
    Check(Probe.Matches(Detail), 'restored tracker result');
    Table.Arrays[0].Exchange(1, 2);
    Check(not MergeTorrentTable(Prev, Table, D, True), 'invalid slim schema');
    Table.Arrays[0].Exchange(1, 2);
    Check(MergeTorrentTable(Prev, Table, D, True) and D.SeedingOnly[0], 'slim table patch');
    Probe.Apply(Prev, Detail, D);
    Detail.Clear;
    Check((D.Count = 5) and not D.SeedingOnly[0] and not D.TransferOnly[0], 'tracker change ignored');
    Check((Prev.Objects[0].Arrays['trackerStats'].Objects[0].Integers['seederCount'] = 11) and
      (Prev.Objects[3].Arrays['trackerStats'].Objects[0].Integers['seederCount'] = 14),
      'tracker data ownership or ordering');
    Check((Prev.Objects[4].Arrays['trackerStats'] = Cached) and
      (Prev.Objects[4].Strings['downloadDir'] = '/b') and
      (Prev.Objects[4].Integers['secondsSeeding'] = 61), 'stale counter or path after skipped column');
    FreeAndNil(Probe);
    Probe:=TTrackerProbe.Create;
    Table.Delete(5);
    Check(not Probe.Prepare(Prev, Table, 0), 'membership change did not force a full response');
    Prev.Clear;
    Table.Clear;
    Table.Add(TJSONArray.Create(['id', 'errorString', 'status']));
    for I:=1 to 100 do begin
      Prev.Add(TJSONObject.Create(['id', I, 'errorString', 'warning', 'status', 6]));
      Table.Add(TJSONArray.Create([I, 'warning', 6]));
    end;
    Check(Probe.Prepare(Prev, Table, 77) and (Probe.Ids.Count = 1) and
      (Probe.Ids.Integers[0] = 77), 'persistent errors forced repeated full polls');
    Table.Arrays[1].Items[0]:=TJSONString.Create('malformed');
    Check(not Probe.Prepare(Prev, Table, 77), 'non-numeric ID accepted');
    Table.Arrays[1].Items[0]:=TJSONIntegerNumber.Create(1);
    for I:=1 to 65 do Table.Arrays[I].Strings[1]:='';
    Check(not Probe.Prepare(Prev, Table, 77), 'broad change did not force reconciliation');
    Prev.Clear;
    Table.Clear;
    Check(not Probe.Prepare(Prev, Table, 0) and (Probe.Ids = nil), 'old probe reused after empty table');
  finally
    Probe.Free;
    Detail.Free;
    Table.Free;
    Prev.Free;
  end;
end;
