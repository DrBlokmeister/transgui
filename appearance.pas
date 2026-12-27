{ Transmission Remote GUI, GPL v2 or later. Native drawing for the main window. }
unit Appearance;

{$mode objfpc}{$H+}

interface

uses
  {$ifdef windows}Windows, Registry,{$endif}
  Classes, SysUtils, Graphics, Types, Controls, Menus, LCLType, Math;

type
  TViewTheme = (vtSystem, vtLight, vtDark);
  TViewPalette = record
    Paper, Stripe, Rail, Rule, Ink, Muted, Accent, Selection, Success, Alert: TColor;
  end;
  TFilterChip = record
    Text: string;
    Row: Integer;
  end;
  TFilterChips = array of TFilterChip;
  TStripClick = procedure(Row: Integer) of object;

  // The model owns the selection. Chips only identify the sidebar row to remove.
  TFilterStrip = class(TCustomControl)
  private
    FChips: TFilterChips;
    FRects: array of TRect;
    FCountText: string;
    FSidebarWidth, FOverflowIndex, FFocus: Integer;
    FOverflow: TPopupMenu;
    FMenuCurrent: Boolean;
    procedure SetSidebarWidth(Value: Integer);
    procedure ActivateChip(Index: Integer);
    procedure RemoveFromMenu(Sender: TObject);
    function Hit(X, Y: Integer): Integer;
  protected
    procedure Paint; override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoEnter; override;
    procedure DoExit; override;
  public
    Palette: TViewPalette;
    OnRemove: TStripClick;
    procedure SetChips(const Value: TFilterChips);
    procedure SetCount(Shown, Total, Selected: Integer);
    property SidebarWidth: Integer read FSidebarWidth write SetSidebarWidth;
    property Align;
    property TabStop;
  end;

function ViewPalette(Theme: TViewTheme): TViewPalette;
procedure DrawFlatProgress(C: TCanvas; const Bounds: TRect; Progress: Double; const P: TViewPalette);
procedure BuildViewIcons(Images: TImageList; Size: Integer; const P: TViewPalette);
procedure DrawViewText(C: TCanvas; R: TRect; const S: string; Ink: TColor;
  Alignment: TAlignment = taLeftJustify);

resourcestring
  sAppearance = 'Appearance';
  sClassicLayout = 'Classic layout';
  sSideInspector = 'Side inspector';
  sRoomyRows = 'Comfortable rows';
  sSystemTheme = 'Use system colors';
  sLightTheme = 'Light';
  sDarkTheme = 'Dark';
  sStatusGroup = 'Status';
  sFolderGroup = 'Folders';
  sLabelGroup = 'Labels';
  sTrackerGroup = 'Trackers';
  sViewCount = '%d of %d torrents';
  sViewSelected = '%d selected';
  sRemoveFilter = 'Remove filter';

implementation

function SystemDark: Boolean;
var
  R, G, B: Byte;
begin
  RedGreenBlue(ColorToRGB(clWindow), R, G, B);
  Result:=(R + 2 * G + B < 512);
  {$ifdef windows}
  // A Win32 window color can stay light even with the dark app preference.
  with TRegistry.Create(KEY_READ) do
  try
    RootKey:=HKEY_CURRENT_USER;
    if OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize')
      and (GetDataType('AppsUseLightTheme') = rdInteger) then
      Result:=ReadInteger('AppsUseLightTheme') = 0;
  finally
    Free;
  end;
  {$endif}
end;

function ViewPalette(Theme: TViewTheme): TViewPalette;
{$ifdef windows}
var
  Contrast: THighContrast;
{$endif}
begin
  with Result do begin
    {$ifdef windows}
    FillChar(Contrast, SizeOf(Contrast), 0);
    Contrast.cbSize:=SizeOf(Contrast);
    if SystemParametersInfo(SPI_GETHIGHCONTRAST, SizeOf(Contrast), @Contrast, 0) and
       ((Contrast.dwFlags and HCF_HIGHCONTRASTON) <> 0) then begin
      Paper:=clWindow;
      Stripe:=Paper;
      Rail:=Paper;
      Rule:=clWindowText;
      Ink:=clWindowText;
      Muted:=Ink;
      Accent:=Ink;
      Selection:=clHighlight;
      Success:=Ink;
      Alert:=Ink;
      exit;
    end;
    {$endif}
    if (Theme = vtDark) or ((Theme = vtSystem) and SystemDark) then begin
      Paper:=$26201C;
      Stripe:=$2B2420;
      Rail:=$322A24;
      Rule:=$51453C;
      Ink:=$F7F2ED;
      Muted:=$CCBBAF;
      Accent:=$FFBC80;
      Selection:=$5D4022;
      Success:=$B6DB6A;
      Alert:=$9499FF;
    end
    else begin
      Paper:=clWhite;
      Stripe:=$FCFAF8;
      Rail:=$FAF7F5;
      Rule:=$E9E2DC;
      Ink:=$352418;
      Muted:=$746152;
      Accent:=$BA6312;
      Selection:=$FFECE0;
      Success:=$5B7310;
      Alert:=$363AB4;
    end;
  end;
