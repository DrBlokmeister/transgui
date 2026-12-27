unit TorrentUpdate;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson;

type
  TTorrentSortField = (tsNone, tsName, tsStatus, tsDownloadRate, tsUploadRate,
    tsProgress, tsEta, tsAddedDate, tsPath, tsLabel);
  TTorrentUpdateField = (tufStatic, tufStatus, tufRates, tufProgress, tufError,
    tufPath, tufLabels, tufDates);
  TTorrentUpdateFields = set of TTorrentUpdateField;

  TTorrentSnapshot = record
    Id: Integer;
    Name: string;
    Status: Integer;
    RateDownload: Int64;
    RateUpload: Int64;
    LeftUntilDone: Int64;
    SizeWhenDone: Int64;
    Eta: Integer;
    ErrorString: string;
    AddedDate: Int64;
    DownloadDir: string;
    Labels: string;
  end;

  TTorrentSnapshots = array of TTorrentSnapshot;
  TIntegerArray = array of Integer;

  TTorrentUpdateResult = record
    AddedIds: TIntegerArray;
    RemovedIds: TIntegerArray;
    ChangedIds: TIntegerArray;
    ChangedFields: TTorrentUpdateFields;
    SortInvalidated: Boolean;
    GroupingInvalidated: Boolean;
    FullRefreshRequired: Boolean;
  end;

  // Indices refer to the current RPC array, never to the sorted grid.
  TTorrentDelta = record
    Rebuild: Boolean;
    Dirty, TransferOnly, SeedingOnly: array of Boolean;
    Count: Integer;
  end;

  // The optional second response supplies tracker data for just these rows.
  // Indices refer to the RPC order verified against the accepted baseline.
  TTrackerProbe = class
  private
    FTargets: TIntegerArray;
  public
    Ids: TJSONArray;
    destructor Destroy; override;
    function Prepare(Previous, Table: TJSONArray; Selected: Cardinal): Boolean;
    function Matches(Rows: TJSONArray): Boolean;
    procedure Apply(Previous, Rows: TJSONArray; var Delta: TTorrentDelta);
  end;

// Previous must be a normalized table with the same column order on all rows.
// A successful merge moves changed values from Table into Previous.
function MergeTorrentTable(Previous, Table: TJSONArray; out Delta: TTorrentDelta;
  Slim: Boolean = False): Boolean;
function CompareResponses(Previous, Incoming: TJSONArray): TTorrentDelta;
function CompareSnapshots(const Current, Incoming: TTorrentSnapshots;
  SortField: TTorrentSortField; GroupingEnabled: Boolean): TTorrentUpdateResult;
function IsCurrentGeneration(ResultGeneration, RequestedGeneration: QWord): Boolean;

implementation

// Compare the entire returned projection, including optional columns, nested
// tracker data and labels. A change in field order is a safe false positive.
function SameValue(A, B: TJSONData): Boolean;
var
  I: Integer;
begin
  if A.ClassType <> B.ClassType then exit(False);
  case A.JSONType of
    jtNumber:
      case TJSONNumber(A).NumberType of
        ntFloat: Result:=A.AsFloat = B.AsFloat;
        ntQWord: Result:=A.AsQWord = B.AsQWord;
        else Result:=A.AsInt64 = B.AsInt64;
      end;
    jtString: Result:=A.AsString = B.AsString;
    jtBoolean: Result:=A.AsBoolean = B.AsBoolean;
    jtNull: Result:=True;
    jtArray, jtObject:
      begin
        if A.Count <> B.Count then exit(False);
        for I:=0 to A.Count - 1 do begin
          if (A is TJSONObject) and
             (TJSONObject(A).Names[I] <> TJSONObject(B).Names[I]) then exit(False);
          if not SameValue(A.Items[I], B.Items[I]) then exit(False);
        end;
        Result:=True;
      end;
    else Result:=False;
  end;
end;

type
  TChangeKind = (ckNone, ckSeeding, ckTransfer, ckOther);

function FieldKind(const Name: string): TChangeKind;
begin
  case Name of
    'secondsSeeding': Result:=ckSeeding;
    'leftUntilDone', 'rateDownload', 'rateUpload', 'eta',
    'peersSendingToUs', 'peersGettingFromUs', 'downloadedEver', 'uploadedEver',
    'activityDate', 'uploadRatio': Result:=ckTransfer;
    else Result:=ckOther;
  end;
end;

procedure InitDelta(var Delta: TTorrentDelta; N: Integer);
begin
  SetLength(Delta.Dirty, N);
  SetLength(Delta.TransferOnly, N);
  SetLength(Delta.SeedingOnly, N);
end;

