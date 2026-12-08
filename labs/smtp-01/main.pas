{ Runner nativo e probe TCP limitato a loopback, senza AUTH o DATA reali. }
program LabSmtp01;
{$mode delphi}{$H+}

uses
  cthreads, SysUtils,
  // Prima le unit pure: intercettare errori prima di compilare il framework.
  mormot.ext.smtp.reply, mormot.ext.smtp.session, mormot.ext.smtp.channel,
  mormot.core.test, mormot.ext.smtp.channel.mormot, mormot.ext.smtp.mime, mormot.ext.smtp.client,
  smtp.lab.load, mormot.ext.smtp.endpoint, smtp.lab.relay;

type
  TSmtpTests = class(TSynTestCase)
  private
    procedure Step(S: TSmtpSession; Phase: TSmtpPhase; Code: Integer);
    procedure ReachBody(S: TSmtpSession);
  published
    procedure Fragmentation;
    procedure InvalidReplies;
    procedure Limits;
    procedure StartTlsStates;
    procedure AcceptanceBoundary;
    procedure Failures;
    procedure MimeValidation;
    procedure EndpointValidation;
  end;
  TSmtpSuite = class(TSynTestsLogged)
  published
    procedure Smtp;
  end;

procedure TSmtpTests.Fragmentation;
const Wire: RawByteString = '250-fixture'#13#10'250-AUTH PLAIN'#13#10'250 STARTTLS'#13#10;
var P: TSmtpReplyParser; R: TSmtpReply; I,N: Integer;
begin
  P := TSmtpReplyParser.Create;
  try
    for I := 1 to Length(Wire) do
    begin
      if I<Length(Wire) then
        Check(P.Feed(Copy(Wire,I,1),N)=psIncomplete)
      else Check(P.Feed(Copy(Wire,I,1),N)=psComplete);
      CheckEqual(N,1);
    end;
    if Check(P.TryGetReply(R)) then
    begin
      CheckEqual(R.Code,250);
      CheckEqual(Length(R.Lines),3);
      R.Lines[0] := 'modified';
      Check(P.TryGetReply(R));
      Check(R.Lines[0]='250-fixture');
    end;
    P.Reset;
    Check(P.Feed('220'#13#10'250 extra'#13#10,N)=psComplete);
    CheckEqual(N,5);
    Check(P.TryGetReply(R));
    CheckEqual(R.Code,220);
  finally P.Free; end;
end;

procedure TSmtpTests.InvalidReplies;
const Bad: array[0..7] of RawByteString = (
  '250 bad'#10,'250-x'#13#10'251 y'#13#10,'250x'#13#10,
  '199 bad'#13#10,'2x0 bad'#13#10,'25'#13#10,'250 '#0#13#10,'250 '#13'x');
var P: TSmtpReplyParser; R: TSmtpReply; I,N: Integer;
begin
  P := TSmtpReplyParser.Create;
  try
    for I := Low(Bad) to High(Bad) do
    begin
      P.Reset;
      Check(P.Feed(Bad[I],N)=psMalformed);
      Check(not P.TryGetReply(R));
      Check(P.Feed('250 ok'#13#10,N)=psMalformed);
      CheckEqual(N,0);
    end;
  finally P.Free; end;
end;

procedure TSmtpTests.Limits;
var P: TSmtpReplyParser; N,I: Integer; R: TSmtpReply;
begin
  P := TSmtpReplyParser.Create;
  try
    Check(P.Feed('250 '+RawByteString(StringOfChar('x',506))+#13#10,N)=psComplete);
    P.Reset;
    Check(P.Feed('250 '+RawByteString(StringOfChar('x',507))+#13#10,N)=psOverflow);
    P.Reset;
    Check(P.Feed(RawByteString(StringOfChar('x',1025)),N)=psOverflow);
    CheckEqual(N,0);
    P.Reset;
    for I := 1 to 63 do Check(P.Feed('250-x'#13#10,N)=psIncomplete);
    Check(P.Feed('250 ok'#13#10,N)=psComplete);
    if Check(P.TryGetReply(R)) then CheckEqual(Length(R.Lines),64);
    P.Reset;
    for I := 1 to 63 do Check(P.Feed('250-x'#13#10,N)=psIncomplete);
    Check(P.Feed('250-x'#13#10,N)=psOverflow);
  finally P.Free; end;
end;

procedure TSmtpTests.Step(S: TSmtpSession; Phase: TSmtpPhase; Code: Integer);
begin
  Check(S.BeginCommand(Phase));
  Check(not S.BeginCommand(Phase));
  Check(S.ReceiveReply(Code));
end;

procedure TSmtpTests.ReachBody(S: TSmtpSession);
begin
  Check(S.Connected);
  Check(not S.ReceiveReply(220)); // implicit TLS prima del greeting
  Check(S.ConfirmTls);
  Check(S.ReceiveReply(220));
  Step(S,spEhlo,250);
  Step(S,spMail,250);
  Step(S,spRcpt,251);
  Step(S,spData,354);
  Check(S.Phase=spBody);
end;

procedure TSmtpTests.StartTlsStates;
var S: TSmtpSession;
begin
  S := TSmtpSession.Create(tlsStartRequired,True);
  try
    Check(S.Connected);
    Check(not S.ConfirmTls);
    Check(S.ReceiveReply(220));
    Step(S,spEhlo,250);
    Check(not S.BeginCommand(spAuth));
    Step(S,spStartTls,220);
    Check(not S.BeginCommand(spAuth));
    Check(S.ConfirmTls);
    Step(S,spEhloSecure,250);
    Step(S,spAuth,334);
    Step(S,spAuth,334);
    Step(S,spAuth,235);
    Check(S.Phase=spMail);
    Check(S.TlsVerified);
  finally S.Free; end;
end;

procedure TSmtpTests.AcceptanceBoundary;
var S: TSmtpSession; I: Integer;
begin
  for I := 0 to 4 do
  begin
    S := TSmtpSession.Create(tlsImplicit,False);
    try
      ReachBody(S);
      Check(not S.ReceiveReply(250)); // unsolicited positive reply
      Check(S.Outcome=soUnknown);
      if I=0 then
      begin
        S.TransportFailure(True);
        Check(S.Outcome=soRetryableNotAccepted);
      end
      else
      begin
        Check(S.BeginTerminator);
        Check(S.TerminatorMayHaveBeenSent);
        Check(not S.BeginTerminator);
        case I of
          1: begin S.TransportFailure(True); Check(S.Outcome=soUncertain); end;
          2: begin Check(S.ReceiveReply(250)); Check(S.Outcome=soAccepted);
                   Check(S.BeginCommand(spQuit)); S.TransportFailure(True);
                   Check(S.Outcome=soAccepted); end;
          3: begin Check(S.ReceiveReply(451)); Check(S.Outcome=soRetryableNotAccepted); end;
          4: begin Check(not S.ReceiveReply(251)); Check(S.Outcome=soUncertain); end;
        end;
      end;
      S.Close;
      Check(S.Phase=spClosed);
    finally S.Free; end;
  end;
end;

procedure TSmtpTests.Failures;
var S: TSmtpSession;
begin
  S := TSmtpSession.Create(tlsImplicit,False);
  try
    ReachBody(S);
    Check(S.BeginTerminator);
    Check(S.ReceiveReply(550));
    Check(S.Outcome=soRejected);
    S.TransportFailure(True);
    Check(S.Outcome=soRejected);
  finally S.Free; end;
  S := TSmtpSession.Create(tlsStartRequired,False);
  try
    Check(S.Connected);
    Check(S.ReceiveReply(421));
    Check(S.Outcome=soRetryableNotAccepted);
    Check(not S.Connected);
  finally S.Free; end;
end;

procedure TSmtpTests.MimeValidation;
var M: TSmtpMessage; S: RawByteString; Rejected: Boolean;
begin
  M := Default(TSmtpMessage);
  M.Sender := 'sender@fixture.invalid';
  M.Recipient := 'receiver@fixture.invalid';
  M.MessageId := 'stable@fixture.invalid';
  M.DateUtc := EncodeDate(2026,12,6);
  M.Subject := 'subject';
  M.Text := '.'#13#10;
  M.SenderName := 'SMTP Test';
  S := TMimeComposer.Compose(M);
  Check(Pos('Message-ID: <stable@fixture.invalid>',S)>0);
  Check(Pos(#13#10'.'#13#10,S)=0);
  Check(Copy(S,Length(S)-1,2)=#13#10);
  Check(S=TMimeComposer.Compose(M));
  Check(Pos('From:'#13#10' =?UTF-8?B?U01UUCBUZXN0?='#13#10' <sender@fixture.invalid>',S)>0);
  M.SenderName := 'bad'#13#10'Bcc: other';
  Rejected := False;
  try S := TMimeComposer.Compose(M);
  except on E: ESmtpMessage do Rejected := True; end;
  Check(Rejected);
  M.SenderName := '';
  Check(not ValidMailbox('bad'#13#10'@fixture.invalid'));
  Check(not ValidMailbox('a..b@fixture.invalid'));
  Check(not ValidMailbox('a@-fixture.invalid'));
  Check(not ValidMailbox('a@fixture-.invalid'));
  Check(ValidMailbox('a+b@fixture.invalid'));
  M.Subject := 'bad'#13#10'Bcc: other';
  Rejected := False;
  try
    S := TMimeComposer.Compose(M);
  except
    on E: ESmtpMessage do Rejected := True;
  end;
  Check(Rejected);
  M.Subject := 'subject';
  SetLength(M.Attachments,1);
  M.Attachments[0].FileName := '../bad';
  Rejected := False;
  try
    S := TMimeComposer.Compose(M);
  except
    on E: ESmtpMessage do Rejected := True;
  end;
  Check(Rejected);
end;

procedure TSmtpTests.EndpointValidation;
begin
  Check(ValidSmtpHost('smtp.example.invalid'));
  Check(not ValidSmtpHost('127.0.0.1'));
  Check(not ValidSmtpHost('a,b.example'));
  Check(not ValidSmtpHost('smtp.example.invalid'#0'other'));
  Check(not ValidSmtpHost('-smtp.example.invalid'));
  Check(ValidSmtpIPv4('192.168.10.20',False));
  Check(not ValidSmtpIPv4('127.0.0.1',False));
  Check(not ValidSmtpIPv4('169.254.169.254',False));
  Check(not ValidSmtpIPv4('0.0.0.0',False));
  Check(not ValidSmtpIPv4('224.0.0.1',False));
  Check(not ValidSmtpIPv4('192.168.010.20',False));
  Check(not ValidSmtpIPv4('192.168.10.20,127.0.0.1',False));
  Check(ValidSmtpIPv4('127.0.0.1',True));
  Check(not ValidSmtpIPv4('192.168.10.20',True));
end;

procedure TSmtpSuite.Smtp;
begin
  AddCase(TSmtpTests);
end;

/// Oracle Python controlla il wire; non si stampa alcun testo remoto.
function Probe(Port, Budget: Integer): Integer;
var Channel: ISmtpChannel; P: TSmtpReplyParser; R: TSmtpReply;
    Data: RawByteString; N, Phase: Integer; Deadline: QWord;
    Io: TSmtpIoStatus; Status: TSmtpParseStatus;
begin
  Result := 1;
  if (Port<1) or (Port>65535) or (Budget<1) or (Budget>10000) then Exit;
  Channel := TMormotSmtpChannel.Create;
  P := TSmtpReplyParser.Create;
  try
    Deadline := SysUtils.GetTickCount64+QWord(Budget);
    Io := Channel.Connect('localhost',Word(Port),Deadline);
    if Io<>ioOk then begin WriteLn('IO ',Ord(Io)); Exit; end;
    for Phase := 0 to 1 do
    begin
      P.Reset;
      repeat
        Io := Channel.ReadChunk(Deadline,Data);
        if Io<>ioOk then begin WriteLn('IO ',Ord(Io)); Exit; end;
        Status := P.Feed(Data,N);
        if (N<>Length(Data)) or (Status in [psMalformed,psOverflow]) then
        begin WriteLn('PARSE_ERROR'); Exit; end;
      until Status=psComplete;
      if not P.TryGetReply(R) then Exit;
      WriteLn('REPLY ',R.Code);
      if Phase=0 then
      begin
        if R.Code<>220 then Exit;
        if Channel.WriteChunk('EHLO fixture.invalid'#13#10,Deadline)<>ioOk then Exit;
      end
      else if R.Code<>250 then Exit;
    end;
    WriteLn('PROBE_OK');
    Result := 0;
  finally
    P.Free;
    Channel.Close;
    Channel := nil;
  end;
end;

function DeliveryProbe: Integer;
var C: TSmtpClient; Channel: ISmtpChannel; M: TSmtpMessage; O: TSmtpOptions;
    A: TSmtpAttempt; P: TSmtpProbeResult; I: Integer;
begin
  Result := 2;
  O := Default(TSmtpOptions);
  M := Default(TSmtpMessage);
  I := StrToIntDef(ParamStr(2),0);
  if (I<1) or (I>65535) then Exit;
  O.Port := Word(I);
  if ParamStr(3)='implicit' then O.TlsMode := tlsImplicit
  else if ParamStr(3)='starttls' then O.TlsMode := tlsStartRequired
  else Exit;
  O.CaFile := RawByteString(ParamStr(4));
  O.Host := RawByteString(ParamStr(5));
  if ParamStr(6)='plain' then O.Auth := authPlain
  else if ParamStr(6)='login' then O.Auth := authLogin
  else if ParamStr(6)='auto' then O.Auth := authAuto
  else if (ParamStr(6)='none') or (ParamStr(6)='probe') then O.Auth := authNone
  else Exit;
  O.UserName := 'fixture-user';
  O.Password := 'fixture-password';
  if ParamStr(7)='long-auth' then O.Password := RawByteString(StringOfChar('p',1024));
  O.BudgetMs := 3000;
  M.Sender := 'sender@fixture.invalid';
  M.SenderName := 'SMTP Test Caf'#$C3#$A9;
  M.Recipient := 'receiver@fixture.invalid';
  M.MessageId := 'stable-123@fixture.invalid';
  M.DateUtc := EncodeDate(2026,12,6)+EncodeTime(12,0,0,0);
  M.Subject := 'Caff'#$C3#$A8;
  M.Text := 'plain'#13#10'.dot'#13#10'.'#13#10;
  M.Html := '<p>caf'#$C3#$A9'</p>';
  SetLength(M.Attachments,1);
  M.Attachments[0].FileName := 'fixture.bin';
  M.Attachments[0].Content := #0#1#2#255;
  if ParamStr(7)='invalid' then M.Subject := 'bad'#13#10'Bcc: injected';
  Channel := TMormotSmtpChannel.Create;
  C := TSmtpClient.Create(Channel);
  try
    if ParamStr(6)='probe' then
    begin
      O.UserName := ''; O.Password := ''; O.EhloName := 'fixture.invalid';
      P := C.Probe(O);
      WriteLn('VERIFIED ',Ord(P.Verified),' PLAIN ',Ord(P.PlainAvailable),
        ' LOGIN ',Ord(P.LoginAvailable),' PHASE ',Ord(P.Phase),
        ' CODE ',P.ReplyCode,' IO ',Ord(P.Io));
    end
    else if ParamStr(7)='auth-only' then
    begin
      O.EhloName := 'fixture.invalid';
      P := C.CheckAuthentication(O);
      WriteLn('VERIFIED ',Ord(P.Verified),' AUTHENTICATED ',Ord(P.Authenticated),
        ' PHASE ',Ord(P.Phase),' CODE ',P.ReplyCode,' IO ',Ord(P.Io));
    end
    else
    begin
      A := C.Send(O,M);
      WriteLn('OUTCOME ',Ord(A.Outcome),' PHASE ',Ord(A.Phase),' CODE ',A.ReplyCode,' IO ',Ord(A.Io));
    end;
    Result := 0;
  finally C.Free; Channel := nil; end;
end;

begin
  if ((ParamCount=6) or (ParamCount=7)) and (ParamStr(1)='--load') then
    ExitCode := RunLoad(StrToIntDef(ParamStr(2),0),StrToIntDef(ParamStr(3),0),
      StrToIntDef(ParamStr(4),0),ParamStr(5),ParamStr(6),ParamStr(7)<>'0')
  else if (ParamCount>=1) and (ParamStr(1)='--relay-live') then
    ExitCode := RunRelayLive
  else if (ParamCount=7) and (ParamStr(1)='--delivery') then
    ExitCode := DeliveryProbe
  else if (ParamCount=3) and (ParamStr(1)='--probe') then
    ExitCode := Probe(StrToIntDef(ParamStr(2),0),StrToIntDef(ParamStr(3),0))
  else TSmtpSuite.RunAsConsole('LAB-SMTP-01GHI native tests');
end.
