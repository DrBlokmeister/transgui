procedure TMainForm.InitSmartViews;
begin
  FViewMenu:=TMenuItem.Create(Self);
  FViewMenu.Caption:=svSavedViews;
  miView.Insert(2, FViewMenu);
  FColumnMenu:=TMenuItem.Create(Self);
  FColumnMenu.Caption:=svColumnPresets;
  miView.Insert(3, FColumnMenu);
  miView.OnClick:=@PopulateSmartMenus;
  edSearch.Hint:=svSearchText + LineEnding + 'ratio:<1 size:>10GB idle:>30d';
  edSearch.ShowHint:=True;
  ResetSmartViews;
end;

procedure TMainForm.FreeSmartViews;
begin
  // Menu components belong to the form. The query contains managed types.
  ClearSmartFilters;
  FSmartQuery:=Default(TSmartQuery);
end;

procedure TMainForm.ResetSmartViews;
begin
  ClearSmartFilters;
  if FViewMenu <> nil then PopulateSmartMenus(nil);
end;

procedure TMainForm.ClearSmartFilters;
begin
  FSmartKeys:=nil;
end;

procedure TMainForm.ApplySmartFilters(Selection: TTorrentFilter);
var
  I: Integer;
begin
  // Retain full keys when a saved group disappears. A missing label must
  // yield zero matches, never a silently expanded selection.
  for I:=0 to High(FSmartKeys) do Selection.IncludeKey(FSmartKeys[I]);
end;

procedure TMainForm.PrepareSmartSearch;
begin
  CompileSearch(FSmartQuery, edSearch.Text, DateTimeToUnix(Now, False));
end;

function TMainForm.SmartFields: string;
begin
  Result:='labels,uploadRatio,activityDate,totalSize';
end;

function TMainForm.SmartDynamic: Boolean;
begin
  Result:=FSmartQuery.Dynamic;
end;

function TMainForm.SmartMatches(Index: Integer): Boolean;
var
  Data: TSearchData;
  Status, Img: Integer;

  function NumericField(Col: Integer): Double;
  var
    V: Variant;
  begin
    V:=FTorrents[Col, Index];
    if VarIsNull(V) or VarIsEmpty(V) then exit(-1);
    Result:=V;
  end;

begin
  if Length(FSmartQuery.Terms) = 0 then exit(True);
  Data:=Default(TSearchData);
  if FSmartQuery.Numeric then begin
    Data.Ratio:=NumericField(idxRatio);
    Data.Size:=NumericField(idxSize);
    Data.LastActive:=NumericField(idxLastActive);
  end;
  if FSmartQuery.NeedsPath then Data.Path:=UTF8Encode(WideString(FTorrents[idxPath, Index]));
  if FSmartQuery.NeedsStatus then begin
    Status:=FTorrents[idxStatus, Index];
    Img:=FTorrents[idxStateImg, Index];
    if Status = TR_STATUS_DOWNLOAD then Include(Data.Status, stDownloading);
    if Status = TR_STATUS_SEED then Include(Data.Status, stSeeding);
    if (Img = imgDone) or (Status = TR_STATUS_SEED) then Include(Data.Status, stComplete);
    if Img in [imgStopped, imgDone] then Include(Data.Status, stStopped);
    if Img in [imgDownError, imgSeedError, imgError] then Include(Data.Status, stError);
    if (FTorrents[idxDownSpeed, Index] <> 0) or (FTorrents[idxUpSpeed, Index] <> 0) then
      Include(Data.Status, stActive);
    if Status = TR_STATUS_CHECK then Include(Data.Status, stVerifying);
    if (Status = TR_STATUS_CHECK_WAIT) or (Status = TR_STATUS_DOWNLOAD_WAIT) or
      (Status = TR_STATUS_SEED_WAIT) then Include(Data.Status, stWaiting);
  end;
  Result:=MatchSearch(FSmartQuery, SearchRow(Index), Data);
end;

function TMainForm.SmartSection(ColumnsOnly: Boolean): string;
begin
  if ColumnsOnly then Result:='ColumnPresets.' else Result:='SavedViews.';
  Result:=Result + FCurConn;
end;

