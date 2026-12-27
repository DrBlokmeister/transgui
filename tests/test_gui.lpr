program TestGUI;

{$mode objfpc}{$H+}

uses
  Interfaces, {$ifdef windows}Windows,{$endif} Forms, Classes, SysUtils, Controls, Types, Variants, fpjson,
  Main, Rpc, VarGrid, TorrentUpdate, AddTorrent, Menus, SmartViews, TorrentFilter, Graphics, TransferHistory, SearchCache, ComCtrls, LMessages, LCLType;

type
  TTestGrid = class(TVarGrid)
    procedure SelectHost(Data: PtrInt);
    procedure Pick(Index: Integer; Keys: TShiftState);
  end;

procedure TTestGrid.Pick(Index: Integer; Keys: TShiftState);
var
  R: TRect;
begin
  R:=CellRect(0, Index);
  MouseDown(mbLeft, Keys + [ssLeft], R.Left + 8, R.Top + 5);
  MouseUp(mbLeft, Keys, R.Left + 8, R.Top + 5);
  Click;
end;

procedure Check(Condition: Boolean; const Msg: string);
begin
  if not Condition then raise Exception.Create(Msg);
end;

procedure Pump(Millis: QWord);
var
  UntilTick: QWord;
begin
  UntilTick:=GetTickCount64 + Millis;
  repeat
    Application.ProcessMessages;
    CheckSynchronize(5);
    Sleep(5);
  until GetTickCount64 >= UntilTick;
end;

procedure WaitForRows(N: Integer);
var
  Deadline: QWord;
begin
  Deadline:=GetTickCount64 + 4000;
  repeat
    Pump(50);
    if MainForm.gTorrents.Items.Count = N then exit;
  until GetTickCount64 > Deadline;
  raise Exception.CreateFmt('Expected %d rows, found %d', [N, MainForm.gTorrents.Items.Count]);
end;

function TestTimeMS: Double;
{$ifdef windows}
var
  T, F: Int64;
begin
  QueryPerformanceFrequency(F);
  QueryPerformanceCounter(T);
  Result:=1000.0*T/F;
{$else}
begin
  Result:=GetTickCount64;
{$endif}
end;

{$I test_commands.inc}

{$I test_smart_gui.inc}
{$I test_appearance.inc}
{$I test_history.inc}

procedure ExerciseFileUpdates;
var
  Files, Priorities, Wanted: TJSONArray;
  F: TJSONObject;
  I, Id, Row: Integer;
  Started: Double;
begin
  Files:=TJSONArray.Create;
  Priorities:=TJSONArray.Create;
  Wanted:=TJSONArray.Create;
  try
    for I:=0 to 999 do begin
      F:=TJSONObject.Create;
      Files.Add(F);
      F.Add('name', 'demo/group' + IntToStr(I div 20) + '/file' + IntToStr(I));
      F.Add('length', 1000);
      F.Add('bytesCompleted', 100);
      Priorities.Add(0);
      Wanted.Add(1);
    end;
    Started:=TestTimeMS;
    MainForm.FillFilesList(27, Files, Priorities, Wanted, '/data');
    WriteLn('TIMING file tree build (1000 files) ms ', (TestTimeMS - Started):0:3);
    Started:=TestTimeMS;
    for I:=1 to 5 do MainForm.FillFilesList(27, Files, Priorities, Wanted, '/data');
    WriteLn('TIMING unchanged file update mean ms ', ((TestTimeMS - Started)/5):0:3);
    Id:=328;
    Row:=MainForm.lvFiles.Items.IndexOf(idxFileId, Id);
    Check(Row >= 0, 'file tree ID missing');
    Files.Objects[Id].Integers['bytesCompleted']:=700;
    Priorities.Integers[Id]:=1;
    MainForm.FillFilesList(27, Files, Priorities, Wanted, '/data');
    Check((MainForm.lvFiles.Items[idxFileProgress, Row] = 70) and
      (MainForm.lvFiles.Items[idxFilePriority, Row] = 1), 'file patch');
    Files.Objects[Id].Strings['name']:='demo/new/renamed';
    MainForm.FillFilesList(27, Files, Priorities, Wanted, '/data');
    Row:=MainForm.lvFiles.Items.IndexOf(idxFileId, Id);
    Check(MainForm.lvFiles.Items[idxFileName, Row] = 'renamed', 'file rename');
    MainForm.ClearDetailsInfo;
    WriteLn('PASS large file tree, sparse progress, priority and rename');
  finally
    Files.Free;
    Priorities.Free;
    Wanted.Free;
  end;
