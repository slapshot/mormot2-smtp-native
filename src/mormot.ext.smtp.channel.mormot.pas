{ Adapter TCP/TLS: numeric approved egress, separate TLS DNS identity. }
unit mormot.ext.smtp.channel.mormot;

{$mode delphi}{$H+}

interface

uses mormot.ext.smtp.channel, mormot.net.sock;

type
  /// Possiede esattamente un socket. Non thread-safe, nessun Abort concorrente.
  /// Socket non bloccante. Il pin OpenSSL limita i propri retry interni.
  TMormotSmtpChannel = class(TInterfacedObject, ISmtpChannel)
  private
    FSocket: TCrtSocket;
    FNoDelay, FLabMode, FAuthorized: Boolean;
    FApprovedIp, FHost: RawByteString;
    procedure VerifySan(Socket: TNetSocket; Context: PNetTlsContext; TLS, Peer: Pointer);
  public
    constructor Create(ANoDelay: Boolean = True;
      const ApprovedIp: RawByteString = '127.0.0.1'; LabMode: Boolean = True);
    /// Il chiamante ha già associato Host e IP applicando la policy di egress.
    constructor CreateAuthorized(ANoDelay: Boolean; const ApprovedIp: RawByteString;
      LabMode: Boolean);
    destructor Destroy; override;
    function Connect(const Host: RawByteString; Port: Word; Deadline: QWord): TSmtpIoStatus;
    function ReadChunk(Deadline: QWord; out Data: RawByteString): TSmtpIoStatus;
    function WriteChunk(const Data: RawByteString; Deadline: QWord): TSmtpIoStatus;
    function UpgradeTls(const Host, CaFile: RawByteString; Deadline: QWord): TSmtpIoStatus;
    procedure Close;
  end;

implementation

uses SysUtils, mormot.ext.smtp.reply, mormot.core.base, mormot.lib.openssl11, mormot.ext.smtp.endpoint, mormot.ext.smtp.dns;

type
  // Pinned TCrtSocket.DoTlsAfter passes protected fServer to OpenSSL.
  // Set identity ONLY after numeric connect, without changing the socket.
  TSmtpCrtSocket = class(TCrtSocket)
  public
    /// Mantiene SNI e verifica hostname indipendenti dall'indirizzo TCP.
    procedure SetTlsIdentity(const Host: RawUtf8);
    /// Una operazione non bloccante attraverso il backend attivo.
    function Transfer(Data: Pointer; var Size: Integer; Reading: Boolean): TNetResult;
  end;

procedure TSmtpCrtSocket.SetTlsIdentity(const Host: RawUtf8);
begin
  fServer := Host;
end;

function TSmtpCrtSocket.Transfer(Data: Pointer; var Size: Integer; Reading: Boolean): TNetResult;
begin
  if fSecure=nil then
  begin
    if Reading then Result := Sock.Recv(Data,Size)
    else Result := Sock.Send(Data,Size);
  end
  else if Reading then Result := fSecure.Receive(Data,Size)
  else Result := fSecure.Send(Data,Size);
end;

function MapIo(Value: TNetResult): TSmtpIoStatus;
begin
  case Value of
    nrOK: Result := ioOk;
    nrTimeout: Result := ioTimeout;
    nrClosed,nrNoSocket: Result := ioClosed;
    nrInvalidParameter: Result := ioInvalid;
  else Result := ioError;
  end;
end;

constructor TMormotSmtpChannel.Create(ANoDelay: Boolean;
  const ApprovedIp: RawByteString; LabMode: Boolean);
begin
  inherited Create;
  FNoDelay := ANoDelay;
  FApprovedIp := ApprovedIp;
  FLabMode := LabMode;
end;

constructor TMormotSmtpChannel.CreateAuthorized(ANoDelay: Boolean;
  const ApprovedIp: RawByteString; LabMode: Boolean);
begin
  Create(ANoDelay,ApprovedIp,LabMode);
  FAuthorized := True;
end;

function TMormotSmtpChannel.Connect(const Host: RawByteString; Port: Word; Deadline: QWord): TSmtpIoStatus;
var Remaining: Integer; Resolved: RawByteString; Peer: TNetAddr;
begin
  if (FSocket<>nil) or (Port=0) or not ValidSmtpHost(Host) or
     not ValidSmtpIPv4(FApprovedIp,FLabMode) then Exit(ioInvalid);
  if not (FLabMode or FAuthorized) then
  begin
    // Operator-approved address must match the resolver result; fail closed.
    if SmtpRemaining(Deadline)=0 then Exit(ioTimeout);
    Resolved := ResolveSmtpIPv4(Host,Deadline);
    if SmtpRemaining(Deadline)=0 then Exit(ioTimeout);
    if Resolved<>FApprovedIp then Exit(ioInvalid);
  end;
  FHost := Host;
  Remaining := SmtpRemaining(Deadline);
  if Remaining=0 then Exit(ioTimeout);
  try
    FSocket := TSmtpCrtSocket.Create(Remaining);
    FSocket.OnLog := nil;
    FSocket.OpenBind(RawUtf8(FApprovedIp),RawUtf8(IntToStr(Port)),False,False,nlTcp);
    if (FSocket.Sock.GetPeer(Peer)<>nrOK) or (Peer.IP(False)<>RawUtf8(FApprovedIp)) then
    begin Close; Exit(ioInvalid); end;
    if FSocket.Sock.MakeAsync<>nrOK then begin Close; Exit(ioError); end;
    TSmtpCrtSocket(FSocket).SetTlsIdentity(RawUtf8(FHost));
    FSocket.TcpNoDelay := FNoDelay;
    if SmtpRemaining(Deadline)=0 then
    begin Close; Exit(ioTimeout); end;
    Result := ioOk;
  except
    on E: ENetSock do
    begin
      Result := MapIo(E.LastError);
      if Result=ioOk then Result := ioError;
      Close;
    end;
  end;
