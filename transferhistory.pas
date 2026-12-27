{ Connection-local history. No extra RPC requests and no torrent data on disk. }
unit TransferHistory;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, Controls, ComCtrls, StdCtrls, ExtCtrls, Types, LCLType,
  Appearance, SearchCache;

const
  HistoryCapacity = 360;
  ActivityCapacity = 500;

resourcestring
  shHistory = 'History';
  shTransfers = 'Transfer history';
  shSession = 'All torrents';
  shSelected = 'Selected torrent';
  shActivity = 'Activity log';
  shDownload = 'Download';
  shUpload = 'Upload';
  shNoSelection = 'Select a torrent to see its transfer history.';
  shCollecting = 'Waiting for transfer samples...';
  shAdded = 'Added';
  shRemoved = 'Removed';
  shComplete = 'Download complete';
  shFailed = '%s failed';
  shTrouble = 'Transfer error';
  shTrackerIssue = 'Tracker failure';
  shRecovered = 'Recovered';
  shMonitoring = 'Monitoring %d torrents';
  shLogHint = 'This connection only. The last %d events are kept in memory.';

type
  TTransferRate = record
    Down, Up: Int64;
  end;
  TActiveTransfer = record
    ID, Down, Up: Integer;
  end;
  THistoryPoint = record
    Stamp: TDateTime;
    Tick: QWord;
    Total: TTransferRate;
    Active: array of TActiveTransfer;
  end;

  TTransferHistory = class(TTabSheet)
  private
    FPoints: array[0..HistoryCapacity-1] of THistoryPoint;
    FFirst, FCount, FStored, FTarget: Integer;
    FTorrentName: string;
    FMode: TComboBox;
    FTop: TPanel;
    FTitle: TLabel;
    FLog: TListBox;
    FChart: TPaintBox;
    FPalette: TViewPalette;
    procedure DropOldest;
    procedure ChangeMode(Sender: TObject);
    procedure DrawChart(Sender: TObject);
    procedure DrawLogItem(Control: TWinControl; Index: Integer; R: TRect;
      State: TOwnerDrawState);
  public
    constructor Create(AOwner: TComponent); override;
    procedure SetTheme(const P: TViewPalette; Modern: Boolean);
    procedure Reset;
    procedure AddEvent(const What: string; const Subject: string = '');
    procedure Sample(const Rows: TSearchRows);
    procedure SampleAt(const Rows: TSearchRows; TimeStamp: TDateTime; TimeTick: QWord);
    procedure SelectTorrent(ID: Integer; const TorrentName: string);
    procedure ShowMode(Index: Integer);
    function RateAt(Index, ID: Integer): TTransferRate;
    property SampleCount: Integer read FCount;
    property Log: TListBox read FLog;
  end;

implementation

uses Math, Main;

constructor TTransferHistory.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Caption:=shHistory;
  Name:='tabHistory';
  FTop:=TPanel.Create(Self);
  FTop.Parent:=Self;
  FTop.Align:=alTop;
  FTop.BevelOuter:=bvNone;
  FTop.BorderWidth:=6;
  FMode:=TComboBox.Create(Self);
  FMode.Parent:=FTop;
  FMode.Style:=csDropDownList;
  FMode.Items.Add(shSession);
  FMode.Items.Add(shSelected);
  FMode.Items.Add(shActivity);
  FMode.ItemIndex:=0;
  FMode.Align:=alLeft;
  FMode.Width:=Max(144, FMode.Height*7);
  FMode.OnChange:=@ChangeMode;
  FTop.Height:=FMode.Height+12;
  FTitle:=TLabel.Create(Self);
  FTitle.Parent:=FTop;
  FTitle.Align:=alClient;
  FTitle.AutoSize:=False;
  FTitle.ShowAccelChar:=False;
  FTitle.Layout:=tlCenter;
  FTitle.BorderSpacing.Left:=12;
  FTitle.ShowHint:=True;
  FChart:=TPaintBox.Create(Self);
  FChart.Parent:=Self;
  FChart.Align:=alClient;
  FChart.OnPaint:=@DrawChart;
  FLog:=TListBox.Create(Self);
  FLog.Parent:=Self;
  FLog.Align:=alClient;
  FLog.Visible:=False;
  FLog.Style:=lbOwnerDrawFixed;
  FLog.ItemHeight:=Max(22, Abs(Font.Height)+10);
  FLog.OnDrawItem:=@DrawLogItem;
  DoubleBuffered:=True;
  ChangeMode(nil);
end;

procedure TTransferHistory.SetTheme(const P: TViewPalette; Modern: Boolean);
begin
  FPalette:=P;
  if not Modern then begin
    FPalette:=ViewPalette(vtLight);
    FPalette.Paper:=clWindow;
    FPalette.Ink:=clWindowText;
    FPalette.Rail:=clBtnFace;
    FPalette.Muted:=clWindowText;
    FPalette.Selection:=clHighlight;
  end;
  FTop.Color:=FPalette.Rail;
  FTitle.Font.Color:=FPalette.Ink;
  FLog.Color:=FPalette.Paper;
  FLog.Font.Color:=FPalette.Ink;
  FMode.Color:=FPalette.Paper;
  FMode.Font.Color:=FPalette.Ink;
  FChart.Invalidate;
