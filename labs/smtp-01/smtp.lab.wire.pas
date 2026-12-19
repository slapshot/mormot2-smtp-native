{ Fixture TCP loopback indipendente (FPC RTL sockets, nessun adapter di
  produzione) e test nativi equivalenti a wire_test.py. Solo dati sintetici.
  Due confini di osservazione sullo stesso stimolo indipendente:
  TSmtpWireFixtureTests esegue il probe nello stesso processo della suite, sotto
  il gate HeapTrc del runner; TSmtpWireProcessTests riesegue il binario reale come
  figlio isolato con HeapTrc proprio, che è la garanzia specifica di wire_test.py. }
unit smtp.lab.wire;

{$mode delphi}{$H+}

interface

uses
  Classes, mormot.core.base, mormot.core.test, smtp.lab.process;

type
  TSmtpWireFixture = class(TThread)
  private
    FListen: Longint;
    FPort: Word;
    FGreeting, FReply: array of RawByteString;
    FDelayMs: Integer;
    FReadCommand, FAllowDisconnect: Boolean;
    FReceived: RawByteString;
    FErrorText: string;
    function WaitReadable(Sock: Longint; TimeoutMs: Integer): Boolean;
    function SendAll(Sock: Longint; const Data: RawByteString): Boolean;
    function ReadCommandLine(Sock: Longint; out Data: RawByteString): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const AGreeting, AReply: array of RawByteString;
      ADelayMs: Integer; AReadCommand, AAllowDisconnect: Boolean);
    destructor Destroy; override;
    property Port: Word read FPort;
    property Received: RawByteString read FReceived;
    property ErrorText: string read FErrorText;
  end;

  { Osservazioni grezze del figlio isolato usate dalle aspettative dei metodi. }
  TSmtpWireProcessObservation = record
    ExitCode: Int64;
    Output: RawByteString;
    ElapsedMs: Int64;
    Received: RawByteString;
  end;

  { Parità in-process con wire_test.py: stesso stimolo, probe nel processo suite. }
  TSmtpWireFixtureTests = class(TSynTestCase)
  published
    procedure FragmentedGreetingAndMultiline;
    procedure BadLine;
    procedure Oversize;
    procedure EofMidReply;
    procedure SlowDripGlobalBudget;
    procedure Timeout;
  end;

  { Parità per processo isolato con wire_test.py: il candidato è il binario reale
    rieseguito come figlio con HeapTrc proprio, uscita e durata osservate. }
  TSmtpWireProcessTests = class(TSynTestCase)
  private
    procedure Exercise(const CaseName: RawUtf8;
      const Greeting, Reply: array of RawByteString;
      DelayMs, Budget: Integer; ReadCommand, AllowDisconnect: Boolean;
      out Observation: TSmtpWireProcessObservation);
  published
    procedure FragmentedGreetingAndMultiline;
    procedure BadLine;
    procedure Oversize;
    procedure EofMidReply;
    procedure SlowDripGlobalBudget;
    procedure Timeout;
  end;

implementation

uses SysUtils, BaseUnix, Sockets, smtp.lab.probe;

const
  { Budget del figlio: 6 s come wire_test.py; i casi osservati durano <= 900 ms. }
  ChildTimeoutMs = 6000;
  { Marcatore del report HeapTrc FPC: formato dello strumento, non del prodotto. }
  HeapZeroMarker: RawByteString = '0 unfreed memory blocks';