end;

// The periodic worker is paused. Include synchronous paints in local latency.
procedure ExerciseLargeList(Rows: TJSONArray);
const
  Query = 'sample 0123';
var
  G: TTestGrid;
  D: TTorrentDelta;
  Many: TJSONArray;
  Item: TJSONObject;
  I, Selected, Anchor: Integer;
  Started, Elapsed, Total, Peak: Double;
begin
  G:=TTestGrid(MainForm.gTorrents);
  Many:=TJSONArray.Create;
  try
    for I:=1 to 1877 do begin
      Item:=Rows.Objects[(I-1) mod Rows.Count].Clone as TJSONObject;
      Item.Integers['id']:=I;
      Item.Strings['name']:=Format('Sample %.5d', [I]);
      Many.Add(Item);
    end;
    D:=Default(TTorrentDelta);
    D.Rebuild:=True;
    Check(MainForm.FillTorrentsList(Many, D), 'load timing fixture');
    MainForm.Update;
    Total:=0;
    Peak:=0;
    for I:=1 to Length(Query) do begin
      Started:=TestTimeMS;
      MainForm.edSearch.Text:=Copy(Query, 1, I);
      MainForm.Update;
      Elapsed:=TestTimeMS - Started;
      Total:=Total+Elapsed;
      if Elapsed > Peak then Peak:=Elapsed;
    end;
    Check(G.Items.Count = 10, 'large local search count');
    WriteLn('TIMING 1877 rows, 11 search edits mean and peak ms ',
      (Total/Length(Query)):0:3, ' ', Peak:0:3);
    MainForm.edSearch.Text:='sample';
    Started:=TestTimeMS;
    for I:=1 to 30 do begin
      G.Row:=I;
      MainForm.gTorrentsClick(nil);
      MainForm.Update;
      Check(RpcObj.CurTorrentId = G.Items[idxTorrentId, I], 'local selection');
    end;
    WriteLn('TIMING 30 local selection changes mean ms ', ((TestTimeMS-Started)/30):0:3);
    G.Row:=125;
    G.RowSelected[125]:=True;
    MainForm.gTorrentsClick(nil);
    G.TopRow:=121+G.FixedRows;
    Selected:=RpcObj.CurTorrentId;
    Anchor:=G.Items[idxTorrentId, G.TopRow-G.FixedRows];
    Item:=Many.Objects[0].Clone as TJSONObject;
    Item.Integers['id']:=1878;
    if G.Items[idxTorrentId,0] = 1 then Item.Strings['name']:='AAA Sample'
    else Item.Strings['name']:='ZZZ Sample';
    Many.Add(Item);
    Check(MainForm.FillTorrentsList(Many, D), 'structural add');
    Check((G.Items.Count = 1878) and (MainForm.edSearch.Text = 'sample') and
      (G.Items[idxTorrentId,G.Row] = Selected) and G.RowSelected[G.Row] and
      (Anchor = G.Items[idxTorrentId, G.TopRow-G.FixedRows]), 'workspace shifted after add');
    WriteLn('PASS add preserves search, scroll anchor, focus and selection');
    G.RemoveSelection;
    MainForm.edSearch.Clear;
    Check(MainForm.FillTorrentsList(Rows, D), 'restore rows');
  finally
    Many.Free;
  end;
end;

procedure Exercise;
var
  G, Filters: TTestGrid;
  Reply: TJSONObject;
  Rows, Next: TJSONArray;
  D: TTorrentDelta;
  Form: TAddTorrentForm;
  I, Selected, SeedCol, Speed: Integer;
  Home: string;
  Deadline: QWord;

  procedure Apply;
  begin
    D:=CompareResponses(Rows, Next);
    Check(MainForm.FillTorrentsList(Next, D), 'GUI rejected update');
    if Rows <> Reply.Arrays['torrents'] then Rows.Free;
    Rows:=Next;
    Next:=Rows.Clone as TJSONArray;
  end;

