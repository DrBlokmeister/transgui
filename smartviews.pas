unit SmartViews;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, fpjson, SearchCache, TorrentFilter;

resourcestring
  svHosts = 'Tracker hosts';
  svHost = 'Host';
  svFailed = 'Failed';
  svWorking = 'Working';
  svPending = 'Pending';
  svHostHelp = 'Last announce results across all torrents. Each tracker counts once per entry.';
  svOnlyFailures = 'Show only failures on the selected host';
  svViewTorrents = 'Show torrents';
  svSavedViews = 'Saved views';
  svColumnPresets = 'Column presets';
  svSaveView = 'Save current view...';
  svSaveColumns = 'Save current columns...';
  svGeneral = 'General';
  svTransfers = 'Transfers';
  svSeeding = 'Seeding';
  svHealth = 'Tracker health';
  svAttention = 'Needs attention';
  svUnlabelled = 'Unlabelled';
  svDelete = 'Delete saved item';
  svDeleteConfirm = 'Delete "%s" from this connection?';
  svReplaceConfirm = 'Replace "%s" for this connection?';
  svInvalidView = 'The saved view could not be read.';
  svMissingLabels = 'Label data is unavailable. Refresh the list and try again.';
  svName = 'Name for this connection';
  svSearchHelp = 'Search help';
  svSearchText = 'Search by name or combine rules with spaces. Use quotes for a value containing spaces.';
  svExamples = 'Examples';
  svHealthOK = '%d/%d working';
  svHealthFailed = '%d/%d failed';
  svHealthWaiting = '%d/%d pending';
  svEditLabels = 'Edit labels';
  svAddLabels = 'Add labels';
  svRemoveLabels = 'Remove labels';
  svReplaceLabels = 'Replace all labels';
  svLabelHelp = 'One label per line. To clear all labels, choose Replace and leave the list empty.';
  svReviewLabels = 'Review changes';
  svLabelPreview = 'Change labels on %d of %d selected torrents?';
  svClearLabels = 'Clear all labels on %d of %d selected torrents?';
  svUnchanged = 'No labels would change.';
  svStaleSelection = 'The selected torrents or connection changed. Review the selection and try again.';
  svNotQueued = 'Queued %d of %d label updates. Review the updated list before retrying.';

type
  TTrackerState = (tsPending, tsWorking, tsFailed);
  TTrackerResults = class
    Counts: array[TTrackerState] of Integer;
  end;
  TSmartKeyList = array of TGroupKey;
  TLabelMode = (lmAdd, lmRemove, lmReplace);
  TSearchStatus = (stDownloading, stSeeding, stStopped, stComplete, stActive,
    stWaiting, stVerifying, stError);
  TSearchData = record
    Status: set of TSearchStatus;
    Path: string;
    Ratio, Size, LastActive: Double;
  end;
  TSearchField = (sfName, sfPath, sfLabel, sfTracker, sfHealth, sfStatus,
    sfRatio, sfSize, sfIdle, sfFailedHost);
  TComparison = (opEqual, opLess, opLessEqual, opGreater, opGreaterEqual);
  TSearchTerm = record
    Field: TSearchField;
    Text: string;
    Op: TComparison;
    Value: Double;
  end;
  TSmartQuery = record
    Terms: array of TSearchTerm;
    Dynamic, Numeric, NeedsPath, NeedsStatus: Boolean;
    AsOf: Int64;
  end;

function TrackerHost(URL: string): string;
function TrackerHosts(const Rows: TSearchRows): TStringList;
function TrackerHealth(const Row: TSearchRow): string;
function TrackerIssue(const Row: TSearchRow): Boolean;
procedure CompileSearch(out Query: TSmartQuery; const Text: string; AsOf: Int64);
function MatchSearch(const Query: TSmartQuery; const Row: TSearchRow;
  const Data: TSearchData): Boolean;
function EncodeView(const Text: string; const Keys: TSmartKeyList): string;
function DecodeView(const Source: string; out Text: string; out Keys: TSmartKeyList): Boolean;
procedure ReadViewIDs(Settings: TCustomIniFile; const Section: string; IDs: TStrings);
procedure DeleteViewLayout(Settings: TCustomIniFile; const Section: string);
function EditedLabels(Current: TJSONArray; Input: TStrings; Mode: TLabelMode): TJSONArray;
function LabelRequests(Rows: TJSONArray; Input: TStrings; Mode: TLabelMode;
  out Changed: Integer; out Preview: string): TJSONArray;

implementation

uses
  LazUTF8, jsonparser, Math;

