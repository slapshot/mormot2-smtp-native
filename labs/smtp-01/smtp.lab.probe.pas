{ Wire probe condiviso dal runner CLI e dalla suite nativa: nessuna
  dipendenza TLS o di delivery, solo parser, canale e risposte scriptate. }
unit smtp.lab.probe;

{$mode delphi}{$H+}

interface

/// Esegue due fasi (greeting 220, EHLO 250) con budget monotono.
/// Restituisce testo diagnostico senza dati remoti arbitari.
function RunWireProbe(Port, Budget: Integer; out Output: RawByteString): Integer;

implementation

uses SysUtils, mormot.ext.smtp.channel, mormot.ext.smtp.channel.mormot,
  mormot.ext.smtp.reply;

procedure AppendLine(var Output: RawByteString; const Line: RawByteString);
begin
  Output := Output+Line+#10;
end;

function RunWireProbe(Port, Budget: Integer; out Output: RawByteString): Integer;
var Channel: ISmtpChannel; P: TSmtpReplyParser; R: TSmtpReply;
    Data: RawByteString; N, Phase: Integer; Deadline: QWord;
    Io: TSmtpIoStatus; Status: TSmtpParseStatus;
begin
  Output := '';
  Result := 1;
  if (Port<1) or (Port>65535) or (Budget<1) or (Budget>10000) then Exit;
  Channel := TMormotSmtpChannel.Create;
  P := TSmtpReplyParser.Create;
  try
    Deadline := SysUtils.GetTickCount64+QWord(Budget);
    Io := Channel.Connect('localhost',Word(Port),Deadline);
    if Io<>ioOk then
    begin
      AppendLine(Output,'IO '+RawByteString(IntToStr(Ord(Io))));
      Exit;
    end;
    for Phase := 0 to 1 do
    begin
      P.Reset;
      repeat
        Io := Channel.ReadChunk(Deadline,Data);
        if Io<>ioOk then
        begin
          AppendLine(Output,'IO '+RawByteString(IntToStr(Ord(Io))));
          Exit;
        end;
        Status := P.Feed(Data,N);
        if (N<>Length(Data)) or (Status in [psMalformed,psOverflow]) then
        begin
          AppendLine(Output,'PARSE_ERROR');
          Exit;
        end;
      until Status=psComplete;
      if not P.TryGetReply(R) then Exit;
      AppendLine(Output,'REPLY '+RawByteString(IntToStr(R.Code)));
      if Phase=0 then
      begin
        if R.Code<>220 then Exit;
        if Channel.WriteChunk('EHLO fixture.invalid'#13#10,Deadline)<>ioOk then Exit;
      end
      else if R.Code<>250 then Exit;
    end;
    AppendLine(Output,'PROBE_OK');
    Result := 0;
  finally
    P.Free;
    Channel.Close;
    Channel := nil;
  end;
end;

end.
