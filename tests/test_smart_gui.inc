procedure ExerciseSmartViews;
var
  G: TVarGrid;
  Keys: TSmartKeyList;
  Menu, Saved, Columns: TMenuItem;
  I: Integer;
begin
  G:=MainForm.gTorrents;
  MainForm.edSearch.Text:='status:downloading ratio:<2';
  Check(G.Items.Count = 10, 'advanced search');
  MainForm.edSearch.Text:='status:complete size:>1GB';
  Check(G.Items.Count = 20, 'combined size and status');
  MainForm.edSearch.Text:='tracker:tracker0.invalid';
  Check(G.Items.Count = 2, 'tracker match');
  MainForm.edSearch.Text:='label:group4';
  Check(G.Items.Count = 6, 'label match');
  MainForm.edSearch.Text:='health:ok';
  Check(G.Items.Count = 30, 'health match');
  MainForm.edSearch.Text:='';
  Ini.WriteString('SavedViews.Benchmark', '24', 'Recent test');
  Ini.WriteInteger('SavedViews.Benchmark.24', 'Id0', idxName);
  Ini.WriteInteger('SavedViews.Benchmark.24', 'Index0', 9999);
  Ini.WriteInteger('SavedViews.Benchmark.24', 'SortColumn', 9999);
  Ini.WriteInteger('SavedViews.Benchmark.24', 'SortOrder', -7);
  Ini.WriteString('SavedViews.Benchmark.24', 'Filters', EncodeView('status:seeding', nil));
  Ini.WriteString('SavedViews.Benchmark', '25', 'Missing label test');
  SetLength(Keys, 1);
  Keys[0].Kind:=gkLabel;
  Keys[0].Value:='does not exist';
  Ini.WriteString('SavedViews.Benchmark.25', 'Filters', EncodeView('', Keys));
  MainForm.miView.Click;
  Saved:=MainForm.miView.Find(svSavedViews);
  Columns:=MainForm.miView.Find(svColumnPresets);
  Check((Saved <> nil) and (Columns <> nil), 'view menus');
  Menu:=Saved.Find('Recent test');
  Check(Menu <> nil, 'connection-scoped saved view');
  Menu.Click;
  Check(G.Items.Count = 20, 'saved view filter');
  Check((G.SortColumn < G.Columns.Count) and (Ord(G.SortOrder) in [0,1]) and
    (G.ColToDataCol(0) = idxName), 'invalid saved column positions');
  Saved.Find('Missing label test').Click;
  Check(G.Items.Count = 0, 'missing saved filter silently widened');
  MainForm.lvFilter.Row:=fltAll;
  MainForm.lvFilterClick(nil);
  MainForm.FilterTimerTimer(nil);
  Check(G.Items.Count = 30, 'clear saved keys');
  Columns.Find(svGeneral).Click;
  Check((G.SortColumn = idxName) and G.Columns[G.DataColToCol(idxDone)].Visible, 'general preset');
  Columns.Find(svHealth).Click;
  Check(G.Columns[G.DataColToCol(idxHealth)].Visible, 'health preset');
  for I:=0 to G.Columns.Count-1 do
    if G.Columns[I].ID - 1 = idxSeedingTime then G.Columns[I].Visible:=True;
  G.SortColumn:=idxName;
  WriteLn('PASS smart filters, missing saved label and presets');
end;

procedure ExerciseTrackerDetails;
var
  G: TVarGrid;
  Data: TJSONObject;
  Stats, Trackers: TJSONArray;
  I, First: Integer;
begin
  G:=MainForm.gTorrents;
  G.Row:=G.Items.IndexOf(idxTorrentId, 2);
  MainForm.gTorrentsClick(nil);
  MainForm.PageInfo.ActivePage:=MainForm.tabTrackers;
  Data:=TJSONObject.Create;
  try
    Data.Add('id', 2);
    Trackers:=TJSONArray.Create;
    Data.Add('trackers', Trackers);
    Stats:=TJSONArray.Create;
    Data.Add('trackerStats', Stats);
    for I:=1 to 2 do begin
      Trackers.Add(TJSONObject.Create(['id', I, 'announce', 'http://example.invalid/'+IntToStr(I)]));
      Stats.Add(TJSONObject.Create(['id', 3-I, 'announceState', 1, 'hasAnnounced', True,
        'lastAnnounceSucceeded', True, 'seederCount', (3-I)*10, 'nextAnnounceTime', 0]));
    end;
    MainForm.FillTrackersList(Data);
    First:=MainForm.lvTrackers.Items.IndexOf(idxTrackerID, 1);
    Check((First >= 0) and (MainForm.lvTrackers.Items[idxTrackersListSeeds, First] = 10),
      'tracker statistics matched by position');
    Stats.Delete(1);
    MainForm.FillTrackersList(Data);
    First:=MainForm.lvTrackers.Items.IndexOf(idxTrackerID, 1);
    Check(VarIsNull(MainForm.lvTrackers.Items[idxTrackersListSeeds, First]),
      'stale statistics when the tracker result is missing');
    G.Row:=G.Items.IndexOf(idxTorrentId, 3);
    MainForm.gTorrentsClick(nil);
    Check(MainForm.lvTrackers.Items.Count = 0, 'old tracker rows retained on torrent change');
    MainForm.PageInfo.ActivePage:=MainForm.tabGeneral;
    WriteLn('PASS reordered and missing tracker results and selection change');
  finally
    Data.Free;
  end;
end;