procedure MarkChange(var Delta: TTorrentDelta; I: Integer; Kind: TChangeKind);
begin
  if Kind = ckNone then exit;
  Inc(Delta.Count);
  Delta.Dirty[I]:=True;
  Delta.TransferOnly[I]:=Kind in [ckSeeding, ckTransfer];
  Delta.SeedingOnly[I]:=Kind = ckSeeding;
end;

destructor TTrackerProbe.Destroy;
begin
  Ids.Free;
  inherited Destroy;
end;

function TTrackerProbe.Prepare(Previous, Table: TJSONArray; Selected: Cardinal): Boolean;
const
  MaxTargets = 64;
var
  Header, Row: TJSONArray;
  Obj: TJSONObject;
  I, IdCol, ErrorCol, StatusCol, Id: Integer;
begin
  Result:=False;
  FreeAndNil(Ids);
  if (Previous.Count = 0) or (Table.Count <> Previous.Count + 1) then exit;
  if not (Table[0] is TJSONArray) then exit;
  Header:=Table.Arrays[0];
  IdCol:=-1;
  ErrorCol:=-1;
  StatusCol:=-1;
  for I:=0 to Header.Count - 1 do begin
    if not (Header[I] is TJSONString) then exit;
    case Header.Strings[I] of
      'id': IdCol:=I;
      'errorString': ErrorCol:=I;
      'status': StatusCol:=I;
      'trackerStats': exit;
    end;
  end;
  if (IdCol < 0) or (ErrorCol < 0) or (StatusCol < 0) then exit;
  Ids:=TJSONArray.Create;
  SetLength(FTargets, MaxTargets);
  for I:=0 to Previous.Count - 1 do begin
    if not (Table[I + 1] is TJSONArray) then exit;
    Row:=Table.Arrays[I + 1];
    Obj:=Previous.Objects[I];
    if Row.Count <> Header.Count then exit;
    if not (Row[IdCol] is TJSONNumber) or not (Row[StatusCol] is TJSONNumber) or
       not (Row[ErrorCol] is TJSONString) then exit;
    Id:=Row.Integers[IdCol];
    if Id <> Obj.Integers['id'] then exit;
    // A long-lived warning can affect hundreds of rows. Prioritize transitions,
    // including cleared errors. Unchanged warnings reconcile on the full cycle.
    if (Id <> Selected) and (Row.Strings[ErrorCol] = Obj.Strings['errorString']) and
       (Row.Integers[StatusCol] = Obj.Integers['status']) then continue;
    // A broad status change is cheaper and safer to reconcile in one full poll.
    if Ids.Count = MaxTargets then exit;
    FTargets[Ids.Count]:=I;
    Ids.Add(Id);
  end;
  Result:=True;
end;

function TTrackerProbe.Matches(Rows: TJSONArray): Boolean;

  function UsableStats(Stats: TJSONArray): Boolean;
  var
    K: Integer;
    Tracker: TJSONObject;
  begin
    Result:=False;
    if Stats = nil then exit;
    // Validate the fields read by the grid before replacing the cached
    // tracker subtree. An empty array is valid for a trackerless torrent.
    for K:=0 to Stats.Count - 1 do begin
      if not (Stats[K] is TJSONObject) then exit;
      Tracker:=Stats.Objects[K];
      if (Tracker.Find('hasAnnounced', jtBoolean) = nil) or
         (Tracker.Find('lastAnnounceSucceeded', jtBoolean) = nil) or
         (Tracker.Find('lastAnnounceResult', jtString) = nil) then exit;
      if (K = 0) and ((Tracker.Find('announce', jtString) = nil) or
        (Tracker.Find('announceState', jtNumber) = nil) or
        (Tracker.Find('seederCount', jtNumber) = nil) or
        (Tracker.Find('leecherCount', jtNumber) = nil)) then exit;
    end;
    Result:=True;
  end;

var
  I, J: Integer;
begin
  Result:=False;
  if (Rows = nil) or (Ids = nil) or (Rows.Count <> Ids.Count) then exit;
  for I:=0 to Rows.Count - 1 do
    if not (Rows[I] is TJSONObject) then exit;
  for I:=0 to Ids.Count - 1 do begin
    J:=I;
    while (J < Rows.Count) and (Rows.Objects[J].Get('id', -1) <> Ids.Integers[I]) do Inc(J);
    if (J = Rows.Count) or not UsableStats(Rows.Objects[J].Get('trackerStats', TJSONArray(nil))) then exit;
    if I <> J then Rows.Exchange(I, J);
  end;
  Result:=True;
end;

procedure TTrackerProbe.Apply(Previous, Rows: TJSONArray; var Delta: TTorrentDelta);
var
  I, Target, Col: Integer;
  Obj: TJSONObject;
