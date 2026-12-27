unit SearchCache;

{$mode objfpc}{$H+}

interface

uses fpjson;

type
  // Indexed by the source tag. The polling thread owns its own JSON tree.
  TSearchRow = record
    ID, Down, Up: Integer;
    UpperName: string;
    Labels, Trackers: TJSONArray;
  end;
  TSearchRows = array of TSearchRow;

procedure ResizeSearchRows(var Rows: TSearchRows; Count: Integer);
procedure CacheSearchRow(var Row: TSearchRow; const Name: string; Data: TJSONObject);

implementation

uses SysUtils, LazUTF8;

procedure ResizeSearchRows(var Rows: TSearchRows; Count: Integer);
var
  I: Integer;
begin
  for I:=Count to High(Rows) do begin
    Rows[I].Labels.Free;
    Rows[I].Trackers.Free;
  end;
  SetLength(Rows, Count);
end;

procedure CacheSearchRow(var Row: TSearchRow; const Name: string; Data: TJSONObject);
var
  A: TJSONData;
begin
  Row.UpperName:=UTF8UpperCase(Name);
  FreeAndNil(Row.Labels);
  FreeAndNil(Row.Trackers);
  A:=Data.Find('labels');
  if A is TJSONArray then Row.Labels:=A.Clone as TJSONArray;
  A:=Data.Find('trackerStats');
  if A is TJSONArray then Row.Trackers:=A.Clone as TJSONArray;
end;

end.
