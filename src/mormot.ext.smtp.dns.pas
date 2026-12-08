{ Risoluzione IPv4 SMTP su socket numerici con un budget monotono.
  Le primitive DNS e socket sono di mORMot2. Il chiamante possiede il
  tentativo e ogni socket è chiuso sincronicamente prima del ritorno. }
unit mormot.ext.smtp.dns;

{$mode delphi}{$H+}

interface

uses mormot.core.base;

/// Prime tre direttive nameserver numeriche valide e distinte, senza commenti.
function ParseSmtpNameServers(const Config: RawByteString): TRawUtf8DynArray;

/// Usa i resolver del sistema. Il target di fixture può usare un peer loopback.
function ResolveSmtpIPv4(const Host: RawByteString; Deadline: QWord): RawByteString;

implementation

uses SysUtils, Classes, mormot.core.unicode, mormot.net.sock, mormot.net.dns, mormot.ext.smtp.channel;

const
  DNS_ANSWER_MAX = 4096;
  DNS_RECORD_MAX = 64;
  DNS_ALIAS_MAX = 8;
  DNS_SERVER_MAX = 3;
  DNS_CONFIG_MAX = 65536;

/// Attesa e trasferimento non bloccanti con la stessa scadenza per ogni frammento TCP.
function TcpTransfer(Sock: TNetSocket; Buffer: PByte; Count: Integer;
  Deadline: QWord; Reading: Boolean): Boolean;
var N, Remaining: Integer; Direction: TNetEvent; Code: TNetResult;
begin
  if Reading then Direction := neRead else Direction := neWrite;
  while Count>0 do
  begin
    Remaining := SmtpRemaining(Deadline);
    if (Remaining=0) or not (Direction in Sock.WaitFor(Remaining,[Direction,neError])) then
      Exit(False);
    N := Count;
    if Reading then Code := Sock.Recv(Buffer,N) else Code := Sock.Send(Buffer,N);
    if Code=nrRetry then Continue;
    if (Code<>nrOK) or (N<=0) then Exit(False);
    Inc(Buffer,N);
    Dec(Count,N);
  end;
  Result := SmtpRemaining(Deadline)>0;
end;

/// Interroga un solo peer numerico. Un datagramma troncato passa a TCP
/// usando il tempo residuo. ID e domanda vengono validati dal chiamante.
function Exchange(const Addr: TNetAddr; const Query: RawByteString;
  Deadline: QWord; out Answer: RawByteString): Boolean;
var Sock: TNetSocket; Peer: TNetAddr; Buffer: array[0..DNS_ANSWER_MAX-1] of Byte;
    N, Remaining: Integer; Frame: RawByteString;
begin
  Result := False;
  Answer := '';
  Sock := Addr.NewSocket(nlUdp);
  if Sock=nil then Exit;
  try
    if (Sock.MakeAsync<>nrOK) or
      (Sock.SendTo(Pointer(Query),Length(Query),Addr)<>nrOK) then Exit;
    repeat
      Remaining := SmtpRemaining(Deadline);
      if (Remaining=0) or not (neRead in Sock.WaitFor(Remaining,[neRead,neError])) then Exit;
      N := Sock.RecvFrom(@Buffer,SizeOf(Buffer),Peer);
    until (N>=SizeOf(TDnsHeader)) and Addr.IPEqual(Peer) and (Peer.Port=Addr.Port) and
      (PDnsHeader(@Buffer)^.Xid=PDnsHeader(Pointer(Query))^.Xid) and PDnsHeader(@Buffer)^.IsResponse;
    if not PDnsHeader(@Buffer)^.Truncation then
    begin
      SetString(Answer,PAnsiChar(@Buffer),N);
      Exit(SmtpRemaining(Deadline)>0);
    end;
  finally Sock.Close; end;

  Remaining := SmtpRemaining(Deadline);
  if Remaining=0 then Exit;
  Sock := Addr.NewSocket(nlTcp);
  if Sock=nil then Exit;
  try
    if (Addr.SocketConnect(Sock,Remaining)<>nrOK) or (Sock.MakeAsync<>nrOK) then Exit;
    Frame := AnsiChar(Length(Query) shr 8)+AnsiChar(Length(Query) and $ff)+Query;
    if not TcpTransfer(Sock,Pointer(Frame),Length(Frame),Deadline,False) or
       not TcpTransfer(Sock,@Buffer,2,Deadline,True) then Exit;
    N := Integer(Buffer[0])*256+Buffer[1];
    if (N<SizeOf(TDnsHeader)) or (N>SizeOf(Buffer)) or
       not TcpTransfer(Sock,@Buffer,N,Deadline,True) then Exit;
    SetString(Answer,PAnsiChar(@Buffer),N);
    Result := True;
  finally Sock.Close; end;
