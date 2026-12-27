{ The Classic branch keeps using the original MainForm keys. The new controls
  have a separate section so even a side inspector cannot overwrite VSplitter. }
const
  ViewSection = 'Appearance';

type
  TViewGrid = class(TVarGrid);

function TMainForm.ModernView: Boolean;
begin
  Result:=(FClassic <> nil) and not (csDestroying in ComponentState) and not FClassic.Checked;
end;

function TMainForm.SideInspector: Boolean;
begin
  Result:=ModernView and FSide.Checked;
end;

function TMainForm.ListColor(Grid: TVarGrid; Connected: Boolean): TColor;
begin
  if ModernView then begin
    if (Grid = lvFilter) or not Connected then Result:=FPalette.Rail
    else Result:=FPalette.Paper;
  end
  else if Connected then Result:=clWindow
  else Result:=clBtnFace;
end;

procedure TMainForm.InitializeAppearance;
var
  MenuRoot: TMenuItem;
  K: TGroupKind;

  function Choice(const Text, ItemName: string): TMenuItem;
  begin
    Result:=TMenuItem.Create(Self);
    Result.Caption:=Text;
    Result.Name:=ItemName;
    if Text <> '-' then Result.OnClick:=@ChangeAppearance;
    MenuRoot.Add(Result);
  end;

begin
  FClassicSidebar:=Ini.ReadInteger('MainForm', 'HSplitter', HSplitter.GetSplitterPosition);
  FClassicDetails:=Ini.ReadInteger('MainForm', 'VSplitter', VSplitter.GetSplitterPosition);
  FClassicButtonSize:=MainToolBar.ButtonHeight;
  FClassicToolbarImages:=MainToolBar.Images;
  FClassicBigToolbar:=acBigToolbar.Checked;
  FViewIcons:=TImageList.Create(Self);
  FToolbarIcons:=TImageList.Create(Self);
  FFilterStrip:=TFilterStrip.Create(Self);
  FFilterStrip.Name:='FilterStrip';
  FFilterStrip.Visible:=False;
  FFilterStrip.Parent:=panTop;
  FFilterStrip.Align:=alTop;
  FFilterStrip.ShowHint:=True;
  FFilterStrip.OnRemove:=@RemoveFilterChip;
  MenuRoot:=TMenuItem.Create(Self);
  MenuRoot.Name:='miAppearance';
  MenuRoot.Caption:=sAppearance;
  miView.Add(MenuRoot);
  FClassic:=Choice(sClassicLayout, 'miClassicLayout');
  FClassic.Checked:=Ini.ReadBool(ViewSection, 'Classic', False);
  FSide:=Choice(sSideInspector, 'miSideInspector');
  FSide.Checked:=Ini.ReadBool(ViewSection, 'SideInspector', False);
  FRoomy:=Choice(sRoomyRows, 'miRoomyRows');
  FRoomy.Checked:=Ini.ReadBool(ViewSection, 'Comfortable', False);
  Choice('-', '');
  FThemeChoices[vtSystem]:=Choice(sSystemTheme, 'miSystemTheme');
  FThemeChoices[vtLight]:=Choice(sLightTheme, 'miLightTheme');
  FThemeChoices[vtDark]:=Choice(sDarkTheme, 'miDarkTheme');
  FViewTheme:=TViewTheme(EnsureRange(Ini.ReadInteger(ViewSection, 'Theme', 0), 0, Ord(High(TViewTheme))));
  for K:=gkFolder to gkTracker do
    if Ini.ReadBool(ViewSection, 'Collapsed' + IntToStr(Ord(K)), False) then
      Include(FCollapsed, K);
  if ModernView then acBigToolbar.Checked:=Ini.ReadBool(ViewSection, 'LargeIcons', False);
  ApplyAppearance;
end;

procedure TMainForm.SaveAppearance;
var
  K: TGroupKind;
begin
  if (FClassic = nil) or FApplyingAppearance then exit;
  Ini.WriteBool(ViewSection, 'Classic', FClassic.Checked);
  Ini.WriteBool(ViewSection, 'SideInspector', FSide.Checked);
  Ini.WriteBool(ViewSection, 'Comfortable', FRoomy.Checked);
  Ini.WriteInteger(ViewSection, 'Theme', Ord(FViewTheme));
  for K:=gkFolder to gkTracker do
    Ini.WriteBool(ViewSection, 'Collapsed' + IntToStr(Ord(K)), K in FCollapsed);
  if not ModernView then exit;
  Ini.WriteBool(ViewSection, 'LargeIcons', acBigToolbar.Checked);
  if WindowState = wsMinimized then exit;
  if panFilter.Visible then Ini.WriteInteger(ViewSection, 'SidebarWidth', panFilter.Width);
  if PageInfo.Visible then
    if SideInspector then Ini.WriteInteger(ViewSection, 'SideWidth', PageInfo.Width)
    else Ini.WriteInteger(ViewSection, 'DetailsHeight', PageInfo.Height);
