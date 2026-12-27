procedure CapturePreview(const Name: string);
var
  Bitmap: TBitmap;
  PNG: TPortableNetworkGraphic;
begin
  if RpcObj.RPCVersion <> 16 then exit;
  Check(Pos('http://127.0.0.1:', RpcObj.Url) = 1, 'capture requires synthetic loopback');
  MainForm.Update;
  Bitmap:=MainForm.GetFormImage;
  PNG:=TPortableNetworkGraphic.Create;
  try
    PNG.Assign(Bitmap);
    PNG.SaveToFile(FHomeDir + Name + '.png');
  finally
    PNG.Free;
    Bitmap.Free;
  end;
end;

type
  TSelectionProbeGrid = class(TVarGrid);
  TChipProbe = class(TCustomControl);

procedure ExerciseAppearance(Rows: TJSONArray);
var
  G: TTestGrid;
  Classic, Side, Roomy, PinName: TMenuItem;
  Current, OriginalHeight, ClassicHeight, I: Integer;
  LightColor: TColor;
  Strip: TControl;
  Info: TJSONObject;
  Key: Word;
  SavedKeys: TSmartKeyList;

  procedure ClickPinned(Index: Integer; Keys: PtrInt = 0);
  var
    R: TRect;
    XY: PtrInt;
  begin
    R:=G.CellRect(0, Index+G.FixedRows);
    XY:=(R.Left+15) or ((R.Top+5) shl 16);
    G.Perform(LM_LBUTTONDOWN, MK_LBUTTON or Keys, XY);
    G.Perform(LM_LBUTTONUP, Keys, XY);
    Check((G.Row = Index) and (RpcObj.CurTorrentId = G.Items[idxTorrentId, Index]),
      'pinned mouse selection and details');
  end;
