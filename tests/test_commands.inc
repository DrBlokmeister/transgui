type
  TCommandRecorder = class
    Previous: TCommandNotice;
    Counts: array[TCommandState] of Integer;
    LastError: string;
    Remaining: Integer;
    procedure Notice(const Caption, ErrorText: string; State: TCommandState; Pending: Integer);
  end;

procedure TCommandRecorder.Notice(const Caption, ErrorText: string; State: TCommandState; Pending: Integer);
begin
  Inc(Counts[State]);
  if State = csFailed then LastError:=ErrorText;
  Remaining:=Pending;
  if Assigned(Previous) then Previous(Caption, ErrorText, State, Pending);
end;

procedure ExerciseCommands(const Home: string);
var
  Events: TCommandRecorder;
  Req, Args: TJSONObject;
  Deadline, Generation: QWord;
  Started: Double;
begin
  Check(Pos('http://127.0.0.1:', RpcObj.Url) = 1, 'commands require synthetic loopback');
  Events:=TCommandRecorder.Create;
  Events.Previous:=RpcObj.OnCommand;
  RpcObj.OnCommand:=@Events.Notice;
  try
    Deadline:=GetTickCount64 + 250;
    Started:=TestTimeMS;
    Check(MainForm.TorrentAction(VarArrayOf([2]), 'torrent-start'), 'queue start');
    WriteLn('TIMING enqueue start with 300 ms server delay ms ', (TestTimeMS - Started):0:3);
    Check(GetTickCount64 < Deadline, 'slow command blocked GUI');
    Check(MainForm.TorrentAction(VarArrayOf([5]), 'torrent-stop'), 'queue stop');
    Req:=TJSONObject.Create;
    try
      Req.Add('method', 'torrent-set-location');
      Args:=TJSONObject.Create;
      Req.Add('arguments', Args);
      Args.Add('ids', TJSONArray.Create([3, 4]));
      Args.Add('location', '/new');
      Args.Add('move', True);
      Check(RpcObj.QueueCommand(Req, 'move', True), 'queue move');
      Args.Arrays['ids'].Integers[0]:=99;
    finally
      Req.Free;
    end;
    Check((Events.Counts[csQueued] = 3) and (Events.Remaining = 3), 'pending notice');
    Deadline:=GetTickCount64 + 5000;
    while (Events.Remaining > 0) and (GetTickCount64 < Deadline) do Pump(25);
    Check((Events.Counts[csSucceeded] = 2) and (Events.Counts[csFailed] = 1) and
      (Events.LastError = 'synthetic rejection') and RpcObj.Connected, 'command results');
    Check(Pos('synthetic rejection', MainForm.StatusBar.Panels[0].Text) > 0, 'command failure hidden');
    Check((TTransferHistory(MainForm.FindComponent('tabHistory')).Log.Count >= 4) and
      (Pos('synthetic rejection', TTransferHistory(MainForm.FindComponent('tabHistory')).Log.Items.Text) = 0),
      'command activity or error privacy');
    WriteLn('PASS delayed command, nonfatal rejection, move verification by captured IDs');

    RpcObj.CurTorrentId:=6;
    RpcObj.AdvInfo:=aiFiles;
    RpcObj.Schedule([rtDetails]);
    Deadline:=GetTickCount64 + 3000;
    while not FileExists(Home + 'slow-files') and (GetTickCount64 < Deadline) do Pump(20);
    Check(FileExists(Home + 'slow-files'), 'missing slow detail request');
    RpcObj.CurTorrentId:=7;
    RpcObj.AdvInfo:=aiNone;
    Pump(400);
    Check((MainForm.lvFiles.Items.Count = 0) and not RpcObj.CanEditFiles(7), 'stale file response');
    RpcObj.AdvInfo:=aiFiles;
    RpcObj.Schedule([rtDetails]);
    Deadline:=GetTickCount64 + 3000;
    while not RpcObj.CanEditFiles(7) and (GetTickCount64 < Deadline) do Pump(20);
    Check(RpcObj.CanEditFiles(7) and not RpcObj.CanEditFiles(6), 'incorrect file target');
    RpcObj.AdvInfo:=aiNone;
    Check(not RpcObj.CanEditFiles(7), 'file edit allowed on another tab');
    RpcObj.CurTorrentId:=8;
    RpcObj.AdvInfo:=aiFiles;
    RpcObj.Schedule([rtDetails]);
    Deadline:=GetTickCount64 + 3000;
    while ((not FileExists(Home + 'partial-files')) or (MainForm.lvFiles.Items.Count > 0)) and
      (GetTickCount64 < Deadline) do Pump(20);
    Check(FileExists(Home + 'partial-files') and (MainForm.lvFiles.Items.Count = 0) and
      not RpcObj.CanEditFiles(8), 'partial file response enabled editing');
    WriteLn('PASS incomplete file replies cannot enable file actions');
    Generation:=RpcObj.ConnectionGeneration;
    MainForm.acDisconnectExecute(nil);
    Check((RpcObj.ConnectionGeneration <> Generation) and not RpcObj.CanEditFiles(7), 'stale connection');
    MainForm.acConnectExecute(nil);
    WaitForRows(30);
    WriteLn('PASS delayed files, selection, tab and reconnect guards');
    Flush(Output);
  finally
    RpcObj.OnCommand:=Events.Previous;
    Events.Free;
  end;
end;