end;

procedure TMainForm.ChangeAppearance(Sender: TObject);
var
  Theme: TViewTheme;
begin
  if FApplyingAppearance then exit;
  SaveAppearance;
  if Sender = FClassic then begin
    if not ModernView then begin
      // Closing while modern only saves modern geometry. Remember edits
      // made in Classic before leaving it, including across a restart.
      if HSplitter.Visible and (HSplitter.GetSplitterPosition <> FClassicSidebar) then begin
        FClassicSidebar:=HSplitter.GetSplitterPosition;
        Ini.WriteInteger('MainForm', 'HSplitter', FClassicSidebar);
      end;
      if VSplitter.Visible and (VSplitter.GetSplitterPosition <> FClassicDetails) then begin
        FClassicDetails:=VSplitter.GetSplitterPosition;
        Ini.WriteInteger('MainForm', 'VSplitter', FClassicDetails);
      end;
      FClassicButtonSize:=MainToolBar.ButtonHeight;
      FClassicToolbarImages:=MainToolBar.Images;
      FClassicBigToolbar:=acBigToolbar.Checked;
      acBigToolbar.Checked:=Ini.ReadBool(ViewSection, 'LargeIcons', False);
    end
    else acBigToolbar.Checked:=FClassicBigToolbar;
    FClassic.Checked:=not FClassic.Checked;
  end
  else if Sender = FSide then FSide.Checked:=not FSide.Checked
  else if Sender = FRoomy then FRoomy.Checked:=not FRoomy.Checked
  else
    for Theme:=Low(TViewTheme) to High(TViewTheme) do
      if Sender = FThemeChoices[Theme] then FViewTheme:=Theme;
  ApplyAppearance;
  SaveAppearance;
end;

procedure TMainForm.ApplyAppearanceToolbar;
var
  Size: Integer;
begin
  MainToolBar.DisableAlign;
  try
    if ModernView then begin
      if acBigToolbar.Checked then Size:=ScaleInt(26) else Size:=ScaleInt(17);
      Size:=EnsureRange(Size, 14, 64);
      BuildViewIcons(FToolbarIcons, Size, FPalette);
      MainToolBar.Images:=FToolbarIcons;
      MainToolBar.ButtonWidth:=Size+ScaleInt(11);
      MainToolBar.ButtonHeight:=MainToolBar.ButtonWidth;
      MainToolBar.Color:=FPalette.Rail;
      MainToolBar.Font.Color:=FPalette.Ink;
      panSearch.Color:=FPalette.Rail;
      SearchToolbar.Images:=FViewIcons;
      SearchToolbar.Color:=FPalette.Rail;
    end
    else begin
      MainToolBar.Images:=FClassicToolbarImages;
      MainToolBar.ButtonWidth:=FClassicButtonSize;
      MainToolBar.ButtonHeight:=FClassicButtonSize;
      MainToolBar.ParentColor:=True;
      MainToolBar.ParentFont:=True;
      panSearch.ParentColor:=True;
      SearchToolbar.Images:=ImageList16;
      SearchToolbar.ParentColor:=True;
    end;
  finally
    MainToolBar.EnableAlign;
  end;
end;