end;

procedure DrawViewText(C: TCanvas; R: TRect; const S: string; Ink: TColor; Alignment: TAlignment);
var
  Style: TTextStyle;
begin
  if R.Right <= R.Left then exit;
  Style:=C.TextStyle;
  Style.Layout:=tlCenter;
  Style.Alignment:=Alignment;
  Style.SingleLine:=True;
  Style.Wordbreak:=False;
  Style.Opaque:=False;
  Style.EndEllipsis:=True;
  Style.ShowPrefix:=False;
  Style.Clipping:=True;
  C.Font.Color:=Ink;
  C.TextRect(R, R.Left, R.Top, S, Style);
end;

procedure DrawFlatProgress(C: TCanvas; const Bounds: TRect; Progress: Double; const P: TViewPalette);
var
  S: string;
  R: TRect;
  Padding, Mid, W, X, H: Integer;
  Ink: TColor;
begin
  // Leave the selected/alternating row background intact around the indicator.
  R:=Bounds;
  Mid:=(R.Top + R.Bottom) div 2;
  Padding:=Max(2, (R.Bottom - R.Top) div 6);
  Inc(R.Left, Padding);
  Dec(R.Right, Padding);
  Progress:=EnsureRange(Progress, 0.0, 100.0);
  if Progress >= 100 then S:='100%' else S:=Format('%.1f%%', [Progress]);
  W:=C.TextWidth(S);
  X:=R.Right - W - Padding * 2;
  Ink:=C.Font.Color;
  if Progress >= 100 then begin
    H:=Padding;
    if X - H * 2 >= R.Left then begin
      C.Pen.Color:=P.Success;
      C.Pen.Width:=Max(1, Padding div 2);
      C.Polyline([Point(X-2*H, Mid), Point(X-H, Mid+H), Point(X+H div 2, Mid-H)]);
      C.Pen.Width:=1;
    end;
  end
  else if (X - R.Left >= Padding * 3) and (P.Rule <> P.Accent) then begin
    H:=Max(2, Padding div 2);
    C.Brush.Color:=P.Rule;
    C.FillRect(R.Left, Mid-H, X, Mid+H);
    C.Brush.Color:=P.Accent;
    C.FillRect(R.Left, Mid-H, R.Left + Round((X-R.Left)*Progress/100), Mid+H);
  end;
  DrawViewText(C, R, S, Ink, taRightJustify);
end;

// Draw at the requested size rather than stretching the 16-pixel image list.
// Indices correspond to the existing action image indices and torrent states.
procedure BuildViewIcons(Images: TImageList; Size: Integer; const P: TViewPalette);
var
  B: TBitmap;
  I: Integer;

  function D(N: Integer): Integer;
  begin
    Result:=Round(N * (Size-1)/20);
  end;

  procedure Line(X1, Y1, X2, Y2: Integer);
  begin
    B.Canvas.Line(D(X1), D(Y1), D(X2), D(Y2));
  end;

  procedure Ring(X, Y, Radius: Integer);
  begin
    B.Canvas.Ellipse(D(X-Radius), D(Y-Radius), D(X+Radius)+1, D(Y+Radius)+1);
  end;