begin
  G:=TTestGrid(MainForm.gTorrents);
  Filters:=TTestGrid(MainForm.lvFilter);
  WaitForRows(30);
  Home:=IncludeTrailingPathDelimiter(Copy(ParamStr(1), 8, MaxInt));
  G.Tag:=1;
  TFileStream.Create(Home + 'tick', fmCreate).Free;
  Deadline:=GetTickCount64 + 4000;
  while not FileExists(Home + 'sent') and (GetTickCount64 < Deadline) do Pump(50);
  Check(FileExists(Home + 'sent'), 'no changed poll');
  Pump(250);
  I:=G.Items.IndexOf(idxTorrentId, 30);
  Check(G.Items[idxSeedingTime, I] = 100, 'busy grid accepted a poll');
  G.Tag:=0;
  Deadline:=GetTickCount64 + 4000;
  repeat
    Pump(50);
    I:=G.Items.IndexOf(idxTorrentId, 30);
  until (G.Items[idxSeedingTime, I] = 777) or (GetTickCount64 >= Deadline);
  Check(G.Items[idxSeedingTime, I] = 777, 'rejected response became the baseline');
  WriteLn('PASS retry after a declined update');
  TFileStream.Create(Home + 'next-tick', fmCreate).Free;
  Deadline:=GetTickCount64 + 4000;
  repeat
    Pump(50);
    I:=G.Items.IndexOf(idxTorrentId, 30);
  until (G.Items[idxSeedingTime, I] = 888) or (GetTickCount64 >= Deadline);
  Check(G.Items[idxSeedingTime, I] = 888, 'live counter patch');
  I:=G.Items.IndexOf(idxTorrentId, 29);
  Check(G.Items[idxRatio, I] = 4.25, 'live ratio patch');
  WriteLn('PASS worker-to-grid counter and transfer update');
  if RpcObj.RPCVersion = 16 then begin
    Deadline:=GetTickCount64 + 4000;
    repeat
      Pump(50);
      I:=G.Items.IndexOf(idxTorrentId, RpcObj.CurTorrentId);
    until ((I >= 0) and (G.Items[idxSeedsTotal, I] = 481)) or (GetTickCount64 >= Deadline);
    Check((I >= 0) and (G.Items[idxSeedsTotal, I] = 481), 'targeted tracker refresh');
    WriteLn('PASS adaptive tracker probe updates selected row');
  end;
  Check(Filters.MultiSelect, 'multiple selection disabled');
  Filters.Pick(fltDown, []);
  WaitForRows(10);
  Filters.Pick(fltDone, [ssCtrl]);
  WaitForRows(30);
  Check(Filters.SelCount = 2, 'Ctrl selection lost');
  Filters.Pick(fltDown, []);
  Filters.Pick(fltDone, [ssShift]);
  Pump(350);
  Check(Filters.SelCount = 2, 'Shift range lost');
  MainForm.edSearch.Text:='00029';
  WaitForRows(1);
  MainForm.edSearch.Text:='';
  WaitForRows(30);
  Filters.Pick(fltAll, []);
  Pump(300);
  Check(Filters.SelCount = 0, 'all did not clear selection');
  WriteLn('PASS Ctrl, Shift, clear and search');
  Flush(Output);

  RpcObj.SuspendPeriodicRefresh;
  Pump(150);
  Reply:=RpcObj.RequestInfo(0, ['id', 'name']);
  Next:=nil;
  try
    Rows:=Reply.Arrays['torrents'];
    Next:=Rows.Clone as TJSONArray;
    D:=Default(TTorrentDelta);
    D.Rebuild:=True;
    Check(MainForm.FillTorrentsList(Rows, D), 'full refresh');
    ExerciseAppearance(Rows);
    ExerciseHistory(Rows);
    ExerciseHosts;
    MainForm.edSearch.Text:='failed:=tracker3.invalid';
    Check(G.Items.Count = 0, 'unexpected tracker issue');
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Booleans['lastAnnounceSucceeded']:=False;
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Strings['lastAnnounceResult']:='synthetic outage';
    Apply;
    Check((G.Items.Count = 1) and (Pos(shTrackerIssue, HistoryTab.Log.Items[0]) > 0),
      'missing tracker failure or stale host filter');
    Apply;
    Check(HistoryTab.Log.Count = 6, 'duplicate tracker failure');
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Booleans['lastAnnounceSucceeded']:=True;
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Strings['lastAnnounceResult']:='Success';
    Apply;
    Check((G.Items.Count = 0) and (Pos(shRecovered, HistoryTab.Log.Items[0]) > 0),
      'missing tracker recovery');
    MainForm.edSearch.Clear;
    WriteLn('PASS tracker failure, deduplication and recovery');
    ExerciseSmartViews;
    ExerciseTrackerDetails;
    ExerciseLargeList(Rows);
    MainForm.edSearch.Text:='ratio:>6';
    Check(G.Items.Count = 0, 'ratio threshold initial');
    Next.Objects[2].Floats['uploadRatio']:=8.0;
    Apply;
    Check((G.Items.Count = 1) and (G.Items[idxTorrentId, 0] = 3), 'ratio filter membership');
    MainForm.edSearch.Text:='';
    MainForm.edSearch.Text:='sample 00029';
    Check(G.Items.Count = 1, 'search needed a network reply');
    MainForm.edSearch.Text:='not present';
    Check(G.Items.Count = 0, 'empty immediate result');
    MainForm.edSearch.Text:='';
    Check(G.Items.Count = 30, 'clearing search needed a network reply');
    ExerciseFileUpdates;
    SeedCol:=G.DataColToCol(idxSeedingTime);
    Check(SeedCol >= 0, 'missing seeding column');
    G.Columns[SeedCol].Visible:=False;
    Next.Objects[25].Integers['secondsSeeding']:=999;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 26);
    Check(D.SeedingOnly[25] and (G.Items[idxSeedingTime, I] = 999), 'hidden counter');
    G.Columns[SeedCol].Visible:=True;
    G.SortColumn:=idxSeedingTime;
    G.Row:=G.Items.IndexOf(idxTorrentId, 26);
    Next.Objects[25].Integers['secondsSeeding']:=1;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 26);
    Check((G.Items[idxSeedingTime, I] = 1) and (I = G.Row) and
      ((I = 0) or (I = G.Items.Count - 1)), 'counter sort/focus');
    G.SortColumn:=idxName;
    Next.Objects[26].Integers['rateUpload']:=20000;
    Apply;
    Next.Objects[26].Integers['rateUpload']:=10000;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 27);
    Speed:=G.Items[idxUpSpeed, I];
    Next.Objects[26].Integers['secondsSeeding']:=101;
    Apply;
    Check(not D.SeedingOnly[26] and (G.Items[idxSeedingTime, I] = 101) and
      (G.Items[idxUpSpeed, I] < Speed), 'counter skipped pending speed sample');
    WriteLn('PASS hidden counter, counter sort, focus and moving average');
    G.SortColumn:=idxRatio;
    G.Row:=G.Items.IndexOf(idxTorrentId, 3);
    G.RowSelected[G.Row]:=True;
    Selected:=G.Items[idxTorrentId, G.Row];
    Next.Objects[2].Floats['uploadRatio']:=7.5;
    Next.Objects[2].Floats['leftUntilDone']:=500000000;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 3);
    Check(D.TransferOnly[2] and (G.Items[idxDone, I] = 75) and
      (G.Items[idxRatio, I] = 7.5), 'transfer-only patch');
    Next.Objects[2].Floats['uploadRatio']:=8.5;
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Integers['seederCount']:=444;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 3);
    Check(G.Items[idxRatio, I] = 8.5, 'ratio stale');
    Check(G.Items[idxSeedsTotal, I] = 444, 'tracker count stale');
    Check((I = 0) or (I = G.Items.Count - 1), 'dynamic sort');
    Check(G.RowSelected[I] and (G.Items[idxTorrentId, G.Row] = Selected), 'selection moved');
    Next.Objects[2].Integers['status']:=2;
    Next.Objects[2].Floats['recheckProgress']:=0.375;
    Apply;
    Next.Objects[2].Floats['recheckProgress']:=0.5;
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 3);
    Check(G.Items[idxDone, I] = 50, 'recheck progress stale');
    Next.Objects[2].Arrays['trackerStats'].Objects[0].Strings['announce']:='https://user:pw@bt3.example.invalid?key=private';
    Next.Objects[2].Strings['downloadDir']:='/data/new';
    Next.Objects[2].Arrays['labels'].Strings[0]:='label, one';
    Apply;
    MainForm.edSearch.Text:='label:one';
    Check(G.Items.Count = 0, 'a label containing a comma was split');
    Next.Objects[2].Arrays['labels'].Strings[0]:='label';
    Next.Objects[2].Arrays['labels'].Add('one');
    Apply;
    Check(G.Items.Count = 1, 'structured label query was stale');
    MainForm.edSearch.Clear;
    Next.Objects[2].Arrays['labels'].Delete(1);
    Next.Objects[2].Arrays['labels'].Strings[0]:='label, one';
    Apply;
    for I:=StatusFiltersCount to Filters.Items.Count-1 do
      if not VarIsNull(Filters.Items[0, I]) then
        Check(Filters.Items[-1, I] <> 'one', 'sidebar label stayed after a merge');
    WriteLn('PASS label split and merge with identical visible text');
    Next.Objects[2].Arrays['labels'].Strings[0]:='label,one';
    Apply;
    I:=G.Items.IndexOf(idxTorrentId, 3);
    Check(G.Items[idxPath, I] = '/data/new', 'path stale');
    Check(G.Items[idxTracker, I] = 'example.invalid', 'tracker column exposed more than the host');
    Check(G.Items[idxLabels, I] = 'label,one', 'label stale');
    for I:=StatusFiltersCount to Filters.Items.Count - 1 do
      if not VarIsNull(Filters.Items[0, I]) and (Filters.Items[-1, I] = 'label,one') then begin
        Filters.Row:=I;
        MainForm.lvFilterClick(nil);
        break;
      end;
    Apply;
    Check(G.Items.Count = 1, 'label filter');
    Next.Objects[3].Arrays['labels'].Strings[0]:='aaa';
    Apply;
    Check((G.Items.Count = 1) and (G.Items[idxTorrentId, 0] = 3), 'group shifted');
    Next.Delete(2);
    Apply;
    Check(G.Items.Count = 29, 'missing filter should fall back to all');
    Check(Pos(shRemoved, HistoryTab.Log.Items[0]) > 0, 'removal event');
    WriteLn('PASS cell updates, sort, focus, group reordering and removal');
    Flush(Output);
  finally
    if Rows <> Reply.Arrays['torrents'] then Rows.Free;
    Next.Free;
    Reply.Free;
  end;

  Form:=TAddTorrentForm.Create(MainForm);
  try
    Form.cbDestFolder.Text:='/slow';
    Form.DiskSpaceTimerTimer(nil);
    Pump(80);
    Form.cbDestFolder.Text:='/latest';
    Form.cbDestFolderChange(nil);
    Form.DiskSpaceTimerTimer(nil);
    Pump(750);
    Check(Pos(GetHumanSize(9876543210), Form.txDiskSpace.Caption) > 0, 'late space result');
    Form.cbDestFolder.Text:='/slow';
    Form.DiskSpaceTimerTimer(nil);
    Pump(80);
  finally
    Form.Free;
  end;
  Pump(500);
  RpcObj.ResumePeriodicRefresh;
  MainForm.acDisconnectExecute(nil);
  Check(G.Items.Count = 0, 'disconnect');
  Check((HistoryTab.SampleCount = 0) and (HistoryTab.Log.Count = 0), 'history after disconnect');
  MainForm.acConnectExecute(nil);
  WaitForRows(30);
  WriteLn('PASS latest free space, closing during request and reconnect');
  Flush(Output);
  ExerciseCommands(Home);
end;

begin
  try
    Check((ParamCount = 1) and (Pos('--home=', ParamStr(1)) = 1), 'isolated home required');
    if not CheckAppParams then Halt(2);
    Application.Initialize;
    Application.CreateForm(TMainForm, MainForm);
    MainForm.Show;
    Exercise;
    MainForm.Close;
    Pump(200);
  except
    on E: Exception do begin
      WriteLn('FAILED: ', E.Message);
      Halt(1);
    end;
  end;
end.