procedure TMainForm.PopulateSmartMenus(Sender: TObject);

  function AddItem(ParentItem: TMenuItem; const Title: string;
    Handler: TNotifyEvent; ItemTag: Integer = 0): TMenuItem;
  begin
    Result:=TMenuItem.Create(ParentItem);
    Result.Caption:=Title;
    Result.Tag:=ItemTag;
    Result.OnClick:=Handler;
    ParentItem.Add(Result);
  end;

  procedure Populate(Menu: TMenuItem; ColumnsOnly: Boolean);
  var
    Section, Title: string;
    Keys: TStringList;
    I, ID: Integer;
    DeleteMenu: TMenuItem;
  begin
    Menu.Clear;
    if ColumnsOnly then begin
      AddItem(Menu, svSaveColumns, @SaveSmartView);
      AddItem(Menu, '-', nil);
      AddItem(Menu, svGeneral, @ApplySmartPreset, 5);
      AddItem(Menu, svTransfers, @ApplySmartPreset, 0);
      AddItem(Menu, svSeeding, @ApplySmartPreset, 1);
      AddItem(Menu, svHealth, @ApplySmartPreset, 2);
    end
    else begin
      AddItem(Menu, svSaveView, @SaveSmartView).ShortCut:=Menus.ShortCut(VK_S, [ssCtrl, ssShift]);
      AddItem(Menu, svSearchHelp, @ShowSearchHelp);
      AddItem(Menu, '-', nil);
      AddItem(Menu, svAttention, @ApplySmartPreset, 3);
      AddItem(Menu, svUnlabelled, @ApplySmartPreset, 4).Enabled:=RpcObj.RPCVersion >= 16;
    end;
    Menu.Items[0].Enabled:=(FCurConn <> '') and gTorrents.Enabled;
    if FCurConn = '' then exit;
    Section:=SmartSection(ColumnsOnly);
    Keys:=TStringList.Create;
    try
      Ini.ReadSection(Section, Keys);
      if Keys.Count = 0 then exit;
      AddItem(Menu, '-', nil);
      DeleteMenu:=AddItem(Menu, svDelete, nil);
      for I:=0 to Keys.Count - 1 do begin
        if not TryStrToInt(Keys[I], ID) or (ID < 1) then continue;
        Title:=StringReplace(Ini.ReadString(Section, Keys[I], ''), '&', '&&', [rfReplaceAll]);
        AddItem(Menu, Title, @OpenSmartView, ID).Enabled:=gTorrents.Enabled;
        AddItem(DeleteMenu, Title, @DeleteSmartView, ID);
      end;
    finally
      Keys.Free;
    end;
  end;

begin
  Populate(FViewMenu, False);
  Populate(FColumnMenu, True);
end;

procedure TMainForm.SaveSmartView(Sender: TObject);
var
  ColumnsOnly: Boolean;
  Section, Title, Key, Layout: string;
  ID, I, N: Integer;
  Names: TStringList;
  Keys: TSmartKeyList;
  Generation: QWord;
begin
  if not gTorrents.Enabled or (FCurConn = '') then exit;
  Generation:=RpcObj.ConnectionGeneration;
  ColumnsOnly:=TMenuItem(Sender).Parent = FColumnMenu;
  Section:=SmartSection(ColumnsOnly);
  Title:='';
  if not InputQuery(TMenuItem(Sender).Parent.Caption, svName, Title) then exit;
  Title:=Trim(Title);
  if (Title = '') or (Title = '-') then exit;
  Names:=TStringList.Create;
  try
    Ini.ReadSection(Section, Names);
    ID:=1;
    while Names.IndexOf(IntToStr(ID)) >= 0 do Inc(ID);
    Key:=IntToStr(ID);
    for I:=0 to Names.Count - 1 do
      if UTF8CompareText(Ini.ReadString(Section, Names[I], ''), Title) = 0 then begin
        if MessageDlg(Format(svReplaceConfirm, [Title]), mtConfirmation, mbYesNo, 0, mbNo) <> mrYes then exit;
        Key:=Names[I];
        break;
      end;
  finally
    Names.Free;
  end;
  if Generation <> RpcObj.ConnectionGeneration then exit;
  Layout:=Section + '.' + Key;
  SaveColumns(gTorrents, Layout);
  if not ColumnsOnly then begin
    Keys:=FSmartKeys;
    if Length(Keys) = 0 then
      for I:=1 to lvFilter.Items.Count - 1 do
        if not VarIsNull(lvFilter.Items[0, I]) and
          (lvFilter.RowSelected[I] or ((lvFilter.SelCount = 0) and (lvFilter.Row = I))) then begin
          N:=Length(Keys);
          SetLength(Keys, N + 1);
          Keys[N]:=KeyAt(I);
        end;
    Ini.WriteString(Layout, 'Filters', EncodeView(edSearch.Text, Keys));
  end;
  Ini.WriteString(Section, Key, Title);
end;

procedure TMainForm.OpenSmartView(Sender: TObject);
var
  Keys: TSmartKeyList;
  QueryText, Layout: string;
  ColumnsOnly: Boolean;
  Selection: TTorrentFilter;
  Focus: TGroupKey;
