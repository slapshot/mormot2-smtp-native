{ Driver sincrono one-shot: orchestrazione di parser, sessione, canale e MIME.
  Nessun retry, nessuna persistenza, nessun accesso a tenant o secret manager. }
unit mormot.ext.smtp.client;

{$mode delphi}{$H+}

interface

uses mormot.ext.smtp.channel, mormot.ext.smtp.reply, mormot.ext.smtp.session, mormot.ext.smtp.mime;

type
  TSmtpAuth = (authNone, authPlain, authLogin, authAuto);
  TSmtpAttempt = record
    Outcome: TSmtpOutcome;
    Phase: TSmtpPhase; // ultima fase tentata, non fase di cleanup
    ReplyCode: Integer; // risposta completa della fase corrente, oppure zero
    Io: TSmtpIoStatus;
  end;
  TSmtpProbeResult = record
    Verified: Boolean; // TLS and secure EHLO, never message acceptance
    PlainAvailable, LoginAvailable, Authenticated: Boolean;
    Phase: TSmtpPhase;
    ReplyCode: Integer;
    Io: TSmtpIoStatus;
  end;
  TSmtpOptions = record
    Port: Word;
    TlsMode: TSmtpTlsMode;
    Host, CaFile, EhloName: RawByteString;
    Auth: TSmtpAuth;
    UserName, Password: RawByteString;
    BudgetMs: Integer;
    Deadline: QWord; // opzionale, già in uso per autorizzazione DNS
  end;
  TSmtpClient = class
  private
    FChannel: ISmtpChannel;
    FParser: TSmtpReplyParser;
    FSession: TSmtpSession;
    FDeadline: QWord;
    FAttempt: TSmtpAttempt;
    FReply: TSmtpReply;
    FUsed: Boolean;
    function ReadReply: Boolean;
    function Command(const Line: RawByteString; Phase: TSmtpPhase): Boolean;
    function WriteBody(const Body: RawByteString): Boolean;
    function Upgrade(const O: TSmtpOptions): Boolean;
    function FailIo(Io: TSmtpIoStatus): Boolean;
    function HasCapability(const Name, Argument: RawByteString): Boolean;
    function Prepare(const O: TSmtpOptions): Boolean;
    function Authenticate(const O: TSmtpOptions): Boolean;
    procedure Run(const O: TSmtpOptions; const M: TSmtpMessage; const Body: RawByteString);
  public
    constructor Create(const Channel: ISmtpChannel);
    destructor Destroy; override;
    function Probe(const O: TSmtpOptions): TSmtpProbeResult;
    /// Verified TLS and AUTH only; never MAIL FROM, RCPT TO or DATA.
    function CheckAuthentication(const O: TSmtpOptions): TSmtpProbeResult;
    function Send(const O: TSmtpOptions; const M: TSmtpMessage): TSmtpAttempt;
  end;

implementation

uses SysUtils, mormot.core.base, mormot.core.buffers, mormot.ext.smtp.endpoint;

const CRLF = #13#10;

constructor TSmtpClient.Create(const Channel: ISmtpChannel);
begin
  inherited Create;
  if Channel=nil then raise Exception.Create('Missing SMTP channel');
  FChannel := Channel;
  FParser := TSmtpReplyParser.Create;
end;

destructor TSmtpClient.Destroy;
begin
  FSession.Free;
  FParser.Free;
  // Channel contract Close is idempotent and should not throw.
  if FChannel<>nil then
    try FChannel.Close; except on E: Exception do begin end; end;
  FChannel := nil;
  inherited Destroy;
end;

function TSmtpClient.FailIo(Io: TSmtpIoStatus): Boolean;
begin
  FAttempt.Io := Io;
  FSession.TransportFailure(Io in [ioTimeout,ioClosed,ioError]);
  Result := False;
end;

function TSmtpClient.ReadReply: Boolean;
var Data: RawByteString; Used: Integer; Io: TSmtpIoStatus; Status: TSmtpParseStatus;
begin
  Result := False;
  FParser.Reset;
  repeat
    if SmtpRemaining(FDeadline)=0 then Exit(FailIo(ioTimeout));
    Io := FChannel.ReadChunk(FDeadline,Data);
    if Io<>ioOk then Exit(FailIo(Io));
    if SmtpRemaining(FDeadline)=0 then Exit(FailIo(ioTimeout));
    if Data='' then Exit(FailIo(ioClosed));
    Status := FParser.Feed(Data,Used);
    if (Used<>Length(Data)) or (Status in [psMalformed,psOverflow]) then
    begin
      FSession.TransportFailure(False);
      Exit;
    end;
  until Status=psComplete;
  if not FParser.TryGetReply(FReply) then Exit;
  FAttempt.ReplyCode := FReply.Code;
  Result := FSession.ReceiveReply(FReply.Code) and (FSession.Phase<>spClosed);
