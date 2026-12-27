program TestTorrentUpdate;

{$mode objfpc}{$H+}

uses
  SysUtils, fpjson, TorrentUpdate, TorrentFilter;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise Exception.Create(MessageText);
end;

function Torrent(Id: Integer): TTorrentSnapshot;
begin
  Result.Id:=Id;
  Result.Name:=Format('Torrent %d', [Id]);
  Result.Status:=4;
  Result.RateDownload:=100;
  Result.RateUpload:=50;
  Result.SizeWhenDone:=1000;
  Result.LeftUntilDone:=500;
  Result.Eta:=10;
  Result.AddedDate:=1000 + Id;
  Result.DownloadDir:='/downloads';
  Result.Labels:='test';
end;

procedure TestNoChanges;
var
  Current, Incoming: TTorrentSnapshots;
  Update: TTorrentUpdateResult;
begin
  SetLength(Current, 1);
  Current[0]:=Torrent(1);
  Incoming:=Copy(Current);
  Update:=CompareSnapshots(Current, Incoming, tsDownloadRate, True);
  Check(Length(Update.ChangedIds) = 0, 'unchanged snapshot reported a change');
  Check(not Update.SortInvalidated, 'unchanged snapshot invalidated sorting');
end;

procedure TestDynamicChanges;
var
  Current, Incoming: TTorrentSnapshots;
  Update: TTorrentUpdateResult;
begin
  SetLength(Current, 1);
  Current[0]:=Torrent(1);
  Incoming:=Copy(Current);
  Incoming[0].RateDownload:=101;
  Update:=CompareSnapshots(Current, Incoming, tsName, False);
  Check(Length(Update.ChangedIds) = 1, 'speed change was not detected');
  Check(not Update.SortInvalidated, 'name sort invalidated by speed change');
  Update:=CompareSnapshots(Current, Incoming, tsDownloadRate, False);
  Check(Update.SortInvalidated, 'speed sort not invalidated by speed change');
  Incoming[0].Status:=6;
  Update:=CompareSnapshots(Current, Incoming, tsStatus, False);
  Check(Update.SortInvalidated, 'status sort not invalidated by status change');
end;

procedure TestStructuralChanges;
var
  Current, Incoming: TTorrentSnapshots;
  Update: TTorrentUpdateResult;
begin
  SetLength(Current, 1);
  Current[0]:=Torrent(1);
  SetLength(Incoming, 2);
  Incoming[0]:=Current[0];
  Incoming[1]:=Torrent(2);
  Update:=CompareSnapshots(Current, Incoming, tsNone, True);
  Check((Length(Update.AddedIds) = 1) and Update.FullRefreshRequired,
    'torrent addition was not structural');
  SetLength(Incoming, 0);
  Update:=CompareSnapshots(Current, Incoming, tsNone, True);
  Check((Length(Update.RemovedIds) = 1) and Update.FullRefreshRequired,
    'torrent removal was not structural');
end;

procedure TestGroupingAndGeneration;
var
  Current, Incoming: TTorrentSnapshots;
  Update: TTorrentUpdateResult;
begin
  SetLength(Current, 1);
  Current[0]:=Torrent(1);
  Incoming:=Copy(Current);
  Incoming[0].DownloadDir:='/other';
  Update:=CompareSnapshots(Current, Incoming, tsName, True);
  Check(Update.GroupingInvalidated, 'path change did not invalidate grouping');
  Check(IsCurrentGeneration(5, 5), 'current generation rejected');
  Check(not IsCurrentGeneration(4, 5), 'stale generation accepted');
end;

procedure TestLargeSparseUpdate;
var
  Current, Incoming: TTorrentSnapshots;
  I: Integer;
  Update: TTorrentUpdateResult;
begin
  SetLength(Current, 1700);
  for I:=0 to High(Current) do
    Current[I]:=Torrent(I + 1);
  Incoming:=Copy(Current);
  for I:=0 to 9 do
    Inc(Incoming[I * 100].RateUpload);
  Update:=CompareSnapshots(Current, Incoming, tsUploadRate, False);
  Check(Length(Update.ChangedIds) = 10, 'sparse update count was incorrect');
  Check(Update.SortInvalidated, 'dynamic sort was not invalidated');