begin
  if not gTorrents.Enabled then exit;
  ColumnsOnly:=TMenuItem(Sender).Parent = FColumnMenu;
  Layout:=SmartSection(ColumnsOnly) + '.' + IntToStr(TMenuItem(Sender).Tag);
  if not ColumnsOnly and not DecodeView(Ini.ReadString(Layout, 'Filters', ''), QueryText, Keys) then begin
    MessageDlg(svInvalidView, mtError, [mbOK], 0);
    exit;
  end;
  FRestoringFilters:=True;
  try
    LoadColumns(gTorrents, Layout);
    if not ColumnsOnly then begin
      FSmartKeys:=Keys;
      Selection:=TTorrentFilter.Create;
      try
        ApplySmartFilters(Selection);
        Focus:=Default(TGroupKey);
        if Length(Keys) > 0 then Focus:=Keys[0];
        RestoreFilters(Selection, Focus);
        edSearch.Text:=QueryText;
      finally
        Selection.Free;
      end;
    end;
  finally
    FRestoringFilters:=False;
  end;
  ApplyLocalFilters;
  TorrentColumnsChanged;
end;

procedure TMainForm.DeleteSmartView(Sender: TObject);
var
  Section, Key, Title: string;
begin
  Section:=SmartSection(TMenuItem(Sender).Parent.Parent = FColumnMenu);
  Key:=IntToStr(TMenuItem(Sender).Tag);
  Title:=Ini.ReadString(Section, Key, '');
  if MessageDlg(Format(svDeleteConfirm, [Title]), mtConfirmation, mbYesNo, 0, mbNo) <> mrYes then exit;
  Ini.EraseSection(Section + '.' + Key);
  Ini.DeleteKey(Section, Key);
end;

procedure TMainForm.ApplySmartPreset(Sender: TObject);

  procedure Columns(const Fields: array of Integer; SortBy: Integer);
  var
    I, J: Integer;
  begin
    gTorrents.Columns.BeginUpdate;
    try
      for I:=0 to High(Fields) do
        for J:=I to gTorrents.Columns.Count - 1 do
          if gTorrents.Columns[J].ID - 1 = Fields[I] then begin
            gTorrents.Columns[J].Index:=I;
            break;
          end;
      for I:=0 to gTorrents.Columns.Count - 1 do
        with gTorrents.Columns[I] do begin
          Visible:=I <= High(Fields);
          if Visible and (Width <= 0) then Width:=ScaleInt(100);
        end;
    finally
      gTorrents.Columns.EndUpdate;
    end;
    gTorrents.SortColumn:=SortBy;
    gTorrents.SortOrder:=soDescending;
    TorrentColumnsChanged;
  end;

begin
  case TMenuItem(Sender).Tag of
    0: Columns([idxName, idxStatus, idxSize, idxDone, idxDownSpeed, idxUpSpeed,
         idxSizeLeft, idxETA, idxSeeds, idxPeers], idxDownSpeed);
    1: Columns([idxName, idxStatus, idxUpSpeed, idxUploaded, idxRatio, idxSeedingTime,
         idxLastActive, idxTracker, idxLabels], idxUpSpeed);
    2: Columns([idxName, idxHealth, idxTracker, idxTrackerStatus, idxStatus, idxSeeds,
         idxPeers, idxLastActive], idxLastActive);
    5: Columns([idxName, idxSize, idxDone, idxStatus, idxSeeds, idxPeers, idxDownSpeed,
         idxUpSpeed, idxETA, idxRatio, idxLabels], idxName);
    3, 4:
      begin
        if not gTorrents.Enabled then exit;
        FRestoringFilters:=True;
        try
          ClearSmartFilters;
          lvFilter.RemoveSelection;
          lvFilter.Row:=fltAll;
          FLastFilterIndex:=fltAll;
          if TMenuItem(Sender).Tag = 3 then edSearch.Text:='status:trouble'
          else edSearch.Text:='label:none';
        finally
          FRestoringFilters:=False;
        end;
        ApplyLocalFilters;
      end;
  end;
end;

procedure TMainForm.ShowSearchHelp(Sender: TObject);
begin
  MessageDlg(svSearchHelp, svSearchText + LineEnding + LineEnding + svExamples + LineEnding +
    'status:complete idle:>30d ratio:<1' + LineEnding +
    'size:>10GB label:"my label" path:archive' + LineEnding +
    'tracker:example.org health:partial' + LineEnding +
    'failed:example.org' + LineEnding +
    'label:none' + LineEnding + 'status:trouble' + LineEnding + LineEnding +
    'status: downloading, seeding, stopped, complete, active, inactive, waiting, verifying, error, trouble' + LineEnding +
    'health: ok, partial, failed, pending, issues',
    mtInformation, [mbOK], 0);
end;

{$I smartlabels.inc}
