function HistoryTab: TTransferHistory;
begin
  Result:=TTransferHistory(MainForm.FindComponent('tabHistory'));
end;

procedure ExerciseHistory(Rows: TJSONArray);
var
  Tab: TTransferHistory;
  Values: TSearchRows;
  I, Expected: Integer;
  T: TDateTime;
begin
  Tab:=HistoryTab;
  Check((Tab.SampleCount > 0) and (Tab.Log.Count = 1), 'initial snapshot');
  Expected:=0;
  for I:=0 to Rows.Count-1 do begin
    Inc(Expected, Rows.Objects[I].Integers['rateDownload']);
    Check(Tab.RateAt(Tab.SampleCount-1, Rows.Objects[I].Integers['id']).Down =
      Rows.Objects[I].Integers['rateDownload'], 'per-torrent rate');
  end;
  Check((Expected > 0) and (Tab.RateAt(Tab.SampleCount-1, 0).Down = Expected), 'session rate');
  SetLength(Values, 2);
  Values[0].ID:=1;
  Values[1].ID:=2;
  for I:=0 to HistoryCapacity+4 do begin
    Values[0].Up:=I;
    Tab.Sample(Values);
  end;
  Check((Tab.SampleCount = HistoryCapacity) and (Tab.RateAt(0, 1).Up = 5), 'history ring');
  for I:=1 to ActivityCapacity+1 do Tab.AddEvent(shAdded, IntToStr(I));
  Check((Tab.Log.Count = ActivityCapacity) and (Pos(IntToStr(ActivityCapacity+1),
    Tab.Log.Items[0]) > 0), 'activity limit');
  Tab.AddEvent(shAdded, StringOfChar('W', 220));
  Check(Tab.Log.ScrollWidth >= Tab.Log.Canvas.TextWidth(Tab.Log.Items[0]),
    'long activity entry clipped horizontally');
  Tab.Reset;
  Check(Tab.Log.ScrollWidth = 0, 'old log width retained on reset');
  T:=Now;
  for I:=0 to 120 do begin
    Values[0].Up:=Round(420000+105000*Sin(I*0.15)+12500*(I mod 4));
    Values[0].Down:=Round(1800000+630000*Sin(I*0.09)+220000*Cos(I*0.4)+48000*(I mod 5));
    Values[1].Down:=320000*(I div 28 mod 2);
    Tab.SampleAt(Values, T+(I-120)/86400, I*1000);
  end;
  TMenuItem(MainForm.FindComponent('miTransferHistory')).Click;
  Check(MainForm.PageInfo.Visible and (MainForm.PageInfo.ActivePage = Tab) and
    (RpcObj.AdvInfo = aiNone), 'local history page');
  CapturePreview('history');
  Tab.ShowMode(1);
  Tab.SelectTorrent(1, 'Sample 00001');
  Check(Tab.RateAt(120,1).Up = Values[0].Up, 'selected sample');
  Tab.AddEvent(Format(shMonitoring,[Rows.Count]));
  Tab.AddEvent(shAdded, 'Sample 00031');
  Tab.AddEvent(shTrackerIssue, 'Sample 00005');
  Tab.AddEvent(shRecovered, 'Sample 00005');
  Tab.AddEvent(shComplete, 'Sample 00001');
  TMenuItem(MainForm.FindComponent('miActivityLog')).Click;
  Check(Tab.Log.Visible and (Tab.Log.Count = 5), 'activity tab');
  CapturePreview('activity');
  MainForm.acInfoPane.Execute;
  MainForm.PageInfo.ActivePage:=MainForm.tabGeneral;
  WriteLn('PASS session and selected history, bounded samples, activity log');
  Flush(Output);
end;

procedure TTestGrid.SelectHost(Data: PtrInt);
var
  Form: TForm;
  Hosts: TListView;
  I: Integer;
begin
  Form:=Screen.ActiveCustomForm as TForm;
  Form.ModalResult:=mrCancel;
  Hosts:=TListView(Form.FindComponent('HostList'));
  if (Hosts = nil) or (Hosts.Items.Count <> 12) then exit;
  for I:=0 to Hosts.Items.Count-1 do
    if (Hosts.Items[I].Caption = 'tracker0.invalid') and
       (Hosts.Items[I].SubItems[1] = '2') then begin
      Hosts.ItemIndex:=I;
      Form.ModalResult:=mrOK;
      exit;
    end;
end;

procedure ExerciseHosts;
begin
  Application.QueueAsyncCall(@TTestGrid(MainForm.gTorrents).SelectHost, 0);
  TMenuItem(MainForm.FindComponent('miTrackerHosts')).Click;
  Check((MainForm.PageInfo.ActivePage = MainForm.tabTrackers) and
    (MainForm.edSearch.Text = 'tracker:=tracker0.invalid') and
    (MainForm.gTorrents.Items.Count = 2), 'host drill-down');
  MainForm.acInfoPane.Execute;
  MainForm.PageInfo.ActivePage:=MainForm.tabGeneral;
  MainForm.edSearch.Clear;
  WriteLn('PASS tracker host counts and drill-down');
  Flush(Output);
end;