function TrackerState(T: TJSONObject): TTrackerState;
begin
  if not T.Get('hasAnnounced', False) or (T.Find('lastAnnounceSucceeded') = nil) then
    exit(tsPending);
  if T.Get('lastAnnounceSucceeded', False) then exit(tsWorking);
  Result:=tsFailed;
end;

procedure TrackerCounts(const Row: TSearchRow; out Total, Pending, Failed: Integer);
var
  I: Integer;
  T: TJSONObject;
begin
  Total:=0;
  Pending:=0;
  Failed:=0;
  if Row.Trackers = nil then exit;
  Total:=Row.Trackers.Count;
  for I:=0 to Total - 1 do begin
    T:=Row.Trackers.Objects[I];
    case TrackerState(T) of
      tsPending: Inc(Pending);
      tsFailed: Inc(Failed);
    end;
  end;
end;

function TrackerHealth(const Row: TSearchRow): string;
var
  Total, Pending, Failed: Integer;
begin
  TrackerCounts(Row, Total, Pending, Failed);
  if Total = 0 then exit('');
  if Failed > 0 then exit(Format(svHealthFailed, [Failed, Total]));
  if Pending > 0 then exit(Format(svHealthWaiting, [Pending, Total]));
  Result:=Format(svHealthOK, [Total, Total]);
end;

function TrackerIssue(const Row: TSearchRow): Boolean;
var
  Total, Pending, Failed: Integer;
begin
  TrackerCounts(Row, Total, Pending, Failed);
  Result:=Failed > 0;
end;

// Only the host is searchable. Never match credentials, paths or query strings.
function TrackerHost(URL: string): string;
var
  I: Integer;