function EndsWithCRLF(const S: RawByteString): Boolean;
begin
  Result := (Length(S)>=2) and (S[Length(S)-1]=#13) and (S[Length(S)]=#10);
end;

constructor TSmtpWireFixture.Create(const AGreeting, AReply: array of RawByteString;
  ADelayMs: Integer; AReadCommand, AAllowDisconnect: Boolean);
var I: Integer; Addr: TInetSockAddr; Len: TSockLen;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FListen := -1;
  FDelayMs := ADelayMs;
  FReadCommand := AReadCommand;
  FAllowDisconnect := AAllowDisconnect;
  SetLength(FGreeting,Length(AGreeting));
  for I := 0 to High(AGreeting) do FGreeting[I] := AGreeting[I];
  SetLength(FReply,Length(AReply));
  for I := 0 to High(AReply) do FReply[I] := AReply[I];
  FListen := fpSocket(AF_INET,SOCK_STREAM,0);
  if FListen<0 then raise Exception.Create('Fixture socket failed');
  try
    FillChar(Addr,SizeOf(Addr),0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(0);
    Addr.sin_addr.s_addr := htonl($7F000001);
    if fpBind(FListen,@Addr,SizeOf(Addr))<>0 then
      raise Exception.Create('Fixture bind failed');
    if fpListen(FListen,1)<>0 then
      raise Exception.Create('Fixture listen failed');
    Len := SizeOf(Addr);
    if fpGetSockName(FListen,@Addr,@Len)<>0 then
      raise Exception.Create('Fixture getsockname failed');
    FPort := ntohs(Addr.sin_port);
  except
    CloseSocket(FListen);
    FListen := -1;
    raise;
  end;
end;

destructor TSmtpWireFixture.Destroy;
begin
  if FListen>=0 then CloseSocket(FListen);
  inherited Destroy;
end;

function TSmtpWireFixture.WaitReadable(Sock: Longint; TimeoutMs: Integer): Boolean;
var P: TPollfd; N: cint;
begin
  P.fd := Sock;
  P.events := POLLIN;
  P.revents := 0;
  repeat
    N := fpPoll(@P,1,TimeoutMs);
  until (N>=0) or (fpGetErrno<>ESysEINTR);
  Result := (N>0) and (P.revents<>0);
end;

function TSmtpWireFixture.SendAll(Sock: Longint; const Data: RawByteString): Boolean;
var Offset: Integer; Sent: TSsize; P: TPollfd; N: cint;
begin
  Offset := 1;
  while Offset<=Length(Data) do
  begin
    P.fd := Sock;
    P.events := POLLOUT;
    P.revents := 0;
    repeat
      N := fpPoll(@P,1,3000);
    until (N>=0) or (fpGetErrno<>ESysEINTR);
    if (N<=0) or (P.revents=0) then
    begin
      FErrorText := 'fixture send timeout';
      Exit(False);
    end;
    repeat
      Sent := fpSend(Sock,@Data[Offset],Length(Data)-Offset+1,MSG_NOSIGNAL);
    until (Sent>=0) or (fpGetErrno<>ESysEINTR);
    if Sent<=0 then Exit(False);
    Inc(Offset,Sent);
  end;
  Result := True;
end;

function TSmtpWireFixture.ReadCommandLine(Sock: Longint;
  out Data: RawByteString): Boolean;
var Buffer: array[1..512] of AnsiChar; N: TSsize; Count: Integer;
begin
  Data := '';
  while Length(Data)<512 do
  begin
    if not WaitReadable(Sock,3000) then
    begin
      FErrorText := 'fixture read timeout';
      Exit(False);
    end;
    repeat
      N := fpRecv(Sock,@Buffer[1],SizeOf(Buffer),0);
    until (N>=0) or (fpGetErrno<>ESysEINTR);
    if N<=0 then Break;
    Count := Length(Data);
    SetLength(Data,Count+N);
    Move(Buffer[1],Data[Count+1],N);
    if EndsWithCRLF(Data) then Break;
  end;
  Result := True;
end;

procedure TSmtpWireFixture.Execute;
var Peer: TInetSockAddr; Len: TSockLen; Conn, I: Integer; Line: RawByteString;
begin
  Conn := -1;
  try
    try
      if not WaitReadable(FListen,4000) then
      begin
        FErrorText := 'fixture accept timeout';
        Exit;
      end;
      Len := SizeOf(Peer);
      Conn := fpAccept(FListen,@Peer,@Len);
      if Conn<0 then
      begin
        FErrorText := 'fixture accept failed';
        Exit;
      end;
      for I := 0 to High(FGreeting) do
      begin
        if not SendAll(Conn,FGreeting[I]) then
        begin
          if (not FAllowDisconnect) and (FErrorText='') then
            FErrorText := 'fixture greeting send failed';
          Exit;
        end;
        if FDelayMs>0 then Sleep(FDelayMs);
      end;
      if FReadCommand then
      begin
        if not ReadCommandLine(Conn,Line) then Exit;
        FReceived := Line;
        for I := 0 to High(FReply) do
          if not SendAll(Conn,FReply[I]) then
          begin
            if (not FAllowDisconnect) and (FErrorText='') then
              FErrorText := 'fixture reply send failed';
            Exit;
          end;
      end;
    except
      on E: Exception do FErrorText := E.ClassName+': '+E.Message;
    end;
  finally
    if Conn>=0 then CloseSocket(Conn);
    if FListen>=0 then
    begin
      CloseSocket(FListen);
      FListen := -1;
    end;
  end;
end;

procedure TSmtpWireFixtureTests.FragmentedGreetingAndMultiline;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
begin
  F := TSmtpWireFixture.Create(['220 fixt','ure'#13,#10],
    ['250-fixture'#13#10,'250 STARTTLS'#13#10],10,True,False);
  F.Start;
  try
    Code := RunWireProbe(F.Port,1500,Output);
    F.WaitFor;
    CheckEqual(Code,0);
    CheckEqual(Output,'REPLY 220'#10'REPLY 250'#10'PROBE_OK'#10);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'EHLO fixture.invalid'#13#10);
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireFixtureTests.BadLine;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
begin
  F := TSmtpWireFixture.Create(['220 bad'#10],[],0,False,False);
  F.Start;
  try
    Code := RunWireProbe(F.Port,1500,Output);
    F.WaitFor;
    Check(Code<>0);
    CheckEqual(Output,'PARSE_ERROR'#10);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'');
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireFixtureTests.Oversize;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
begin
  F := TSmtpWireFixture.Create(['220 '+RawByteString(StringOfChar('x',507))+#13#10],
    [],0,False,False);
  F.Start;
  try
    Code := RunWireProbe(F.Port,1500,Output);
    F.WaitFor;
    Check(Code<>0);
    CheckEqual(Output,'PARSE_ERROR'#10);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'');
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireFixtureTests.EofMidReply;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
begin
  F := TSmtpWireFixture.Create(['220 incom'],[],0,False,False);
  F.Start;
  try
    Code := RunWireProbe(F.Port,1500,Output);
    F.WaitFor;
    Check(Code<>0);
    CheckEqual(Output,'IO 2'#10);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'');
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireFixtureTests.SlowDripGlobalBudget;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
    Chunks: array of RawByteString; I: Integer; Started, Elapsed: QWord;
begin
  SetLength(Chunks,12);
  Chunks[0] := '220 ';
  for I := 1 to 10 do Chunks[I] := 'x';
  Chunks[11] := #13#10;
  F := TSmtpWireFixture.Create(Chunks,[],80,False,True);
  F.Start;
  try
    Started := SysUtils.GetTickCount64;
    Code := RunWireProbe(F.Port,220,Output);
    Elapsed := SysUtils.GetTickCount64-Started;
    F.WaitFor;
    Check(Code<>0);
    CheckEqual(Output,'IO 1'#10);
    Check(Elapsed<900);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'');
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireFixtureTests.Timeout;
var F: TSmtpWireFixture; Code: Integer; Output: RawByteString;
begin
  F := TSmtpWireFixture.Create(['220 incom'],[],400,False,False);
  F.Start;
  try
    Code := RunWireProbe(F.Port,100,Output);
    F.WaitFor;
    Check(Code<>0);
    CheckEqual(Output,'IO 1'#10);
    CheckEqual(F.ErrorText,'');
    CheckEqual(F.Received,'');
  finally
    F.WaitFor;
    F.Free;
  end;
end;

procedure TSmtpWireProcessTests.Exercise(const CaseName: RawUtf8;
  const Greeting, Reply: array of RawByteString;
  DelayMs, Budget: Integer; ReadCommand, AllowDisconnect: Boolean;
  out Observation: TSmtpWireProcessObservation);
var F: TSmtpWireFixture; Run: TSmtpChildRun; Before, After: Integer;
begin
  Observation := Default(TSmtpWireProcessObservation);
  Before := ProcessDescriptorCount;
  F := TSmtpWireFixture.Create(Greeting,Reply,DelayMs,ReadCommand,AllowDisconnect);
  Run := TSmtpChildRun.Create(CaseName,ChildTimeoutMs);
  try
    F.Start;
    Run.Execute(['--probe',RawUtf8(IntToStr(F.Port)),RawUtf8(IntToStr(Budget))]);
    F.WaitFor;
    Check(Run.Outcome=coCompleted,CaseName+': isolated child did not complete');
    Check(not Run.RunningAfterWait,CaseName+': child still running after wait');
    Check(Run.HeapReportExists,CaseName+': missing per-child heap report');
    Check(Pos(HeapZeroMarker,Run.HeapReport)>0,CaseName+': child heap not clean');
    Observation.ExitCode := Run.ExitCode;
    Observation.Output := Run.Output;
    Observation.ElapsedMs := Run.ElapsedMs;
    Observation.Received := F.Received;
    CheckEqual(F.ErrorText,'',CaseName+': fixture error');
    Check(F.Finished,CaseName+': fixture thread not finished');
  finally
    Run.Free;
    F.WaitFor;
    F.Free;
  end;
  After := ProcessDescriptorCount;
  CheckEqual(After,Before,CaseName+': descriptor balance');
end;

procedure TSmtpWireProcessTests.FragmentedGreetingAndMultiline;
var O: TSmtpWireProcessObservation;
begin
  Exercise('native-fragment',['220 fixt','ure'#13,#10],
    ['250-fixture'#13#10,'250 STARTTLS'#13#10],10,1500,True,False,O);
  CheckEqual(O.ExitCode,Int64(0),O.Output);
  CheckEqual(O.Output,RawByteString('REPLY 220'#10'REPLY 250'#10'PROBE_OK'#10));
  CheckEqual(O.Received,RawByteString('EHLO fixture.invalid'#13#10));
end;

procedure TSmtpWireProcessTests.BadLine;
var O: TSmtpWireProcessObservation;
begin
  Exercise('native-bad-line',['220 bad'#10],[],0,1500,False,False,O);
  CheckNotEqual(O.ExitCode,Int64(0),O.Output);
  CheckEqual(O.Output,RawByteString('PARSE_ERROR'#10));
  CheckEqual(O.Received,'');
end;

procedure TSmtpWireProcessTests.Oversize;
var O: TSmtpWireProcessObservation;
begin
  Exercise('native-oversize',
    ['220 '+RawByteString(StringOfChar('x',507))+#13#10],[],0,1500,False,False,O);
  CheckNotEqual(O.ExitCode,Int64(0),O.Output);
  CheckEqual(O.Output,RawByteString('PARSE_ERROR'#10));
  CheckEqual(O.Received,'');
end;

procedure TSmtpWireProcessTests.EofMidReply;
var O: TSmtpWireProcessObservation;
begin
  Exercise('native-eof',['220 incom'],[],0,1500,False,False,O);
  CheckNotEqual(O.ExitCode,Int64(0),O.Output);
  // L'uguaglianza esatta include il NotIn('REPLY 220') di wire_test.py.
  CheckEqual(O.Output,RawByteString('IO 2'#10));
  CheckEqual(O.Received,'');
end;

procedure TSmtpWireProcessTests.SlowDripGlobalBudget;
var O: TSmtpWireProcessObservation; Chunks: array of RawByteString; I: Integer;
begin
  SetLength(Chunks,12);
  Chunks[0] := '220 ';
  for I := 1 to 10 do Chunks[I] := 'x';
  Chunks[11] := #13#10;
  Exercise('native-slow-drip',Chunks,[],80,220,False,True,O);
  CheckNotEqual(O.ExitCode,Int64(0),O.Output);
  CheckEqual(O.Output,RawByteString('IO 1'#10));
  Check(O.ElapsedMs<900,'elapsed '+IntToStr(O.ElapsedMs)+' ms');
  CheckEqual(O.Received,'');
end;

procedure TSmtpWireProcessTests.Timeout;
var O: TSmtpWireProcessObservation;
begin
  Exercise('native-timeout',['220 incom'],[],400,100,False,False,O);
  CheckNotEqual(O.ExitCode,Int64(0),O.Output);
  CheckEqual(O.Output,RawByteString('IO 1'#10));
  CheckEqual(O.Received,'');
end;

end.
