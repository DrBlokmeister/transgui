procedure TMainForm.ShowTrackerHosts(Sender: TObject);
var
  Hosts: TStringList;
  Form: TForm;
  List: TListView;
  Help: TLabel;
  Buttons: TButtonPanel;
  Failures: TCheckBox;
  I: Integer;
  Generation: QWord;
  QueryText: string;

  procedure AddColumn(const Title: string; Size: Integer);
  begin
    with List.Columns.Add do begin
      Caption:=Title;
      Width:=ScaleInt(Size);
    end;
  end;

begin
  if not gTorrents.Enabled then exit;
  Generation:=RpcObj.ConnectionGeneration;
  Hosts:=TrackerHosts(FSearchRows);
  Form:=nil;
  try
    Form:=TForm.CreateNew(Self);
    Form.Caption:=svHosts;
    Form.Position:=poMainFormCenter;
    Form.ClientWidth:=ScaleInt(640);
    Form.ClientHeight:=ScaleInt(420);
    Form.BorderWidth:=ScaleInt(12);
    Help:=TLabel.Create(Form);
    Help.Parent:=Form;
    Help.Align:=alTop;
    Help.WordWrap:=True;
    Help.BorderSpacing.Bottom:=ScaleInt(10);
    Help.Caption:=svHostHelp;
    Buttons:=TButtonPanel.Create(Form);
    Buttons.Parent:=Form;
    Buttons.Align:=alBottom;
    Buttons.ShowButtons:=[pbOK, pbCancel];
    Buttons.OKButton.DefaultCaption:=False;
    Buttons.OKButton.Caption:=svViewTorrents;
    Buttons.OKButton.Enabled:=Hosts.Count > 0;
    Failures:=TCheckBox.Create(Form);
    Failures.Parent:=Form;
    Failures.Align:=alBottom;
    Failures.BorderSpacing.Around:=ScaleInt(6);
    Failures.Caption:=svOnlyFailures;
    List:=TListView.Create(Form);
    List.Name:='HostList';
    List.Parent:=Form;
    List.Align:=alClient;
    List.ViewStyle:=vsReport;
    List.ReadOnly:=True;
    List.RowSelect:=True;
    List.HideSelection:=False;
    AddColumn(svHost, 300);
    AddColumn(svFailed, 94);
    AddColumn(svWorking, 94);
    AddColumn(svPending, 94);
    List.Items.BeginUpdate;
    try
      for I:=0 to Hosts.Count-1 do
        with List.Items.Add, TTrackerResults(Hosts.Objects[I]) do begin
          Caption:=Hosts[I];
          SubItems.Add(IntToStr(Counts[tsFailed]));
          SubItems.Add(IntToStr(Counts[tsWorking]));
          SubItems.Add(IntToStr(Counts[tsPending]));
        end;
    finally
      List.Items.EndUpdate;
    end;
    if Hosts.Count > 0 then List.ItemIndex:=0;
    Form.ActiveControl:=List;
    if (Form.ShowModal <> mrOK) or (List.ItemIndex < 0) or
      (Generation <> RpcObj.ConnectionGeneration) or not RpcObj.Connected then exit;
    if Failures.Checked then QueryText:='failed:=' else QueryText:='tracker:=';
    QueryText:=QueryText + Hosts[List.ItemIndex];
  finally
    Form.Free;
    Hosts.Free;
  end;
  FRestoringFilters:=True;
  try
    ClearSmartFilters;
    lvFilter.RemoveSelection;
    lvFilter.Row:=fltAll;
    FLastFilterIndex:=fltAll;
    edSearch.Text:=QueryText;
  finally
    FRestoringFilters:=False;
  end;
  ApplyLocalFilters;
  PageInfo.ActivePage:=tabTrackers;
  if not acInfoPane.Checked then acInfoPane.Execute
  else PageInfoChange(nil);
end;