begin
  Classic:=TMenuItem(MainForm.FindComponent('miClassicLayout'));
  Side:=TMenuItem(MainForm.FindComponent('miSideInspector'));
  Roomy:=TMenuItem(MainForm.FindComponent('miRoomyRows'));
  PinName:=TMenuItem(MainForm.FindComponent('miPinName'));
  Strip:=TControl(MainForm.FindComponent('FilterStrip'));
  G:=TTestGrid(MainForm.gTorrents);
  Check(Classic.Checked = (RpcObj.RPCVersion = 15), 'layout preference at launch');
  if Classic.Checked then Classic.Click;
  Check(Strip.Visible and (G.RowPadding > 0), 'modern filter strip');
  TMenuItem(MainForm.FindComponent('miLightTheme')).Click;
  LightColor:=G.Color;
  OriginalHeight:=G.DefaultRowHeight;
  Roomy.Click;
  Check(G.DefaultRowHeight > OriginalHeight, 'comfortable row height');
  Roomy.Click;
  CapturePreview('compact');
  MainForm.edSearch.Text:='status:downloading';
  Check(G.Items.Count = 10, 'filter during layout change');
  Current:=G.Items[idxTorrentId, G.Row];
  if not MainForm.PageInfo.Visible then MainForm.acInfoPane.Execute;
  Side.Click;
  Check(MainForm.PageInfo.Align = alRight, 'right inspector');
  TMenuItem(MainForm.FindComponent('miDarkTheme')).Click;
  Check((G.Color <> LightColor) and (G.Color <> G.Font.Color), 'theme contrast');
  PinName.Click;
  Check((G.FixedCols = 1) and (G.ColToDataCol(0) = idxName) and
    (G.DataColToCol(idxDone) = 2), 'pinned column mapping');
  G.LeftCol:=3;
  Check((G.LeftCol >= 1) and (G.Items[idxTorrentId, G.Row] = Current), 'scroll and pin');
  I:=G.Row;
  if I = 0 then ClickPinned(1) else ClickPinned(0);
  ClickPinned(0);
  ClickPinned(1, MK_CONTROL);
  Check((G.SelCount = 2) and G.RowSelected[0] and G.RowSelected[1], 'pinned Ctrl selection');
  ClickPinned(0);
  ClickPinned(2, MK_SHIFT);
  Check((G.SelCount = 3) and G.RowSelected[1] and G.RowSelected[2], 'pinned Shift range');
  ClickPinned(I);
  Check(G.SelCount = 0, 'pinned single click retained prior selection');
  Info:=Rows.Objects[Current-1].Clone as TJSONObject;
  try
    Info.Add('pieces','//8AAA==');
    Info.Add('pieceCount',32);
    Info.Add('pieceSize',62500000);
    Info.Add('haveValid',1000000000);
    Info.Add('corruptEver',0);
    Info.Add('downloadLimited',False);
    Info.Add('uploadLimited',False);
    Info.Add('maxConnectedPeers','80');
    Info.Add('magnetLink','magnet:?xt=demo');
    Info.Add('creator','Sample project');
    Info.Add('dateCreated',1700000000);
    Info.Add('hashString','0123456789abcdef0123456789abcdef01234567');
    Info.Add('comment','Sample download');
    Info.Arrays['trackerStats'].Objects[0].Add('nextAnnounceTime',1700000000);
    MainForm.FillGeneralInfo(Info);
    MainForm.FillGeneralInfo(Info);
  finally
    Info.Free;
  end;
  CapturePreview('inspector');
  Classic.Click;
  Check(not Strip.Visible and not PinName.Enabled and (G.FixedCols = 0) and
    (G.RowPadding = 0) and (MainForm.PageInfo.Align = alBottom) and
    (G.Items.Count = 10) and (G.Items[idxTorrentId, G.Row] = Current) and
    Ini.ReadBool('Appearance','Classic',False), 'classic restoration');
  CapturePreview('classic');
  ClassicHeight:=MainForm.PageInfo.Height;
  MainForm.acInfoPane.Execute;
  Classic.Click;
  Classic.Click;
  MainForm.acInfoPane.Execute;
  Check(MainForm.PageInfo.Height = ClassicHeight, 'hidden Classic details lost their height');
  Classic.Click;
  Check(Side.Checked and (G.FixedCols = 1) and not Ini.ReadBool('Appearance','Classic',True),
    'modern restoration');
  PinName.Click;
  Side.Click;
  MainForm.ClearDetailsInfo;
  MainForm.acInfoPane.Execute;
  TMenuItem(MainForm.FindComponent('miSystemTheme')).Click;
  MainForm.edSearch.Text:='no-such-torrent-in-synthetic-fixture';
  Check(G.Items.Count = 0, 'empty selection fixture');
  Key:=VK_SPACE;
  TSelectionProbeGrid(G).KeyDown(Key, [ssCtrl]);
  Check((G.Items.Count = 0) and (G.SelCount = 0) and not G.RowSelected[0],
    'Ctrl+Space created a row in empty results');
  MainForm.edSearch.Clear;
  for I:=StatusFiltersCount to MainForm.lvFilter.Items.Count - 2 do
    if VarIsNull(MainForm.lvFilter.Items[0, I]) and not VarIsNull(MainForm.lvFilter.Items[0, I+1]) then begin
      MainForm.lvFilter.OnGroupHeader(MainForm.lvFilter, 0, I, 0);
      Check(not MainForm.lvFilter.RowVisible[I+1], 'group did not collapse');
      MainForm.lvFilter.OnGroupHeader(MainForm.lvFilter, 0, I, 0);
      Check(MainForm.lvFilter.RowVisible[I+1], 'group did not expand');
      break;
    end;
  SetLength(SavedKeys, 2);
  SavedKeys[0].Kind:=gkStatus;
  SavedKeys[0].Value:=IntToStr(fltDown);
  SavedKeys[1].Kind:=gkLabel;
  SavedKeys[1].Value:='absent';
  Ini.WriteString('SavedViews.Benchmark','23','Chip test');
  Ini.WriteString('SavedViews.Benchmark.23','Filters', EncodeView('', SavedKeys));
  MainForm.miView.Click;
  MainForm.miView.Find(svSavedViews).Find('Chip test').Click;
  Check(G.Items.Count = 0, 'missing label fixture');
  Strip.Repaint;
  Key:=VK_SPACE;
  TChipProbe(Strip).KeyDown(Key, []);
  Check((MainForm.lvFilter.Row = fltAll) and (G.Items.Count = 0),
    'removing status also removed a missing label');
  Strip.Repaint;
  Key:=VK_SPACE;
  TChipProbe(Strip).KeyDown(Key, []);
  Check(G.Items.Count = Rows.Count, 'missing saved filter had no removable chip');
  WriteLn('PASS layout preference, palette, inspector, pin, density, groups and Classic');
  Flush(Output);
end;
