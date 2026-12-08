{ Explicit operator-only relay qualification. No production config access.
  stdin receives options from a local interactive launcher; no secret in argv. }
unit smtp.lab.relay;
{$mode delphi}{$H+}
interface
function RunRelayLive: Integer;
implementation
uses SysUtils, mormot.core.os, mormot.ext.smtp.endpoint, mormot.ext.smtp.channel,
  mormot.ext.smtp.channel.mormot, mormot.ext.smtp.client, mormot.ext.smtp.mime, mormot.ext.smtp.session;

function RunRelayLive: Integer;
var O: TSmtpOptions; M: TSmtpMessage; P: TSmtpProbeResult; A: TSmtpAttempt;
    Channel: ISmtpChannel; C: TSmtpClient;
    Host, Ip, PortText, Mode, Ehlo, Ca, Action, Auth, User, Password,
    Sender, Recipient, Id: RawByteString;
    Port: Integer;
begin
  Result := 2;
  if ParamCount<>1 then Exit;
  try
    ReadLn(Host); ReadLn(Ip); ReadLn(PortText); ReadLn(Mode);
    ReadLn(Ehlo); ReadLn(Ca); ReadLn(Action);
    Port := StrToIntDef(string(PortText),0);
    if not ValidSmtpHost(Host) or not ValidSmtpIPv4(Ip,False) or
       not ValidSmtpHost(Ehlo) or (Port<1) or (Port>65535) then Exit;
    O := Default(TSmtpOptions);
    O.Host := Host; O.Port := Word(Port); O.EhloName := Ehlo;
    O.CaFile := Ca; O.BudgetMs := 30000;
    if Mode='implicit' then O.TlsMode := tlsImplicit
    else if Mode='starttls' then O.TlsMode := tlsStartRequired
    else Exit;
    if Action='send' then
    begin
      ReadLn(Auth); ReadLn(User); ReadLn(Password);
      ReadLn(Sender); ReadLn(Recipient); ReadLn(Id);
      if Auth='auto' then O.Auth := authAuto
      else if Auth='plain' then O.Auth := authPlain
      else if Auth='login' then O.Auth := authLogin
      else if Auth='none' then O.Auth := authNone
      else Exit;
      O.UserName := User; O.Password := Password;
      M := Default(TSmtpMessage);
      M.Sender := Sender; M.Recipient := Recipient; M.MessageId := Id;
      M.Subject := 'Native SMTP qualification';
      M.Text := 'Single explicitly authorized SMTP qualification message.';
      M.DateUtc := NowUtc;
    end
    else if Action<>'check' then Exit;
    Channel := TMormotSmtpChannel.Create(True,Ip,False);
    C := TSmtpClient.Create(Channel);
    try
      if Action='check' then
      begin
        P := C.Probe(O);
        WriteLn('VERIFIED ',Ord(P.Verified),' PLAIN ',Ord(P.PlainAvailable),
          ' LOGIN ',Ord(P.LoginAvailable),' PHASE ',Ord(P.Phase),
          ' CODE ',P.ReplyCode,' IO ',Ord(P.Io));
        if P.Verified then Result := 0 else Result := 1;
      end
      else
      begin
        A := C.Send(O,M);
        WriteLn('OUTCOME ',Ord(A.Outcome),' PHASE ',Ord(A.Phase),
          ' CODE ',A.ReplyCode,' IO ',Ord(A.Io));
        if A.Outcome=soAccepted then Result := 0 else Result := 1;
      end;
    finally C.Free; Channel := nil; end;
  except
    on E: Exception do
    begin WriteLn('RELAY_INTERNAL_ERROR'); Result := 2; end;
  end;
  Password := ''; O.Password := ''; // no guarantee of physical zeroization
end;
end.