end;

procedure TTransferHistory.DrawLogItem(Control: TWinControl; Index: Integer;
  R: TRect; State: TOwnerDrawState);
begin
  if (Index < 0) or (Index >= FLog.Count) then exit;
  with FLog.Canvas do begin
    Brush.Color:=FPalette.Paper;
    Font.Color:=FPalette.Ink;
    if odSelected in State then begin
      Brush.Color:=FPalette.Selection;
      if Brush.Color = clHighlight then Font.Color:=clHighlightText;
    end;
    FillRect(R);
    TextOut(R.Left+8, R.Top+(R.Height-TextHeight('Xy')) div 2, FLog.Items[Index]);
  end;
end;

procedure TTransferHistory.DropOldest;
begin
  Dec(FStored, Length(FPoints[FFirst].Active));
  FPoints[FFirst].Active:=nil;
  FFirst:=(FFirst+1) mod HistoryCapacity;
  Dec(FCount);
end;

procedure TTransferHistory.Reset;
begin
  while FCount > 0 do DropOldest;
  FLog.Clear;
  FLog.ScrollWidth:=0;
  SelectTorrent(0, '');
  FChart.Invalidate;
end;

procedure TTransferHistory.AddEvent(const What: string; const Subject: string);
var
  S: string;
  OldTop, LineWidth: Integer;
