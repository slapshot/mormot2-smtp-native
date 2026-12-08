{ In-process load qualification, not an application worker pool.
  Fixed admission, disjoint work, join before release; no retries. }
unit smtp.lab.load;

{$mode delphi}{$H+}

interface

function RunLoad(Port, Count, Workers: Integer; const CaFile, Mode: string; NoDelay: Boolean): Integer;

implementation

uses Classes, SysUtils, mormot.core.base, mormot.core.perf,
  mormot.core.log, mormot.lib.openssl11,
  mormot.ext.smtp.channel, mormot.ext.smtp.channel.mormot, mormot.ext.smtp.client,
  mormot.ext.smtp.mime, mormot.ext.smtp.session;

type
  TSample = record
    Index: Integer;
    Attempt: TSmtpAttempt;
    ElapsedUs: QWord;
  end;
  TSampleArray = array of TSample;

  TLoadWorker = class(TThread)
  private
    FOptions: TSmtpOptions;
    FNoDelay: Boolean;
    FFirst, FStride, FTotal, FCompleted: Integer;
    FSamples: TSampleArray;
  protected
    procedure Execute; override;
  public
    constructor Create(const Options: TSmtpOptions; First, Stride, Total: Integer; NoDelay: Boolean);
    property Completed: Integer read FCompleted;
  end;