end;

procedure TestResponses;
var
  A, B: TJSONArray;
  D: TTorrentDelta;
  T: TJSONObject;

  procedure ExpectDirty(const FieldName: string);
  begin
    D:=CompareResponses(A, B);
    Check(not D.Rebuild and (D.Count = 1) and not D.Dirty[0] and D.Dirty[1], FieldName);
    A.Free;
    A:=B.Clone as TJSONArray;
  end;

begin
  A:=TJSONArray.Create;
  B:=nil;
  try
    A.Add(TJSONObject.Create(['id', 1]));
    A.Add(TJSONObject.Create(['id', 2, 'labels', TJSONArray.Create(['A']),
      'trackerStats', TJSONArray.Create([TJSONObject.Create(['seederCount', 1])])]));
    B:=A.Clone as TJSONArray;
    Check(CompareResponses(nil, B).Rebuild, 'first poll or reconnect');
    D:=CompareResponses(A, B);
    Check(not D.Rebuild and (D.Count = 0), 'identical RPC response');
    T:=B.Objects[1];
    T.Arrays['labels'].Strings[0]:='a';
    ExpectDirty('label case');
    T.Arrays['trackerStats'].Objects[0].Integers['seederCount']:=2;
    ExpectDirty('tracker change');
    T.Add('downloadDir', '/new');
    ExpectDirty('full path');
    T.Add('recheckProgress', 0.125);
    ExpectDirty('recheck progress');
    T.Add('uploadRatio', 1.25);
    ExpectDirty('ratio');
    Check(not D.TransferOnly[1], 'new optional field');
    T.Floats['uploadRatio']:=1.5;
    ExpectDirty('ratio only');
    Check(D.TransferOnly[1], 'transfer-only update');
    T.Floats['uploadRatio']:=1.75;
    T.Arrays['labels'].Strings[0]:='B';
    ExpectDirty('ratio plus label');
    Check(not D.TransferOnly[1], 'mixed update misclassified');
    T.Add('secondsSeeding', 10);
    ExpectDirty('new seeding field');
    Check(not D.SeedingOnly[1], 'new optional seeding field');
    T.Integers['secondsSeeding']:=11;
    ExpectDirty('counter');
    Check(D.SeedingOnly[1] and D.TransferOnly[1], 'counter misclassified');
    T.Integers['secondsSeeding']:=12;
    T.Floats['uploadRatio']:=2.5;
    ExpectDirty('counter and transfer');
    Check(not D.SeedingOnly[1] and D.TransferOnly[1], 'transfer lost');
    T.Add('uploadedEver', Int64(9007199254740992));
    ExpectDirty('large total');
    T.Int64s['uploadedEver']:=9007199254740993;
    ExpectDirty('one byte');
    T.Delete('downloadDir');
    ExpectDirty('projection change');
    T.Integers['id']:=3;
    Check(CompareResponses(A, B).Rebuild, 'replaced ID');
    B.Delete(1);
    Check(CompareResponses(A, B).Rebuild, 'removed torrent');
  finally
    A.Free;
    B.Free;
  end;
end;

procedure TestTable;
var
  Rows, Table: TJSONArray;
  D: TTorrentDelta;
  Same: TJSONData;

  function Reply: TJSONArray;
  begin
    Result:=TJSONArray.Create;
    Result.Add(TJSONArray.Create(['id', 'secondsSeeding', 'rateUpload', 'labels']));
    Result.Add(TJSONArray.Create([1, 150, 0, TJSONArray.Create(['A'])]));
    Result.Add(TJSONArray.Create([2, 20, 200, TJSONArray.Create(['B'])]));
  end;

