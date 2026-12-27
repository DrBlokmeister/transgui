program TestSmartViews;

{$mode objfpc}{$H+}

uses
  Classes, SysUtils, IniFiles, fpjson, LazUTF8, SearchCache, SmartViews, TorrentFilter;

procedure Check(OK: Boolean; const Msg: string);
begin
  if not OK then raise Exception.Create(Msg);
end;

procedure TestSearch;
const
  AsOf = 1750000000;
var
  Row: TSearchRow;
  Data: TSearchData;
  Query: TSmartQuery;
  Hosts: TStringList;
  Cached: TSearchRows;

  procedure Expect(const S: string; Expected: Boolean);
  begin
    CompileSearch(Query, S, AsOf);
    Check(MatchSearch(Query, Row, Data) = Expected, 'Unexpected match for ' + S);
  end;

begin
  Row:=Default(TSearchRow);
  Data:=Default(TSearchData);
  Row.UpperName:=UTF8UpperCase('Sample file 2026');
  Data.Ratio:=0.75;
  Data.Size:=11000000000;
  Data.LastActive:=AsOf - 31 * 86400;
  Data.Path:='/data/Archive';
  Data.Status:=[stComplete, stSeeding];
  Check(TrackerHost('https://user:pw@tracker.invalid:80/token') = 'tracker.invalid', 'host with user information');
  Check(TrackerHost('https://tracker.invalid?private=value') = 'tracker.invalid', 'tracker query');
  Check(TrackerHost('udp://[2001:db8::1]:8080/announce') = '[2001:db8::1]', 'IPv6 authority');
  Expect('Sample file', True);
  Expect('Sample 2026', False);
  Expect('label:none', False);
  Expect('status:trouble', False);
  Expect('ratio:<1 size:>10GB idle:>30d', True);
  Expect('size:>=11GB ratio:<=0.75', True);
  Expect('size:>11GB', False);
  Expect('size:>11GiB', False);
  Expect('size:>11ZiB', False);
  Expect('status:complete idle:>4w path:ARCHIVE', True);
  Expect('idle:<745h', True);
  Expect('idle:>744h', False);
  Expect('ratio:>oops', False);
  Expect('status:active', False);
  Expect('status:seeding status:inactive', True);
  Data.LastActive:=0;
  Data.Ratio:=-1;
  Expect('ratio:<1', False);
  Expect('idle:>1d', False);
  Row.Labels:=TJSONArray.Create;
  Row.Trackers:=TJSONArray.Create;
  try
    Expect('label:none', True);
    Row.Labels.Add('With spaces');
    Row.Labels.Add('label,one');
    Expect('label:none', False);
    Expect('label:"with spaces" name:"file 2026"', True);
    Expect('label:label,one', True);
    Expect('label:label', False);
    Row.Labels.Clear;
    Row.Labels.Add('one, two');
    Expect('label:one', False);
    Check(Query.Dynamic, 'A label-only query must recheck changed structured labels');
    Row.Labels.Strings[0]:='one';
    Row.Labels.Add('two');
    Check(MatchSearch(Query, Row, Data), 'Identically rendered labels must match by value');
    Row.Trackers.Add(TJSONObject.Create(['announce', 'http://user:pw@tracker.invalid:80/token',
      'hasAnnounced', False, 'lastAnnounceSucceeded', False]));
    Expect('health:pending', True);
    Check(not TrackerIssue(Row), 'Pending tracker marked as failed');
    Expect('tracker:token', False);
    Expect('tracker:user', False);
    Row.Trackers.Objects[0].Booleans['hasAnnounced']:=True;
    Expect('health:failed', True);
    Row.Trackers.Add(TJSONObject.Create(['announce', 'https://other.invalid/private',
      'hasAnnounced', True, 'lastAnnounceSucceeded', True]));
    Expect('tracker:other.invalid health:partial', True);
    Expect('health:issues', True);
    Expect('failed:=tracker.invalid', True);
    Expect('failed:=other.invalid', False);
    Expect('tracker:=invalid', False);
    SetLength(Cached, 1);
    Cached[0]:=Row;
    Hosts:=TrackerHosts(Cached);
    try
      Check((Hosts.Count = 2) and (Hosts[0] = 'tracker.invalid') and
        (TTrackerResults(Hosts.Objects[0]).Counts[tsFailed] = 1) and
        (TTrackerResults(Hosts.Objects[1]).Counts[tsWorking] = 1), 'host summary');
    finally
      Hosts.Free;
    end;
    Expect('health:failed', False);
    Expect('status:trouble', True);
    Check(TrackerIssue(Row) and (TrackerHealth(Row) = '1/2 failed'), 'Partial failure');
    Row.Trackers.Objects[0].Booleans['lastAnnounceSucceeded']:=True;
    Expect('health:ok', True);
    Expect('status:trouble', False);
    Include(Data.Status, stError);
    Expect('status:trouble', True);
  finally
    Row.Trackers.Free;
    Row.Labels.Free;
  end;
