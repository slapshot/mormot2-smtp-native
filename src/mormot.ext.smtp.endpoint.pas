{ Pure endpoint validation: DNS identity and numeric egress are distinct. }
unit mormot.ext.smtp.endpoint;
{$mode delphi}{$H+}
interface
function ValidSmtpHost(const S: RawByteString): Boolean;
function ValidSmtpIPv4(const S: RawByteString; LabMode: Boolean): Boolean;
implementation
function ValidSmtpHost(const S: RawByteString): Boolean;
var I,N: Integer; HasAlpha: Boolean;
begin
  Result := False;
  if (Length(S)=0) or (Length(S)>253) then Exit;
  N := 0;
  HasAlpha := False;
  for I := 1 to Length(S) do
    case S[I] of
      '.': begin
        if (N=0) or (S[I-1]='-') then Exit;
        N := 0;
      end;
      'a'..'z','A'..'Z','0'..'9','-': begin
        if (N=0) and (S[I]='-') then Exit;
        if S[I] in ['a'..'z','A'..'Z'] then HasAlpha := True;
        Inc(N);
        if N>63 then Exit;
      end;
    else Exit;
    end;
  Result := HasAlpha and (N>0) and (S[Length(S)]<>'-');
end;
function ValidSmtpIPv4(const S: RawByteString; LabMode: Boolean): Boolean;
var I,Part,N,D: Integer; Octets: array[0..3] of Integer;
begin
  Result := False;
  if LabMode then Exit(S='127.0.0.1');
  Part := 0; N := 0; D := 0;
  for I := 1 to Length(S) do
    if S[I]='.' then
    begin
      if (D=0) or (Part>=3) then Exit;
      Octets[Part] := N;
      Inc(Part); N := 0; D := 0;
    end
    else
    begin
      if not (S[I] in ['0'..'9']) then Exit;
      if (D>0) and (N=0) then Exit; // canonical decimal, no octal aliases
      N := N*10+Ord(S[I])-Ord('0');
      Inc(D);
      if (D>3) or (N>255) then Exit;
    end;
  if (Part<>3) or (D=0) then Exit;
  Octets[3] := N;
  // Private LAN may be intentionally approved. Never permit loopback,
  // unspecified, link-local/metadata, multicast or reserved high ranges.
  Result := (Octets[0]<>0) and (Octets[0]<>127) and (Octets[0]<224) and
    not ((Octets[0]=169) and (Octets[1]=254));
end;
end.