end;

/// Accetta soltanto un A della domanda o della sua catena CNAME nell'answer.
function AnswerIP(const Query, Answer: RawByteString; const Host: RawUtf8): RawByteString;
var H: PDnsHeader; N, I, Hop: Integer; P, QuestionEnd: PtrInt; Name: RawUtf8;
    Records: array of TDnsAnswer;
begin
  Result := '';
  H := Pointer(Answer);
  if (Length(Answer)<SizeOf(TDnsHeader)) or not H^.IsResponse or H^.Truncation or
     (H^.OpCode<>0) or (H^.ResponseCode<>0) or (H^.QuestionCount<>$100) or
     (H^.Xid<>PDnsHeader(Pointer(Query))^.Xid) then Exit;
  P := DnsParseString(Answer,SizeOf(TDnsHeader),Name);
  QuestionEnd := Length(Query)-4;
  if (P=0) or (P+4>Length(Answer)) or not IdemPropNameU(Name,Host) or
     not CompareMem(@Answer[P+1],@Query[QuestionEnd+1],4) then Exit;
  Inc(P,4);
  N := swap(H^.AnswerCount);
  if (N<1) or (N>DNS_RECORD_MAX) then Exit;
  SetLength(Records,N);
  for I := 0 to N-1 do
    if not DnsParseRecord(Answer,P,Records[I],QC_INET) then Exit;
  for Hop := 0 to DNS_ALIAS_MAX do
  begin
    I := 0;
    while (I<N) and (not IdemPropNameU(Records[I].QName,Name) or
      not (Records[I].QType in [drrA,drrCNAME])) do Inc(I);
    if I=N then Exit;
    if Records[I].QType=drrA then
    begin
      if Records[I].Len=4 then Result := RawByteString(Records[I].Text);
      Exit;
    end;
    Name := Records[I].Text;
    if Name='' then Exit;
  end;
end;

function ParseSmtpNameServers(const Config: RawByteString): TRawUtf8DynArray;
var Lines: TStringList; Line, Token: string; Address: RawUtf8;
    Addr: TNetAddr; I, J, K: Integer;