constructor TLoadWorker.Create(const Options: TSmtpOptions; First, Stride, Total: Integer; NoDelay: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FNoDelay := NoDelay;
  FOptions := Options; // immutable input; no mutation after Start
  FFirst := First;
  FStride := Stride;
  FTotal := Total;
  SetLength(FSamples,(Total-First) div Stride+1);
end;

procedure TLoadWorker.Execute;
var M: TSmtpMessage; C: TSmtpClient; Channel: ISmtpChannel;
    I: Integer; Timer: TPrecisionTimer; A: TSmtpAttempt; L: TSynLog;
begin
  L := TSynLog.Add;
  try
    M := Default(TSmtpMessage);
    M.Sender := 'sender@fixture.invalid';
    M.Recipient := 'receiver@fixture.invalid';
    M.Subject := 'load fixture';
    M.DateUtc := EncodeDate(2026,12,6);
    M.Text := RawByteString(StringOfChar('x',1024));
    I := FFirst;
    while (I<=FTotal) and not Terminated do
    begin
      M.MessageId := 'load-'+RawByteString(IntToStr(I))+'@fixture.invalid';
      Timer.Start;
      Channel := TMormotSmtpChannel.Create(FNoDelay);
      C := TSmtpClient.Create(Channel);
      try
        A := C.Send(FOptions,M);
      finally
        C.Free;
        Channel := nil;
      end;
      FSamples[FCompleted].ElapsedUs := Timer.StopInMicroSec;
      FSamples[FCompleted].Index := I;
      FSamples[FCompleted].Attempt := A;
      // Only numeric fields. No addresses, remote text, credentials, MIME.
      if L<>nil then
        L.Log(sllInfo,'SMTP_ATTEMPT job=% outcome=% phase=% code=% io=% us=%',
          [I,Ord(A.Outcome),Ord(A.Phase),A.ReplyCode,Ord(A.Io),
           Int64(FSamples[FCompleted].ElapsedUs)]);
      Inc(FCompleted);
      Inc(I,FStride);
    end;
  finally
    TSynLog.NotifyThreadEnded;
  end;
end;

function CountEntries(const Dir: string): Integer;
var S: TSearchRec;
begin
  Result := 0;
  if FindFirst(Dir+'/*',faAnyFile,S)<>0 then Exit(-1);
  try
    repeat
      if (S.Name<>'.') and (S.Name<>'..') then Inc(Result);
    until FindNext(S)<>0;
  finally FindClose(S); end;
end;

function RunLoad(Port, Count, Workers: Integer; const CaFile, Mode: string; NoDelay: Boolean): Integer;
var O: TSmtpOptions; W: array of TLoadWorker; I,J,Done,Accepted: Integer;
    FdBefore,FdAfter,ThreadsBefore,ThreadsAfter: Integer;
    Timer: TPrecisionTimer; Elapsed: QWord; L: TSynLog;
begin
  Result := 2;
  if (Port<1) or (Port>65535) or (Count<1) or (Count>10000) or
     (Workers<1) or (Workers>16) or (Workers>Count) or
     not FileExists(CaFile) or not OpenSslIsAvailable then Exit;
  O := Default(TSmtpOptions);
  O.Port := Word(Port);
  O.Host := 'localhost';
  O.CaFile := RawByteString(CaFile);
  O.Auth := authPlain;
  O.UserName := 'fixture-user';
  O.Password := 'fixture-password';
  O.BudgetMs := 10000;
  if Mode='implicit' then O.TlsMode := tlsImplicit
  else if Mode='starttls' then O.TlsMode := tlsStartRequired
  else Exit;
  with TSynLog.Family do
  begin
    DestinationPath := GetCurrentDir;
    CustomFileName := 'smtp-load-native';
    IncludeComputerNameInFileName := False;
    IncludeUserNameInFileName := False;
    FileExistsAction := acOverwrite;
    PerThreadLog := ptIdentifiedInOneFile;
    BufferSize := 8192;
    RotateFileCount := 0;
    AutoFlushTimeOut := 0;
    EchoToConsole := [];
    LevelStackTrace := [];
    LevelSysInfo := [];
    Level := [sllInfo];
  end;
  L := TSynLog.Add;
  if L=nil then Exit;
  L.Log(sllInfo,'SMTP_LOAD_BEGIN count=% workers=%',[Count,Workers]);
  L.Flush(False);
  FdBefore := CountEntries('/proc/self/fd');
  ThreadsBefore := CountEntries('/proc/self/task');
  SetLength(W,Workers);
  Done := 0;
  Accepted := 0;
  Timer.Start;
  try
    for I := 0 to High(W) do
    begin
      W[I] := TLoadWorker.Create(O,I+1,Workers,Count,NoDelay);
      W[I].Start;
    end;
    for I := 0 to High(W) do W[I].WaitFor;
    Elapsed := Timer.StopInMicroSec;
    for I := 0 to High(W) do
    begin
      if W[I].FatalException<>nil then
        raise Exception.Create('SMTP worker failed');
      for J := 0 to W[I].Completed-1 do
      begin
        Inc(Done);
        if W[I].FSamples[J].Attempt.Outcome=soAccepted then Inc(Accepted);
        WriteLn('SAMPLE ',W[I].FSamples[J].Index,' ',
          Ord(W[I].FSamples[J].Attempt.Outcome),' ',W[I].FSamples[J].ElapsedUs);
      end;
    end;
  finally
    for I := 0 to High(W) do
      if W[I]<>nil then W[I].Terminate;
    for I := 0 to High(W) do W[I].Free;
  end;
  // All worker-owned sockets and threads have been released before measuring.
  FdAfter := CountEntries('/proc/self/fd');
  ThreadsAfter := CountEntries('/proc/self/task');
  L.Log(sllInfo,'SMTP_LOAD_END done=% accepted=%',[Done,Accepted]);
  L.Flush(False);
  L.CloseLogFile;
  WriteLn('CLIENT_NODELAY ',Ord(NoDelay));
  WriteLn('TOTAL ',Done,' ',Accepted,' ',Elapsed);
  WriteLn('FD ',FdBefore,' ',FdAfter);
  WriteLn('THREADS ',ThreadsBefore,' ',ThreadsAfter);
  if (Done=Count) and (Accepted=Count) and (FdBefore>=0) and
     (FdBefore=FdAfter) and (ThreadsBefore>=1) and (ThreadsBefore=ThreadsAfter) then
    Result := 0
  else Result := 1;
end;

end.
