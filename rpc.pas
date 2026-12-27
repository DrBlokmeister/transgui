{*************************************************************************************
  This file is part of Transmission Remote GUI.
  Copyright (c) 2008-2019 by Yury Sidorov and Transmission Remote GUI working group.

  Transmission Remote GUI is free software; you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation; either version 2 of the License, or
  (at your option) any later version.

  Transmission Remote GUI is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with Transmission Remote GUI; if not, write to the Free Software
  Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA

  In addition, as a special exception, the copyright holders give permission to 
  link the code of portions of this program with the
  OpenSSL library under certain conditions as described in each individual
  source file, and distribute linked combinations including the two.

  You must obey the GNU General Public License in all respects for all of the
  code used other than OpenSSL.  If you modify file(s) with this exception, you
  may extend this exception to your version of the file(s), but you are not
  obligated to do so.  If you do not wish to do so, delete this exception
  statement from your version.  If you delete this exception statement from all
  source files in the program, then also delete it here.
*************************************************************************************}
unit rpc;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, httpsend, syncobjs, fpjson, jsonparser, ssl_openssl,
  ZStream, jsonscanner, TorrentUpdate;

resourcestring
  sTransmissionAt = 'Transmission%s at %s:%s';
  sMoveUnconfirmed = 'The destination was not confirmed in time. Check the current location before trying again.';

const
  DefaultRpcPath = '/transmission/rpc';

type
  TAdvInfoType = (aiNone, aiGeneral, aiFiles, aiPeers, aiTrackers, aiStats);
  TRefreshTypes = (rtTorrents, rtDetails, rtSession);
  TRefreshType = set of TRefreshTypes;

  TSpaceCallback = procedure(const Path: string; Bytes: Double) of object;
  TCommandState = (csQueued, csSucceeded, csFailed, csCancelled);
  TCommandNotice = procedure(const Caption, ErrorText: string; State: TCommandState; Pending: Integer) of object;
  TRpcCommand = class
    Request: TJSONObject;
    Caption, ErrorText: string;
    Generation, CheckAt, Deadline: QWord;
    Delay: Integer;
    VerifyMove: Boolean;
    destructor Destroy; override;
    function MoveQuery: TJSONObject;
    function AtDestination(Reply: TJSONObject): Boolean;
  end;
  TRpc = class;

  // Only the polling thread owns this cache. Commit the body together with
  // its parsed response after Synchronize confirms that the GUI applied it.
  PListCache = ^TListCache;
  TListCache = record
    Previous, Candidate: RawByteString;
    Repeated, IsTable: Boolean;
  end;

  { TRpcThread }

  TRpcThread = class(TThread)
  private
    ResultData: TJSONData;
    FRpc: TRpc;
    FPrevious: TJSONObject;
    FPreviousTable: Boolean;
    FAdaptiveTrackerRefresh: Boolean;
    FLastTrackerPoll: QWord;
    FSlimPolls: Integer;
    FCache: TListCache;
    FDelta: TTorrentDelta;
    FApplied: Boolean;
    FSpaceGeneration: QWord;
    FSpacePath: string;
    FSpaceBytes: Double;
    FCommand: TRpcCommand;
    FDetailGeneration: QWord;
    FDetailId: Cardinal;
    function MergeSlimList(Table: TJSONArray): Boolean;
    function CheckFreeSpace: Boolean;
    procedure ApplyFreeSpace;
    function CheckCommand: Boolean;
    procedure CompleteCommand;
    function CurrentDetails: Boolean;

    function GetAdvInfo: TAdvInfoType;
    function GetCurTorrentId: cardinal;
    function GetRefreshInterval: TDateTime;
    function GetStatus: string;
    procedure SetStatus(const AValue: string);

    function GetTorrents: boolean;
    procedure GetPeers(TorrentId: integer);
    procedure GetFiles(TorrentId: integer);
    procedure GetTrackers(TorrentId: integer);
    procedure GetStats;
    procedure GetInfo(TorrentId: integer);
    procedure GetSessionInfo;

    procedure DoFillTorrentsList;
    procedure DoFillPeersList;
    procedure DoFillFilesList;
    procedure DoFillInfo;
    procedure DoFillTrackersList;
    procedure DoFillStats;
    procedure DoFillSessionInfo;
    procedure NotifyCheckStatus;
  protected
    procedure Execute; override;
  public
    constructor Create;
    destructor Destroy; override;

    property Status: string read GetStatus write SetStatus;
    property RefreshInterval: TDateTime read GetRefreshInterval;
    property CurTorrentId: cardinal read GetCurTorrentId;
    property AdvInfo: TAdvInfoType read GetAdvInfo;
  end;

  TRpc = class
  private
    FLock: TCriticalSection;
    FStatus: string;
    FInfoStatus: string;
    FConnected: boolean;
    FTorrentFields: string;
    FRPCVersion: integer;
    XTorrentSession: string;
    FMainThreadId: TThreadID;
    FRpcPath: string;
    FPeriodicRefreshSuspendCount: Integer;
    FSpaceGeneration: QWord;
    FSpacePath: string;
    FSpaceCallback: TSpaceCallback;
    FSpacePending: Boolean;
    FRefreshNow: TRefreshType;
    FRequestFullInfo: Boolean;
    FCommands: TList;
    FConnectionGeneration, FDetailGeneration, FFilesGeneration: QWord;
    FCurTorrentId: Cardinal;
    FAdvInfo: TAdvInfoType;
    procedure SetCurTorrentId(Value: Cardinal);
    procedure SetAdvInfo(Value: TAdvInfoType);
    procedure CheckStatusHandler(Data: PtrInt);
    function GetRefreshNow: TRefreshType;
    function TakeRefresh(Kind: TRefreshTypes): Boolean;

    function GetConnected: boolean;
    function GetConnecting: boolean;
    function GetInfoStatus: string;
    function GetStatus: string;
    function GetTorrentFields: string;
    procedure SetInfoStatus(const AValue: string);
    procedure SetStatus(const AValue: string);
    procedure SetTorrentFields(const AValue: string);
    procedure CreateHttp;
  public
    Http: THTTPSend;
    HttpLock: TCriticalSection;
    RpcThread: TRpcThread;
    Url: string;
    RefreshInterval: TDateTime;
    OnCommand: TCommandNotice;
    ReconnectAllowed: boolean;
    RequestStartTime: TDateTime;

    property CurTorrentId: Cardinal read FCurTorrentId write SetCurTorrentId;
    property AdvInfo: TAdvInfoType read FAdvInfo write SetAdvInfo;
    property ConnectionGeneration: QWord read FConnectionGeneration;
    property RefreshNow: TRefreshType read GetRefreshNow;
    procedure Schedule(What: TRefreshType);
    procedure RequestFullInfo;
    function QueueCommand(Req: TJSONObject; const Caption: string; VerifyMove: Boolean = False): Boolean;
    function CanEditFiles(TorrentId: Cardinal): Boolean;
    function QueueFreeSpace(const Path: string; Callback: TSpaceCallback): QWord;
    procedure CancelFreeSpace(Generation: QWord);
    constructor Create;
    destructor Destroy; override;
    procedure InitSSL;

    procedure Lock;
    procedure Unlock;

    procedure Connect;
    procedure Disconnect;
    procedure SuspendPeriodicRefresh;
    procedure ResumePeriodicRefresh;
    function PeriodicRefreshSuspended: Boolean;

    function SendRequest(req: TJSONObject; ReturnArguments: boolean = True; ATimeOut: integer = -1;
      Cache: PListCache = nil; CommandError: PString = nil): TJSONObject;
    function RequestInfo(TorrentId: integer; const Fields: array of const; const ExtraFields: array of string; Cache: PListCache = nil): TJSONObject;
    function RequestInfo(TorrentId: integer; const Fields: array of const): TJSONObject;

    property Status: string read GetStatus write SetStatus;
    property InfoStatus: string read GetInfoStatus write SetInfoStatus;
    property Connected: boolean read GetConnected;
    property Connecting: boolean read GetConnecting;
    property TorrentFields: string read GetTorrentFields write SetTorrentFields;
    property RPCVersion: integer read FRPCVersion;
    property RpcPath: string read FRpcPath write FRpcPath;
  end;

