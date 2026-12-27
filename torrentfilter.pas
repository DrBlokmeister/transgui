unit TorrentFilter;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpjson;

type
  TStatusFilters = set of 0..7;
  TGroupKind = (gkStatus, gkFolder, gkLabel, gkTracker);
  TGroupKey = record
    Kind: TGroupKind;
    Value: string;
  end;

  // Match any value within a group, and require every selected group.
  TTorrentFilter = class
  private
    FGroups: array[gkFolder..gkTracker] of TStringList;
    FStatuses: TStatusFilters;
  public
    constructor Create;
    destructor Destroy; override;
    procedure IncludeKey(const Key: TGroupKey);
    function Contains(const Key: TGroupKey): Boolean;
    function Matches(const Statuses: TStatusFilters; const Folder, Tracker: string;
      Labels: TJSONArray): Boolean;
  end;

implementation

constructor TTorrentFilter.Create;
var
  Kind: TGroupKind;
begin
  inherited Create;
  for Kind:=gkFolder to gkTracker do begin
    FGroups[Kind]:=TStringList.Create;
    FGroups[Kind].CaseSensitive:=True;
    FGroups[Kind].Sorted:=True;
    FGroups[Kind].Duplicates:=dupIgnore;
  end;
end;

destructor TTorrentFilter.Destroy;
var
  Kind: TGroupKind;
begin
  for Kind:=gkFolder to gkTracker do FGroups[Kind].Free;
  inherited Destroy;
end;

procedure TTorrentFilter.IncludeKey(const Key: TGroupKey);
begin
  if Key.Kind <> gkStatus then
    FGroups[Key.Kind].Add(Key.Value)
  else if Key.Value <> '0' then
    Include(FStatuses, StrToInt(Key.Value));
end;

function TTorrentFilter.Contains(const Key: TGroupKey): Boolean;
begin
  if Key.Kind = gkStatus then
    Result:=StrToInt(Key.Value) in FStatuses
  else
    Result:=FGroups[Key.Kind].IndexOf(Key.Value) >= 0;
end;

function TTorrentFilter.Matches(const Statuses: TStatusFilters;
  const Folder, Tracker: string; Labels: TJSONArray): Boolean;
var
  I: Integer;
begin
  if (FStatuses <> []) and (FStatuses * Statuses = []) then exit(False);
  if (FGroups[gkFolder].Count > 0) and (FGroups[gkFolder].IndexOf(Folder) < 0) then exit(False);
  if (FGroups[gkTracker].Count > 0) and (FGroups[gkTracker].IndexOf(Tracker) < 0) then exit(False);
  if FGroups[gkLabel].Count = 0 then exit(True);
  if Labels <> nil then
    for I:=0 to Labels.Count - 1 do
      if FGroups[gkLabel].IndexOf(Labels.Strings[I]) >= 0 then exit(True);
  Result:=False;
end;

end.
