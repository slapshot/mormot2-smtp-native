{ Compositore MIME bounded, senza I/O esterno. Solo mailbox ASCII conservativo.
  Header UTF-8 via RFC 2047, contenuti e allegati via Base64. }
unit mormot.ext.smtp.mime;

{$mode delphi}{$H+}
{$codepage utf8}

interface

uses SysUtils, Classes;

const
  SMTP_MIME_MAX_INPUT = 10*1024*1024;
  SMTP_MIME_MAX_WIRE = 16*1024*1024;
  SMTP_MIME_MAX_ATTACHMENTS = 8;

type
  ESmtpMessage = class(Exception);
  TSmtpAttachment = record
    FileName: RawByteString;
    Content: RawByteString;
  end;
  TSmtpAttachments = array of TSmtpAttachment;
  TSmtpMessage = record
    Sender, SenderName, Recipient, MessageId, Subject, Text, Html: RawByteString;
    DateUtc: TDateTime;
    Attachments: TSmtpAttachments;
  end;

  TMimeComposer = class
  private
    class procedure Put(Stream: TStream; const Data: RawByteString); static;
    class procedure Base64Lines(Stream: TStream; const Data: RawByteString); static;
    class procedure TextPart(Stream: TStream; const Kind, Data: RawByteString); static;
    class procedure Alternative(Stream: TStream; const Boundary: RawByteString;
      const M: TSmtpMessage); static;
  public
    class function Compose(const M: TSmtpMessage): RawByteString; static;
  end;

function ValidMailbox(const S: RawByteString): Boolean;

implementation

uses mormot.core.base, mormot.core.buffers, mormot.core.datetime, mormot.core.unicode;

const CRLF = #13#10;