var
  RemotePathDelimiter: char = '/';

implementation

uses Main, ssl_openssl_lib, synafpc, blcksock, Performance;

function TranslateTableToObjects(reply: TJSONObject) : TJSONObject;
var
  array_tor, fields, out_torrents : TJSONArray;
  object_tor : TJSONObject;
  i, j : integer;
begin
  if reply = nil then exit(nil);
  try
    array_tor:=reply.Arrays['torrents'];
    out_torrents:=TJSONArray.Create;
    try
      if array_tor.Count > 0 then begin
        fields:=array_tor.Arrays[0];
        for i:=1 to array_tor.Count - 1 do begin
          object_tor:=TJSONObject.Create;
          out_torrents.Add(object_tor);
          if array_tor.Arrays[i].Count <> fields.Count then
            raise EConvertError.Create('Invalid Transmission table row');
          for j:=0 to fields.Count - 1 do
            object_tor.Add(fields.Strings[j], array_tor.Arrays[i].Extract(0));
        end;
      end;
      Result:=TJSONObject.Create(['torrents', out_torrents]);
      out_torrents:=nil;
    finally
      out_torrents.Free;
    end;
  finally
    reply.Free;
  end;
end;

{ TRpcCommand }

destructor TRpcCommand.Destroy;
begin
  Request.Free;
  inherited Destroy;
end;

function TRpcCommand.MoveQuery: TJSONObject;
var
  Args: TJSONObject;
begin
  // Keep the probe independent of the current selection and grid filters.
  Result:=TJSONObject.Create;
  Result.Add('method', 'torrent-get');
  Args:=TJSONObject.Create;
  Result.Add('arguments', Args);
  Args.Add('ids', Request.Objects['arguments'].Arrays['ids'].Clone);
  Args.Add('fields', TJSONArray.Create(['id', 'downloadDir']));
end;

