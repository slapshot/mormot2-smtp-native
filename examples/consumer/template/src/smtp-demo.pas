program SmtpDemo;
{$mode delphi}{$H+}
uses cthreads, SysUtils, mormot.ext.smtp.channel, mormot.ext.smtp.channel.mormot,
  mormot.ext.smtp.client, mormot.ext.smtp.session, mormot.ext.smtp.mime;
var O: TSmtpOptions; M: TSmtpMessage; Ch: ISmtpChannel; C: TSmtpClient;
    A: TSmtpAttempt; P: TSmtpProbeResult; Port: Integer; Mode, Action: string;
begin
  if ParamCount<>4 then Halt(2);
  Action := ParamStr(1);
  Port := StrToIntDef(ParamStr(2),0);
  Mode := ParamStr(3);
  if (Port<1) or (Port>65535) then Halt(2);
  O := Default(TSmtpOptions);
  O.Host := 'localhost';
  O.EhloName := 'fixture.invalid';
  O.Port := Word(Port);
  O.CaFile := RawByteString(ParamStr(4));
  O.BudgetMs := 3000;
  if Mode='implicit' then O.TlsMode := tlsImplicit
  else if Mode='starttls' then O.TlsMode := tlsStartRequired
  else Halt(2);
  if (Action<>'probe') and (Action<>'send') and (Action<>'invalid') then Halt(2);
  M := Default(TSmtpMessage);
  M.Sender := 'sender@fixture.invalid';
  M.Recipient := 'receiver@fixture.invalid';
  M.MessageId := 'consumer@fixture.invalid';
  M.Subject := 'Consumer example';
  M.Text := 'Plain text';
  M.Html := '<p>Consumer example</p>';
  M.DateUtc := EncodeDate(2026,12,8);
  SetLength(M.Attachments,1);
  M.Attachments[0].FileName := 'example.bin';
  M.Attachments[0].Content := #0#1#2#255;
  if Action='invalid' then M.Subject := 'bad'#13#10'Bcc: injected';
  Ch := TMormotSmtpChannel.Create;
  C := TSmtpClient.Create(Ch);
  try
    if Action='probe' then
    begin
      P := C.Probe(O);
      WriteLn('VERIFIED ',Ord(P.Verified),' CODE ',P.ReplyCode);
      if not P.Verified then ExitCode := 1;
    end
    else
    begin
      O.Auth := authPlain;
      O.UserName := 'fixture-user';
      O.Password := 'fixture-password';
      A := C.Send(O,M);
      WriteLn('OUTCOME ',Ord(A.Outcome),' PHASE ',Ord(A.Phase),' CODE ',A.ReplyCode);
    end;
  finally C.Free; Ch := nil; end;
end.