begin
  for I:=0 to Ids.Count - 1 do begin
    Target:=FTargets[I];
    Obj:=Previous.Objects[Target];
    Col:=Obj.IndexOfName('trackerStats');
    if SameValue(Obj.Items[Col], Rows.Objects[I].Arrays['trackerStats']) then continue;
    Obj.Items[Col]:=Rows.Objects[I].Extract('trackerStats');
    if not Delta.Dirty[Target] then Inc(Delta.Count);
    Delta.Dirty[Target]:=True;
    Delta.SeedingOnly[Target]:=False;
    Delta.TransferOnly[Target]:=False;
  end;
end;

function MergeTorrentTable(Previous, Table: TJSONArray; out Delta: TTorrentDelta;
  Slim: Boolean): Boolean;
var
  Header, Row: TJSONArray;
  Obj: TJSONObject;
  I, J, IdCol: Integer;
  Kinds: array of TChangeKind;
  Columns: TIntegerArray;
  TrackerCol: Integer;
  Kind: TChangeKind;
begin
  Result:=False;
  Delta:=Default(TTorrentDelta);
  Delta.Rebuild:=True;
  if (Previous = nil) or (Previous.Count = 0) or (Table.Count <> Previous.Count + 1) then exit;
  Header:=Table.Arrays[0];
  Obj:=Previous.Objects[0];
  if Header.Count + Ord(Slim) <> Obj.Count then exit;
  TrackerCol:=-1;
  if Slim then begin
    TrackerCol:=Obj.IndexOfName('trackerStats');
    if TrackerCol < 0 then exit;
  end;
  IdCol:=-1;
  SetLength(Kinds, Header.Count);
  SetLength(Columns, Header.Count);
  for J:=0 to Header.Count - 1 do begin
    Columns[J]:=J + Ord(Slim and (J >= TrackerCol));
    if Header.Strings[J] <> Obj.Names[Columns[J]] then exit;
    if Header.Strings[J] = 'id' then IdCol:=J;
    Kinds[J]:=FieldKind(Header.Strings[J]);
  end;
  if IdCol < 0 then exit;

  // Validate the entire layout before moving anything. A new projection or
  // a reordered torrent list must still be available for a full conversion.
  for I:=0 to Previous.Count - 1 do begin
    Row:=Table.Arrays[I + 1];
    Obj:=Previous.Objects[I];
    if (Row.Count <> Header.Count) or (Obj.Count <> Header.Count + Ord(Slim)) or
      (Row.Integers[IdCol] <> Obj.Items[Columns[IdCol]].AsInteger) then exit;
  end;

  InitDelta(Delta, Previous.Count);
  for I:=0 to Previous.Count - 1 do begin
    Obj:=Previous.Objects[I];
    Row:=Table.Arrays[I + 1];
    Kind:=ckNone;
    // Extract backwards to keep lower column indices stable. The object
    // owns the replacement and frees the previous value, including subtrees.
    for J:=Header.Count - 1 downto 0 do
      if not SameValue(Obj.Items[Columns[J]], Row.Items[J]) then begin
        if Kinds[J] > Kind then Kind:=Kinds[J];
        Obj.Items[Columns[J]]:=Row.Extract(J);
      end;
    MarkChange(Delta, I, Kind);
  end;
  Delta.Rebuild:=False;
  Result:=True;
end;

function CompareRow(A, B: TJSONObject): TChangeKind;
var
  I: Integer;
  Kind: TChangeKind;
begin
  if A.Count <> B.Count then exit(ckOther);
  Result:=ckNone;
  for I:=0 to A.Count - 1 do begin
    if A.Names[I] <> B.Names[I] then exit(ckOther);
    if SameValue(A.Items[I], B.Items[I]) then continue;
    Kind:=FieldKind(A.Names[I]);
    if Kind = ckOther then exit(ckOther);
    if Kind > Result then Result:=Kind;
  end;
end;

function CompareResponses(Previous, Incoming: TJSONArray): TTorrentDelta;
var
  I: Integer;
  A, B: TJSONObject;
begin
  Result:=Default(TTorrentDelta);
  Result.Rebuild:=True;
  if (Previous = nil) or (Previous.Count <> Incoming.Count) then exit;
  InitDelta(Result, Incoming.Count);
  for I:=0 to Incoming.Count - 1 do begin
    A:=Previous.Objects[I];
    B:=Incoming.Objects[I];
    if A.Integers['id'] <> B.Integers['id'] then exit;
    MarkChange(Result, I, CompareRow(A, B));
  end;
  Result.Rebuild:=False;
end;

procedure AddId(var Values: TIntegerArray; Id: Integer);
var
  LengthBefore: Integer;