procedure TMainForm.ApplyAppearance;
var
  Modern: Boolean;
  Theme: TViewTheme;
  Sidebar, Extent, I: Integer;
  HiddenFiles: array of Boolean;

  procedure StyleGrid(Grid: TViewGrid);
  begin
    Grid.BeginUpdate;
    try
      if Modern then begin
        if FRoomy.Checked then Grid.RowPadding:=Max(4, ScaleInt(12))
        else Grid.RowPadding:=Max(1, ScaleInt(4));
        if Grid = lvFilter then Grid.RowPadding:=Grid.RowPadding + ScaleInt(3);
        Grid.TitleStyle:=tsStandard;
        Grid.FixedColor:=FPalette.Rail;
        Grid.FixedHotColor:=FPalette.Selection;
        Grid.TitleFont.Color:=FPalette.Muted;
        Grid.SelectedColor:=FPalette.Selection;
        Grid.Font.Color:=FPalette.Ink;
        if Grid = lvFilter then Grid.AlternateColor:=FPalette.Rail
        else Grid.AlternateColor:=FPalette.Stripe;
      end
      else begin
        Grid.RowPadding:=0;
        Grid.TitleStyle:=tsNative;
        Grid.FixedColor:=clBtnFace;
        Grid.FixedHotColor:=cl3DLight;
        Grid.SelectedColor:=clHighlight;
        Grid.ParentFont:=True;
        Grid.TitleFont.Color:=clWindowText;
        if Grid = lvFilter then Grid.AlternateColor:=clWindow
        else Grid.AlternateColor:=FAlterColor;
      end;
      Grid.Color:=ListColor(Grid, Grid.Enabled);
      Grid.DefaultRowHeight:=Grid.Canvas.TextHeight('Xy') + 5 + Grid.RowPadding;
    finally
      Grid.EndUpdate;
    end;
  end;

  procedure StylePanel(Panel: TPanel; IsTitle: Boolean);
  begin
    if IsTitle then begin
      if Modern then begin
        Panel.Color:=FPalette.Rail;
        Panel.Font.Color:=FPalette.Accent;
      end
      else begin
        Panel.Color:=GetLikeColor(clBtnFace, -15);
        Panel.Font.Color:=clWindowText;
      end;
    end
    else if Modern then begin
      Panel.Color:=FPalette.Paper;
      Panel.Font.Color:=FPalette.Ink;
    end
    else begin
      Panel.ParentColor:=True;
      Panel.ParentFont:=True;
    end;
  end;

