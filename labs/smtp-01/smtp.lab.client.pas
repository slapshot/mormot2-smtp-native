{ Double SMTP scripted e test nativi dei contratti client TLS-indipendenti (M4-1).
  Oracolo indipendente: literali di wire derivati da RFC 5321/4954/2045/2047/4648 e dagli input
  sintetici del fixture, mai dall'output di produzione (docs/m4-1-design.md §A). I transcript sono
  confrontati con Check (mai CheckEqual su stringhe con credenziali); il verifier MIME usa un
  decoder Base64 lab-local e boundary estratti genericamente dai header. }
unit smtp.lab.client;

{$mode delphi}{$H+}

interface

uses
  SysUtils, Classes,
  mormot.core.test, mormot.ext.smtp.channel, mormot.ext.smtp.session, mormot.ext.smtp.client;

type
  { Double SMTP scripted: in-process, sincronico, senza thread né wall-clock.
    Registra ogni WriteChunk (size + trascrizione); su deviazione fissa ErrorText e
    assorbe; script esaurito = peer chiuso (ioClosed silenzioso); fault per-step iniettabili.
    Oracolo indipendente: attesi fissati nei metodi di test, mai dall'output di produzione. }
  TScriptedSmtpChannel = class(TInterfacedObject, ISmtpChannel)
  private
    FReplies: array of RawByteString;
    FReplyPos: Integer;
    FSteps: array of RawByteString;   // '@BODY@' = marca inizio body fino al terminatore
    FStepPos: Integer;
    FPend: RawByteString;             // scrittura di comando parzialmente matchata (SASL chunked)
    FInBody: Boolean;
    FBodyRaw: RawByteString;          // byte del body (pre-unstuffing), escluso terminatore
    FTranscript: RawByteString;       // comandi matchati + terminatore + QUIT
    FSizes: array of Integer;
    FReads, FWrites, FConnects, FUpgrades, FCloses: Integer;
    FConnectStatus, FUpgradeStatus: TSmtpIoStatus;
    FWantConnect, FWantUpgrade: Boolean;
    FWantHost, FWantUpHost, FWantCa: RawByteString;
    FWantPort: Word;
    FReadFaultAt, FWriteFaultAt: Integer;
    FReadFault, FWriteFault: TSmtpIoStatus;
    FError: RawByteString;
    FDeviated: Boolean;
    procedure Fail(const Err: RawByteString);
  public
    constructor Create;
    function Connect(const Host: RawByteString; Port: Word; Deadline: QWord): TSmtpIoStatus;
    function ReadChunk(Deadline: QWord; out Data: RawByteString): TSmtpIoStatus;
    function WriteChunk(const Data: RawByteString; Deadline: QWord): TSmtpIoStatus;
    function UpgradeTls(const Host, CaFile: RawByteString; Deadline: QWord): TSmtpIoStatus;
    procedure Close;
    procedure ScriptConnect(const Host: RawByteString; Port: Word);
    procedure ScriptUpgrade(const Host, CaFile: RawByteString; Status: TSmtpIoStatus);
    procedure AddReply(const Reply: RawByteString);
    procedure AddStep(const ExpectWrite, Reply: RawByteString);
    procedure AddBody(const Reply: RawByteString); // Reply='' = nessuna risposta (peer chiude)
    procedure SetReadFault(At: Integer; Status: TSmtpIoStatus);
    procedure SetWriteFault(At: Integer; Status: TSmtpIoStatus);
    function Body: RawByteString; // unstuffing RFC 5321 4.5.2, indipendente dai chunk boundary
    function BodyRawLength: Integer;
    function GetChunkSize(Index: Integer): Integer; // 0-based sulle scritture tentate
    property ErrorText: RawByteString read FError;
    property ReadCount: Integer read FReads;
    property WriteCount: Integer read FWrites;
    property WriteStepCount: Integer read FWrites;
    property ConnectCount: Integer read FConnects;
    property UpgradeCount: Integer read FUpgrades;
    property CloseCount: Integer read FCloses;
    property CommandTranscript: RawByteString read FTranscript;
  end;

  { 16 contratti TLS-indipendenti di P-02 migrati a doppio in-process, design §B. }
  TSmtpClientContractTests = class(TSynTestCase)
  private
    procedure CheckAttempt(const A: TSmtpAttempt; ExpOutcome, ExpPhase, ExpCode, ExpIo: Integer);
    procedure CheckProbe(const P: TSmtpProbeResult; ExpV, ExpPl, ExpLo, ExpAu: Boolean;
      ExpPhase, ExpCode, ExpIo: Integer);
    procedure CheckWire(D: TScriptedSmtpChannel; const Expected: RawByteString);
    procedure CheckMime(D: TScriptedSmtpChannel);
    procedure CheckNoIo(D: TScriptedSmtpChannel);
  published
    procedure SendAcceptedMatrix;
    procedure SendOutcomeMatrix;
    procedure AuthRejectNoFallback;
    procedure AuthOnlyMatrix;
    procedure AuthOnlyMissingCapability;
    procedure ProbeMatrix;
    procedure MissingStartTlsNoCleartext;
    procedure MissingAuthCapability;
    procedure AuthPlainLongSasl;
    procedure InvalidMimePreConnect;
    procedure DnsPolicyMismatchPreConnect;
    procedure ClientOneShot;
    procedure OptionsValidationPreConnect;
    procedure UpgradeFailureNoFallback;
    procedure AuthChallengeLimit;
    procedure GreetingTransportFaults;
  end;

implementation

uses
  mormot.ext.smtp.mime, mormot.ext.smtp.endpoint,
  mormot.ext.smtp.channel.mormot, mormot.core.base, mormot.net.sock;

const
  CRLF = #13#10;
  // Comandi attesi (RFC 5321/4954 + litterali Base64 verificati in build/evidence/m4-1)
  C_EHLO = 'EHLO fixture.invalid'#13#10;
  C_STLS = 'STARTTLS'#13#10;
  C_MAIL = 'MAIL FROM:<sender@fixture.invalid>'#13#10;
  C_RCPT = 'RCPT TO:<receiver@fixture.invalid>'#13#10;
  C_DATA = 'DATA'#13#10;
  C_TERM = '.'#13#10;
  C_QUIT = 'QUIT'#13#10;
  C_AUTHPLAIN = 'AUTH PLAIN AGZpeHR1cmUtdXNlcgBmaXh0dXJlLXBhc3N3b3Jk'#13#10;
  C_AUTHLOGIN = 'AUTH LOGIN'#13#10;
  C_LOGINUSER = 'Zml4dHVyZS11c2Vy'#13#10;
  C_LOGINPASS = 'Zml4dHVyZS1wYXNzd29yZA=='#13#10;
  // Risposte del server (una risposta completa per lettura; multilinea RFC 4.2: '-' continua)
  R_GREET = '220 fixture'#13#10;
  R_220U = '220 Ready'#13#10;
  R_250 = '250 OK'#13#10;
  R_AUTHOK = '235 OK'#13#10;
  R_354 = '354 Go'#13#10;
  R_FINAL = '250 Accepted'#13#10;
  R_334 = '334 '#13#10;
  R_334U = '334 VXNlcm5hbWU6'#13#10;
  R_334P = '334 UGFzc3dvcmQ6'#13#10;
  R_535 = '535 Auth failed'#13#10;
  // EHLO: prima riga = greeting del server (non capability), ultima riga separatore ' '
  E_PLAIN = '250-fixture'#13#10'250-AUTH PLAIN'#13#10'250 OK'#13#10;
  E_PLAINLOGIN = '250-fixture'#13#10'250-AUTH PLAIN LOGIN'#13#10'250 OK'#13#10;
  E_LOGIN = '250-fixture'#13#10'250-AUTH LOGIN'#13#10'250 OK'#13#10;
  E_STARTTLS = '250-fixture'#13#10'250-STARTTLS'#13#10'250 OK'#13#10;
  E_XAUTH = '250-fixture'#13#10'250-XAUTH'#13#10'250 OK'#13#10;
  E_XSTARTTLS = '250-fixture'#13#10'250-XSTARTTLS'#13#10'250 OK'#13#10;
  E_NONE = '250-fixture'#13#10'250 OK'#13#10;

{ Lab-local Base64 decoder (RFC 4648), indipendente da mormot.core.buffers. }
function LabBase64Decode(const Input: RawByteString): RawByteString;
const
  B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var
  I, J, N, OutLen: Integer;
  Buf: array[0..3] of Integer;
begin
  Result := '';
  if Length(Input) = 0 then Exit;
  OutLen := (Length(Input) div 4) * 3;
  if (Length(Input) mod 4 = 0) and (Length(Input) > 0) then
  begin
    if Input[Length(Input)] = '=' then Dec(OutLen);
    if (Length(Input) > 1) and (Input[Length(Input) - 1] = '=') then Dec(OutLen);
  end;
  SetLength(Result, OutLen);
  I := 1;
  J := 1;
  while I <= Length(Input) - 3 do
  begin
    for N := 0 to 3 do
    begin
      Buf[N] := Pos(Input[I + N], B64) - 1;
      if Buf[N] < 0 then Buf[N] := 0; // padding
    end;
    N := (Buf[0] shl 18) or (Buf[1] shl 12) or (Buf[2] shl 6) or Buf[3];
    if J <= OutLen then Result[J] := AnsiChar((N shr 16) and $FF);
    if J + 1 <= OutLen then Result[J + 1] := AnsiChar((N shr 8) and $FF);
    if J + 2 <= OutLen then Result[J + 2] := AnsiChar(N and $FF);
    Inc(I, 4);
    Inc(J, 3);
  end;
end;

function PosFrom(const Sub, S: RawByteString; From: Integer): Integer;
var I: Integer;
begin
  Result := 0;
  if (From < 1) or (Sub = '') then Exit;
  for I := From to Length(S) - Length(Sub) + 1 do
    if (S[I] = Sub[1]) and (Copy(S, I, Length(Sub)) = Sub) then
      Exit(I);
end;

const BODYMARK = '@BODY@';

constructor TScriptedSmtpChannel.Create;
begin
  inherited Create;
  FReplyPos := 0;
  FStepPos := 0;
  FConnectStatus := ioOk;
  FUpgradeStatus := ioOk;
  FReadFault := ioOk;
  FWriteFault := ioOk;
  FReadFaultAt := -1;
  FWriteFaultAt := -1;
  FReads := 0;
  FWrites := 0;
  FConnects := 0;
  FUpgrades := 0;
  FCloses := 0;
  FInBody := False;
  FDeviated := False;
end;

procedure TScriptedSmtpChannel.Fail(const Err: RawByteString);
begin
  if FError = '' then FError := Err;
  FDeviated := True;
end;

procedure TScriptedSmtpChannel.ScriptConnect(const Host: RawByteString; Port: Word);
begin
  FWantConnect := True;
  FWantHost := Host;
  FWantPort := Port;
end;

procedure TScriptedSmtpChannel.ScriptUpgrade(const Host, CaFile: RawByteString;
  Status: TSmtpIoStatus);
begin
  FWantUpgrade := True;
  FWantUpHost := Host;
  FWantCa := CaFile;
  FUpgradeStatus := Status;
end;

procedure TScriptedSmtpChannel.AddReply(const Reply: RawByteString);
begin
  SetLength(FReplies, Length(FReplies) + 1);
  FReplies[High(FReplies)] := Reply;
end;

procedure TScriptedSmtpChannel.AddStep(const ExpectWrite, Reply: RawByteString);
begin
  SetLength(FSteps, Length(FSteps) + 1);
  FSteps[High(FSteps)] := ExpectWrite;
  if Reply <> '' then AddReply(Reply);
end;

procedure TScriptedSmtpChannel.AddBody(const Reply: RawByteString);
begin
  AddStep(BODYMARK, Reply);
end;

procedure TScriptedSmtpChannel.SetReadFault(At: Integer; Status: TSmtpIoStatus);
begin
  FReadFaultAt := At;
  FReadFault := Status;
end;

procedure TScriptedSmtpChannel.SetWriteFault(At: Integer; Status: TSmtpIoStatus);
begin
  FWriteFaultAt := At;
  FWriteFault := Status;
end;

function TScriptedSmtpChannel.Connect(const Host: RawByteString; Port: Word;
  Deadline: QWord): TSmtpIoStatus;
begin
  Inc(FConnects);
  if FWantConnect and ((Host <> FWantHost) or (Port <> FWantPort)) then
    Fail('connect target mismatch');
  Result := FConnectStatus;
end;

function TScriptedSmtpChannel.ReadChunk(Deadline: QWord;
  out Data: RawByteString): TSmtpIoStatus;
begin
  Inc(FReads);
  Data := '';
  if (FReadFaultAt >= 0) and (FReads = FReadFaultAt) then
    Exit(FReadFault);
  if FDeviated then
    Exit(ioClosed);
  if FReplyPos >= Length(FReplies) then
    Exit(ioClosed); // script esaurito = peer chiuso
  Result := ioOk;
  Data := FReplies[FReplyPos];
  Inc(FReplyPos);
end;

function IsTerminator(const Data: RawByteString): Boolean;
begin
  Result := (Length(Data) = 3) and (Data[1] = '.') and (Data[2] = #13) and (Data[3] = #10);
end;

function TScriptedSmtpChannel.WriteChunk(const Data: RawByteString;
  Deadline: QWord): TSmtpIoStatus;
var Exp: RawByteString;
begin
  Inc(FWrites);
  SetLength(FSizes, FWrites);
  FSizes[FWrites - 1] := Length(Data);
  Result := ioOk;
  if FDeviated then Exit; // dopo deviazione: assorbe
  if (FWriteFaultAt >= 0) and (FWrites = FWriteFaultAt) then
    Result := FWriteFault;
  if FInBody then
  begin
    if IsTerminator(Data) then
    begin
      FInBody := False;
      FTranscript := FTranscript + Data;
      Inc(FStepPos);
    end
    else
      FBodyRaw := FBodyRaw + Data;
    Exit;
  end;
  if FStepPos >= Length(FSteps) then
  begin
    Fail('write after scripted end');
    Exit; // assorbe, esito ioOk
  end;
  Exp := FSteps[FStepPos];
  if Exp = BODYMARK then
  begin
    FInBody := True;
    if IsTerminator(Data) then // body vuoto non ammesso dal composer: gestito comunque
    begin
      FInBody := False;
      FTranscript := FTranscript + Data;
      Inc(FStepPos);
    end
    else
      FBodyRaw := FBodyRaw + Data;
    Exit;
  end;
  FPend := FPend + Data;
  if FPend = Exp then
  begin
    FTranscript := FTranscript + FPend;
    FPend := '';
    Inc(FStepPos);
  end
  else if Copy(Exp, 1, Length(FPend)) <> FPend then
    Fail('step ' + IntToStr(FStepPos + 1) + ': unexpected write');
end;

function TScriptedSmtpChannel.UpgradeTls(const Host, CaFile: RawByteString;
  Deadline: QWord): TSmtpIoStatus;
begin
  Inc(FUpgrades);
  if FWantUpgrade and ((Host <> FWantUpHost) or (CaFile <> FWantCa)) then
    Fail('tls upgrade target mismatch');
  Result := FUpgradeStatus;
end;

procedure TScriptedSmtpChannel.Close;
begin
  Inc(FCloses);
end;

{ Unstuffing RFC 5321 §4.5.2: una riga '..' nasconde un '.' iniziale. }
function TScriptedSmtpChannel.Body: RawByteString;
var I, J, L: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(FBodyRaw) do
  begin
    J := I;
    while (J + 1 <= Length(FBodyRaw)) and
          ((FBodyRaw[J] <> #13) or (FBodyRaw[J + 1] <> #10)) do
      Inc(J);
    if J + 1 > Length(FBodyRaw) then // linea senza CRLF finale: residuo, nessuna riga completa
      Break;
    L := J - I;
    if (L >= 2) and (FBodyRaw[I] = '.') and (FBodyRaw[I + 1] = '.') then
      Result := Result + Copy(FBodyRaw, I + 1, L - 1) + CRLF
    else
      Result := Result + Copy(FBodyRaw, I, L) + CRLF;
    I := J + 2;
  end;
end;

function TScriptedSmtpChannel.BodyRawLength: Integer;
begin
  Result := Length(FBodyRaw);
end;

function TScriptedSmtpChannel.GetChunkSize(Index: Integer): Integer;
begin
  if (Index < 0) or (Index >= Length(FSizes)) then
    Result := -1
  else
    Result := FSizes[Index];
end;

{ Checklist MIME K=25: tipo fisso indicizzato 1..25 (un open array sarebbe base 0
  e sfaserebbe gli indici: fonte di bug subdoli, evitato per costruzione). }
type
  TMimeChecks = array[1..25] of Boolean;

{ K=25 MIME checklist, design §A/§B: boundary estratti genericamente dai header, letterali
  Base64 indipendenti (oracle-checks.log), guard di injection. }
procedure MimeChecklist(const Body: RawByteString; out Ok: TMimeChecks);
var B1, B2: RawByteString;
  function Has(const S: RawByteString): Boolean;
  begin
    Result := Pos(S, Body) > 0;
  end;
  function ParseBoundary(const Marker: RawByteString; out B: RawByteString): Boolean;
  var P, Q, E: Integer;
  begin
    B := ''; Result := False;
    P := Pos(Marker, Body);
    if P = 0 then Exit;
    Q := PosFrom('boundary="', Body, P);
    if Q = 0 then Exit;
    E := PosFrom('"', Body, Q + 10);
    if E = 0 then Exit;
    B := Copy(Body, Q + 10, E - Q - 10);
    Result := B <> '';
  end;
begin
  Ok[1] := Has('From:' + CRLF + ' =?UTF-8?B?U01UUCBUZXN0IENhZsOp?=');
  Ok[2] := Has('<sender@fixture.invalid>');
  Ok[3] := Has('To: <receiver@fixture.invalid>');
  Ok[4] := Has('Message-ID: <stable-123@fixture.invalid>');
  Ok[5] := Has('Date: Sun, 06 Dec 2026 12:00:00 +0000');
  Ok[6] := Has(' =?UTF-8?B?Q2FmZsOo?=');
  Ok[7] := Has('MIME-Version: 1.0');
  Ok[8] := Has('Content-Type: multipart/mixed;');
  Ok[9] := ParseBoundary('Content-Type: multipart/mixed;', B1);
  Ok[10] := (B1 <> '') and Has('--' + B1 + CRLF);
  Ok[11] := Has('Content-Type: multipart/alternative;');
  Ok[12] := ParseBoundary('Content-Type: multipart/alternative;', B2);
  Ok[13] := (B1 <> '') and (B2 <> '') and (B1 <> B2);
  Ok[14] := (B2 <> '') and Has('--' + B2 + CRLF);
  Ok[15] := Has('Content-Type: text/plain; charset=UTF-8');
  Ok[16] := Has('cGxhaW4NCi5kb3QNCi4NCg==');
  Ok[17] := Has('Content-Type: text/html; charset=UTF-8');
  Ok[18] := Has('PHA+Y2Fmw6k8L3A+');
  Ok[19] := Has('Content-Type: application/octet-stream');
  Ok[20] := Has('Content-Disposition: attachment;');
  Ok[21] := Has('filename="fixture.bin"');
  Ok[22] := Has('AAEC/w==');
  Ok[23] := (B1 <> '') and (B2 <> '') and
            Has('--' + B1 + '--' + CRLF) and Has('--' + B2 + '--' + CRLF);
  Ok[24] := (LabBase64Decode('cGxhaW4NCi5kb3QNCi4NCg==') = 'plain'#13#10'.dot'#13#10'.'#13#10) and
            (LabBase64Decode('PHA+Y2Fmw6k8L3A+') = '<p>caf'#$C3#$A9'</p>') and
            (LabBase64Decode('AAEC/w==') = #0#1#2#255) and
            (LabBase64Decode('U01UUCBUZXN0IENhZsOp') = 'SMTP Test Caf'#$C3#$A9);
  Ok[25] := (not Has('Bcc: injected')) and (not Has(CRLF + '.' + CRLF));
end;

{ Helper: messaggio sintetico identico allo stimulus DeliveryProbe (main.pas:305-315). }
function MakeSynthMessage: TSmtpMessage;
begin
  Result := Default(TSmtpMessage);
  Result.Sender := 'sender@fixture.invalid';
  Result.SenderName := 'SMTP Test Caf'#$C3#$A9;
  Result.Recipient := 'receiver@fixture.invalid';
  Result.MessageId := 'stable-123@fixture.invalid';
  Result.DateUtc := EncodeDate(2026, 12, 6) + EncodeTime(12, 0, 0, 0);
  Result.Subject := 'Caff'#$C3#$A8;
  Result.Text := 'plain'#13#10'.dot'#13#10'.'#13#10;
  Result.Html := '<p>caf'#$C3#$A9'</p>';
  SetLength(Result.Attachments, 1);
  Result.Attachments[0].FileName := 'fixture.bin';
  Result.Attachments[0].Content := #0#1#2#255;
end;

{ Helper: opzioni standard condivise (design §B), credenziali per variante. }
function MakeSynthOptions: TSmtpOptions;
begin
  Result := Default(TSmtpOptions);
  Result.Host := 'localhost';
  Result.Port := 587;
  Result.EhloName := 'fixture.invalid';
  Result.BudgetMs := 3000;
  Result.CaFile := 'ca.pem';
  Result.UserName := 'fixture-user';
  Result.Password := 'fixture-password';
end;

{ Builder: implicit TLS + authPlain single-step fino a DATA; Reply del body '' = peer chiude. }
procedure ScriptImplicitPlain(D: TScriptedSmtpChannel; const Ehlo, Final: RawByteString;
  WithQuit: Boolean);
begin
  D.ScriptConnect('localhost', 587);
  D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
  D.AddReply(R_GREET);
  D.AddStep(C_EHLO, Ehlo);
  D.AddStep(C_AUTHPLAIN, R_AUTHOK);
  D.AddStep(C_MAIL, R_250);
  D.AddStep(C_RCPT, R_250);
  D.AddStep(C_DATA, R_354);
  D.AddBody(Final);
  if WithQuit then
    D.AddStep(C_QUIT, '');
end;

const
  // Transcript di riferimento (derivate dai literali RFC sopra, non da output di produzione)
  T_ACCEPT_BODY = C_EHLO + C_AUTHPLAIN + C_MAIL + C_RCPT + C_DATA + C_TERM;
  T_ACCEPT_ALL = C_EHLO + C_AUTHPLAIN + C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT;

{ TSmtpClientContractTests }

procedure TSmtpClientContractTests.CheckAttempt(const A: TSmtpAttempt;
  ExpOutcome, ExpPhase, ExpCode, ExpIo: Integer);
begin
  CheckEqual(Ord(A.Outcome), ExpOutcome);
  CheckEqual(Ord(A.Phase), ExpPhase);
  CheckEqual(A.ReplyCode, ExpCode);
  CheckEqual(Ord(A.Io), ExpIo);
end;

procedure TSmtpClientContractTests.CheckProbe(const P: TSmtpProbeResult;
  ExpV, ExpPl, ExpLo, ExpAu: Boolean; ExpPhase, ExpCode, ExpIo: Integer);
begin
  if ExpV then Check(P.Verified) else Check(not P.Verified);
  if ExpPl then Check(P.PlainAvailable) else Check(not P.PlainAvailable);
  if ExpLo then Check(P.LoginAvailable) else Check(not P.LoginAvailable);
  if ExpAu then Check(P.Authenticated) else Check(not P.Authenticated);
  CheckEqual(Ord(P.Phase), ExpPhase);
  CheckEqual(P.ReplyCode, ExpCode);
  CheckEqual(Ord(P.Io), ExpIo);
end;

procedure TSmtpClientContractTests.CheckWire(D: TScriptedSmtpChannel;
  const Expected: RawByteString);
begin
  // Check e non CheckEqual: mai stampare payload con credenziali sul fallimento
  Check(D.CommandTranscript = Expected, 'wire transcript mismatch (redacted)');
end;

procedure TSmtpClientContractTests.CheckMime(D: TScriptedSmtpChannel);
var
  Ok: TMimeChecks;
  I: Integer;
begin
  MimeChecklist(D.Body, Ok);
  for I := 1 to 25 do
    Check(Ok[I], 'MIME checklist item failed');
end;

procedure TSmtpClientContractTests.CheckNoIo(D: TScriptedSmtpChannel);
begin
  CheckEqual(D.ReadCount, 0);
  CheckEqual(D.WriteCount, 0);
  CheckEqual(D.ConnectCount, 0);
  CheckEqual(D.UpgradeCount, 0);
  CheckEqual(D.GetChunkSize(0), -1); // nessuna scrittura registrata
end;

procedure TSmtpClientContractTests.SendAcceptedMatrix;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  M := MakeSynthMessage;

  // Variante 1: implicit TLS + authPlain (P-02 implicit-plain)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, True);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, T_ACCEPT_ALL);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Variante 2: starttls auto con PLAIN (P-02 auto-plain)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep(C_AUTHPLAIN, R_AUTHOK);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, R_250);
    D.AddStep(C_DATA, R_354);
    D.AddBody(R_FINAL);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authAuto;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + C_AUTHPLAIN + C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Variante 3: starttls auto con solo LOGIN (P-02 auto-login)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_LOGIN);
    D.AddStep(C_AUTHLOGIN, R_334U);
    D.AddStep(C_LOGINUSER, R_334P);
    D.AddStep(C_LOGINPASS, R_AUTHOK);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, R_250);
    D.AddStep(C_DATA, R_354);
    D.AddBody(R_FINAL);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authAuto;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + C_AUTHLOGIN + C_LOGINUSER + C_LOGINPASS +
        C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Variante 4: starttls con authLogin esplicito (P-02 starttls-login)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_LOGIN);
    D.AddStep(C_AUTHLOGIN, R_334U);
    D.AddStep(C_LOGINUSER, R_334P);
    D.AddStep(C_LOGINPASS, R_AUTHOK);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, R_250);
    D.AddStep(C_DATA, R_354);
    D.AddBody(R_FINAL);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authLogin;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + C_AUTHLOGIN + C_LOGINUSER + C_LOGINPASS +
        C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Variante 5: implicit + authNone con credenziali popolate (P-02 implicit-noauth):
  // le credenziali devono essere ignorate e mai scritte (reconciliazione design §B riga 13, RC-7)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_NONE);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, R_250);
    D.AddStep(C_DATA, R_354);
    D.AddBody(R_FINAL);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.SendOutcomeMatrix;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
  function StepsAfterBody: Integer;
  begin
    // EHLO, AUTH, MAIL, RCPT, DATA = 5, piu' i chunk del body (<=1024 ciascuno), poi terminatore
    Result := 6 + ((D.BodyRawLength + 1023) div 1024);
  end;
begin
  M := MakeSynthMessage;
  O := MakeSynthOptions;
  O.TlsMode := tlsImplicit;
  O.Auth := authPlain;

  // rcpt-550: niente DATA, nessun body
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep(C_AUTHPLAIN, R_AUTHOK);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, '550 Rejected'#13#10);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRejected), Ord(spRcpt), 550, Ord(ioOk));
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 4); // nessun write dopo il RCPT rifiutato
      CheckEqual(D.Body, ''); // P-02 rcpt-reject: assert non inviato
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // final-451 (P-02 final-451): body completo inviato, esito retryable
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, '451 Try later'#13#10, False);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRetryableNotAccepted), Ord(spFinalReply), 451, Ord(ioOk));
      CheckWire(D, T_ACCEPT_BODY); // nessun QUIT dopo esito non accettato
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      CheckEqual(D.WriteStepCount, StepsAfterBody);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // final-550 (P-02 final-550)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, '550 Rejected'#13#10, False);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRejected), Ord(spFinalReply), 550, Ord(ioOk));
      CheckWire(D, T_ACCEPT_BODY);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      CheckEqual(D.WriteStepCount, StepsAfterBody);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // bad-final: risposta 251 al terminatore -> soUncertain (P-02 bad-final, expected=4)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, '251 unexpected'#13#10, False);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUncertain), Ord(spFinalReply), 251, Ord(ioOk));
      CheckWire(D, T_ACCEPT_BODY);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      CheckEqual(D.WriteStepCount, StepsAfterBody);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // lost-final: peer chiude dopo il terminatore (P-02 lost-final, expected=4)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, '', False);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUncertain), Ord(spFinalReply), 0, Ord(ioClosed));
      CheckWire(D, T_ACCEPT_BODY);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      CheckEqual(D.WriteStepCount, StepsAfterBody);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // term-write-lost: il write del terminatore fallisce DOPO l'arm (contracts.md:7) -> soUncertain.
  // Copre l'invariante di arm-precedenza che MU-3 (BeginTerminator dopo il write) deve uccidere.
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, False);
    D.SetWriteFault(7, ioError); // il terminatore '.': 5 comandi + chunk body + terminatore
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUncertain), Ord(spFinalReply), 0, Ord(ioError));
      CheckWire(D, T_ACCEPT_BODY); // terminatore tentato e registrato, nessun QUIT
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 7);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // lost-quit: QUIT tentato nonostante write fault, esito conservato (P-02 lost-quit, expected=1)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, True);
    D.SetWriteFault(8, ioError); // write del QUIT: 5 comandi + chunk body + terminatore + QUIT
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, T_ACCEPT_ALL); // il QUIT e' tentato e registrato nonostante il fault
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      CheckEqual(D.WriteStepCount, 8); // QUIT = 5 comandi + chunk body + terminatore + QUIT
      CheckEqual(D.GetChunkSize(7), 6); // 'QUIT'+CRLF = 6 byte tentati nonostante il fault
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.AuthRejectNoFallback;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  M := MakeSynthMessage;

  // auth-reject esplicito PLAIN (P-02 auth-reject): no MAIL, no fallback
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep(C_AUTHPLAIN, R_535);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRejected), Ord(spAuth), 535, Ord(ioOk));
      CheckWire(D, C_EHLO + C_AUTHPLAIN); // zero write dopo il 535
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 2);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // auto-reject senza fallback a LOGIN (P-02 auto-reject-no-fallback)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_PLAINLOGIN);
    D.AddStep(C_AUTHPLAIN, R_535);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authAuto;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRejected), Ord(spAuth), 535, Ord(ioOk));
      CheckWire(D, C_EHLO + C_AUTHPLAIN); // nessun 'AUTH LOGIN' ne' MAIL dopo il 535
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 2);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.AuthOnlyMatrix;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  P: TSmtpProbeResult;
begin
  // auth-only-plain: starttls auto -> PLAIN (P-02 auth-only-plain)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep(C_AUTHPLAIN, R_AUTHOK);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authAuto;
    C := TSmtpClient.Create(Ch);
    try
      P := C.CheckAuthentication(O);
      CheckProbe(P, True, True, False, True, Ord(spAuth), 235, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + C_AUTHPLAIN + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 5); // nessun MAIL/RCPT/DATA
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // auth-only-login: implicit login-only (P-02 auth-only-login)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_LOGIN);
    D.AddStep(C_AUTHLOGIN, R_334U);
    D.AddStep(C_LOGINUSER, R_334P);
    D.AddStep(C_LOGINPASS, R_AUTHOK);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authLogin;
    C := TSmtpClient.Create(Ch);
    try
      P := C.CheckAuthentication(O);
      CheckProbe(P, True, False, True, True, Ord(spAuth), 235, Ord(ioOk));
      CheckWire(D, C_EHLO + C_AUTHLOGIN + C_LOGINUSER + C_LOGINPASS + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 5);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // auth-only-reject: 535 senza QUIT e senza oltre (P-02 auth-only-reject, expected=0)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep(C_AUTHPLAIN, R_535);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      P := C.CheckAuthentication(O);
      CheckProbe(P, True, True, False, False, Ord(spAuth), 535, Ord(ioOk));
      CheckWire(D, C_EHLO + C_AUTHPLAIN); // nessun QUIT dopo il 535
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 2);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.AuthOnlyMissingCapability;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  P: TSmtpProbeResult;
begin
  // EHLO sicuro pubblicizza solo XAUTH decoy (P-02 auth-only-no-capability): no AUTH, no QUIT
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_XAUTH);
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authAuto;
    C := TSmtpClient.Create(Ch);
    try
      P := C.CheckAuthentication(O);
      CheckProbe(P, True, False, False, False, Ord(spEhloSecure), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 3);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.ProbeMatrix;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  P: TSmtpProbeResult;