end;

function TMormotSmtpChannel.ReadChunk(Deadline: QWord; out Data: RawByteString): TSmtpIoStatus;
var Remaining, N: Integer; Net: TNetResult; Events: TNetEvents;
begin
  Data := '';
  if FSocket=nil then Exit(ioClosed);
  SetLength(Data,SMTP_REPLY_CHUNK_MAX);
  Events := [];
  repeat
    if SmtpRemaining(Deadline)=0 then Break;
    N := Length(Data);
    Net := TSmtpCrtSocket(FSocket).Transfer(Pointer(Data),N,True);
    if Net<>nrRetry then
    begin
      if (Net=nrOK) and (N>0) and (SmtpRemaining(Deadline)>0) then
      begin SetLength(Data,N); Exit(ioOk); end;
      Data := '';
      if SmtpRemaining(Deadline)=0 then Exit(ioTimeout);
      if Net=nrOK then Exit(ioClosed);
      Exit(MapIo(Net));
    end;
    Remaining := SmtpRemaining(Deadline);
    if Remaining=0 then Break;
    Events := FSocket.Sock.WaitFor(Remaining,[neRead,neError]);
  until not (neRead in Events);
  Data := '';
  if (Events=[]) or (SmtpRemaining(Deadline)=0) then Result := ioTimeout
  else Result := MapIo(NetEventsToNetResult(Events));
end;

function TMormotSmtpChannel.WriteChunk(const Data: RawByteString; Deadline: QWord): TSmtpIoStatus;
var Remaining, N, Offset: Integer; Net: TNetResult; Events: TNetEvents;
begin
  if FSocket=nil then Exit(ioClosed);
  if (Length(Data)=0) or (Length(Data)>SMTP_REPLY_CHUNK_MAX) then Exit(ioInvalid);
  Offset := 0;
  repeat
    Remaining := SmtpRemaining(Deadline);
    if Remaining=0 then Exit(ioTimeout);
    N := Length(Data)-Offset;
    Net := TSmtpCrtSocket(FSocket).Transfer(@Data[Offset+1],N,False);
    if (Net=nrOK) and (N>0) then Inc(Offset,N)
    else if Net=nrRetry then
    begin
      Remaining := SmtpRemaining(Deadline);
      if Remaining=0 then Exit(ioTimeout);
      Events := FSocket.Sock.WaitFor(Remaining,[neWrite,neError]);
      if Events=[] then Exit(ioTimeout);
      if not (neWrite in Events) then Exit(MapIo(NetEventsToNetResult(Events)));
    end
    else if Net=nrOK then Exit(ioClosed)
    else Exit(MapIo(Net));
  until Offset=Length(Data);
  if SmtpRemaining(Deadline)=0 then Result := ioTimeout else Result := ioOk;
end;

procedure TMormotSmtpChannel.VerifySan(Socket: TNetSocket;
  Context: PNetTlsContext; TLS, Peer: Pointer);
begin
  // OpenSSL ha già validato catena e hostname. Non accettare CN-only.
  if Peer=nil then raise Exception.Create('Missing peer certificate');
  if Length(PX509(Peer)^.SubjectAlternativeNames)=0 then
    raise Exception.Create('Missing DNS SAN');
end;

function TMormotSmtpChannel.UpgradeTls(const Host, CaFile: RawByteString;
  Deadline: QWord): TSmtpIoStatus;
var Remaining: Integer;
begin
  if FSocket=nil then Exit(ioClosed);
  if FSocket.TLS.Enabled or (Host<>FHost) or
     ((CaFile<>'') and not FileExists(string(CaFile))) then Exit(ioInvalid);
  Remaining := SmtpRemaining(Deadline);
  if Remaining=0 then Exit(ioTimeout);
  if not OpenSslIsAvailable then Exit(ioError);
  try
    if FSocket.SockReceiveHasData>0 then
    begin Close; Exit(ioError); end; // nessun plaintext residuo prima del TLS
    InitNetTlsContext(FSocket.TLS);
    FSocket.TLS.CACertificatesFile := RawUtf8(CaFile);
    FSocket.TLS.HostNamesCsv := RawUtf8(Host);
    FSocket.TLS.IgnoreCertificateErrors := False;
    FSocket.TLS.AllowDeprecatedTls := False;
    FSocket.TLS.OnAfterPeerValidate := VerifySan;
    FSocket.SetTimeouts(Remaining,Remaining,Remaining);
    FSocket.DoTlsAfter(cstaConnect);
    if not FSocket.TLS.Enabled then
    begin Close; Exit(ioError); end;
    if SmtpRemaining(Deadline)=0 then
    begin Close; Exit(ioTimeout); end;
    Result := ioOk;
  except
    on E: ENetSock do
    begin Close; Result := ioError; end;
  end;
end;

procedure TMormotSmtpChannel.Close;
begin
  FreeAndNil(FSocket);
end;

destructor TMormotSmtpChannel.Destroy;
begin
  Close;
  inherited Destroy;
end;

end.