begin
  if FApplyingAppearance then exit;
  FApplyingAppearance:=True;
  Modern:=ModernView;
  try
    FSide.Enabled:=Modern;
    FRoomy.Enabled:=Modern;
    for Theme:=Low(TViewTheme) to High(TViewTheme) do begin
      FThemeChoices[Theme].Enabled:=Modern;
      FThemeChoices[Theme].RadioItem:=True;
      FThemeChoices[Theme].GroupIndex:=1;
      FThemeChoices[Theme].Checked:=FViewTheme = Theme;
    end;
    FPalette:=ViewPalette(FViewTheme);
    if FHistory <> nil then FHistory.SetTheme(FPalette, Modern);
    if Modern then begin
      BuildViewIcons(FViewIcons, EnsureRange(ScaleInt(16), 14, 48), FPalette);
      gTorrents.Images:=FViewIcons;
      lvFilter.OnGroupHeader:=@ToggleFilterGroup;
      edSearch.Font.Color:=FPalette.Ink;
      txMagnetLink.Color:=FPalette.Paper;
      txMagnetLink.Font.Color:=FPalette.Ink;
      sbGenInfo.Color:=FPalette.Paper;
    end
    else begin
      gTorrents.Images:=ImageList16;
      lvFilter.OnGroupHeader:=nil;
      edSearch.ParentFont:=True;
      txMagnetLink.Color:=clWindow;
      txMagnetLink.ParentFont:=True;
      sbGenInfo.ParentColor:=True;
    end;
    edSearch.Color:=ListColor(nil, edSearch.Enabled);
    StylePanel(panTransfer, False);
    StylePanel(panGeneralInfo, False);
    StylePanel(panProgress, False);
    StylePanel(txTransferHeader, True);
    StylePanel(txTorrentHeader, True);
    ApplyAppearanceToolbar;

    // LCL resets explicit row heights when the default changes. Keep the
    // Files tree's folded nodes invisible across all density/theme switches.
    SetLength(HiddenFiles, lvFiles.Items.Count);
    for I:=0 to High(HiddenFiles) do HiddenFiles[I]:=not lvFiles.RowVisible[I];
    StyleGrid(TViewGrid(gTorrents));
    StyleGrid(TViewGrid(lvPeers));
    StyleGrid(TViewGrid(lvTrackers));
    StyleGrid(TViewGrid(lvFiles));
    StyleGrid(TViewGrid(gStats));
    StyleGrid(TViewGrid(lvFilter));
    for I:=0 to High(HiddenFiles) do
      if HiddenFiles[I] then lvFiles.RowVisible[I]:=False;
    if FTorrentProgress <> nil then ProcessPieces(FLastPieces, FLastPieceCount, FLastDone);
    FFilterStrip.Palette:=FPalette;
    FFilterStrip.Height:=Max(ScaleInt(30), gTorrents.Canvas.TextHeight('Xy')+ScaleInt(10));
    FFilterStrip.Visible:=Modern;
    FFilterStrip.Invalidate;
    DisableAlign;
    try
      if Modern then begin
        Sidebar:=Ini.ReadInteger(ViewSection, 'SidebarWidth', ScaleInt(176));
        panFilter.Width:=EnsureRange(Sidebar, ScaleInt(60), Max(ScaleInt(60), ClientWidth div 2));
        HSplitter.Left:=panFilter.Width;
      end
      else if not panFilter.Visible then
        panFilter.Width:=EnsureRange(FClassicSidebar, HSplitter.MinSize, Max(HSplitter.MinSize, ClientWidth-80));
      if SideInspector then begin
        Extent:=Ini.ReadInteger(ViewSection, 'SideWidth', ScaleInt(385));
        PageInfo.Align:=alRight;
        PageInfo.Width:=EnsureRange(Extent, ScaleInt(160), Max(ScaleInt(160), ClientWidth div 2));
        PageInfo.Left:=ClientWidth-PageInfo.Width;
        VSplitter.Align:=alRight;
        VSplitter.Left:=PageInfo.Left-VSplitter.Width;
      end
      else begin
        PageInfo.Align:=alBottom;
        VSplitter.Align:=alBottom;
        if Modern then begin
          Extent:=Ini.ReadInteger(ViewSection, 'DetailsHeight', ScaleInt(230));
          PageInfo.Height:=EnsureRange(Extent, 60, Max(60, ClientHeight-ScaleInt(145)));
        end
        else begin
          // SetSplitterPosition cannot find hidden controls. Set the pane
          // itself so F12 after a layout change restores its Classic height.
          Extent:=ClientHeight-Ord(StatusBar.Visible)*StatusBar.Height-VSplitter.Height;
          PageInfo.Height:=EnsureRange(Extent-FClassicDetails, VSplitter.MinSize,
            Max(VSplitter.MinSize, Extent-panTop.Constraints.MinHeight));
        end;
        PageInfo.Top:=ClientHeight-PageInfo.Height-Ord(StatusBar.Visible)*StatusBar.Height;
        VSplitter.Top:=PageInfo.Top-VSplitter.Height;
      end;
    finally
      EnableAlign;
    end;
    if not Modern then begin
      if VSplitter.Visible then VSplitter.SetSplitterPosition(FClassicDetails);
      if HSplitter.Visible then HSplitter.SetSplitterPosition(FClassicSidebar);
    end;
    FFilterStrip.SidebarWidth:=Ord(panFilter.Visible)*panFilter.Width;
    ArrangeInspector;
    UpdateNamePin;
    SynchronizeAppearance;
  finally
    FApplyingAppearance:=False;
  end;
end;

procedure TMainForm.ArrangeInspector;

  procedure Layout(Panel: TPanel; Columns: Integer);
  var
    BottomEdge, I: Integer;
  begin
    if SideInspector then Columns:=2;
    if Panel.ChildSizing.ControlsPerLine <> Columns then begin
      Panel.ChildSizing.Layout:=cclNone;
      Panel.ChildSizing.ControlsPerLine:=Columns;
      Panel.ChildSizing.Layout:=cclLeftToRightThenTopToBottom;
    end;
    BottomEdge:=0;
    for I:=0 to Panel.ControlCount-1 do
      if Panel.Controls[I].Visible then
        BottomEdge:=Max(BottomEdge, Panel.Controls[I].BoundsRect.Bottom);
    if BottomEdge > 0 then begin
      Inc(BottomEdge, Panel.ChildSizing.TopBottomSpacing);
      if Panel.ClientHeight <> BottomEdge then Panel.ClientHeight:=BottomEdge;
    end;
  end;

begin
  if Assigned(txComment.OnClick) then begin
    if ModernView then txComment.Font.Color:=FPalette.Accent
    else txComment.Font.Color:=clBlue;
  end;
  if SideInspector then txError.Constraints.MinWidth:=0
  else if gTorrents.Items.Count > 0 then txError.Constraints.MinWidth:=400;
  Layout(panTransfer, 6);
  Layout(panGeneralInfo, 4);
end;

procedure TMainForm.UpdateAppearanceCount;
begin
  if ModernView and (FFilterStrip <> nil) then
    FFilterStrip.SetCount(gTorrents.Items.Count, FTorrents.Count, gTorrents.SelCount);