begin
  // probe-implicit: EHLO con AUTH PLAIN LOGIN, poi QUIT senza AUTH (P-02 probe-implicit)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_PLAINLOGIN);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      P := C.Probe(O);
      Check(P.Verified);
      Check(P.PlainAvailable);
      Check(P.LoginAvailable);
      CheckEqual(Ord(P.Phase), Ord(spEhlo));
      CheckEqual(P.ReplyCode, 250);
      CheckEqual(Ord(P.Io), Ord(ioOk));
      CheckWire(D, C_EHLO + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 2); // nessun AUTH/MAIL/RCPT/DATA
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // probe-starttls: capacita pre-TLS non riutilizzabili, solo login post-TLS (P-02 probe-starttls)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS); // pre-TLS: nessuna AUTH pubblicizzata
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_LOGIN);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      P := C.Probe(O);
      Check(P.Verified);
      Check(not P.PlainAvailable);
      Check(P.LoginAvailable);
      CheckEqual(Ord(P.Phase), Ord(spEhloSecure));
      CheckEqual(P.ReplyCode, 250);
      CheckEqual(Ord(P.Io), Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 4);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.MissingStartTlsNoCleartext;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  A: TSmtpAttempt;
begin
  // EHLO senza STARTTLS (decoy XSTARTTLS): nessun invio in cleartext dopo EHLO (P-02 missing-starttls)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_XSTARTTLS);
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, MakeSynthMessage);
      CheckAttempt(A, Ord(soUnknown), Ord(spEhlo), 250, Ord(ioOk));
      CheckWire(D, C_EHLO); // un solo write: niente upgrade, niente AUTH/MAIL cleartext
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 1);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.MissingAuthCapability;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  A: TSmtpAttempt;
begin
  // EHLO sicuro con XAUTH decoy: nessun AUTH ne' MAIL (P-02 missing-auth)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_XAUTH);
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, MakeSynthMessage);
      CheckAttempt(A, Ord(soUnknown), Ord(spEhloSecure), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 3);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.AuthPlainLongSasl;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
  Sasl: RawByteString;
  I: Integer;