begin
  LengthBefore:=Length(Values);
  SetLength(Values, LengthBefore + 1);
  Values[LengthBefore]:=Id;
end;

function FindIndex(const Snapshots: TTorrentSnapshots; const Index: TStringList;
  Id: Integer): Integer;
var
  Position: Integer;
begin
  if Index.Find(IntToStr(Id), Position) then
    Result:=PtrInt(Index.Objects[Position])
  else
    Result:=-1;
end;

procedure BuildIndex(const Snapshots: TTorrentSnapshots; Index: TStringList);
var
  I: Integer;
begin
  for I:=0 to High(Snapshots) do
    Index.AddObject(IntToStr(Snapshots[I].Id), TObject(PtrInt(I)));
end;

function Changed(const Current, Incoming: TTorrentSnapshot): TTorrentUpdateFields;
begin
  Result:=[];
  if Current.Name <> Incoming.Name then
    Include(Result, tufStatic);
  if Current.Status <> Incoming.Status then
    Include(Result, tufStatus);
  if (Current.RateDownload <> Incoming.RateDownload) or
    (Current.RateUpload <> Incoming.RateUpload) then
    Include(Result, tufRates);
  if (Current.LeftUntilDone <> Incoming.LeftUntilDone) or
    (Current.SizeWhenDone <> Incoming.SizeWhenDone) or
    (Current.Eta <> Incoming.Eta) then
    Include(Result, tufProgress);
  if Current.ErrorString <> Incoming.ErrorString then
    Include(Result, tufError);
  if Current.AddedDate <> Incoming.AddedDate then
    Include(Result, tufDates);
  if Current.DownloadDir <> Incoming.DownloadDir then
    Include(Result, tufPath);
  if Current.Labels <> Incoming.Labels then
    Include(Result, tufLabels);
end;

function SortAffected(SortField: TTorrentSortField;
  Fields: TTorrentUpdateFields): Boolean;
begin
  case SortField of
    tsName: Result:=tufStatic in Fields;
    tsStatus: Result:=tufStatus in Fields;
    tsDownloadRate, tsUploadRate: Result:=tufRates in Fields;
    tsProgress, tsEta: Result:=tufProgress in Fields;
    tsAddedDate: Result:=tufDates in Fields;
    tsPath: Result:=tufPath in Fields;
    tsLabel: Result:=tufLabels in Fields;
    else Result:=False;
  end;
end;

function CompareSnapshots(const Current, Incoming: TTorrentSnapshots;
  SortField: TTorrentSortField; GroupingEnabled: Boolean): TTorrentUpdateResult;
var
  CurrentIndex, IncomingIndex: TStringList;
  I, CurrentPosition: Integer;
  Fields: TTorrentUpdateFields;
begin
  Result:=Default(TTorrentUpdateResult);
  CurrentIndex:=TStringList.Create;
  IncomingIndex:=TStringList.Create;
  try
    CurrentIndex.Sorted:=True;
    CurrentIndex.Duplicates:=dupError;
    IncomingIndex.Sorted:=True;
    IncomingIndex.Duplicates:=dupError;
    BuildIndex(Current, CurrentIndex);
    BuildIndex(Incoming, IncomingIndex);

    for I:=0 to High(Incoming) do begin
      CurrentPosition:=FindIndex(Current, CurrentIndex, Incoming[I].Id);
      if CurrentPosition < 0 then begin
        AddId(Result.AddedIds, Incoming[I].Id);
        Result.SortInvalidated:=True;
        Result.GroupingInvalidated:=GroupingEnabled;
        Result.FullRefreshRequired:=True;
      end
      else begin
        Fields:=Changed(Current[CurrentPosition], Incoming[I]);
        if Fields <> [] then begin
          AddId(Result.ChangedIds, Incoming[I].Id);
          Result.ChangedFields:=Result.ChangedFields + Fields;
          Result.SortInvalidated:=Result.SortInvalidated or SortAffected(SortField, Fields);
          Result.GroupingInvalidated:=Result.GroupingInvalidated or
            (GroupingEnabled and (Fields * [tufPath, tufLabels] <> []));
        end;
      end;
    end;

    for I:=0 to High(Current) do
      if FindIndex(Incoming, IncomingIndex, Current[I].Id) < 0 then begin
        AddId(Result.RemovedIds, Current[I].Id);
        Result.SortInvalidated:=True;
        Result.GroupingInvalidated:=GroupingEnabled;
        Result.FullRefreshRequired:=True;
      end;
  finally
    IncomingIndex.Free;
    CurrentIndex.Free;
  end;
end;

function IsCurrentGeneration(ResultGeneration, RequestedGeneration: QWord): Boolean;
begin
  Result:=ResultGeneration = RequestedGeneration;
end;

end.