end;

function TSmtpClient.Command(const Line: RawByteString; Phase: TSmtpPhase): Boolean;
var Io: TSmtpIoStatus; Limit,I,N: Integer; Wire: RawByteString;
begin
  FAttempt.Phase := Phase;
  FAttempt.ReplyCode := 0;
  Result := False;
  Limit := 510;
  if (Phase=spAuth) and (Copy(Line,1,5)<>'AUTH ') then
    Limit := 2048; // bounded SASL response, not an AUTH command
  if (Length(Line)>Limit) or (Pos(#13,Line)>0) or (Pos(#10,Line)>0) or
     not FSession.BeginCommand(Phase) then
  begin FSession.TransportFailure(False); Exit; end;
  Wire := Line+CRLF;
  I := 1;
  while I<=Length(Wire) do
  begin
    N := Length(Wire)-I+1;
    if N>SMTP_REPLY_CHUNK_MAX then N := SMTP_REPLY_CHUNK_MAX;
    Io := FChannel.WriteChunk(Copy(Wire,I,N),FDeadline);
    if Io<>ioOk then Exit(FailIo(Io));
    Inc(I,N);
  end;
  Result := ReadReply;
end;

function TSmtpClient.HasCapability(const Name, Argument: RawByteString): Boolean;
var I,P: Integer; Line, Key, Token: RawByteString;
begin
  Result := False;
  // La prima riga EHLO identifica il server, non è una capability.
  for I := 1 to High(FReply.Lines) do
  begin
    Line := RawByteString(UpperCase(string(Copy(FReply.Lines[I],5,MaxInt))));
    P := Pos(' ',Line);
    if P=0 then Key := Line else Key := Copy(Line,1,P-1);
    if Key<>Name then Continue;
    if Argument='' then Exit(True);
    if P=0 then Continue;
    Delete(Line,1,P);
    while Line<>'' do
    begin
      P := Pos(' ',Line);
      if P=0 then begin Token := Line; Line := ''; end
      else begin Token := Copy(Line,1,P-1); Delete(Line,1,P); end;
      if Token=Argument then Exit(True);
    end;
  end;
end;

function TSmtpClient.Upgrade(const O: TSmtpOptions): Boolean;
var Io: TSmtpIoStatus;
begin
  FAttempt.Phase := FSession.Phase;
  FAttempt.ReplyCode := 0;
  FReply := Default(TSmtpReply); // capability pre-TLS non riutilizzabili
  Io := FChannel.UpgradeTls(O.Host,O.CaFile,FDeadline);
  if Io<>ioOk then
  begin
    FAttempt.Io := Io;
    FSession.TransportFailure(False);
    Exit(False); // niente fallback né AUTH
  end;
  Result := FSession.ConfirmTls;
end;

function TSmtpClient.WriteBody(const Body: RawByteString): Boolean;
var I,N: Integer; Io: TSmtpIoStatus;
begin
  FAttempt.Phase := spBody;
  FAttempt.ReplyCode := 0;
  // MIME generato internamente: tutte le righe sono CRLF e nessuna inizia
  // con un punto (Base64, header controllati e delimiter). Non si accetta raw DATA.
  I := 1;
  while I<=Length(Body) do
  begin
    N := Length(Body)-I+1;
    if N>SMTP_REPLY_CHUNK_MAX then N := SMTP_REPLY_CHUNK_MAX;
    Io := FChannel.WriteChunk(Copy(Body,I,N),FDeadline);
    if Io<>ioOk then Exit(FailIo(Io));
    Inc(I,N);
  end;
  FAttempt.Phase := spFinalReply;
  if not FSession.BeginTerminator then Exit(False);
  // Il marker è già armato PRIMA che si tenti di scrivere il terminatore.
  Io := FChannel.WriteChunk('.'+CRLF,FDeadline);
  if Io<>ioOk then Exit(FailIo(Io));
  Result := ReadReply;
end;

function TSmtpClient.Prepare(const O: TSmtpOptions): Boolean;
var Io: TSmtpIoStatus; Ehlo: RawByteString;
begin
  Result := False;
  Ehlo := O.EhloName;
  if Ehlo='' then Ehlo := 'fixture.invalid';
  FAttempt.Phase := spNew;
  Io := FChannel.Connect(O.Host,O.Port,FDeadline);
  if Io<>ioOk then begin FailIo(Io); Exit; end;
  if not FSession.Connected then Exit;
  if O.TlsMode=tlsImplicit then
    if not Upgrade(O) then Exit;
  FAttempt.Phase := spGreeting;
  if not ReadReply then Exit;
  if not Command('EHLO '+Ehlo,spEhlo) then Exit;
  if O.TlsMode=tlsStartRequired then
  begin
    if not HasCapability('STARTTLS','') then
    begin FSession.TransportFailure(False); Exit; end;
    if not Command('STARTTLS',spStartTls) then Exit;
    if not Upgrade(O) then Exit;
    if not Command('EHLO '+Ehlo,spEhloSecure) then Exit;
  end;
  Result := FSession.TlsVerified;
end;

function TSmtpClient.Authenticate(const O: TSmtpOptions): Boolean;
var Response: RawByteString; Auth: TSmtpAuth;
begin
  Result := False;
  Auth := O.Auth;
  if Auth=authAuto then
  begin
    if HasCapability('AUTH','PLAIN') then Auth := authPlain
    else if HasCapability('AUTH','LOGIN') then Auth := authLogin
    else begin FSession.TransportFailure(False); Exit; end;
  end;
  if Auth=authPlain then
  begin
    if not HasCapability('AUTH','PLAIN') then
    begin FSession.TransportFailure(False); Exit; end;
    Response := RawByteString(BinToBase64(#0+O.UserName+#0+O.Password));
    // RFC 4954: initial response must fit the normal SMTP command limit.
    // Longer SASL responses are sent only after the server's 334 challenge.
    if Length(Response)+11<=510 then
    begin
      if not Command('AUTH PLAIN '+Response,spAuth) then Exit;
    end
    else
    begin
      if not Command('AUTH PLAIN',spAuth) then Exit;
      if FReply.Code<>334 then begin FSession.TransportFailure(False); Exit; end;
      if not Command(Response,spAuth) then Exit;
    end;
    if FSession.Phase<>spMail then
    begin FSession.TransportFailure(False); Exit; end;
  end
  else if Auth=authLogin then
  begin
    if not HasCapability('AUTH','LOGIN') then
    begin FSession.TransportFailure(False); Exit; end;
    if not Command('AUTH LOGIN',spAuth) then Exit;
    if FReply.Code<>334 then begin FSession.TransportFailure(False); Exit; end;
    if not Command(RawByteString(BinToBase64(O.UserName)),spAuth) then Exit;
    if FReply.Code<>334 then begin FSession.TransportFailure(False); Exit; end;
    if not Command(RawByteString(BinToBase64(O.Password)),spAuth) then Exit;
    if FSession.Phase<>spMail then begin FSession.TransportFailure(False); Exit; end;
  end;
  Result := FSession.Phase=spMail;
end;

procedure TSmtpClient.Run(const O: TSmtpOptions; const M: TSmtpMessage;
  const Body: RawByteString);
begin
  if not Prepare(O) then Exit;
  if not Authenticate(O) then Exit;
  if not Command('MAIL FROM:<'+M.Sender+'>',spMail) then Exit;
  if not Command('RCPT TO:<'+M.Recipient+'>',spRcpt) then Exit;
  if not Command('DATA',spData) then Exit;
  if not WriteBody(Body) then Exit;
  // Risultato definitivo: non consentire a QUIT di sovrascrivere codice/fase.
  // Chiudiamo la connessione one-shot dopo il tentativo di QUIT.
  if FSession.Outcome=soAccepted then
  begin
    FSession.BeginCommand(spQuit);
    FChannel.WriteChunk('QUIT'+CRLF,FDeadline);
  end;
end;

function TSmtpClient.Probe(const O: TSmtpOptions): TSmtpProbeResult;
begin
  Result := Default(TSmtpProbeResult);
  if FUsed then Exit;
  FUsed := True;
  if (O.Port=0) or (O.BudgetMs<1) or (O.BudgetMs>600000) or
     not ValidSmtpHost(O.Host) or not ValidSmtpHost(O.EhloName) or
     (O.Auth<>authNone) or (O.UserName<>'') or (O.Password<>'') then
  begin Result.Io := ioInvalid; Exit; end;
  FSession := TSmtpSession.Create(O.TlsMode,False);
  FDeadline := SysUtils.GetTickCount64+QWord(O.BudgetMs);
  if (O.Deadline<>0) and (O.Deadline<FDeadline) then FDeadline := O.Deadline;
  try
    try
      Result.Verified := Prepare(O);
      if Result.Verified then
      begin
        Result.PlainAvailable := HasCapability('AUTH','PLAIN');
        Result.LoginAvailable := HasCapability('AUTH','LOGIN');
        // No AUTH, MAIL, RCPT or DATA in this probe.
        FChannel.WriteChunk('QUIT'+CRLF,FDeadline);
      end;
    except
      on E: Exception do FAttempt.Io := ioError;
    end;
  finally
    FSession.Close;
    try FChannel.Close; except on E: Exception do FAttempt.Io := ioError; end;
  end;
  Result.Phase := FAttempt.Phase;
  Result.ReplyCode := FAttempt.ReplyCode;
  Result.Io := FAttempt.Io;
end;

function TSmtpClient.CheckAuthentication(const O: TSmtpOptions): TSmtpProbeResult;
begin
  Result := Default(TSmtpProbeResult);
  if FUsed then Exit;
  FUsed := True;
  if (O.Port=0) or (O.BudgetMs<1) or (O.BudgetMs>600000) or
     not ValidSmtpHost(O.Host) or not ValidSmtpHost(O.EhloName) or
     not (O.Auth in [authPlain,authLogin,authAuto]) or
     (O.UserName='') or (O.Password='') or
     (Length(O.UserName)>256) or (Length(O.Password)>1024) or
     (Pos(#0,O.UserName)>0) or (Pos(#0,O.Password)>0) then
  begin Result.Io := ioInvalid; Exit; end;
  FSession := TSmtpSession.Create(O.TlsMode,True);
  FDeadline := SysUtils.GetTickCount64+QWord(O.BudgetMs);
  if (O.Deadline<>0) and (O.Deadline<FDeadline) then FDeadline := O.Deadline;
  try
    try
      Result.Verified := Prepare(O);
      if Result.Verified then
      begin
        Result.PlainAvailable := HasCapability('AUTH','PLAIN');
        Result.LoginAvailable := HasCapability('AUTH','LOGIN');
        Result.Authenticated := Authenticate(O);
        // No envelope or message transaction. Preserve AUTH diagnostics.
        if Result.Authenticated then FChannel.WriteChunk('QUIT'+CRLF,FDeadline);
      end;
    except
      on E: Exception do FAttempt.Io := ioError;
    end;
  finally
    FSession.Close;
    try FChannel.Close; except on E: Exception do FAttempt.Io := ioError; end;
  end;
  Result.Phase := FAttempt.Phase;
  Result.ReplyCode := FAttempt.ReplyCode;
  Result.Io := FAttempt.Io;
end;

function TSmtpClient.Send(const O: TSmtpOptions; const M: TSmtpMessage): TSmtpAttempt;
var Body: RawByteString;
begin
  Result := Default(TSmtpAttempt);
  if FUsed then Exit;
  FUsed := True;
  if (O.Port=0) or (O.BudgetMs<1) or (O.BudgetMs>600000) or
     not ValidSmtpHost(O.Host) or
     ((O.EhloName<>'') and not ValidSmtpHost(O.EhloName)) or
     ((O.Auth<>authNone) and ((O.UserName='') or (O.Password='') or
      (Length(O.UserName)>256) or (Length(O.Password)>1024) or
      (Pos(#0,O.UserName)>0) or (Pos(#0,O.Password)>0))) then
  begin Result.Outcome := soRejected; Result.Io := ioInvalid; Exit; end;
  try
    Body := TMimeComposer.Compose(M);
  except
    on E: ESmtpMessage do
    begin Result.Outcome := soRejected; Result.Io := ioInvalid; Exit; end;
  end;
  FSession := TSmtpSession.Create(O.TlsMode,O.Auth<>authNone);
  FDeadline := SysUtils.GetTickCount64+QWord(O.BudgetMs);
  if (O.Deadline<>0) and (O.Deadline<FDeadline) then FDeadline := O.Deadline;
  try
    try
      Run(O,M,Body);
    except
      // Unknown backend exception: no retry assumption; retain acceptance
      // or uncertainty marker. Never propagate remote text/credential data.
      on E: Exception do
      begin
        FAttempt.Io := ioError;
        FSession.TransportFailure(False);
      end;
    end;
  finally
    FSession.Close;
    try
      FChannel.Close;
    except
      on E: Exception do FAttempt.Io := ioError;
    end; // preserve the recorded outcome even if cleanup failed
  end;
  FAttempt.Outcome := FSession.Outcome;
  Result := FAttempt;
end;

end.