begin
  S:=FormatDateTime('hh:nn:ss', Now) + '     ' + What;
  if Subject <> '' then S:=S + '     ' + Subject;
  S:=StringReplace(StringReplace(S, #10, ' ', [rfReplaceAll]), #13, ' ', [rfReplaceAll]);
  // Keep the entry being read in view, even without an explicit selection.
  // A fixed scroll extent truncates long torrent names on scaled displays.
  OldTop:=FLog.TopIndex;
  FLog.Canvas.Font.Assign(FLog.Font);
  LineWidth:=FLog.Canvas.TextWidth(S) + 16;
  if LineWidth > FLog.ScrollWidth then FLog.ScrollWidth:=LineWidth;
  FLog.Items.Insert(0, S);
  if FLog.Items.Count > ActivityCapacity then FLog.Items.Delete(ActivityCapacity);
  if OldTop > 0 then FLog.TopIndex:=Min(OldTop + 1, FLog.Count - 1)
  else FLog.TopIndex:=0;
end;

procedure TTransferHistory.Sample(const Rows: TSearchRows);
begin
  SampleAt(Rows, Now, GetTickCount64);
end;

procedure TTransferHistory.SampleAt(const Rows: TSearchRows; TimeStamp: TDateTime; TimeTick: QWord);
const
  // Cap the memory used by continuously busy libraries (about 3 MiB).
  MaxStored = 262144;
var
  I, N, Slot: Integer;
begin
  N:=0;
  for I:=0 to High(Rows) do
    if (Rows[I].Down <> 0) or (Rows[I].Up <> 0) then Inc(N);
  while (FCount > 0) and ((FCount = HistoryCapacity) or
    (FStored + N > MaxStored)) do DropOldest;
  Slot:=(FFirst+FCount) mod HistoryCapacity;
  with FPoints[Slot] do begin
    Stamp:=TimeStamp;
    Tick:=TimeTick;
    Total:=Default(TTransferRate);
    SetLength(Active, N);
    Inc(FStored, N);
    N:=0;
    for I:=0 to High(Rows) do begin
      if (Rows[I].Down = 0) and (Rows[I].Up = 0) then continue;
      Active[N].ID:=Rows[I].ID;
      Active[N].Down:=Rows[I].Down;
      Active[N].Up:=Rows[I].Up;
      Inc(Total.Down, Rows[I].Down);
      Inc(Total.Up, Rows[I].Up);
      Inc(N);
    end;
  end;
  Inc(FCount);
  if FChart.IsVisible then FChart.Invalidate;
end;

function TTransferHistory.RateAt(Index, ID: Integer): TTransferRate;
var
  I: Integer;
begin
  Result:=Default(TTransferRate);
  if (Index < 0) or (Index >= FCount) then exit;
  with FPoints[(FFirst+Index) mod HistoryCapacity] do begin
    if ID = 0 then exit(Total);
    for I:=0 to High(Active) do
      if Active[I].ID = ID then begin
        Result.Down:=Active[I].Down;
        Result.Up:=Active[I].Up;
        exit;
      end;
  end;
end;

procedure TTransferHistory.SelectTorrent(ID: Integer; const TorrentName: string);
begin
  if (FTarget = ID) and (FTorrentName = TorrentName) then exit;
  FTarget:=ID;
  FTorrentName:=TorrentName;
  if FMode.ItemIndex = 1 then ChangeMode(nil);
end;

procedure TTransferHistory.ShowMode(Index: Integer);
begin
  FMode.ItemIndex:=Index;
  ChangeMode(nil);
end;

procedure TTransferHistory.ChangeMode(Sender: TObject);
begin
  FLog.Visible:=FMode.ItemIndex = 2;
  FChart.Visible:=not FLog.Visible;
  case FMode.ItemIndex of
    1: FTitle.Caption:=FTorrentName;
    2: FTitle.Caption:=Format(shLogHint, [ActivityCapacity]);
    else FTitle.Caption:=shTransfers;
  end;
  FTitle.Hint:=FTitle.Caption;
  FChart.Invalidate;
end;

procedure TTransferHistory.DrawChart(Sender: TObject);
var
  I, ID, W, H, Pad, LineH, TopY, BottomY, StartX, EndX, X, Y, LabelX: Integer;
  FirstTick, Span: QWord;
  Peak: Int64;
  Values: array[0..HistoryCapacity-1] of TTransferRate;
  S: string;

  function Rate(Value: Int64): string;
  begin
    Result:=GetHumanSize(Value, 1, '0 B')+sPerSecond;
  end;

  procedure DrawSeries(Down: Boolean; Ink: TColor);
  var
    Value: Int64;
    K: Integer;
  begin
    with FChart.Canvas do begin
      Pen.Color:=Ink;
      Pen.Width:=2;
      Pen.Style:=psSolid;
      for K:=0 to FCount-1 do begin
        if Down then Value:=Values[K].Down else Value:=Values[K].Up;
        X:=EndX;
        if Span > 0 then X:=StartX + Round((EndX-StartX) *
          ((FPoints[(FFirst+K) mod HistoryCapacity].Tick-FirstTick) / Span));
        Y:=BottomY-Round((BottomY-TopY)*(Value/Peak));
        if K = 0 then MoveTo(X, Y) else LineTo(X, Y);
      end;
      Brush.Color:=Ink;
      Ellipse(X-2, Y-2, X+3, Y+3);
      Pen.Width:=1;
    end;
  end;

begin
  W:=FChart.Width;
  H:=FChart.Height;
  with FChart.Canvas do begin
    Font.Assign(Self.Font);
    Brush.Color:=FPalette.Paper;
    FillRect(Rect(0, 0, W, H));
    LineH:=TextHeight('Xy')+4;
    Pad:=Max(6, LineH div 2);
    ID:=0;
    if FMode.ItemIndex = 1 then ID:=FTarget;
    if (FCount = 0) or ((FMode.ItemIndex = 1) and (ID = 0)) then begin
      Font.Color:=FPalette.Muted;
      if FCount = 0 then S:=shCollecting else S:=shNoSelection;
      TextOut(Pad, Pad, S);
      exit;
    end;
    Peak:=1;
    for I:=0 to FCount-1 do begin
      Values[I]:=RateAt(I, ID);
      Peak:=Max(Peak, Max(Values[I].Up, Values[I].Down));
    end;
    S:=shDownload+'  '+Rate(Values[FCount-1].Down);
    Font.Color:=FPalette.Accent;
    TextOut(Pad, Pad, S);
    LabelX:=TextWidth(S)+Pad*4;
    TopY:=LineH+Pad*2;
    S:=shUpload+'  '+Rate(Values[FCount-1].Up);
    Font.Color:=FPalette.Success;
    if LabelX+TextWidth(S)+Pad > W then begin
      TextOut(Pad, Pad+LineH, S);
      Inc(TopY, LineH);
    end
    else TextOut(LabelX, Pad, S);
    BottomY:=H-LineH-Pad;
    EndX:=W-Pad;
    StartX:=TextWidth(Rate(Peak))+Pad*2;
    if (BottomY-TopY < 2*LineH) or (EndX-StartX < 80) then exit;
    Font.Color:=FPalette.Muted;
    Pen.Color:=FPalette.Rule;
    Pen.Width:=1;
    for I:=0 to 2 do begin
      Y:=BottomY-(BottomY-TopY)*I div 2;
      MoveTo(StartX, Y);
      LineTo(EndX, Y);
      if (I mod 2 = 0) or (BottomY-TopY > LineH*3) then
        TextOut(Pad, Y-LineH div 2, Rate(Peak*I div 2));
    end;
    FirstTick:=FPoints[FFirst].Tick;
    with FPoints[(FFirst+FCount-1) mod HistoryCapacity] do begin
      Span:=Tick-FirstTick;
      S:=FormatDateTime('hh:nn:ss', Stamp);
    end;
    TextOut(EndX-TextWidth(S), BottomY+4, S);
    if (Span > 0) and (EndX-StartX > 2*TextWidth(S)+Pad) then
      TextOut(StartX, BottomY+4, FormatDateTime('hh:nn:ss', FPoints[FFirst].Stamp));
    DrawSeries(True, FPalette.Accent);
    DrawSeries(False, FPalette.Success);
  end;
end;

end.