end;

procedure SplitFilterCaption(const Caption: string; out Title, Count: string);
var
  I: Integer;
begin
  I:=RPos(' (', Caption);
  if (I > 0) and (Caption[Length(Caption)] = ')') then begin
    Title:=Copy(Caption, 1, I-1);
    Count:=Copy(Caption, I+2, Length(Caption)-I-2);
  end
  else begin
    Title:=Caption;
    Count:='';
  end;
end;

procedure TMainForm.SynchronizeAppearance;
var
  Chips: TFilterChips;
  I, N: Integer;
  Chosen, VisibleRow, WasRestoring, UpdatingRows: Boolean;
  Count: string;
begin
  if (FFilterStrip = nil) or (csDestroying in ComponentState) then exit;
  if not ModernView and not FApplyingAppearance then exit;
  UpdateAppearanceCount;
  WasRestoring:=FRestoringFilters;
  FRestoringFilters:=True;
  UpdatingRows:=False;
  try
    N:=0;
    SetLength(Chips, lvFilter.SelCount + Length(FSmartKeys) + 2);
    if edSearch.Text <> '' then begin
      Chips[N].Text:=edSearch.Text;
      Chips[N].Row:=-1;
      Inc(N);
    end;
    for I:=1 to lvFilter.Items.Count-1 do begin
      VisibleRow:=True;
      if not VarIsNull(lvFilter.Items[0,I]) then begin
        Chosen:=lvFilter.RowSelected[I] or ((lvFilter.SelCount = 0) and (lvFilter.Row = I));
        if Chosen and (Length(FSmartKeys) = 0) then begin
          SplitFilterCaption(UTF8Encode(WideString(lvFilter.Items[0,I])), Chips[N].Text, Count);
          Chips[N].Row:=I;
          Inc(N);
        end;
        // Keep the focus and chosen rows visible while a group is collapsed.
        if ModernView and (I >= StatusFiltersCount) and not Chosen then
          VisibleRow:=not (TGroupKind(Integer(lvFilter.Items[-2,I])) in FCollapsed);
      end;
      if lvFilter.RowVisible[I] <> VisibleRow then begin
        // EndUpdate triggers a full ItemsChanged, including selection scans.
        // A search edit usually changes no sidebar rows at all.
        if not UpdatingRows then begin
          lvFilter.BeginUpdate;
          UpdatingRows:=True;
        end;
        lvFilter.RowVisible[I]:=VisibleRow;
      end;
    end;
    // A saved label, folder or tracker can be absent from the current group
    // list and still restrict results. Give every such key a removable chip.
    for I:=0 to High(FSmartKeys) do begin
      if FSmartKeys[I].Kind = gkStatus then
        SplitFilterCaption(UTF8Encode(WideString(lvFilter.Items[0,StrToInt(FSmartKeys[I].Value)])),
          Chips[N].Text, Count)
      else Chips[N].Text:=FSmartKeys[I].Value;
      Chips[N].Row:=-2-I;
      Inc(N);
    end;
    SetLength(Chips, N);
    FFilterStrip.SetChips(Chips);
  finally
    if UpdatingRows then lvFilter.EndUpdate;
    FRestoringFilters:=WasRestoring;
  end;
end;

procedure TMainForm.ToggleFilterGroup(Sender: TVarGrid; ACol, ARow, ADataCol: Integer);
var
  K: TGroupKind;
begin
  if not ModernView or (ARow+1 >= Sender.Items.Count) or VarIsNull(Sender.Items[0,ARow+1]) then exit;
  K:=KeyAt(ARow+1).Kind;
  if K in FCollapsed then Exclude(FCollapsed,K) else Include(FCollapsed,K);
  SynchronizeAppearance;
  Sender.RefreshDataRow(ARow);
end;

procedure TMainForm.RemoveFilterChip(ARow: Integer);
var
  I, Target: Integer;
  Selection: TTorrentFilter;