begin
  Result := nil;
  if (Length(Config)>DNS_CONFIG_MAX) or (Pos(#0,Config)>0) then Exit;
  Lines := TStringList.Create;
  try
    Lines.Text := string(Config);
    for I := 0 to Lines.Count-1 do
    begin
      Line := Trim(Lines[I]);
      J := 1;
      while (J<=Length(Line)) and not (Line[J] in [' ',#9,'#',';']) do Inc(J);
      if Copy(Line,1,J-1)<>'nameserver' then Continue;
      while (J<=Length(Line)) and (Line[J] in [' ',#9]) do Inc(J);
      K := J;
      while (K<=Length(Line)) and not (Line[K] in [' ',#9,'#',';']) do Inc(K);
      Token := Copy(Line,J,K-J);
      if Token='' then Continue;
      Address := RawUtf8(Token);
      FillChar(Addr,SizeOf(Addr),0);
      if not (Addr.SetFromIP6(Address) or
        (NetIsIP4(Pointer(Address)) and Addr.SetFromIP4(Address,True))) then Continue;
      // Canonical numeric form: duplicates do not consume resolver slots.
      Address := Addr.IP(False);
      J := 0;
      while (J<Length(Result)) and (Result[J]<>Address) do Inc(J);
      if J<Length(Result) then Continue;
      SetLength(Result,J+1);
      Result[J] := Address;
      if Length(Result)=DNS_SERVER_MAX then Break;
    end;
  finally Lines.Free; end;
end;

{$ifndef HB_SMTP_RUNTIME_FIXTURE}
function ReadSystemNameServers: TRawUtf8DynArray;
var Stream: TFileStream; Config: RawByteString; N: Int64;
begin
  Result := nil;
  try
    Stream := TFileStream.Create('/etc/resolv.conf',fmOpenRead or fmShareDenyNone);
    try
      N := Stream.Size;
      if (N<1) or (N>DNS_CONFIG_MAX) then Exit;
      SetLength(Config,Integer(N));
      Stream.ReadBuffer(Config[1],Integer(N));
    finally Stream.Free; end;
    Result := ParseSmtpNameServers(Config);
  except
    on E: EStreamError do Result := nil;
  end;
end;
{$endif}

function ResolveSmtpIPv4(const Host: RawByteString; Deadline: QWord): RawByteString;
var Servers: TRawUtf8DynArray; Server, LocalIp: RawUtf8; Addr: TNetAddr;
    Query, Answer: RawByteString; LocalAddress: TNetIP4;
    I, Count, Port, Remaining: Integer; ServerDeadline: QWord;
begin
  Result := '';
  if SmtpRemaining(Deadline)=0 then Exit;
  Port := 53;
  {$ifdef HB_SMTP_RUNTIME_FIXTURE}
  Port := StrToIntDef(GetEnvironmentVariable('HB_SMTP_FIXTURE_DNS_PORT'),53);
  if (Port<1) or (Port>65535) then Exit;
  Server := RawUtf8(GetEnvironmentVariable('HB_SMTP_FIXTURE_DNS_CONFIG'));
  if Server='' then
  begin
    SetLength(Servers,1);
    Servers[0] := '127.0.0.1';
  end
  else
  begin
    Servers := ParseSmtpNameServers(Server);
    // Fixture-only injection cannot route requests outside loopback.
    for I := 0 to High(Servers) do
      if (Servers[I]<>'127.0.0.1') and (Servers[I]<>'127.0.0.2') then Exit;
  end;
  {$else}
  // Conserva i mapping locali del pin senza il fallback NSS/gethostbyname.
  if GetKnownHost(RawUtf8(Host),LocalAddress) then
  begin
    IP4Text(@LocalAddress,LocalIp);
    if SmtpRemaining(Deadline)>0 then Result := RawByteString(LocalIp);
    Exit;
  end;
  Servers := ReadSystemNameServers;
  {$endif}
  Count := Length(Servers);
  for I := 0 to Count-1 do
  begin
    Remaining := SmtpRemaining(Deadline);
    if Remaining=0 then Exit;
    Server := Servers[I];
    FillChar(Addr,SizeOf(Addr),0);
    if not (Addr.SetFromIP6(Server) or (NetIsIP4(Pointer(Server)) and Addr.SetFromIP4(Server,True))) or
       (Addr.SetPort(Port)<>nrOK) then Continue;
    // Un resolver inattivo non consuma il budget riservato ai successivi.
    ServerDeadline := Deadline-QWord(Remaining-Remaining div (Count-I));
    Query := DnsBuildQuestion(RawUtf8(Host),drrA);
    if Exchange(Addr,Query,ServerDeadline,Answer) then
    begin
      Result := AnswerIP(Query,Answer,RawUtf8(Host));
      if SmtpRemaining(Deadline)=0 then Exit('');
      if Result<>'' then Exit;
    end;
  end;
end;

end.