end;

procedure TestViews;
const
  SharedSection = 'SavedViews.Office.1';
var
  Keys, Loaded: TSmartKeyList;
  Text: string;
  Settings: TMemIniFile;
  IDs: TStringList;
begin
  SetLength(Keys, 2);
  Keys[0].Kind:=gkLabel;
  Keys[0].Value:='label,one"two';
  Keys[1].Kind:=gkFolder;
  Keys[1].Value:='/data/archive,1';
  Check(DecodeView(EncodeView('label:"one two"', Keys), Text, Loaded), 'Saved view parse');
  Check((Length(Loaded) = 2) and (Loaded[0].Kind = gkLabel) and
    (Loaded[0].Value = Keys[0].Value) and (Loaded[1].Value = Keys[1].Value) and
    (Text = 'label:"one two"'), 'Saved view round trip');
  Check(not DecodeView('["", [0, "9"]]', Text, Loaded), 'Invalid status accepted');
  Check(not DecodeView('["", [4, "x"]]', Text, Loaded), 'Invalid group accepted');
  Check(not DecodeView('["", [1.2, "x"]]', Text, Loaded), 'Fractional group rounded');
  Check(not DecodeView('["", [4294967297, "x"]]', Text, Loaded), 'Large group narrowed');
  Check(not DecodeView('bad data', Text, Loaded), 'Invalid view accepted');
  Settings:=TMemIniFile.Create('');
  IDs:=TStringList.Create;
  try
    Settings.WriteString(SharedSection, 'Filters', '["status:active"]');
    Settings.WriteInteger(SharedSection, 'Width0', 330);
    Settings.WriteString(SharedSection, '3', 'Other connection');
    ReadViewIDs(Settings, SharedSection, IDs);
    Check((IDs.Count = 1) and (IDs[0] = '3'), 'Layout fields seen as view names');
    DeleteViewLayout(Settings, SharedSection);
    Check((Settings.ReadString(SharedSection, '3', '') = 'Other connection') and
      not Settings.ValueExists(SharedSection, 'Filters') and
      not Settings.ValueExists(SharedSection, 'Width0'), 'Deleting a view damaged another connection');
  finally
    IDs.Free;
    Settings.Free;
  end;
end;

procedure TestLabels;
var
  Rows, Requests, Labels: TJSONArray;
  Input: TStringList;
  Preview: string;
  Changed: Integer;
begin
  Rows:=TJSONArray.Create([
    TJSONObject.Create(['id', 11, 'name', 'A', 'labels', TJSONArray.Create(['keep,one'])]),
    TJSONObject.Create(['id', 12, 'name', 'B', 'labels', TJSONArray.Create(['keep,one'])]),
    TJSONObject.Create(['id', 13, 'name', 'C', 'labels', TJSONArray.Create(['other'])]),
    TJSONObject.Create(['id', 14, 'name', 'D', 'labels', TJSONArray.Create(['new'])])]);
  Input:=TStringList.Create;
  try
    Input.Add(' new ');
    Input.Add('new');
    Requests:=LabelRequests(Rows, Input, lmAdd, Changed, Preview);
    try
      Check((Changed = 3) and (Requests.Count = 2), 'Group equal outputs and skip unchanged');
      Check(Requests.Objects[0].Objects['arguments'].Arrays['ids'].Count = 2, 'Grouped IDs');
      Labels:=Requests.Objects[0].Objects['arguments'].Arrays['labels'];
      Check((Labels.Count = 2) and (Labels.Strings[0] = 'keep,one') and
        (Labels.Strings[1] = 'new'), 'Preserve labels including commas');
      Check(Rows.Objects[0].Arrays['labels'].Count = 1, 'Modified cached labels');
      Check(Pos('keep,one', Preview) > 0, 'Missing label preview');
    finally
      Requests.Free;
    end;
    Requests:=LabelRequests(Rows, Input, lmRemove, Changed, Preview);
    try
      Check((Changed = 1) and (Requests.Count = 1) and
        (Requests.Objects[0].Objects['arguments'].Arrays['ids'].Integers[0] = 14), 'Selective removal');
    finally
      Requests.Free;
    end;
    Input.Clear;
    Requests:=LabelRequests(Rows, Input, lmReplace, Changed, Preview);
    try
      Check((Changed = 4) and (Requests.Count = 1) and
        (Requests.Objects[0].Objects['arguments'].Arrays['labels'].Count = 0), 'Clear labels');
    finally
      Requests.Free;
    end;
  finally
    Input.Free;
    Rows.Free;
  end;
end;

begin
  TestSearch;
  TestViews;
  TestLabels;
  WriteLn('PASS smart search, tracker health, saved views and grouped bulk labels');
end.
