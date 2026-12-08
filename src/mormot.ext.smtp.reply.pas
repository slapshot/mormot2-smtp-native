{ Parser SMTP incrementale bounded, indipendente da socket e applicazione. }
unit mormot.ext.smtp.reply;

{$mode delphi}{$H+}

interface

const
  SMTP_REPLY_LINE_MAX = 512; // CRLF incluso
  SMTP_REPLY_LINES_MAX = 64;
  SMTP_REPLY_CHUNK_MAX = 1024;

type
  TSmtpParseStatus = (psIncomplete, psComplete, psMalformed, psOverflow);
  TSmtpReplyLines = array of RawByteString;
  TSmtpReply = record
    Code: Integer;
    Lines: TSmtpReplyLines; // righe senza CRLF, dati remoti: non loggare
  end;

  /// Un parser per risposta. Dopo complete/error richiede Reset.
  /// Feed restituisce i byte consumati: il chiamante decide sul residuo.
  TSmtpReplyParser = class
  private
    FStatus: TSmtpParseStatus;
    FLine: RawByteString;
    FReply: TSmtpReply;
    procedure FinishLine;
  public
    constructor Create;
    procedure Reset;
    function Feed(const Chunk: RawByteString; out Used: Integer): TSmtpParseStatus;
    function TryGetReply(out Reply: TSmtpReply): Boolean;
    property Status: TSmtpParseStatus read FStatus;
  end;

implementation

constructor TSmtpReplyParser.Create;
begin
  inherited Create;
  Reset;
end;

procedure TSmtpReplyParser.Reset;
begin
  FStatus := psIncomplete;
  FLine := '';
  FReply := Default(TSmtpReply);
end;

procedure TSmtpReplyParser.FinishLine;
var N, Code: Integer; More: Boolean;
begin
  N := Length(FLine)-2; // il chiamante ha verificato CRLF
  if N<3 then begin FStatus := psMalformed; Exit; end;
  if not (FLine[1] in ['2'..'5']) or
     not (FLine[2] in ['0'..'9']) or
     not (FLine[3] in ['0'..'9']) then
  begin FStatus := psMalformed; Exit; end;
  Code := (Ord(FLine[1])-48)*100+(Ord(FLine[2])-48)*10+Ord(FLine[3])-48;
  More := False;
  if N>3 then
  begin
    if not (FLine[4] in [' ','-']) then
    begin FStatus := psMalformed; Exit; end;
    More := FLine[4]='-';
  end;
  if (FReply.Code<>0) and (FReply.Code<>Code) then
  begin FStatus := psMalformed; Exit; end;
  if Length(FReply.Lines)>=SMTP_REPLY_LINES_MAX then
  begin FStatus := psOverflow; Exit; end;
  FReply.Code := Code;
  SetLength(FReply.Lines,Length(FReply.Lines)+1);
  FReply.Lines[High(FReply.Lines)] := Copy(FLine,1,N);
  FLine := '';
  if not More then FStatus := psComplete
  else if Length(FReply.Lines)=SMTP_REPLY_LINES_MAX then
    FStatus := psOverflow; // manca ancora almeno una riga terminale
end;

function TSmtpReplyParser.Feed(const Chunk: RawByteString; out Used: Integer): TSmtpParseStatus;
var C: AnsiChar; N: Integer;
begin
  Used := 0;
  if FStatus<>psIncomplete then Exit(FStatus);
  if Length(Chunk)>SMTP_REPLY_CHUNK_MAX then
  begin FStatus := psOverflow; Exit(FStatus); end;
  while (Used<Length(Chunk)) and (FStatus=psIncomplete) do
  begin
    Inc(Used);
    C := Chunk[Used];
    N := Length(FLine);
    if N>=SMTP_REPLY_LINE_MAX then
    begin FStatus := psOverflow; Break; end;
    if (N>0) and (FLine[N]=#13) then
    begin
      if C<>#10 then begin FStatus := psMalformed; Break; end;
      FLine := FLine+C;
      FinishLine;
    end
    else if C=#10 then
      FStatus := psMalformed
    else if not (C in [#9,#13,#32..#126]) then
      FStatus := psMalformed
    else
    begin
      FLine := FLine+C;
      // Anche una riga senza CRLF deve lasciare spazio al terminatore.
      if ((C<>#13) and (Length(FLine)>SMTP_REPLY_LINE_MAX-2)) or
         ((C=#13) and (Length(FLine)>SMTP_REPLY_LINE_MAX-1)) then
        FStatus := psOverflow;
    end;
  end;
  Result := FStatus;
end;

function TSmtpReplyParser.TryGetReply(out Reply: TSmtpReply): Boolean;
begin
  Reply := Default(TSmtpReply);
  Result := FStatus=psComplete;
  if Result then
  begin
    Reply.Code := FReply.Code;
    // Copia dell'array: il chiamante non può sostituire righe interne.
    Reply.Lines := Copy(FReply.Lines,0,Length(FReply.Lines));
  end;
end;

end.