begin
  Images.Clear;
  Images.Width:=Size;
  Images.Height:=Size;
  B:=TBitmap.Create;
  try
    B.SetSize(Size, Size);
    for I:=0 to 44 do with B.Canvas do begin
      Brush.Style:=bsSolid;
      Brush.Color:=clFuchsia;
      FillRect(0, 0, Size, Size);
      Brush.Style:=bsClear;
      Pen.Width:=Max(1, Round(Size/10));
      Pen.Color:=P.Muted;
      case I of
        0: begin Pen.Color:=P.Accent; Line(2,10,19,10); Line(10,2,10,19); end;
        1: begin
          Pen.Color:=P.Success;
          Polygon([Point(D(5),D(3)), Point(D(17),D(10)), Point(D(5),D(17))]);
        end;
        2,29: begin Line(6,3,6,18); Line(14,3,14,18); end;
        3,23: begin Pen.Color:=P.Alert; Line(4,4,17,17); Line(4,16,17,3); end;
        5: begin Ring(10,10,8); Line(2,10,18,10); Ellipse(D(7),D(2),D(14),D(19)); end;
        8: begin
          Line(2,6,5,6); Ring(7,6,2); Line(9,6,19,6);
          Line(2,14,11,14); Ring(13,14,2); Line(15,14,19,14);
        end;
        9,10,24,26,40,41: begin
          if I = 9 then Pen.Color:=P.Accent;
          if I = 10 then Pen.Color:=P.Success;
          Line(10,2,10,18);
          if I in [9,24,41] then begin Line(3,10,10,17); Line(10,17,17,10); end
          else begin Line(3,10,10,3); Line(10,3,17,10); end;
        end;
        11..13: begin Pen.Color:=P.Alert; Ring(10,10,8); Line(10,5,10,12); Line(10,13,10,15); end;
        14: begin Pen.Color:=P.Success; Line(2,10,8,16); Line(8,16,18,4); end;
        15,25: Line(3,10,18,10);
        16,17,42: begin Ring(10,10,8); Line(10,4,10,10); Line(10,10,14,13); end;
        18: begin Rectangle(D(2),D(3),D(19),D(14)); Line(10,13,10,18); Line(5,17,16,17); end;
        19: begin Line(2,4,18,4); Line(2,10,18,10); Line(2,16,18,16); end;
        20: begin
          Pen.Color:=P.Accent;
          Line(1,11,6,11); Line(6,11,9,3); Line(9,3,12,17); Line(12,17,15,10); Line(15,10,20,10);
        end;
        21: begin
          Pen.Color:=P.Accent;
          RoundRect(D(1),D(6),D(10),D(15),D(6),D(6));
          RoundRect(D(11),D(6),D(20),D(15),D(6),D(6));
          Line(6,10,15,10);
        end;
        22: begin
          Line(2,16,2,4); Line(2,4,8,4); Line(8,4,11,7); Line(11,7,18,7);
          Line(18,7,18,16); Line(18,16,2,16);
        end;
        38: begin Ring(10,10,8); Line(10,11,15,6); Line(5,14,16,14); end;
        43: begin Ring(10,10,7); Ring(10,10,3); Line(10,0,10,3); Line(10,17,10,20);
          Line(0,10,3,10); Line(17,10,20,10); end;
        44: begin
          Line(2,3,10,3); Line(10,3,18,11); Line(18,11,11,18);
          Line(11,18,2,9); Line(2,9,2,3); Ring(6,6,1);
        end;
      end;
      Images.AddMasked(B, clFuchsia);
    end;
  finally
    B.Free;
  end;
end;

procedure TFilterStrip.SetSidebarWidth(Value: Integer);
begin
  if FSidebarWidth = Value then exit;
  FSidebarWidth:=Value;
  Invalidate;
end;

procedure TFilterStrip.SetCount(Shown, Total, Selected: Integer);
var
  S: string;
begin
  S:=Format(sViewCount, [Shown, Total]);
  if Selected > 0 then S:=S + '  ·  ' + Format(sViewSelected, [Selected]);
  if S = FCountText then exit;
  FCountText:=S;
  Invalidate;
end;

procedure TFilterStrip.SetChips(const Value: TFilterChips);
var
  I: Integer;
begin
  if Length(Value) = Length(FChips) then begin
    I:=0;
    while (I < Length(Value)) and (Value[I].Row = FChips[I].Row) and
      (Value[I].Text = FChips[I].Text) do Inc(I);
    if I = Length(Value) then exit;
  end;
  FChips:=Value;
  FMenuCurrent:=False;
  SetLength(FRects, 0);
  FFocus:=0;
  TabStop:=Length(FChips) > 0;
  Invalidate;
end;

procedure TFilterStrip.Paint;
var
  I, Gap, X, Limit, W, Cross, Mid: Integer;
  R: TRect;
  S: string;
  ChipInk: TColor;