function TRpcCommand.AtDestination(Reply: TJSONObject): Boolean;

  function DirectoryKey(const Path: string): string;
  begin
    Result:=Path;
    while (Length(Result) > 1) and (Result[Length(Result)] in ['/', '\']) do
      SetLength(Result, Length(Result) - 1);
  end;

var
  Ids, Rows: TJSONArray;
  Remaining: TStringList;
  Destination: string;
  I, Index: Integer;
begin
  Result:=False;
  Ids:=Request.Objects['arguments'].Arrays['ids'];
  Rows:=Reply.Arrays['torrents'];
  if (Rows.Count <> Ids.Count) or (Ids.Count = 0) then exit;
  Destination:=DirectoryKey(UTF8Encode(Request.Objects['arguments'].Strings['location']));
  Remaining:=TStringList.Create;
  try
    Remaining.Sorted:=True;
    for I:=0 to Ids.Count - 1 do Remaining.Add(IntToStr(Ids.Integers[I]));
    for I:=0 to Rows.Count - 1 do begin
      if DirectoryKey(UTF8Encode(Rows.Objects[I].Strings['downloadDir'])) <> Destination then exit;
      if not Remaining.Find(IntToStr(Rows.Objects[I].Integers['id']), Index) then exit;
      Remaining.Delete(Index);
    end;
    Result:=Remaining.Count = 0;
  finally
    Remaining.Free;
  end;
end;

{ TRpcThread }

function TRpcThread.CheckCommand: Boolean;
var
  I, TimeOut: Integer;
  CheckTime: QWord;
  Candidate: TRpcCommand;
  Probe, Reply: TJSONObject;
  Checking: Boolean;
begin
  Result:=False;
  // The list owns requests until their final GUI notification. Disconnect
  // terminates and joins the worker before cancelling any remaining entries.
  FRpc.Lock;
  try
    if Terminated then exit;
    for I:=0 to FRpc.FCommands.Count - 1 do begin
      Candidate:=TRpcCommand(FRpc.FCommands[I]);
      if Candidate.CheckAt > GetTickCount64 then continue;
      FCommand:=Candidate;
      Result:=True;
      break;
    end;
  finally
    FRpc.Unlock;
  end;
  if not Result or Terminated then exit;
  Probe:=nil;
  Reply:=nil;
  Checking:=FCommand.CheckAt <> 0;
  try
    try
      if Checking then begin
        CheckTime:=GetTickCount64;
        if CheckTime >= FCommand.Deadline then
          FCommand.ErrorText:=sMoveUnconfirmed
        else begin
          Probe:=FCommand.MoveQuery;
          TimeOut:=FCommand.Deadline - CheckTime;
          if TimeOut > 3000 then TimeOut:=3000;
          if TimeOut < 1 then TimeOut:=1;
          Reply:=FRpc.SendRequest(Probe, True, TimeOut, nil, @FCommand.ErrorText);
        end;
      end
      else
        Reply:=FRpc.SendRequest(FCommand.Request, False, 30000, nil, @FCommand.ErrorText);
      if Reply = nil then begin
        if FCommand.ErrorText = '' then FCommand.ErrorText:=sUnknown;
      end
      else if FCommand.VerifyMove and (not Checking or not FCommand.AtDestination(Reply)) then begin
        // Only repeat the read. Let other commands, list and details run
        // while Transmission finishes the move in the background.
        if not Checking then begin
          FCommand.Deadline:=GetTickCount64 + 20000;
          FCommand.Delay:=200;
        end;
        FCommand.CheckAt:=GetTickCount64 + FCommand.Delay;
        if FCommand.CheckAt > FCommand.Deadline then FCommand.CheckAt:=FCommand.Deadline;
        if FCommand.Delay < 1600 then FCommand.Delay:=FCommand.Delay * 2;
        exit;
      end;
    except
      on E: Exception do FCommand.ErrorText:=E.Message;
    end;
  finally
    Probe.Free;
    Reply.Free;
  end;
  if not Terminated then Synchronize(@CompleteCommand);
  FCommand:=nil;
end;

procedure TRpcThread.CompleteCommand;
var
  State: TCommandState;
begin
  if Terminated or (FCommand.Generation <> FRpc.ConnectionGeneration) then exit;
  FRpc.FCommands.Remove(FCommand);
  try
    if FCommand.ErrorText = '' then State:=csSucceeded else State:=csFailed;
    // A timeout may have happened after the daemon acted. Reconcile once
    // without automatically retrying a mutation.
    FLastTrackerPoll:=0;
    FRpc.Schedule([rtTorrents, rtDetails]);
    if Assigned(FRpc.OnCommand) then
      FRpc.OnCommand(FCommand.Caption, FCommand.ErrorText, State, FRpc.FCommands.Count);
  finally
    FCommand.Free;
  end;
end;

function TRpcThread.CurrentDetails: Boolean;
begin
  // Called on the GUI thread. Ignore old requests even after A -> B -> A.
  Result:=not Terminated and (FRpc.RpcThread = Self) and
    (FDetailGeneration = FRpc.FDetailGeneration) and (FDetailId = FRpc.CurTorrentId);
  if Result and (ResultData is TJSONObject) and (FRpc.AdvInfo <> aiStats) then
    Result:=TJSONObject(ResultData).Get('id', -1) = Int64(FDetailId);
end;

procedure TRpcThread.Execute;
var
  t, tt: TDateTime;
  i: integer;
  ai: TAdvInfoType;
begin
  try
    GetSessionInfo;
    NotifyCheckStatus;
    if not FRpc.FConnected then
      Terminate;

    t:=Now - 1;
    tt:=Now;
    while not Terminated do begin
      if not FRpc.PeriodicRefreshSuspended and (Now - t >= RefreshInterval) then begin
        FRpc.Schedule([rtTorrents, rtDetails]);
        t:=Now;
      end;
      if Now - tt >= RefreshInterval*5 then begin
        FRpc.Schedule([rtSession]);
        tt:=Now;
      end;

      if (Status = '') and not CheckFreeSpace and not CheckCommand then
        if FRpc.TakeRefresh(rtTorrents) then begin
          GetTorrents;
          t:=Now;
        end
        else
          if FRpc.TakeRefresh(rtDetails) then begin
            FRpc.Lock;
            try
              FDetailGeneration:=FRpc.FDetailGeneration;
              FDetailId:=FRpc.CurTorrentId;
              i:=FDetailId;
              ai:=FRpc.AdvInfo;
            finally
              FRpc.Unlock;
            end;
            if i <> 0 then begin
              case ai of
                aiGeneral:
                  GetInfo(i);
                aiPeers:
                  GetPeers(i);
                aiFiles:
                  GetFiles(i);
                aiTrackers:
                  GetTrackers(i);
              end;
            end;

            case ai of
              aiStats:
                GetStats;
            end;

            FRpc.Lock;
            try
              if FDetailGeneration <> FRpc.FDetailGeneration then
                Include(FRpc.FRefreshNow, rtDetails);
            finally
              FRpc.Unlock;
            end;
          end
          else
            if FRpc.TakeRefresh(rtSession) then
              GetSessionInfo;

      if Status <> '' then begin
        NotifyCheckStatus;
        Sleep(100);
      end;

      if (FRpc.RefreshNow = []) or FRpc.PeriodicRefreshSuspended then
        Sleep(25);
    end;
  except
    Status:=Exception(ExceptObject).Message;
    NotifyCheckStatus;
  end;
  FRpc.FConnected:=False;
  FRpc.FRPCVersion:=0;
end;

function TRpcThread.CheckFreeSpace: Boolean;
var
  Req, Args, Reply: TJSONObject;
begin
  FRpc.Lock;
  try
    Result:=FRpc.FSpacePending;
    if not Result then exit;
    FRpc.FSpacePending:=False;
    FSpaceGeneration:=FRpc.FSpaceGeneration;
    FSpacePath:=FRpc.FSpacePath;
  finally
    FRpc.Unlock;
  end;
  FSpaceBytes:=-1;
  Req:=TJSONObject.Create;
  Reply:=nil;
  try
    Req.Add('method', 'free-space');
    Args:=TJSONObject.Create;
    Req.Add('arguments', Args);
    Args.Add('path', UTF8Decode(FSpacePath));
    Reply:=FRpc.SendRequest(Req, True, 3000);
    if Reply <> nil then
      FSpaceBytes:=Reply.Get('size-bytes', -1.0)
    else
      Status:='';
  finally
    Reply.Free;
    Req.Free;
  end;
  if not Terminated then Synchronize(@ApplyFreeSpace);
end;

procedure TRpcThread.ApplyFreeSpace;
begin
  // Registration, cancellation and delivery all happen on the GUI thread.
  if not Terminated and Assigned(FRpc.FSpaceCallback) and
     IsCurrentGeneration(FSpaceGeneration, FRpc.FSpaceGeneration) then
    FRpc.FSpaceCallback(FSpacePath, FSpaceBytes);
end;

constructor TRpcThread.Create;
begin
  inherited Create(True);
end;

destructor TRpcThread.Destroy;
begin
  FPrevious.Free;
  inherited Destroy;
end;

procedure TRpcThread.SetStatus(const AValue: string);
begin
  FRpc.Status:=AValue;
end;

procedure TRpcThread.DoFillTorrentsList;
var
  Started: QWord;
begin
  Started:=TimingStart;
  if not Terminated then
    FApplied:=MainForm.FillTorrentsList(ResultData as TJSONArray, FDelta);
  TimingLog(Format('FillTorrentsList total: %d ms', [TimingElapsed(Started)]));
end;

procedure TRpcThread.DoFillPeersList;
begin
  if not CurrentDetails then exit;
  MainForm.FillPeersList(ResultData as TJSONArray);
end;

procedure TRpcThread.DoFillFilesList;
var
  t: TJSONObject;
  dir: widestring;
  Files, Priorities, Wanted: TJSONArray;
begin
  if not CurrentDetails or (MainForm.lvFiles.Tag <> 0) then exit;
  FRpc.FFilesGeneration:=0;
  if ResultData = nil then begin
    MainForm.ClearDetailsInfo;
    exit;
  end;
  t:=ResultData as TJSONObject;
  Files:=t.Get('files', TJSONArray(nil));
  Priorities:=t.Get('priorities', TJSONArray(nil));
  Wanted:=t.Get('wanted', TJSONArray(nil));
  if (Files = nil) or (Priorities = nil) or (Wanted = nil) or
     (Priorities.Count <> Files.Count) or (Wanted.Count <> Files.Count) then begin
    MainForm.ClearDetailsInfo;
    exit;
  end;
  if RpcObj.RPCVersion >= 4 then
    dir:=widestring(t.Get('downloadDir', ''))
  else
    dir:='';
  MainForm.FillFilesList(t.Integers['id'], Files, Priorities, Wanted, dir);
  FRpc.FFilesGeneration:=FDetailGeneration;
end;

procedure TRpcThread.DoFillInfo;
begin
  if not CurrentDetails then exit;
  MainForm.FillGeneralInfo(ResultData as TJSONObject);
end;

procedure TRpcThread.DoFillTrackersList;
begin
  if not CurrentDetails then exit;
  MainForm.FillTrackersList(ResultData as TJSONObject);
end;

procedure TRpcThread.DoFillStats;
begin
  if not CurrentDetails then exit;
  MainForm.FillStatistics(ResultData as TJSONObject);
end;

procedure TRpcThread.DoFillSessionInfo;
begin
  if Terminated or (FRpc.RpcThread <> Self) then exit;
  MainForm.FillSessionInfo(ResultData as TJSONObject);
end;

procedure TRpcThread.NotifyCheckStatus;
begin
  if not Terminated then
    Application.QueueAsyncCall(@FRpc.CheckStatusHandler, 0);
end;

procedure TRpc.CheckStatusHandler(Data: PtrInt);
begin
  if csDestroying in MainForm.ComponentState then exit;
  MainForm.CheckStatus;
end;

procedure TRpcThread.GetSessionInfo;
var
  req, args, args2: TJSONObject;
  s: string;
begin
  req:=TJSONObject.Create;
  try
    req.Add('method', 'session-get');
    args:=FRpc.SendRequest(req);
    if args <> nil then
    try
      FRpc.FConnected:=True;
      if args.IndexOfName('rpc-version') >= 0 then
        FRpc.FRPCVersion := args.Integers['rpc-version']
      else
        FRpc.FRPCVersion := 0;
      if args.IndexOfName('version') >= 0 then
        s:=' ' + args.Strings['version']
      else
        s:='';
      FRpc.InfoStatus:=Format(sTransmissionAt, [s, FRpc.Http.TargetHost, FRpc.Http.TargetPort]);
      if FRpc.RPCVersion >= 15 then begin
        // Requesting free space in download dir
        req.Free;
        req:=TJSONObject.Create;
        req.Add('method', 'free-space');
        args2:=TJSONObject.Create;
        try
          args2.Add('path', args.Strings['download-dir']);
          req.Add('arguments', args2);
          args2:=FRpc.SendRequest(req);
          if args2 <> nil then
            args.Floats['download-dir-free-space']:=args2.Floats['size-bytes']
          else begin
            args.Floats['download-dir-free-space']:=-1;
            FRpc.Status:='';
          end;
        finally
          args2.Free;
        end;
      end;
      ResultData:=args;
      if not Terminated then
        Synchronize(@DoFillSessionInfo);
    finally
      args.Free;
    end
    else
      ASSERT(FRpc.Status <> '');
  finally
    req.Free;
  end;
end;

function TRpcThread.MergeSlimList(Table: TJSONArray): Boolean;
var
  Probe: TTrackerProbe;
  Previous, Rows: TJSONArray;
  Req, Args, Reply: TJSONObject;
  ProbeError: string;
begin
  Result:=False;
  Previous:=FPrevious.Arrays['torrents'];
  Probe:=TTrackerProbe.Create;
  Req:=nil;
  Reply:=nil;
  Rows:=nil;
  try
    if not Probe.Prepare(Previous, Table, CurTorrentId) then exit;
    if Probe.Ids.Count > 0 then begin
      Req:=TJSONObject.Create;
      Req.Add('method', 'torrent-get');
      Args:=TJSONObject.Create;
      Req.Add('arguments', Args);
      Args.Add('ids', Probe.Ids.Clone);
      Args.Add('fields', TJSONArray.Create(['id', 'trackerStats']));
      Reply:=FRpc.SendRequest(Req, True, 3000, nil, @ProbeError);
      if (Reply = nil) or not (Reply.Find('torrents') is TJSONArray) then exit;
      Rows:=Reply.Arrays['torrents'];
      if not Probe.Matches(Rows) then exit;
    end;
    if Terminated or not MergeTorrentTable(Previous, Table, FDelta, True) then exit;
    Probe.Apply(Previous, Rows, FDelta);
    Result:=True;
  finally
    Reply.Free;
    Req.Free;
    Probe.Free;
  end;
end;

function TRpcThread.GetTorrents: boolean;
var
  args: TJSONObject;
  ExtraFields: array of string;
  sl: TStringList;
  i: integer;
  Started, SynchronizeStarted: QWord;
  FullInfo, Merged, Slim: Boolean;
  RawTable: TJSONObject;
  SlimTable: TJSONArray;

  function RequestList(IncludeTrackers: Boolean): TJSONObject;
  var
    K: Integer;
  begin
    FCache.Repeated:=False;
    SetLength(ExtraFields, sl.Count + Ord(IncludeTrackers));
    for K:=0 to sl.Count - 1 do ExtraFields[K]:=sl[K];
    if IncludeTrackers then ExtraFields[sl.Count]:='trackerStats';
    Result:=FRpc.RequestInfo(0, ['id', 'name', 'status', 'errorString', 'announceResponse', 'recheckProgress',
                              'sizeWhenDone', 'leftUntilDone', 'rateDownload', 'rateUpload',
                              'metadataPercentComplete'], ExtraFields, @FCache);
  end;

begin
  Merged:=False;
  Result:=False;
  Started:=TimingStart;
  sl:=TStringList.Create;
  try
    FRpc.Lock;
    try
      sl.CommaText:=FRpc.FTorrentFields;
      FullInfo:=FRpc.FRequestFullInfo;
      FRpc.FRequestFullInfo:=False;
    finally
      FRpc.Unlock;
    end;

    if FRpc.RPCVersion < 7 then begin
      i:=sl.IndexOf('trackers');
      if FullInfo then begin
        if i < 0 then
          sl.Add('trackers');
      end
      else
        if i >= 0 then
          sl.Delete(i);
    end;

    // A move made from another client must invalidate the folder filter too.
    if sl.IndexOf('downloadDir') < 0 then sl.Add('downloadDir');

    // Keep counters, paths, status, labels and errors authoritative on every poll.
    // Reconcile all trackers every sixth poll or sooner at long intervals.
    // An empty list cannot supply cached tracker columns. One full request
    // also discovers the first new torrent without an immediate second trip.
    Slim:=FAdaptiveTrackerRefresh and (FRpc.RPCVersion >= 16) and FPreviousTable and
      (FPrevious <> nil) and (FPrevious.Arrays['torrents'].Count > 0) and
      not FullInfo and (FLastTrackerPoll <> 0) and
      (FSlimPolls < 5) and (GetTickCount64 - FLastTrackerPoll < 30000);
    FApplied:=False;
    // Identical slim bytes say nothing about the selected torrent's tracker.
    if Slim then FCache.Previous:='';
    args:=RequestList(not Slim);
    if Slim and (args <> nil) and not Terminated then begin
      try
        SlimTable:=args.Get('torrents', TJSONArray(nil));
        if (SlimTable <> nil) and (SlimTable.Count > 0) and (SlimTable[0] is TJSONArray) then begin
          // Some RPC proxies return a complete schema regardless of requested fields.
          for i:=0 to SlimTable.Arrays[0].Count - 1 do
            if (SlimTable.Arrays[0][i] is TJSONString) and
               (SlimTable.Arrays[0].Strings[i] = 'trackerStats') then begin
              Slim:=False;
              FAdaptiveTrackerRefresh:=False;
              break;
            end;
          if Slim then Merged:=MergeSlimList(SlimTable);
        end;
      except
        args.Free;
        raise;
      end;
      if Slim and not Merged and not Terminated then begin
        FreeAndNil(args);
        Slim:=False;
        args:=RequestList(True);
      end;
    end;
  finally
    sl.Free;
  end;

  try
    if ((args <> nil) or FCache.Repeated) and not Terminated then begin
      if not Merged then FDelta:=Default(TTorrentDelta);
      if FCache.Repeated then begin
        ResultData:=FPrevious.Arrays['torrents'];
        FDelta.Rebuild:=FullInfo;
        SetLength(FDelta.Dirty, ResultData.Count);
      end
      else if FCache.IsTable then begin
        // The worker exclusively owns the normalized rows between GUI calls.
        if not Merged and FPreviousTable and (FPrevious <> nil) and not FullInfo then
          Merged:=MergeTorrentTable(FPrevious.Arrays['torrents'], args.Arrays['torrents'], FDelta);
        if Merged then
          ResultData:=FPrevious.Arrays['torrents']
        else begin
          RawTable:=args;
          args:=nil; // TranslateTableToObjects consumes the original even on error.
          args:=TranslateTableToObjects(RawTable);
          ResultData:=args.Arrays['torrents'];
          FDelta.Rebuild:=True;
        end;
      end
      else begin
        ResultData:=args.Arrays['torrents'];
        if FullInfo or (FPrevious = nil) or FPreviousTable then
          FDelta.Rebuild:=True
        else
          FDelta:=CompareResponses(FPrevious.Arrays['torrents'], TJSONArray(ResultData));
      end;
      SynchronizeStarted:=TimingStart;
      Synchronize(@DoFillTorrentsList);
      TimingLog(Format('Synchronize DoFillTorrentsList wait: %d ms', [TimingElapsed(SynchronizeStarted)]));
      TimingLog(Format('RPC torrent-get: %d ms; Torrent count: %d',
        [TimingElapsed(Started), ResultData.Count]));
      // Only advance the baseline after the GUI consumed the response.
      if FApplied then begin
        if Slim then Inc(FSlimPolls)
        else begin
          FLastTrackerPoll:=GetTickCount64;
          FSlimPolls:=0;
        end;
      end;
      if FApplied and not FCache.Repeated then begin
        FCache.Previous:=FCache.Candidate;
        if not Merged then begin
          FPrevious.Free;
          FPrevious:=args;
          args:=nil;
        end;
        FPreviousTable:=FCache.IsTable;
      end;
      Result:=True;
    end;
  finally
    // A busy grid may decline the in-place update. Never compare the next
    // poll against rows that the UI has not accepted.
    if Merged and not FApplied then begin
      FreeAndNil(FPrevious);
      FPreviousTable:=False;
      FCache.Previous:='';
    end;
    FCache.Candidate:='';
    if FullInfo and not FApplied then begin
      FRpc.Lock;
      try
        FRpc.FRequestFullInfo:=True;
      finally
        FRpc.Unlock;
      end;
    end;
    args.Free;
  end;
end;

procedure TRpcThread.GetPeers(TorrentId: integer);
var
  args: TJSONObject;
  t: TJSONArray;
begin
  args:=FRpc.RequestInfo(TorrentId, ['peers']);
  try
    if args <> nil then begin
      t:=args.Arrays['torrents'];
      if t.Count > 0 then
        ResultData:=t.Objects[0].Arrays['peers']
      else
        ResultData:=nil;
      if not Terminated then
        Synchronize(@DoFillPeersList);
    end;
  finally
    args.Free;
  end;
end;

procedure TRpcThread.GetFiles(TorrentId: integer);
var
  args: TJSONObject;
  t: TJSONArray;
begin
  args:=FRpc.RequestInfo(TorrentId, ['id', 'files','priorities','wanted','downloadDir']);
  try
    if args <> nil then begin
      t:=args.Arrays['torrents'];
      if t.Count > 0 then
        ResultData:=t.Objects[0]
      else
        ResultData:=nil;
      if not Terminated then
        Synchronize(@DoFillFilesList);
    end;
  finally
    args.Free;
  end;
end;

procedure TRpcThread.GetTrackers(TorrentId: integer);
var
  args: TJSONObject;
  t: TJSONArray;
begin
  args:=FRpc.RequestInfo(TorrentId, ['id','trackers','trackerStats', 'nextAnnounceTime']);
  try
    if args <> nil then begin
      t:=args.Arrays['torrents'];
      if t.Count > 0 then
        ResultData:=t.Objects[0]
      else
        ResultData:=nil;
      if not Terminated then
        Synchronize(@DoFillTrackersList);
    end;
  finally
    args.Free;
  end;
end;

procedure TRpcThread.GetStats;
var
  req, args: TJSONObject;
begin
  req:=TJSONObject.Create;
  try
    req.Add('method', 'session-stats');
    args:=FRpc.SendRequest(req);
    if args <> nil then
    try
      ResultData:=args;
      if not Terminated then
        Synchronize(@DoFillStats);
    finally
      args.Free;
    end;
  finally
    req.Free;
  end;
end;

procedure TRpcThread.GetInfo(TorrentId: integer);
var
  args: TJSONObject;
  t: TJSONArray;
begin
  args:=FRpc.RequestInfo(TorrentId, ['totalSize', 'sizeWhenDone', 'leftUntilDone', 'pieceCount', 'pieceSize', 'haveValid',
                                    'hashString', 'comment', 'downloadedEver', 'uploadedEver', 'corruptEver', 'errorString',
                                    'announceResponse', 'downloadLimit', 'downloadLimitMode', 'uploadLimit', 'uploadLimitMode',
                                    'maxConnectedPeers', 'nextAnnounceTime', 'dateCreated', 'creator', 'eta', 'peersSendingToUs',
                                    'seeders','peersGettingFromUs','leechers', 'uploadRatio', 'addedDate', 'doneDate',
                                    'activityDate', 'downloadLimited', 'uploadLimited', 'downloadDir', 'id', 'pieces',
                                    'trackerStats', 'secondsDownloading', 'secondsSeeding', 'magnetLink', 'isPrivate', 'labels']);
  try
    if args <> nil then begin
      t:=args.Arrays['torrents'];
      if t.Count > 0 then
        ResultData:=t.Objects[0]
      else
        ResultData:=nil;
      if not Terminated then
        Synchronize(@DoFillInfo);
    end;
  finally
    args.Free;
  end;
end;

function TRpcThread.GetAdvInfo: TAdvInfoType;
begin
  FRpc.Lock;
  try
    Result:=FRpc.AdvInfo;
  finally
    FRpc.Unlock;
  end;
end;

function TRpcThread.GetCurTorrentId: cardinal;
begin
  FRpc.Lock;
  try
    Result:=FRpc.CurTorrentId;
  finally
    FRpc.Unlock;
  end;
end;

function TRpcThread.GetRefreshInterval: TDateTime;
begin
  FRpc.Lock;
  try
    Result:=FRpc.RefreshInterval;
  finally
    FRpc.Unlock;
  end;
end;

function TRpcThread.GetStatus: string;
begin
  Result:=FRpc.Status;
end;

{ TRpc }

constructor TRpc.Create;
begin
  inherited;
  FCommands:=TList.Create;
  FMainThreadId:=GetCurrentThreadId;
  FLock:=TCriticalSection.Create;
  HttpLock:=TCriticalSection.Create;
  FRefreshNow:=[];
  CreateHttp;
end;

destructor TRpc.Destroy;
begin
  Disconnect;
  FCommands.Free;
  Http.Free;
  HttpLock.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TRpc.InitSSL;
{$ifdef unix}
{$ifndef darwin}
  procedure CheckOpenSSL;
  const
  OpenSSLVersions: array[1..6] of string =
  ('3', '1.1', '1.1.0', '1.0.2', '1.0.0', '0.9.8');
  var
    hLib1, hLib2: TLibHandle;
    i: integer;
  begin
    for i:=Low(OpenSSLVersions) to High(OpenSSLVersions) do begin
      hlib1:=LoadLibrary(PChar('libssl.so.' + OpenSSLVersions[i]));
      hlib2:=LoadLibrary(PChar('libcrypto.so.' + OpenSSLVersions[i]));
      if hLib2 <> 0 then
        FreeLibrary(hLib2);
      if hLib1 <> 0 then
        FreeLibrary(hLib1);
      if (hLib1 <> 0) and (hLib2 <> 0) then begin
        DLLSSLName:='libssl.so.' + OpenSSLVersions[i];
        DLLUtilName:='libcrypto.so.' + OpenSSLVersions[i];
        break;
      end;
    end;
  end;
{$endif darwin}
{$endif unix}
begin
  if IsSSLloaded then exit;
{$ifdef unix}
{$ifndef darwin}
  CheckOpenSSL;
{$endif darwin}
{$endif unix}
  if InitSSLInterface then
    SSLImplementation := TSSLOpenSSL;
  CreateHttp;
end;

type TGzipDecompressionStream=class(TDecompressionStream)
public
  constructor create(Asource:TStream);
end;

constructor TGzipDecompressionStream.create(Asource:TStream);
var gzHeader:array[1..10] of byte;
begin
  {
    paszlib is based on a relatively old zlib version that didn't implement
    reading the gzip header. we "implement" this ourselves by skipping the first
    10 bytes which is just enough for the data Transmission sends.
  }
  inherited create(Asource, True);
  Asource.Read(gzHeader,sizeof(gzHeader));
end;

function DecompressGzipContent(source: TStream): TMemoryStream;
var
  buf : array[1..16384] of byte;
  numRead : integer;
  decomp : TGzipDecompressionStream;
begin
  decomp:=TGzipDecompressionStream.create(source);
  try
    Result:=TMemoryStream.Create;
    try
      repeat
        numRead:=decomp.Read(buf, SizeOf(buf));
        if numRead > 0 then Result.WriteBuffer(buf, numRead);
      until numRead < SizeOf(buf);
      Result.Position:=0;
    except
      Result.Free;
      raise;
    end;
  finally
    decomp.Free;
  end;
end;

function CreateJsonParser(serverResp : THTTPSend): TJSONParser;
var decompressed : TMemoryStream;
begin
  if SameText(Trim(serverResp.Headers.Values['Content-Encoding']), 'gzip') then
  begin
    { need to fully decompress as the parser relies on a working Seek() }
    decompressed:=DecompressGzipContent(serverResp.Document);
    try
      Result:=TJSONParser.Create(decompressed, [joUTF8]);
    finally
      decompressed.Free;
    end;
  end
  else
  begin
    Result:=TJSONParser.Create(serverResp.Document, [joUTF8]);
  end;
end;

function TRpc.SendRequest(req: TJSONObject; ReturnArguments: boolean; ATimeOut: integer;
  Cache: PListCache; CommandError: PString): TJSONObject;

  // A command rejection belongs to its caller, not the polling connection.
  procedure RequestError(const Msg: string);
  begin
    if CommandError <> nil then CommandError^:=Msg
    else Status:=Msg;
  end;

var
  obj: TJSONData;
  res: TJSONObject;
  jp: TJSONParser;
  s: string;
  i, j, OldTimeOut, RetryCnt: integer;
  locked, r: boolean;
  LockStarted, ParseStarted: QWord;
begin
  if FRpcPath = '' then
    FRpcPath:=DefaultRpcPath;
  RequestError('');
  Result:=nil;
  RetryCnt:=2;
  i:=0;
  repeat
    Inc(i);
    LockStarted:=TimingStart;
    HttpLock.Enter;
    TimingLog(Format('RPC HttpLock wait: %d ms', [TimingElapsed(LockStarted)]));
    locked:=True;
    try
      OldTimeOut:=Http.Timeout;
      RequestStartTime:=Now;
      Http.Document.Clear;
      s:=req.AsJSON;
      Http.Document.Write(PChar(s)^, Length(s));
      s:='';
      Http.Headers.Clear;
      Http.Headers.Add('Accept-Encoding: gzip');
      Http.MimeType:='application/json';
      if XTorrentSession <> '' then
        Http.Headers.Add(XTorrentSession);
      if ATimeOut >= 0 then
        Http.Timeout:=ATimeOut;
      try
        r:=Http.HTTPMethod('POST', Url + FRpcPath);
      finally
        Http.Timeout:=OldTimeOut;
      end;
      if not r then begin
        if FMainThreadId <> GetCurrentThreadId then
          ReconnectAllowed:=True;
        RequestError(Http.Sock.LastErrorDesc);
        break;
      end
      else begin
        if Http.ResultCode = 409 then begin
          XTorrentSession:='';
          for j:=0 to Http.Headers.Count - 1 do
            if Pos('x-transmission-session-id:', AnsiLowerCase(Http.Headers[j])) > 0 then begin
              XTorrentSession:=Http.Headers[j];
              break;
            end;
          if XTorrentSession <> '' then begin
            if i = RetryCnt then begin
              if FMainThreadId <> GetCurrentThreadId then
                ReconnectAllowed:=True;
              RequestError('Session ID error.');
            end;
            continue;
          end;
        end;

        if Http.ResultCode = 301 then begin
          s:=Trim(Http.Headers.Values['Location']);
          if (s <> '') and (i = 1) then begin
            j:=Length(s);
            if Copy(s, j - 4, MaxInt) = '/web/' then
              SetLength(s, j - 4)
            else
              if Copy(s, j - 3, MaxInt) = '/web' then
                SetLength(s, j - 3);
            FRpcPath:=s + 'rpc';
            Inc(RetryCnt);
            continue;
          end;
        end;

        if Http.ResultCode <> 200 then begin
          if Http.Headers.Count > 0 then begin
            SetString(s, Http.Document.Memory, Http.Document.Size);
            j:=Pos('<body>', LowerCase(s));
            if j > 0 then
              System.Delete(s, 1, j - 1);
            s:=StringReplace(s, #13#10, '', [rfReplaceAll]);
            s:=StringReplace(s, #13, '', [rfReplaceAll]);
            s:=StringReplace(s, #10, '', [rfReplaceAll]);
            s:=StringReplace(s, #9, ' ', [rfReplaceAll]);
            s:=StringReplace(s, '&quot;', '"', [rfReplaceAll, rfIgnoreCase]);
            s:=StringReplace(s, '<br>', LineEnding, [rfReplaceAll, rfIgnoreCase]);
            s:=StringReplace(s, '</p>', LineEnding, [rfReplaceAll, rfIgnoreCase]);
            s:=StringReplace(s, '</h1>', LineEnding, [rfReplaceAll, rfIgnoreCase]);
            s:=StringReplace(s, '<li>', LineEnding+'* ', [rfReplaceAll, rfIgnoreCase]);
            j:=1;
            while j <= Length(s) do begin
              if s[j] = '<' then begin
                while (j <= Length(s)) and (s[j] <> '>') do
                  System.Delete(s, j, 1);
                System.Delete(s, j, 1);
              end
              else
                Inc(j);
            end;
            while Pos('  ', s) > 0 do
              s:=StringReplace(s, '  ', ' ', [rfReplaceAll]);
            while Pos(LineEnding + ' ', s) > 0 do
              s:=StringReplace(s, LineEnding + ' ', LineEnding, [rfReplaceAll]);
            s:=Trim(s);
          end
          else
            s:='';
          if s = '' then begin
            s:=Http.ResultString;
            if s = '' then
              if Http.ResultCode = 0 then
                s:='Invalid server response.'
              else
                s:=Format('HTTP error: %d', [Http.ResultCode]);
          end;
          RequestError(s);
          break;
        end;
        Http.Document.Position:=0;
        if (Cache <> nil) and (Http.Document.Size > 0) then begin
          SetString(Cache^.Candidate, PAnsiChar(Http.Document.Memory), Http.Document.Size);
          if Cache^.Candidate = Cache^.Previous then begin
            Cache^.Repeated:=True;
            Http.Document.Clear;
            break;
          end;
        end;
        try
          jp:=CreateJsonParser(Http);
          try
            Http.Document.Clear;
            HttpLock.Leave;
            locked:=False;
            RequestStartTime:=0;
            ParseStarted:=TimingStart;
            obj:=jp.Parse;
            TimingLog(Format('RPC JSON parse: %d ms', [TimingElapsed(ParseStarted)]));
          finally
            jp.Free;
          end;
        except
          on E: Exception do
            begin
              RequestError(e.Message);
              break;
            end;
        end;
        try
          if obj is TJSONObject then begin
            res:=obj as TJSONObject;
            if res.Find('result') is TJSONString then s:=res.Strings['result']
            else s:='';
            if AnsiCompareText(s, 'success') <> 0 then begin
              if Trim(s) = '' then
                s:='Unknown error.';
              RequestError(s);
            end
            else begin
              if ReturnArguments then begin
                Result:=res.Get('arguments', TJSONObject(nil));
                if Result = nil then
                  RequestError('Arguments object not found.')
                else begin
//                res.Extract(Result); // lazarus 1.2.6 ok
                  res.Extract(res.IndexOf(Result)); // fix Tample :) lazarus 1.4.0 and high!
                  FreeAndNil(obj);
                end;
              end
              else
                Result:=res;
              if Result <> nil then
                obj:=nil;
            end;
            break;
          end
          else begin
            RequestError('Invalid server response.');
            break;
          end;
        finally
          obj.Free;
        end;
      end;
    finally
      RequestStartTime:=0;
      if locked then
        HttpLock.Leave;
    end;
  until i >= RetryCnt;
end;

procedure DeleteIfRpcLessThan(Fields: TStringList; Field: string; RpcVer: integer; NeededRpcVer: integer);
var
  idx: integer;
begin
  idx := Fields.IndexOf(Field);
  if (idx <> -1) and (RpcVer < NeededRpcVer) then
    Fields.Delete(idx);
end;

function TRpc.RequestInfo(TorrentId: integer; const Fields: array of const; const ExtraFields: array of string; Cache: PListCache): TJSONObject;
var
  req, args: TJSONObject;
  _fields: TJSONArray;
  i: integer;
  sl: TStringList;
begin
  Result:=nil;
  req:=TJSONObject.Create;
  sl:=TStringList.Create;
  try
    req.Add('method', 'torrent-get');
    args:=TJSONObject.Create;
    if TorrentId <> 0 then
      args.Add('ids', TJSONArray.Create([TorrentId]));
    _fields:=TJSONArray.Create;
    for i:=Low(Fields) to High(Fields) do
      if (Fields[i].VType=vtAnsiString) then
         sl.Add(String(Fields[i].VAnsiString));
    sl.AddStrings(ExtraFields);
    sl.Sort;

    DeleteIfRpcLessThan(sl, 'labels', FRPCVersion, 16);

    for i:=sl.Count-2 downto 0 do
      if (sl[i]=sl[i+1]) then
        sl.Delete(i+1);
    for i:=0 to sl.Count-1 do
      _fields.Add(sl[i]);
    args.Add('fields', _fields);
    if FRPCVersion >= 16 then
      args.Add('format', 'table');

    req.Add('arguments', args);
    Result:=SendRequest(req, True, -1, Cache);
    // Only the polling cache consumes raw tables. All other callers expect objects.
    if Cache <> nil then
      Cache^.IsTable:=FRPCVersion >= 16
    else if FRPCVersion >= 16 then
      Result:=TranslateTableToObjects(Result);
  finally
    sl.Free;
    req.Free;
  end;
end;

function TRpc.RequestInfo(TorrentId: integer; const Fields: array of const): TJSONObject;
begin
  Result:=RequestInfo(TorrentId, Fields, []);
end;


function TRpc.GetStatus: string;
begin
  Lock;
  try
    Result:=FStatus;
    UniqueString(Result);
  finally
    Unlock;
  end;
end;

function TRpc.GetTorrentFields: string;
begin
  Lock;
  try
    Result:=FTorrentFields;
    UniqueString(Result);
  finally
    Unlock;
  end;
end;

procedure TRpc.SetInfoStatus(const AValue: string);
begin
  Lock;
  try
    FInfoStatus:=AValue;
    UniqueString(FStatus);
  finally
    Unlock;
  end;
end;

function TRpc.GetConnected: boolean;
begin
  Result:=Assigned(RpcThread) and FConnected;
end;

function TRpc.GetConnecting: boolean;
begin
  Result:=not FConnected and Assigned(RpcThread) and not RpcThread.Finished;
end;

function TRpc.GetInfoStatus: string;
begin
  Lock;
  try
    Result:=FInfoStatus;
    UniqueString(Result);
  finally
    Unlock;
  end;
end;

procedure TRpc.SetStatus(const AValue: string);
begin
  Lock;
  try
    FStatus:=AValue;
    UniqueString(FStatus);
  finally
    Unlock;
  end;
end;

procedure TRpc.SetTorrentFields(const AValue: string);
begin
  Lock;
  try
    FTorrentFields:=AValue;
    UniqueString(FTorrentFields);
  finally
    Unlock;
  end;
end;

procedure TRpc.CreateHttp;
var
  i : integer;
begin
  Http.Free;
  Http:=THTTPSend.Create;
  Http.Protocol:='1.1';

  i := Ini.ReadInteger('NetWork', 'HttpTimeout', 30);
  if (i < 2) or (i > 999) then i:= 30; // default
  Ini.WriteInteger('NetWork', 'HttpTimeout', i);
  Http.Timeout:= i * 1000;

  i := Ini.ReadInteger('NetWork', 'ConnectTimeout', 0);
  if (i < 0) or (i > 999) then i:= 0; // default
  Ini.WriteInteger('NetWork', 'ConnectTimeout', i);
  Http.FSock.ConnectionTimeout := i * 1000;

  Http.Headers.NameValueSeparator:=':';
end;

procedure TRpc.Lock;
begin
  FLock.Enter;
end;

procedure TRpc.Unlock;
begin
  FLock.Leave;
end;

procedure TRpc.SetCurTorrentId(Value: Cardinal);
begin
  Lock;
  try
    if Value = FCurTorrentId then exit;
    FCurTorrentId:=Value;
    Inc(FDetailGeneration);
  finally
    Unlock;
  end;
end;

procedure TRpc.SetAdvInfo(Value: TAdvInfoType);
begin
  Lock;
  try
    if Value = FAdvInfo then exit;
    FAdvInfo:=Value;
    Inc(FDetailGeneration);
  finally
    Unlock;
  end;
end;

function TRpc.CanEditFiles(TorrentId: Cardinal): Boolean;
begin
  Result:=Connected and (TorrentId <> 0) and (TorrentId = CurTorrentId) and
    (AdvInfo = aiFiles) and (FFilesGeneration = FDetailGeneration);
end;

function TRpc.QueueCommand(Req: TJSONObject; const Caption: string; VerifyMove: Boolean): Boolean;
var
  Command: TRpcCommand;
begin
  // Called on the GUI thread. Snapshot the targets and arguments now.
  Result:=Connected;
  if not Result then begin
    if Assigned(OnCommand) then OnCommand(Caption, sDisconnected, csFailed, FCommands.Count);
    exit;
  end;
  Command:=TRpcCommand.Create;
  try
    Command.Request:=Req.Clone as TJSONObject;
    Command.Caption:=Caption;
    Command.Generation:=FConnectionGeneration;
    Command.VerifyMove:=VerifyMove;
    Lock;
    try
      FCommands.Add(Command);
    finally
      Unlock;
    end;
  except
    Command.Free;
    raise;
  end;
  if Assigned(OnCommand) then OnCommand(Caption, '', csQueued, FCommands.Count);
end;

procedure TRpc.Schedule(What: TRefreshType);
begin
  Lock;
  try
    FRefreshNow:=FRefreshNow + What;
  finally
    Unlock;
  end;
end;

function TRpc.GetRefreshNow: TRefreshType;
begin
  Lock;
  try
    Result:=FRefreshNow;
  finally
    Unlock;
  end;
end;

function TRpc.TakeRefresh(Kind: TRefreshTypes): Boolean;
begin
  Lock;
  try
    Result:=(Kind in FRefreshNow) and (FPeriodicRefreshSuspendCount = 0);
    if Result then Exclude(FRefreshNow, Kind);
  finally
    Unlock;
  end;
end;

procedure TRpc.RequestFullInfo;
begin
  Lock;
  try
    FRequestFullInfo:=True;
    Include(FRefreshNow, rtTorrents);
  finally
    Unlock;
  end;
end;

function TRpc.QueueFreeSpace(const Path: string; Callback: TSpaceCallback): QWord;
begin
  Lock;
  try
    Inc(FSpaceGeneration);
    FSpacePath:=Path;
    FSpaceCallback:=Callback;
    FSpacePending:=True;
    Result:=FSpaceGeneration;
  finally
    Unlock;
  end;
end;

procedure TRpc.CancelFreeSpace(Generation: QWord);
begin
  Lock;
  try
    if Generation = FSpaceGeneration then begin
      Inc(FSpaceGeneration);
      FSpaceCallback:=nil;
      FSpacePending:=False;
    end;
  finally
    Unlock;
  end;
end;

procedure TRpc.SuspendPeriodicRefresh;
begin
  Lock;
  try
    Inc(FPeriodicRefreshSuspendCount);
  finally
    Unlock;
  end;
end;

procedure TRpc.ResumePeriodicRefresh;
begin
  Lock;
  try
    if FPeriodicRefreshSuspendCount > 0 then
      Dec(FPeriodicRefreshSuspendCount);
    if FPeriodicRefreshSuspendCount = 0 then
      Include(FRefreshNow, rtTorrents);
  finally
    Unlock;
  end;
end;

function TRpc.PeriodicRefreshSuspended: Boolean;
begin
  Lock;
  try
    Result:=FPeriodicRefreshSuspendCount > 0;
  finally
    Unlock;
  end;
end;

procedure TRpc.Connect;
begin
  Inc(FConnectionGeneration);
  Inc(FDetailGeneration);
  CurTorrentId:=0;
  XTorrentSession:='';
  FRequestFullInfo:=True;
  ReconnectAllowed:=False;
  FRefreshNow:=[];
  RpcThread:=TRpcThread.Create;
  with RpcThread do begin
    FreeOnTerminate:=False;
    FRpc:=Self;
    FAdaptiveTrackerRefresh:=Ini.ReadBool('Interface', 'AdaptiveTrackerRefresh', True);
    Suspended:=False;
  end;
end;

procedure TRpc.Disconnect;
var
  Command: TRpcCommand;
begin
  CancelFreeSpace(FSpaceGeneration);
  if Assigned(RpcThread) then begin
    RpcThread.Terminate;
    Inc(FConnectionGeneration);
    // Only the owner releases the worker. Service Synchronize callbacks
    // without re-entering arbitrary GUI events during disconnect.
    while not RpcThread.Finished do begin
      try
        Http.Sock.CloseSocket;
      except
      end;
      CheckSynchronize(20);
    end;
    FreeAndNil(RpcThread);
    Application.RemoveAsyncCalls(Self);
  end;
  while FCommands.Count > 0 do begin
    Command:=TRpcCommand(FCommands[0]);
    FCommands.Delete(0);
    try
      if Assigned(OnCommand) then OnCommand(Command.Caption, sDisconnected, csCancelled, FCommands.Count);
    finally
      Command.Free;
    end;
  end;
  Status:='';
  RequestStartTime:=0;
  FRpcPath:='';
end;

end.