begin
  M := MakeSynthMessage;
  // Letterale indipendente (design §A, oracle-checks.log): 1384 char, no padding
  Sasl := 'AGZpeHR1cmUtdXNlcgBw';
  for I := 1 to 341 do
    Sasl := Sasl + 'cHBw';

  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddStep(C_EHLO, E_PLAIN);
    D.AddStep('AUTH PLAIN' + CRLF, R_334); // challenge nuda: SASL > 510 non va in iniziale
    D.AddStep(Sasl + CRLF, R_AUTHOK);
    D.AddStep(C_MAIL, R_250);
    D.AddStep(C_RCPT, R_250);
    D.AddStep(C_DATA, R_354);
    D.AddBody(R_FINAL);
    D.AddStep(C_QUIT, '');
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authPlain;
    O.Password := RawByteString(StringOfChar('p', 1024));
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, C_EHLO + C_STLS + C_EHLO + 'AUTH PLAIN' + CRLF + Sasl + CRLF +
        C_MAIL + C_RCPT + C_DATA + C_TERM + C_QUIT);
      CheckEqual(D.ErrorText, '');
      CheckMime(D);
      // chunking del solo response-line: 1386 byte wire = 1024 + 362, poi MAIL integra
      CheckEqual(D.GetChunkSize(4), 1024);
      CheckEqual(D.GetChunkSize(5), 362);
      CheckEqual(D.GetChunkSize(6), 36);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.InvalidMimePreConnect;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  // Injection nel Subject: rifiuto pre-wire, zero I/O, canale chiuso dal distruttore
  M := MakeSynthMessage;
  M.Subject := 'bad'#13#10'Bcc: injected';
  D := TScriptedSmtpChannel.Create;
  Ch := D; // il test mantiene viva l'istanza oltre il Free del client (RC-6)
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRejected), Ord(spNew), 0, Ord(ioInvalid));
      CheckNoIo(D);
    finally
      C.Free; // il distruttore chiude il canale (client.pas:81-82)
    end;
    CheckEqual(D.CloseCount, 1); // D resta valido finche' Ch trattiene il riferimento
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.DnsPolicyMismatchPreConnect;
var
  C: TSmtpClient;
  O: TSmtpOptions;
  P: TSmtpProbeResult;
  Channel: ISmtpChannel;
  KnownIp: TNetIP4;
  LocalIp: RawUtf8;