begin
  I:=Pos('://', URL);
  if I > 0 then Delete(URL, 1, I + 2);
  for I:=1 to Length(URL) do
    if URL[I] in ['/', '?', '#'] then begin
      SetLength(URL, I - 1);
      break;
    end;
  I:=LastDelimiter('@', URL);
  Delete(URL, 1, I);
  I:=LastDelimiter(':', URL);
  if (I > 0) and (I > Pos(']', URL)) then SetLength(URL, I - 1);
  for I:=1 to Length(URL) do
    if URL[I] in [#0..' ', '"', '\'] then exit('');
  Result:=URL;
end;

function CompareHosts(List: TStringList; A, B: Integer): Integer;
begin
  Result:=TTrackerResults(List.Objects[B]).Counts[tsFailed] -
    TTrackerResults(List.Objects[A]).Counts[tsFailed];
  if Result = 0 then Result:=CompareStr(List[A], List[B]);
end;

function TrackerHosts(const Rows: TSearchRows): TStringList;
var
  I, J, K: Integer;
  Host: string;
  T: TJSONObject;
begin
  Result:=TStringList.Create;
  Result.OwnsObjects:=True;
  try
    Result.Sorted:=True;
    for I:=0 to High(Rows) do
      if Rows[I].Trackers <> nil then
        for J:=0 to Rows[I].Trackers.Count - 1 do begin
          T:=Rows[I].Trackers.Objects[J];
          Host:=UTF8LowerCase(TrackerHost(T.Get('announce', '')));
          if Host = '' then continue;
          if not Result.Find(Host, K) then K:=Result.AddObject(Host, TTrackerResults.Create);
          Inc(TTrackerResults(Result.Objects[K]).Counts[TrackerState(T)]);
        end;
    Result.Sorted:=False;
    Result.CustomSort(@CompareHosts);
  except
    Result.Free;
    raise;
  end;
end;

function ParseNumber(var Term: TSearchTerm): Boolean;
const
  Units: array[0..4] of string = ('B', 'KB', 'MB', 'GB', 'TB');
var
  S, Suffix: string;
  I, Base: Integer;
  Fmt: TFormatSettings;
begin
  Result:=False;
  S:=Term.Text;
  if S = '' then exit;
  case S[1] of
    '<': Term.Op:=opLess;
    '>': Term.Op:=opGreater;
    else Term.Op:=opEqual;
  end;
  if Term.Op <> opEqual then Delete(S, 1, 1);
  if (S <> '') and (S[1] = '=') then begin
    if Term.Op = opLess then Term.Op:=opLessEqual;
    if Term.Op = opGreater then Term.Op:=opGreaterEqual;
    Delete(S, 1, 1);
  end;
  I:=1;
  while (I <= Length(S)) and (S[I] in ['0'..'9', '.']) do Inc(I);
  Fmt:=DefaultFormatSettings;
  Fmt.DecimalSeparator:='.';
  Fmt.ThousandSeparator:=#0;
  if not TryStrToFloat(Copy(S, 1, I - 1), Term.Value, Fmt) then exit;
  Suffix:=Copy(S, I, MaxInt);
  case Term.Field of
    sfRatio: Result:=Suffix = '';
    sfIdle:
      begin
        case Suffix of
          'M': Term.Value:=Term.Value * 60;
          'H': Term.Value:=Term.Value * 3600;
          '', 'D': Term.Value:=Term.Value * 86400;
          'W': Term.Value:=Term.Value * 604800;
          else exit;
        end;
        Result:=True;
      end;
    sfSize:
      begin
        if Suffix = '' then exit(True);
        Base:=1000;
        if (Length(Suffix) = 3) and (Suffix[2] = 'I') then begin
          Base:=1024;
          Delete(Suffix, 2, 1);
        end;
        for I:=Low(Units) to High(Units) do
          if Suffix = Units[I] then begin
            Term.Value:=Term.Value * IntPower(Base, I);
            exit(True);
          end;
      end;
  end;
end;

procedure CompileSearch(out Query: TSmartQuery; const Text: string; AsOf: Int64);
const
  Names: array[TSearchField] of string = ('NAME', 'PATH', 'LABEL', 'TRACKER',
    'HEALTH', 'STATUS', 'RATIO', 'SIZE', 'IDLE', 'FAILED');
var
  S, Token, Prefix: string;
  Term: TSearchTerm;
  I, P, N: Integer;
  Field: TSearchField;
  Quoted, Advanced: Boolean;
begin
  Query:=Default(TSmartQuery);
  Query.AsOf:=AsOf;
  S:=UTF8UpperCase(Trim(Text));
  if S = '' then exit;
  Advanced:=False;
  I:=1;
  while I <= Length(S) do begin
    Token:='';
    Quoted:=False;
    while I <= Length(S) do begin
      if S[I] = '"' then
        Quoted:=not Quoted
      else if not Quoted and (S[I] <= ' ') then
        break
      else
        Token:=Token + S[I];
      Inc(I);
    end;
    while (I <= Length(S)) and (S[I] <= ' ') do Inc(I);
    Term:=Default(TSearchTerm);
    Term.Text:=Token;
    P:=Pos(':', Token);
    if P > 1 then begin
      Prefix:=Copy(Token, 1, P - 1);
      for Field:=Low(TSearchField) to High(TSearchField) do
        if Prefix = Names[Field] then begin
          Advanced:=True;
          Term.Field:=Field;
          Term.Text:=Copy(Token, P + 1, MaxInt);
          if Field in [sfRatio, sfSize, sfIdle] then begin
            Query.Numeric:=True;
            if not ParseNumber(Term) then Term.Text:='';
          end;
          if Field = sfPath then Query.NeedsPath:=True;
          if Field = sfStatus then Query.NeedsStatus:=True;
          // A single label containing a comma can render identically to two
          // labels. Compare structured label matches even when the cell is unchanged.
          if Field in [sfRatio, sfSize, sfIdle, sfHealth, sfStatus, sfTracker, sfFailedHost, sfLabel] then
            Query.Dynamic:=True;
          break;
        end;
    end;
    N:=Length(Query.Terms);
    SetLength(Query.Terms, N + 1);
    Query.Terms[N]:=Term;
  end;
  // Preserve the original contiguous substring search for ordinary phrases.
  if not Advanced then begin
    SetLength(Query.Terms, 1);
    Query.Terms[0].Text:=StringReplace(S, '"', '', [rfReplaceAll]);
  end;
end;

function MatchTerm(const Term: TSearchTerm; const Row: TSearchRow;
  const Data: TSearchData; AsOf: Int64): Boolean;
var
  I, Total, Pending, Failed: Integer;
  V: Double;
  S, Host: string;
  Tracker: TJSONObject;
begin
  Result:=False;
  S:=Term.Text;
  if S = '' then exit;
  case Term.Field of
    sfName: exit(Pos(S, Row.UpperName) > 0);
    sfPath: exit(Pos(S, UTF8UpperCase(Data.Path)) > 0);
    sfLabel:
      begin
        if Row.Labels = nil then exit;
        if S = 'NONE' then exit(Row.Labels.Count = 0);
        for I:=0 to Row.Labels.Count - 1 do
          if UTF8UpperCase(Row.Labels.Strings[I]) = S then exit(True);
        exit;
      end;
    sfTracker, sfFailedHost:
      begin
        if Row.Trackers = nil then exit;
        for I:=0 to Row.Trackers.Count - 1 do begin
          Tracker:=Row.Trackers.Objects[I];
          if (Term.Field = sfFailedHost) and (TrackerState(Tracker) <> tsFailed) then continue;
          Host:=UTF8UpperCase(TrackerHost(Tracker.Get('announce', '')));
          if S[1] = '=' then begin
            if (Host <> '') and (S = '='+Host) then exit(True);
          end
          else if Pos(S, Host) > 0 then exit(True);
        end;
        exit;
      end;
    sfHealth:
      begin
        TrackerCounts(Row, Total, Pending, Failed);
        case S of
          'OK': exit((Total > 0) and (Failed + Pending = 0));
          'FAILED': exit((Total > 0) and (Failed = Total));
          'PARTIAL': exit((Failed > 0) and (Total > Pending + Failed));
          'PENDING': exit(Pending > 0);
          'ISSUES': exit(Failed > 0);
        end;
        exit;
      end;
    sfStatus:
      begin
        case S of
          'DOWNLOADING': exit(stDownloading in Data.Status);
          'SEEDING': exit(stSeeding in Data.Status);
          'STOPPED': exit(stStopped in Data.Status);
          'COMPLETE', 'COMPLETED': exit(stComplete in Data.Status);
          'ACTIVE': exit(stActive in Data.Status);
          'INACTIVE': exit(Data.Status * [stActive, stStopped] = []);
          'WAITING': exit(stWaiting in Data.Status);
          'VERIFYING': exit(stVerifying in Data.Status);
          'ERROR': exit(stError in Data.Status);
          'TROUBLE': exit((stError in Data.Status) or TrackerIssue(Row));
        end;
        exit;
      end;
    sfRatio: V:=Data.Ratio;
    sfSize: V:=Data.Size;
    sfIdle:
      begin
        if Data.LastActive <= 0 then exit;
        V:=AsOf - Data.LastActive;
      end;
  end;
  if V < 0 then exit;
  case Term.Op of
    opEqual: Result:=V = Term.Value;
    opLess: Result:=V < Term.Value;
    opLessEqual: Result:=V <= Term.Value;
    opGreater: Result:=V > Term.Value;
    opGreaterEqual: Result:=V >= Term.Value;
  end;
end;

function MatchSearch(const Query: TSmartQuery; const Row: TSearchRow;
  const Data: TSearchData): Boolean;
var
  I: Integer;
begin
  for I:=0 to High(Query.Terms) do
    if not MatchTerm(Query.Terms[I], Row, Data, Query.AsOf) then exit(False);
  Result:=True;
end;

// SavedViews.Office.1 can contain both the layout for view 1 on Office
// and the list of view names on a separate connection called Office.1.
// Only numeric keys belong to that list. Column presets use the same format.
function IsViewID(const Key: string): Boolean;
var
  ID: Integer;
begin
  Result:=TryStrToInt(Key, ID) and (ID > 0) and (Key = IntToStr(ID));
end;

procedure ReadViewIDs(Settings: TCustomIniFile; const Section: string; IDs: TStrings);
var
  I: Integer;
begin
  Settings.ReadSection(Section, IDs);
  for I:=IDs.Count - 1 downto 0 do
    if not IsViewID(IDs[I]) then IDs.Delete(I);
end;

procedure DeleteViewLayout(Settings: TCustomIniFile; const Section: string);
var
  Keys: TStringList;
  I: Integer;
begin
  Keys:=TStringList.Create;
  try
    ReadViewIDs(Settings, Section, Keys);
    if Keys.Count = 0 then begin
      Settings.EraseSection(Section);
      exit;
    end;
    Settings.ReadSection(Section, Keys);
    for I:=0 to Keys.Count - 1 do
      if not IsViewID(Keys[I]) then Settings.DeleteKey(Section, Keys[I]);
  finally
    Keys.Free;
  end;
end;

function EncodeView(const Text: string; const Keys: TSmartKeyList): string;
var
  Values: TJSONArray;
  I: Integer;
begin
  Values:=TJSONArray.Create([Text]);
  try
    for I:=0 to High(Keys) do
      Values.Add(TJSONArray.Create([Ord(Keys[I].Kind), Keys[I].Value]));
    Result:=Values.AsJSON;
  finally
    Values.Free;
  end;
end;

function DecodeView(const Source: string; out Text: string; out Keys: TSmartKeyList): Boolean;
var
  Values: TJSONData;
  Pair: TJSONArray;
  I, K, Status: Integer;
  Parsed: TSmartKeyList;
begin
  Result:=False;
  Values:=nil;
  try
    try
      Values:=GetJSON(Source);
      if not (Values is TJSONArray) or (Values.Count = 0) or
        (Values.Items[0].JSONType <> jtString) then exit;
      SetLength(Parsed, Values.Count - 1);
      for I:=1 to Values.Count - 1 do begin
        if not (Values.Items[I] is TJSONArray) then exit;
        Pair:=TJSONArray(Values.Items[I]);
        // AsInteger rounds JSON floats and narrows 64-bit numbers. Reject
        // malformed keys before they can select a different filter group.
        if (Pair.Count <> 2) or not (Pair[0] is TJSONIntegerNumber) or
          (Pair[1].JSONType <> jtString) then exit;
        K:=Pair.Integers[0];
        if (K < Ord(Low(TGroupKind))) or (K > Ord(High(TGroupKind))) then exit;
        Parsed[I - 1].Kind:=TGroupKind(K);
        Parsed[I - 1].Value:=Pair.Strings[1];
        if (K = Ord(gkStatus)) and
          (not TryStrToInt(Pair.Strings[1], Status) or (Status < 1) or (Status > 7)) then exit;
      end;
      Text:=Values.Items[0].AsString;
      Keys:=Parsed;
      Result:=True;
    except
      on E: EJSONParser do exit;
      on E: EConvertError do exit;
    end;
  finally
    Values.Free;
  end;
end;

function EditedLabels(Current: TJSONArray; Input: TStrings; Mode: TLabelMode): TJSONArray;
var
  Labels, Changes: TStringList;
  I: Integer;
  S: string;
begin
  Labels:=TStringList.Create;
  Changes:=TStringList.Create;
  try
    Labels.CaseSensitive:=True;
    Changes.CaseSensitive:=True;
    for I:=0 to Input.Count - 1 do begin
      S:=Trim(Input[I]);
      if (S <> '') and (Changes.IndexOf(S) < 0) then Changes.Add(S);
    end;
    if Mode <> lmReplace then
      for I:=0 to Current.Count - 1 do begin
        S:=Current.Strings[I];
        if (Mode <> lmRemove) or (Changes.IndexOf(S) < 0) then Labels.Add(S);
      end;
    if Mode <> lmRemove then
      for I:=0 to Changes.Count - 1 do
        if Labels.IndexOf(Changes[I]) < 0 then Labels.Add(Changes[I]);
    Result:=TJSONArray.Create;
    for I:=0 to Labels.Count - 1 do Result.Add(Labels[I]);
  finally
    Changes.Free;
    Labels.Free;
  end;
end;

function LabelRequests(Rows: TJSONArray; Input: TStrings; Mode: TLabelMode;
  out Changed: Integer; out Preview: string): TJSONArray;
var
  I, Group: Integer;
  Groups: TStringList;
  Current, Updated, IDs: TJSONArray;
  Key: string;

  function ShortText(const S: string): string;
  begin
    if UTF8Length(S) > 48 then Result:=UTF8Copy(S, 1, 45) + '...'
    else Result:=S;
  end;

begin
  Changed:=0;
  Preview:='';
  Result:=TJSONArray.Create;
  Groups:=TStringList.Create;
  try
    Groups.Sorted:=True;
    Groups.CaseSensitive:=True;
    try
      for I:=0 to Rows.Count - 1 do begin
        Current:=Rows.Objects[I].Arrays['labels'];
        Updated:=EditedLabels(Current, Input, Mode);
        try
          Key:=Updated.AsJSON;
          if Key = Current.AsJSON then continue;
          Inc(Changed);
          if Changed <= 5 then
            Preview:=Preview + LineEnding + ShortText(Rows.Objects[I].Strings['name']) +
              LineEnding + ShortText(Current.AsJSON) + ' -> ' + ShortText(Key) + LineEnding
          else if Changed = 6 then Preview:=Preview + LineEnding + '...';
          // Transmission replaces the full label set for every ID. Only
          // coalesce requests that produce exactly the same resulting list.
          if Groups.Find(Key, Group) then
            IDs:=TJSONArray(Groups.Objects[Group])
          else begin
            IDs:=TJSONArray.Create;
            Result.Add(TJSONObject.Create(['method', 'torrent-set', 'arguments',
              TJSONObject.Create(['ids', IDs, 'labels', Updated])]));
            Updated:=nil;
            Groups.AddObject(Key, IDs);
          end;
          IDs.Add(Rows.Objects[I].Integers['id']);
        finally
          Updated.Free;
        end;
      end;
    except
      Result.Free;
      raise;
    end;
  finally
    Groups.Free;
  end;
end;

end.