begin
  Canvas.Font:=Font;
  Gap:=Max(3, Height div 6);
  Mid:=Height div 2;
  Canvas.Brush.Color:=Palette.Paper;
  Canvas.FillRect(ClientRect);
  Canvas.Brush.Color:=Palette.Rail;
  Canvas.FillRect(0, 0, FSidebarWidth, Height);
  Canvas.Brush.Color:=Palette.Rule;
  Canvas.FillRect(0, Height-1, Width, Height);
  if FSidebarWidth > 0 then begin
    Canvas.Font.Style:=[fsBold];
    DrawViewText(Canvas, Rect(2*Gap,0,FSidebarWidth-Gap,Height), sStatusGroup, Palette.Muted);
    Canvas.Font.Style:=[];
  end;
  X:=FSidebarWidth + 2*Gap;
  Limit:=Max(X, Width - Canvas.TextWidth(FCountText) - 3*Gap);
  if Length(FChips) > 0 then Limit:=Max(X + 9*Gap, Limit);
  DrawViewText(Canvas, Rect(Limit,0,Width-2*Gap,Height), FCountText, Palette.Muted, taRightJustify);
  FOverflowIndex:=-1;
  if Palette.Selection = clHighlight then ChipInk:=clHighlightText
  else ChipInk:=Palette.Accent;
  SetLength(FRects, Length(FChips));
  for I:=0 to High(FChips) do begin
    S:=FChips[I].Text;
    W:=Min(Canvas.TextWidth(S)+7*Gap, 36*Gap);
    if (X + W > Limit) or ((I < High(FChips)) and (X+W+10*Gap > Limit)) then begin
      FOverflowIndex:=I;
      FFocus:=Min(FFocus, I);
      S:='+' + IntToStr(Length(FChips)-I);
      W:=Min(Limit-X, Canvas.TextWidth(S)+4*Gap);
    end;
    R:=Rect(X,Gap div 2,X+W,Height-Gap div 2-1);
    FRects[I]:=R;
    Canvas.Brush.Color:=Palette.Selection;
    Canvas.Pen.Color:=Palette.Selection;
    if Focused and (FFocus = I) then Canvas.Pen.Color:=Palette.Accent;
    Canvas.RoundRect(R, Gap, Gap);
    InflateRect(R, -Gap, 0);
    if FOverflowIndex < 0 then begin
      Cross:=R.Right-2*Gap;
      Canvas.Pen.Color:=ChipInk;
      Canvas.Line(Cross-Gap, Mid-Gap, Cross+Gap+1, Mid+Gap+1);
      Canvas.Line(Cross-Gap, Mid+Gap, Cross+Gap+1, Mid-Gap-1);
      Dec(R.Right, 4*Gap);
    end;
    DrawViewText(Canvas, R, S, ChipInk, taCenter);
    if FOverflowIndex >= 0 then begin
      SetLength(FRects, I+1);
      break;
    end;
    Inc(X, W + Gap);
  end;
end;

procedure TFilterStrip.RemoveFromMenu(Sender: TObject);
begin
  // A refresh while this menu is open may have reordered sidebar rows.
  if FMenuCurrent and Assigned(OnRemove) then OnRemove(TMenuItem(Sender).Tag);
end;

procedure TFilterStrip.ActivateChip(Index: Integer);
var
  Pt: TPoint;
  Item: TMenuItem;
  I: Integer;
begin
  if (Index < 0) or (Index > High(FRects)) then exit;
  if Index = FOverflowIndex then begin
    if FOverflow = nil then FOverflow:=TPopupMenu.Create(Self);
    FOverflow.Items.Clear;
    for I:=Index to High(FChips) do begin
      Item:=TMenuItem.Create(FOverflow);
      Item.Caption:=StringReplace(FChips[I].Text, '&', '&&', [rfReplaceAll]);
      Item.Tag:=FChips[I].Row;
      Item.OnClick:=@RemoveFromMenu;
      FOverflow.Items.Add(Item);
    end;
    Pt:=ClientToScreen(Point(FRects[Index].Left, Height));
    FMenuCurrent:=True;
    FOverflow.PopUp(Pt.X, Pt.Y);
  end
  else if Assigned(OnRemove) then OnRemove(FChips[Index].Row);
end;

function TFilterStrip.Hit(X, Y: Integer): Integer;
begin
  for Result:=0 to High(FRects) do
    if PtInRect(FRects[Result], Point(X,Y)) then exit;
  Result:=-1;
end;

procedure TFilterStrip.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited MouseMove(Shift, X, Y);
  I:=Hit(X, Y);
  if I >= 0 then begin
    Cursor:=crHandPoint;
    Hint:=sRemoveFilter;
    if I <> FOverflowIndex then Hint:=Hint + '  ' + FChips[I].Text;
  end
  else begin
    Cursor:=crDefault;
    Hint:='';
  end;
end;

procedure TFilterStrip.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button = mbLeft then ActivateChip(Hit(X, Y));
end;

procedure TFilterStrip.KeyDown(var Key: Word; Shift: TShiftState);
begin
  case Key of
    VK_LEFT: FFocus:=Max(0, FFocus-1);
    VK_RIGHT: FFocus:=Max(0, Min(High(FRects), FFocus+1));
    VK_SPACE, VK_RETURN: ActivateChip(FFocus);
    else begin inherited KeyDown(Key, Shift); exit; end;
  end;
  Key:=0;
  Invalidate;
end;

procedure TFilterStrip.DoEnter;
begin
  inherited DoEnter;
  Invalidate;
end;

procedure TFilterStrip.DoExit;
begin
  inherited DoExit;
  Invalidate;
end;

end.