begin
  // Preconditions fail-fast (nessun DNS/TCP reale: confronto su IP approvato vs risolto)
  Check(GetKnownHost('localhost', KnownIp));
  IP4Text(@KnownIp, LocalIp);
  Check(LocalIp = '127.0.0.1');
  Check(ValidSmtpIPv4('192.0.2.1', False));

  Channel := TMormotSmtpChannel.Create(True, '192.0.2.1', False);
  C := TSmtpClient.Create(Channel);
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    P := C.Probe(O);
    Check(not P.Verified);
    Check(not P.PlainAvailable);
    Check(not P.LoginAvailable);
    CheckEqual(Ord(P.Phase), Ord(spNew));
    CheckEqual(P.ReplyCode, 0);
    CheckEqual(Ord(P.Io), Ord(ioInvalid)); // = P-02 'VERIFIED 0 ... IO 4' (test_live_dns_mismatch)
  finally
    C.Free;
  end;
end;

procedure TSmtpClientContractTests.ClientOneShot;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
  P: TSmtpProbeResult;
  R1, W1: Integer;
begin
  M := MakeSynthMessage;
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, True);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      // 1) primo Send riuscisce (6)
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soAccepted), Ord(spFinalReply), 250, Ord(ioOk));
      CheckWire(D, T_ACCEPT_ALL);
      CheckEqual(D.ErrorText, '');
      R1 := D.ReadCount;
      W1 := D.WriteStepCount;

      // 2) secondo Send: record di default, nessun retry implicito, zero I/O (8)
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUnknown), Ord(spNew), 0, Ord(ioOk));
      CheckEqual(D.ReadCount, R1);
      CheckEqual(D.WriteStepCount, W1);
      CheckEqual(D.CloseCount, 1); // il primo Send completo chiude il canale una sola volta
      CheckEqual(D.ErrorText, '');

      // 3) Probe/CheckAuthentication su client usato: default silenziosi, I/O invariato (10)
      P := C.Probe(O);
      Check(not P.Verified);
      Check(not P.PlainAvailable);
      Check(not P.LoginAvailable);
      Check(not P.Authenticated);
      CheckEqual(Ord(P.Phase), Ord(spNew));
      CheckEqual(P.ReplyCode, 0);
      CheckEqual(Ord(P.Io), Ord(ioOk));
      P := C.CheckAuthentication(O);
      Check(not P.Verified);
      Check((D.ReadCount = R1) and (D.WriteStepCount = W1));
      CheckEqual(D.CloseCount, 1); // riuso: nessun I/O e nessuna chiusura aggiuntiva
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.OptionsValidationPreConnect;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
  P: TSmtpProbeResult;

  procedure SendReject; // 9 = outcome/phase/code/io + Z=0
  begin
    A := C.Send(O, M);
    CheckAttempt(A, Ord(soRejected), Ord(spNew), 0, Ord(ioInvalid));
    CheckNoIo(D);
  end;

  procedure CheckAuthReject; // 12 = 4 booleani + 3 campi + Z=0
  begin
    P := C.CheckAuthentication(O);
    Check(not P.Verified);
    Check(not P.PlainAvailable);
    Check(not P.LoginAvailable);
    Check(not P.Authenticated);
    CheckEqual(Ord(P.Phase), Ord(spNew));
    CheckEqual(P.ReplyCode, 0);
    CheckEqual(Ord(P.Io), Ord(ioInvalid));
    CheckNoIo(D);
  end;

