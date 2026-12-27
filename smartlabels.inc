procedure TMainForm.EditBulkLabels;
var
  Generation: QWord;
  IDs: Variant;
  Rows, Requests, Existing: TJSONArray;
  I, Index, ChangeCount, Sent: Integer;
  Preview, Question: string;
  Input: TStringList;
  Mode: TLabelMode;

  function GetLabelInput: Boolean;
  var
    Form: TForm;
    Selector: TComboBox;
    Help: TLabel;
    Labels: TMemo;
    Buttons: TButtonPanel;
  begin
    Form:=TForm.CreateNew(Self);
    try
      Form.Caption:=svEditLabels;
      Form.Position:=poMainFormCenter;
      Form.BorderStyle:=bsDialog;
      Form.ClientWidth:=ScaleInt(440);
      Form.ClientHeight:=ScaleInt(285);
      Form.BorderWidth:=ScaleInt(12);
      Selector:=TComboBox.Create(Form);
      Selector.Parent:=Form;
      Selector.Align:=alTop;
      Selector.Style:=csDropDownList;
      Selector.Items.Add(svAddLabels);
      Selector.Items.Add(svRemoveLabels);
      Selector.Items.Add(svReplaceLabels);
      Selector.ItemIndex:=0;
      Help:=TLabel.Create(Form);
      Help.Parent:=Form;
      Help.Top:=Selector.Height + 1;
      Help.Align:=alTop;
      Help.WordWrap:=True;
      Help.BorderSpacing.Top:=ScaleInt(8);
      Help.BorderSpacing.Bottom:=ScaleInt(8);
      Help.Caption:=svLabelHelp;
      Labels:=TMemo.Create(Form);
      Labels.Parent:=Form;
      Labels.Align:=alClient;
      Labels.WordWrap:=False;
      Labels.ScrollBars:=ssAutoBoth;
      Buttons:=TButtonPanel.Create(Form);
      Buttons.Parent:=Form;
      Buttons.Align:=alBottom;
      Buttons.ShowButtons:=[pbOK, pbCancel];
      Buttons.OKButton.DefaultCaption:=False;
      Buttons.OKButton.Caption:=svReviewLabels;
      Form.ActiveControl:=Labels;
      Result:=Form.ShowModal = mrOK;
      if Result then begin
        Mode:=TLabelMode(Selector.ItemIndex);
        Input.Assign(Labels.Lines);
      end;
    finally
      Form.Free;
    end;
  end;

  function CurrentSelection: Boolean;
  var
    J, RowIndex: Integer;
    SelectedIDs: Variant;
    Selected: array of Boolean;
    Tags: TJSONArray;
  begin
    Result:=False;
    if not RpcObj.Connected or (Generation <> RpcObj.ConnectionGeneration) then exit;
    // A poll can change filter membership or focus while either dialog is
    // open. Check the actual selection again, independent of grid sort order.
    SelectedIDs:=GetSelectedTorrents;
    if not VarIsArray(SelectedIDs) or (VarArrayHighBound(SelectedIDs, 1) + 1 <> Rows.Count) then exit;
    SetLength(Selected, FTorrents.Count);
    for J:=0 to Rows.Count - 1 do begin
      if not FTorrents.Find(idxTorrentId, SelectedIDs[J], RowIndex) then exit;
      Selected[RowIndex]:=True;
    end;
    for J:=0 to Rows.Count - 1 do begin
      if not FTorrents.Find(idxTorrentId, Rows.Objects[J].Integers['id'], RowIndex) then exit;
      if not Selected[RowIndex] or
        (UTF8Encode(WideString(FTorrents[idxName, RowIndex])) <> Rows.Objects[J].Strings['name']) then exit;
      Tags:=SearchRow(RowIndex).Labels;
      if (Tags = nil) or (Tags.AsJSON <> Rows.Objects[J].Arrays['labels'].AsJSON) then exit;
    end;
    Result:=True;
  end;

begin
  if (gTorrents.Items.Count = 0) or (RpcObj.RPCVersion < 16) then exit;
  Generation:=RpcObj.ConnectionGeneration;
  IDs:=GetSelectedTorrents;
  Rows:=TJSONArray.Create;
  Input:=TStringList.Create;
  Requests:=nil;
  try
    for I:=VarArrayLowBound(IDs, 1) to VarArrayHighBound(IDs, 1) do begin
      if not FTorrents.Find(idxTorrentId, IDs[I], Index) then exit;
      Existing:=SearchRow(Index).Labels;
      if Existing = nil then begin
        MessageDlg(svMissingLabels, mtWarning, [mbOK], 0);
        exit;
      end;
      Rows.Add(TJSONObject.Create(['id', Integer(IDs[I]),
        'name', UTF8Encode(WideString(FTorrents[idxName, Index])), 'labels', Existing.Clone]));
    end;
    if not GetLabelInput then exit;
    Requests:=LabelRequests(Rows, Input, Mode, ChangeCount, Preview);
    if ChangeCount = 0 then begin
      MessageDlg(svUnchanged, mtInformation, [mbOK], 0);
      exit;
    end;
    if (Mode = lmReplace) and (Trim(Input.Text) = '') then Question:=svClearLabels
    else Question:=svLabelPreview;
    if MessageDlg(svEditLabels, Format(Question, [ChangeCount, Rows.Count]) + LineEnding + Preview,
      mtConfirmation, mbYesNo, 0, mbNo) <> mrYes then exit;
    if not CurrentSelection then begin
      MessageDlg(svStaleSelection, mtWarning, [mbOK], 0);
      exit;
    end;
    Sent:=0;
    for I:=0 to Requests.Count - 1 do begin
      if not RpcObj.QueueCommand(Requests.Objects[I], svEditLabels) then begin
        MessageDlg(Format(svNotQueued, [Sent, ChangeCount]), mtWarning, [mbOK], 0);
        exit;
      end;
      Inc(Sent, Requests.Objects[I].Objects['arguments'].Arrays['ids'].Count);
    end;
  finally
    Requests.Free;
    Input.Free;
    Rows.Free;
  end;
end;