begin
  if ARow = -1 then begin
    edSearch.Clear;
    exit;
  end;
  if ARow < -1 then begin
    // Removing one saved key must leave any missing keys restrictive.
    I:=-2-ARow;
    if I > High(FSmartKeys) then exit;
    Delete(FSmartKeys, I, 1);
    Selection:=TTorrentFilter.Create;
    FRestoringFilters:=True;
    try
      ApplySmartFilters(Selection);
      RestoreFilters(Selection, KeyAt(fltAll));
    finally
      FRestoringFilters:=False;
      Selection.Free;
    end;
    ApplyLocalFilters;
    exit;
  end;
  if (ARow <= fltAll) or (ARow >= lvFilter.Items.Count) or (Length(FSmartKeys) > 0) then exit;
  FRestoringFilters:=True;
  try
    lvFilter.RowSelected[ARow]:=False;
    Target:=fltAll;
    for I:=1 to lvFilter.Items.Count-1 do
      if lvFilter.RowSelected[I] then begin
        Target:=I;
        if I = lvFilter.Row then break;
      end;
    lvFilter.Row:=Target;
    FLastFilterIndex:=Target;
  finally
    FRestoringFilters:=False;
  end;
  ApplyLocalFilters;
end;

procedure TMainForm.DrawFilterRow(ARow: Integer; const Bounds: TRect);
const
  StateImage: array[0..StatusFiltersCount-1] of Integer =
    (imgAll, imgDown, imgDone, imgActive, imgInactive, imgStopped, imgError, imgWaiting);
  GroupImage: array[TGroupKind] of Integer = (imgAll, 22, 44, 5);
var
  C: TCanvas;
  R: TRect;
  K: TGroupKind;
  Pad, Mid, Image, W: Integer;
  Selected: Boolean;
  Title, Count: string;
  Ink, CountInk: TColor;
begin
  if (ARow < 0) or (ARow >= lvFilter.Items.Count) then exit;
  C:=lvFilter.Canvas;
  R:=Bounds;
  Pad:=Max(3, (R.Bottom-R.Top) div 5);
  Mid:=(R.Bottom+R.Top) div 2;
  C.Brush.Color:=FPalette.Rail;
  C.FillRect(R);
  if VarIsNull(lvFilter.Items[0,ARow]) then begin
    if (ARow+1 >= lvFilter.Items.Count) or VarIsNull(lvFilter.Items[0,ARow+1]) then exit;
    K:=KeyAt(ARow+1).Kind;
    case K of
      gkFolder: Title:=sFolderGroup;
      gkLabel: Title:=sLabelGroup;
      gkTracker: Title:=sTrackerGroup;
      else exit;
    end;
    C.Pen.Color:=FPalette.Rule;
    C.Line(R.Left, R.Top, R.Right, R.Top);
    Inc(R.Left, Pad*3);
    C.Pen.Color:=FPalette.Muted;
    if K in FCollapsed then
      C.Polyline([Point(R.Left-Pad,Mid-Pad), Point(R.Left,Mid), Point(R.Left-Pad,Mid+Pad)])
    else
      C.Polyline([Point(R.Left-Pad,Mid-Pad div 2), Point(R.Left,Mid+Pad div 2), Point(R.Left+Pad,Mid-Pad div 2)]);
    Inc(R.Left, Pad*3);
    C.Font.Style:=[fsBold];
    DrawViewText(C, R, Title, FPalette.Muted);
    C.Font.Style:=[];
    exit;
  end;
  Selected:=lvFilter.RowSelected[ARow] or ((lvFilter.SelCount=0) and (lvFilter.Row=ARow));
  CountInk:=FPalette.Muted;
  if Selected then begin
    C.Brush.Color:=FPalette.Selection;
    C.FillRect(R);
    C.Brush.Color:=FPalette.Accent;
    C.FillRect(R.Left, R.Top, R.Left+Max(2, Pad div 2), R.Bottom);
    Ink:=FPalette.Accent;
    if FPalette.Selection = clHighlight then begin
      Ink:=clHighlightText;
      CountInk:=clHighlightText;
    end;
  end
  else Ink:=FPalette.Ink;
  SplitFilterCaption(UTF8Encode(WideString(lvFilter.Items[0,ARow])), Title, Count);
  if ARow < StatusFiltersCount then Image:=StateImage[ARow]
  else Image:=GroupImage[TGroupKind(Integer(lvFilter.Items[-2,ARow]))];
  FViewIcons.Draw(C, R.Left+Pad*2, Mid-FViewIcons.Height div 2, Image);
  Inc(R.Left, Pad*3+FViewIcons.Width);
  Dec(R.Right, Pad*2);
  W:=C.TextWidth(Count)+2*Pad;
  DrawViewText(C, R, Count, CountInk, taRightJustify);
  Dec(R.Right,W);
  DrawViewText(C, R, Title, Ink);
end;