function ValidMailbox(const S: RawByteString): Boolean;
var I, AtPos, LabelLength: Integer; C: AnsiChar;
begin
  Result := False;
  if (Length(S)<3) or (Length(S)>254) then Exit;
  AtPos := Pos('@',S);
  if (AtPos<2) or (AtPos>65) or (AtPos=Length(S)) then Exit;
  if (S[1]='.') or (S[AtPos-1]='.') or (Pos('..',S)>0) then Exit;
  for I := 1 to AtPos-1 do
    if not (S[I] in ['a'..'z','A'..'Z','0'..'9','.','_','+','-',
      '!','#','$','%','&',#39,'*','/','=','?','^',#96,'{','|','}','~']) then Exit;
  LabelLength := 0;
  for I := AtPos+1 to Length(S) do
  begin
    C := S[I];
    if C='.' then
    begin
      if (LabelLength=0) or (S[I-1]='-') then Exit;
      LabelLength := 0;
    end
    else
    begin
      if not (C in ['a'..'z','A'..'Z','0'..'9','-']) then Exit;
      if (LabelLength=0) and (C='-') then Exit;
      Inc(LabelLength);
      if LabelLength>63 then Exit;
    end;
  end;
  Result := (LabelLength>0) and (S[Length(S)]<>'-');
end;

function ValidFileName(const S: RawByteString): Boolean;
var I: Integer;
begin
  Result := False;
  if (Length(S)=0) or (Length(S)>100) or (S='.') or (S='..') then Exit;
  for I := 1 to Length(S) do
    if not (S[I] in ['a'..'z','A'..'Z','0'..'9',' ','_','-','.']) then Exit;
  Result := True;
end;

procedure Validate(const M: TSmtpMessage);
var I: Integer; Total: Int64;
begin
  if not ValidMailbox(M.Sender) or not ValidMailbox(M.Recipient) or
     not ValidMailbox(M.MessageId) then raise ESmtpMessage.Create('Invalid mailbox or message-id');
  // Optional display name, a single RFC 2047 encoded-word (45 UTF-8 bytes).
  if (Length(M.SenderName)>45) or
     ((M.SenderName<>'') and not IsValidUtf8(M.SenderName)) then
    raise ESmtpMessage.Create('Invalid sender name');
  for I := 1 to Length(M.SenderName) do
    if (Ord(M.SenderName[I])<32) or (Ord(M.SenderName[I])=127) then
      raise ESmtpMessage.Create('Invalid sender name control');
  // Un encoded-word RFC 2047 di max 72 caratteri; niente splitting UTF-8.
  if (Length(M.Subject)=0) or (Length(M.Subject)>45) or
     (Pos(#13,M.Subject)>0) or (Pos(#10,M.Subject)>0) or (Pos(#0,M.Subject)>0) then
    raise ESmtpMessage.Create('Invalid subject');
  for I := 1 to Length(M.Subject) do
    if (Ord(M.Subject[I])<32) or (Ord(M.Subject[I])=127) then
      raise ESmtpMessage.Create('Invalid subject control');
  if not IsValidUtf8(M.Subject) or
     ((M.Text<>'') and not IsValidUtf8(M.Text)) or
     ((M.Html<>'') and not IsValidUtf8(M.Html)) or
     (Pos(#0,M.Text)>0) or (Pos(#0,M.Html)>0) then
    raise ESmtpMessage.Create('Invalid UTF-8 content');
  if (M.DateUtc<EncodeDate(1900,1,1)) or (M.DateUtc>=EncodeDate(9999,12,31)+1) or ((M.Text='') and (M.Html='')) or
     (Length(M.Attachments)>SMTP_MIME_MAX_ATTACHMENTS) or
     (Length(M.Text)>65536) or (Length(M.Html)>65536) then
    raise ESmtpMessage.Create('Invalid message bounds');
  Total := Int64(Length(M.Text))+Length(M.Html);
  for I := 0 to High(M.Attachments) do
  begin
    if not ValidFileName(M.Attachments[I].FileName) then
      raise ESmtpMessage.Create('Invalid attachment filename');
    Inc(Total,Length(M.Attachments[I].Content));
    if Total>SMTP_MIME_MAX_INPUT then raise ESmtpMessage.Create('Message too large');
  end;
end;

class procedure TMimeComposer.Put(Stream: TStream; const Data: RawByteString);
begin
  if Stream.Size+Length(Data)>SMTP_MIME_MAX_WIRE then
    raise ESmtpMessage.Create('MIME wire limit');
  if Data<>'' then Stream.WriteBuffer(Data[1],Length(Data));
end;

class procedure TMimeComposer.Base64Lines(Stream: TStream; const Data: RawByteString);
var I,N: Integer;
begin
  // 57 byte -> 76 caratteri Base64; niente buffer Base64 dell'intero allegato.
  I := 1;
  while I<=Length(Data) do
  begin
    N := Length(Data)-I+1;
    if N>57 then N := 57;
    Put(Stream,RawByteString(BinToBase64(Copy(Data,I,N)))+CRLF);
    Inc(I,N);
  end;
end;

class procedure TMimeComposer.TextPart(Stream: TStream; const Kind, Data: RawByteString);
begin
  Put(Stream,'Content-Type: text/'+Kind+'; charset=UTF-8'+CRLF+
    'Content-Transfer-Encoding: base64'+CRLF+CRLF);
  Base64Lines(Stream,Data);
end;

class procedure TMimeComposer.Alternative(Stream: TStream; const Boundary: RawByteString;
  const M: TSmtpMessage);
begin
  if (M.Text<>'') and (M.Html<>'') then
  begin
    Put(Stream,'Content-Type: multipart/alternative;'+CRLF+
      ' boundary="'+Boundary+'"'+CRLF+CRLF+'--'+Boundary+CRLF);
    TextPart(Stream,'plain',M.Text);
    Put(Stream,'--'+Boundary+CRLF);
    TextPart(Stream,'html',M.Html);
    Put(Stream,'--'+Boundary+'--'+CRLF);
  end
  else if M.Html<>'' then TextPart(Stream,'html',M.Html)
  else TextPart(Stream,'plain',M.Text);
end;

class function TMimeComposer.Compose(const M: TSmtpMessage): RawByteString;
const
  // Base64 non contiene '-' né '_': collisione impossibile con body encodati.
  Mixed = 'native_smtp_mixed_01';
  Alt = 'native_smtp_alt_01';
var Stream: TMemoryStream; I: Integer;
begin
  Validate(M);
  Stream := TMemoryStream.Create;
  try
    if M.SenderName<>'' then
      Put(Stream,'From:'+CRLF+' =?UTF-8?B?'+RawByteString(BinToBase64(M.SenderName))+'?='+CRLF+' <'+M.Sender+'>'+CRLF)
    else Put(Stream,'From: <'+M.Sender+'>'+CRLF);
    Put(Stream,'To: <'+M.Recipient+'>'+CRLF+
      'Message-ID: <'+M.MessageId+'>'+CRLF+
      'Date: '+RawByteString(DateTimeToHttpDate(M.DateUtc,'+0000'))+CRLF+
      'Subject:'+CRLF+' =?UTF-8?B?'+RawByteString(BinToBase64(M.Subject))+'?='+CRLF+
      'MIME-Version: 1.0'+CRLF);
    if Length(M.Attachments)>0 then
    begin
      Put(Stream,'Content-Type: multipart/mixed;'+CRLF+' boundary="'+Mixed+'"'+CRLF+
        CRLF+'--'+Mixed+CRLF);
      Alternative(Stream,Alt,M);
      for I := 0 to High(M.Attachments) do
      begin
        Put(Stream,'--'+Mixed+CRLF+'Content-Type: application/octet-stream'+CRLF+
          'Content-Disposition: attachment;'+CRLF+' filename="'+M.Attachments[I].FileName+'"'+CRLF+
          'Content-Transfer-Encoding: base64'+CRLF+CRLF);
        Base64Lines(Stream,M.Attachments[I].Content);
      end;
      Put(Stream,'--'+Mixed+'--'+CRLF);
    end
    else Alternative(Stream,Alt,M);
    SetLength(Result,Stream.Size);
    if Stream.Size>0 then Move(Stream.Memory^,Result[1],Stream.Size);
  finally
    Stream.Free;
  end;
end;

end.