begin
  M := MakeSynthMessage;

  // Port=0
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.Port := 0;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    C := TSmtpClient.Create(Ch);
    try SendReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // BudgetMs fuori range
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.BudgetMs := 600001;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    C := TSmtpClient.Create(Ch);
    try SendReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Host numerico (ValidSmtpHost la rifiuta per policy)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.Host := '127.0.0.1';
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    C := TSmtpClient.Create(Ch);
    try SendReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Password vuota con auth attiva
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try SendReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // Probe: host numerico -> ioInvalid senza I/O (11)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.Host := '127.0.0.1';
    O.TlsMode := tlsStartRequired;
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      P := C.Probe(O);
      Check(not P.Verified);
      Check(not P.PlainAvailable);
      Check(not P.LoginAvailable);
      CheckEqual(Ord(P.Phase), Ord(spNew));
      CheckEqual(P.ReplyCode, 0);
      CheckEqual(Ord(P.Io), Ord(ioInvalid));
      CheckNoIo(D);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // CheckAuthentication: authNone con credenziali -> ioInvalid (12, RC-7)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authNone;
    C := TSmtpClient.Create(Ch);
    try CheckAuthReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // CheckAuthentication: user vuoto con auth attiva -> ioInvalid (12)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    O.UserName := '';
    C := TSmtpClient.Create(Ch);
    try CheckAuthReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // CheckAuthentication: #0 nella password -> ioInvalid (12)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    O.Password := 'fix'#$0'ture';
    C := TSmtpClient.Create(Ch);
    try CheckAuthReject; finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.UpgradeFailureNoFallback;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  M := MakeSynthMessage;

  // starttls: UpgradeTls in errore dopo 220, nessun write post-upgrade (tls_reject lato client)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_STARTTLS);
    D.AddStep(C_STLS, R_220U);
    D.ScriptUpgrade('localhost', 'ca.pem', ioError);
    O := MakeSynthOptions;
    O.TlsMode := tlsStartRequired;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUnknown), Ord(spUpgradeTls), 0, Ord(ioError));
      CheckWire(D, C_EHLO + C_STLS); // nessun EHLO sicuro, niente AUTH cleartext
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.ReadCount, 3);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // implicit: upgrade fallito prima di qualsiasi byte applicativo
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioError);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUnknown), Ord(spImplicitTls), 0, Ord(ioError));
      CheckWire(D, '');
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.ReadCount, 0);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.AuthChallengeLimit;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  M := MakeSynthMessage;

  // Terzo 334 oltre il limite: stop in spAuth con ultimo codice, nessun ulteriore write
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.AddReply(R_GREET);
    D.AddStep(C_EHLO, E_LOGIN);
    D.AddStep(C_AUTHLOGIN, R_334U);
    D.AddStep(C_LOGINUSER, R_334P);
    D.AddStep(C_LOGINPASS, '334 Extra'#13#10);
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authLogin;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUnknown), Ord(spAuth), 334, Ord(ioOk));
      CheckWire(D, C_EHLO + C_AUTHLOGIN + C_LOGINUSER + C_LOGINPASS);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 4);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

