{ Macchina a stati ESMTP pura; nessun I/O, credenziale o retry.
  Il futuro driver deve fornire esclusivamente risposte del parser completo. }
unit mormot.ext.smtp.session;

{$mode delphi}{$H+}

interface

type
  TSmtpTlsMode = (tlsImplicit, tlsStartRequired);
  TSmtpPhase = (spNew, spImplicitTls, spGreeting, spEhlo, spStartTls,
    spUpgradeTls, spEhloSecure, spAuth, spMail, spRcpt, spData,
    spBody, spFinalReply, spQuit, spClosed);
  TSmtpOutcome = (soUnknown, soAccepted, soRetryableNotAccepted,
    soRejected, soUncertain);

  /// Una sessione one-shot, non condivisibile. BeginCommand arma la fase
  /// prima dell'I/O. BeginTerminator arma l'incertezza PRIMA del write.
  TSmtpSession = class
  private
    FMode: TSmtpTlsMode;
    FAuthRequired, FVerified, FWaiting, FTerminator: Boolean;
    FPhase: TSmtpPhase;
    FOutcome: TSmtpOutcome;
    FAuthChallenges: Integer;
    procedure FinishEhlo;
    procedure Unexpected;
  public
    constructor Create(Mode: TSmtpTlsMode; AuthRequired: Boolean);
    function Connected: Boolean;
    function ConfirmTls: Boolean;
    function BeginCommand(Phase: TSmtpPhase): Boolean;
    function ReceiveReply(Code: Integer): Boolean;
    function BeginTerminator: Boolean;
    procedure TransportFailure(Recoverable: Boolean);
    procedure Close;
    property Phase: TSmtpPhase read FPhase;
    property Outcome: TSmtpOutcome read FOutcome;
    property TlsVerified: Boolean read FVerified;
    property TerminatorMayHaveBeenSent: Boolean read FTerminator;
  end;

implementation

constructor TSmtpSession.Create(Mode: TSmtpTlsMode; AuthRequired: Boolean);
begin
  inherited Create;
  FMode := Mode;
  FAuthRequired := AuthRequired;
  FPhase := spNew;
  FOutcome := soUnknown;
end;

function TSmtpSession.Connected: Boolean;
begin
  Result := FPhase=spNew;
  if not Result then Exit;
  if FMode=tlsImplicit then FPhase := spImplicitTls
  else begin FPhase := spGreeting; FWaiting := True; end;
end;

function TSmtpSession.ConfirmTls: Boolean;
begin
  Result := FPhase in [spImplicitTls,spUpgradeTls];
  if not Result then Exit;
  FVerified := True; // prova esterna del backend; nessuna verifica TLS qui
  if FPhase=spImplicitTls then
  begin FPhase := spGreeting; FWaiting := True; end
  else FPhase := spEhloSecure;
end;

procedure TSmtpSession.FinishEhlo;
begin
  if FAuthRequired then FPhase := spAuth
  else FPhase := spMail;
end;

function TSmtpSession.BeginCommand(Phase: TSmtpPhase): Boolean;
begin
  Result := False;
  if FWaiting or (Phase<>FPhase) then Exit;
  if not (Phase in [spEhlo,spStartTls,spEhloSecure,spAuth,spMail,
     spRcpt,spData,spQuit]) then Exit;
  if (Phase in [spEhloSecure,spAuth,spMail,spRcpt,spData,spQuit]) and
     not FVerified then Exit;
  FWaiting := True;
  Result := True;
end;

procedure TSmtpSession.Unexpected;
begin
  // QUIT o cleanup non invalidano l'accettazione.
  if FOutcome<>soAccepted then
  begin
    if FTerminator then FOutcome := soUncertain
    else FOutcome := soUnknown;
  end;
  FWaiting := False;
  FPhase := spClosed;
end;

function TSmtpSession.ReceiveReply(Code: Integer): Boolean;
begin
  Result := False;
  if not FWaiting then Exit; // nessun reply unsolicited cambia stato
  FWaiting := False;
  if FPhase=spQuit then
  begin
    FPhase := spClosed;
    Exit(Code=221);
  end;
  if ((Code>=400) and (Code<=499)) or ((Code>=500) and (Code<=599)) then
  begin
    // Policy definitiva di classificazione auth/TLS e enhanced code in 01F.
    if Code<500 then FOutcome := soRetryableNotAccepted
    else FOutcome := soRejected;
    FPhase := spClosed;
    Exit(True);
  end;
  case FPhase of
    spGreeting:
      if Code=220 then FPhase := spEhlo else begin Unexpected; Exit; end;
    spEhlo:
      if Code=250 then
      begin
        if FVerified then FinishEhlo else FPhase := spStartTls;
      end else begin Unexpected; Exit; end;
    spStartTls:
      if Code=220 then FPhase := spUpgradeTls else begin Unexpected; Exit; end;
    spEhloSecure:
      if (Code=250) and FVerified then FinishEhlo else begin Unexpected; Exit; end;
    spAuth:
      if Code=235 then FPhase := spMail
      else if (Code=334) and (FAuthChallenges<2) then Inc(FAuthChallenges)
      else begin Unexpected; Exit; end;
    spMail:
      if Code=250 then FPhase := spRcpt else begin Unexpected; Exit; end;
    spRcpt:
      if (Code=250) or (Code=251) then FPhase := spData else begin Unexpected; Exit; end;
    spData:
      if Code=354 then FPhase := spBody else begin Unexpected; Exit; end;
    spFinalReply:
      if Code=250 then
      begin FOutcome := soAccepted; FPhase := spQuit; end
      else begin Unexpected; Exit; end;
  else
    Unexpected;
    Exit;
  end;
  Result := True;
end;

function TSmtpSession.BeginTerminator: Boolean;
begin
  // Chiamare soltanto dopo scrittura completa del body canonico.
  Result := (FPhase=spBody) and FVerified and not FWaiting;
  if not Result then Exit;
  FTerminator := True;
  FPhase := spFinalReply;
  FWaiting := True;
end;

procedure TSmtpSession.TransportFailure(Recoverable: Boolean);
begin
  if FPhase=spClosed then Exit;
  if FOutcome<>soAccepted then
  begin
    if FTerminator then FOutcome := soUncertain
    else if Recoverable then FOutcome := soRetryableNotAccepted
    else FOutcome := soUnknown;
  end;
  FPhase := spClosed;
  FWaiting := False;
end;

procedure TSmtpSession.Close;
begin
  if FPhase<>spClosed then TransportFailure(False);
end;

end.
