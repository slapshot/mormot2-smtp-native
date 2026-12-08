{ Porta I/O bounded e clock di laboratorio; nessuna dipendenza da mORMot2. }
unit mormot.ext.smtp.channel;

{$mode delphi}{$H+}

interface

type
  TSmtpIoStatus = (ioOk, ioTimeout, ioClosed, ioError, ioInvalid);
  ISmtpChannel = interface
    ['{D16BE934-DFE1-4ADB-99C2-A702DC09958F}']
    function Connect(const Host: RawByteString; Port: Word; Deadline: QWord): TSmtpIoStatus;
    function ReadChunk(Deadline: QWord; out Data: RawByteString): TSmtpIoStatus;
    function WriteChunk(const Data: RawByteString; Deadline: QWord): TSmtpIoStatus;
    function UpgradeTls(const Host, CaFile: RawByteString; Deadline: QWord): TSmtpIoStatus;
    procedure Close;
  end;

/// Tempo monotono assoluto in millisecondi; 0 residuo significa scaduto.
function SmtpRemaining(Deadline: QWord): Integer;

implementation

uses SysUtils;

function SmtpRemaining(Deadline: QWord): Integer;
var NowTick, Delta: QWord;
begin
  NowTick := SysUtils.GetTickCount64;
  if Deadline<=NowTick then Exit(0);
  Delta := Deadline-NowTick;
  if Delta>QWord(High(Integer)) then Exit(High(Integer));
  Result := Integer(Delta);
end;

end.