procedure TSmtpClientContractTests.GreetingTransportFaults;
var
  D: TScriptedSmtpChannel;
  Ch: ISmtpChannel;
  C: TSmtpClient;
  O: TSmtpOptions;
  M: TSmtpMessage;
  A: TSmtpAttempt;
begin
  M := MakeSynthMessage;
  O := MakeSynthOptions;
  O.TlsMode := tlsImplicit;

  // greeting ioClosed
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.SetReadFault(1, ioClosed);
    O.Auth := authNone;
    O.UserName := '';
    O.Password := '';
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRetryableNotAccepted), Ord(spGreeting), 0, Ord(ioClosed));
      CheckWire(D, '');
      CheckEqual(D.ErrorText, '');
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // greeting ioTimeout
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    D.ScriptConnect('localhost', 587);
    D.ScriptUpgrade('localhost', 'ca.pem', ioOk);
    D.SetReadFault(1, ioTimeout);
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRetryableNotAccepted), Ord(spGreeting), 0, Ord(ioTimeout));
      CheckWire(D, '');
      CheckEqual(D.ErrorText, '');
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // final ioTimeout con terminatore armato: soUncertain preservato (contracts.md:7)
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, False);
    D.SetReadFault(7, ioTimeout); // lettura della final reply
    O := MakeSynthOptions;
    O.TlsMode := tlsImplicit;
    O.Auth := authPlain;
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soUncertain), Ord(spFinalReply), 0, Ord(ioTimeout));
      CheckWire(D, T_ACCEPT_BODY);
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.ReadCount, 7);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;

  // body write ioClosed: terminatore mai scritto, esito retryable
  D := TScriptedSmtpChannel.Create; Ch := D;
  try
    ScriptImplicitPlain(D, E_PLAIN, R_FINAL, False);
    D.SetWriteFault(6, ioClosed); // primo chunk del body
    C := TSmtpClient.Create(Ch);
    try
      A := C.Send(O, M);
      CheckAttempt(A, Ord(soRetryableNotAccepted), Ord(spBody), 0, Ord(ioClosed));
      CheckWire(D, C_EHLO + C_AUTHPLAIN + C_MAIL + C_RCPT + C_DATA); // nessun '.' scritto
      CheckEqual(D.ErrorText, '');
      CheckEqual(D.WriteStepCount, 6);
    finally C.Free; end;
  finally Ch := nil; D := nil; end;
end;

end.