begin
  Rows:=TJSONArray.Create;
  Table:=Reply;
  try
    Rows.Add(TJSONObject.Create(['id', 1, 'secondsSeeding', 100, 'rateUpload', 0,
      'labels', TJSONArray.Create(['A'])]));
    Rows.Add(TJSONObject.Create(['id', 2, 'secondsSeeding', 10, 'rateUpload', 0,
      'labels', TJSONArray.Create(['B'])]));
    Same:=Rows.Objects[0].Arrays['labels'];
    Table.Arrays[2].Integers[0]:=3;
    Check(not MergeTorrentTable(Rows, Table, D) and D.Rebuild, 'different last ID');
    Check((Table.Arrays[1].Count = 4) and (Rows.Objects[0].Integers['secondsSeeding'] = 100),
      'failed validation consumed earlier rows');
    Table.Arrays[2].Integers[0]:=2;
    Table.Arrays[0].Exchange(1, 2);
    Check(not MergeTorrentTable(Rows, Table, D), 'different header');
    Table.Arrays[0].Exchange(1, 2);
    Check(MergeTorrentTable(Rows, Table, D) and not D.Rebuild and (D.Count = 2), 'table merge');
    Check(D.SeedingOnly[0] and not D.SeedingOnly[1] and D.TransferOnly[1], 'table flags');
    Check((Rows.Objects[0].Integers['secondsSeeding'] = 150) and
      (Rows.Objects[1].Integers['secondsSeeding'] = 20) and
      (Rows.Objects[1].Integers['rateUpload'] = 200), 'wrong column updated');
    FreeAndNil(Table);
    Table:=Reply;
    Check(MergeTorrentTable(Rows, Table, D) and (D.Count = 0), 'repeat comparison');
    Check(Same = Rows.Objects[0].Arrays['labels'], 'unchanged subtree replaced');
    Table.Arrays[1].Arrays[3].Strings[0]:='C';
    Table.Arrays[1].Integers[1]:=155;
    Check(MergeTorrentTable(Rows, Table, D) and (D.Count = 1) and not D.TransferOnly[0],
      'nested change lost');
    FreeAndNil(Table);
    Check(Rows.Objects[0].Arrays['labels'].Strings[0] = 'C', 'nested value ownership');
    Table:=Reply;
    Table.Arrays[2].Delete(1);
    Check(not MergeTorrentTable(Rows, Table, D), 'short row');
    Table.Delete(2);
    Check(not MergeTorrentTable(Rows, Table, D), 'row removal');
  finally
    Table.Free;
    Rows.Free;
  end;
end;

procedure TestSidebar;
var
  Selection: TTorrentFilter;
  Tags: TJSONArray;

  procedure Choose(Kind: TGroupKind; const Value: string);
  var
    Key: TGroupKey;
  begin
    Key.Kind:=Kind;
    Key.Value:=Value;
    Selection.IncludeKey(Key);
    Check(Selection.Contains(Key), 'lost filter key');
  end;

begin
  Selection:=TTorrentFilter.Create;
  Tags:=TJSONArray.Create(['beta', 'a,b']);
  try
    Check(Selection.Matches([], '', '', nil), 'all torrents');
    Choose(gkStatus, '1');
    Choose(gkStatus, '2');
    Check(Selection.Matches([2], '', '', nil), 'status union');
    Check(not Selection.Matches([3], '', '', nil), 'wrong status');
    Choose(gkFolder, '/Downloads');
    Choose(gkFolder, '/other');
    Choose(gkTracker, 'example.org');
    Choose(gkLabel, 'bet');
    Check(not Selection.Matches([1], '/other', 'example.org', Tags), 'partial label');
    Choose(gkLabel, 'a,b');
    Check(Selection.Matches([1], '/other', 'example.org', Tags), 'combined groups');
    Check(not Selection.Matches([1], '/downloads', 'example.org', Tags), 'case-sensitive path');
    Check(not Selection.Matches([1], '/other', 'x.org', Tags), 'wrong tracker');
    Check(not Selection.Matches([1], '/other', 'example.org', nil), 'missing labels');
  finally
    Tags.Free;
    Selection.Free;
  end;
end;

{$I test_trackerpoll.inc}

begin
  TestTrackerPoll;
  TestSidebar;
  TestTable;
  TestResponses;
  TestNoChanges;
  TestDynamicChanges;
  TestStructuralChanges;
  TestGroupingAndGeneration;
  TestLargeSparseUpdate;
  WriteLn('test_torrentupdate: all tests passed');
end.
