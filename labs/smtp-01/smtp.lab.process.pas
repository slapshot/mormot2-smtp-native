{ Esecuzione isolata del binario candidato con report HeapTrc proprio.
  Responsabilità unica: avviare una volta il processo figlio, attenderlo entro un
  budget monotono, raccogliere osservazioni grezze (esito, exit code, output,
  durata, pid, report HeapTrc) e rilasciare le risorse in modo deterministico.
  Le aspettative e le assertion restano nei test: questa unità non giudica.

  API verificata al pin mORMot2 18b2c4628cd520324a22d1b39a57f7cdd1c9d0ff:
  TExternalProcess senza callback OnOutput/OnError, così l'output è accumulato nel
  buffer interno sotto lock e letto dopo l'attesa (KB native-qualification EP-01:
  al pin un'eccezione nel callback troncava l'output mantenendo exit 0); WaitFor
  bounded il cui -1 non garantisce la terminazione, quindi Terminate(0) esplicito
  (EP-04); Free solo dopo la terminazione perché Destroy attende il thread di pump
  senza deadline (EP-02). RUN_PROCESS unisce roStdinNull e roStderrMerge: niente
  stdin e stderr dentro stdout. L'ambiente è minimo ed esplicito, senza
  roEnvAddExisting, così l'HEAPTRC del genitore non è ereditato e il figlio scrive
  il proprio report (verificato con probe isolato al pin). }
unit smtp.lab.process;

{$mode delphi}{$H+}

interface

uses
  mormot.core.base, mormot.core.os;

type
  { Esito osservato dell'esecuzione, distinto dall'exit code del figlio. }
  TSmtpChildOutcome = (coIdle, coStartFailed, coCompleted, coTimeout);

  { Una esecuzione one-shot del binario candidato in un processo isolato.
    Ownership: possiede l'istanza TExternalProcess e scrive i due artefatti del
    caso (<caso>.log e <caso>-heap.log) nella directory di evidenza. }
  TSmtpChildRun = class
  private
    FCaseName: RawUtf8;
    FTimeoutMs: Cardinal;
    FEvidenceDir: RawUtf8;
    FProcess: TExternalProcess;
    FOutcome: TSmtpChildOutcome;
    FExitCode: Int64;
    FElapsedMs: Int64;
    FOutput: RawByteString;
    FHeapReport: RawByteString;
    FHeapReportExists: Boolean;
    FRunningAfterWait: Boolean;
    function ArtifactPath(const Suffix: RawUtf8): RawUtf8;
  public
    constructor Create(const ACaseName: RawUtf8; ATimeoutMs: Cardinal);
    destructor Destroy; override;
    { Avvia l'eseguibile corrente con Arguments. Una sola esecuzione per istanza:
      una seconda chiamata solleva un'eccezione invece di riusare il processo. }
    procedure Execute(const Arguments: array of TRunArg);
    property Outcome: TSmtpChildOutcome read FOutcome;
    property ExitCode: Int64 read FExitCode;
    property ElapsedMs: Int64 read FElapsedMs;
    property Output: RawByteString read FOutput;
    property HeapReport: RawByteString read FHeapReport;
    property HeapReportExists: Boolean read FHeapReportExists;
    property RunningAfterWait: Boolean read FRunningAfterWait;
  end;

{ Descrittori aperti dal processo corrente, inclusa la voce /proc/self/fd usata
  per il conteggio; -1 se non disponibile. Serve al bilancio dei descrittori
  intorno a una prova isolata, non alla diagnosi del tipo di descrittore. }
function ProcessDescriptorCount: Integer;

implementation

uses
  BaseUnix, SysUtils;

const
  { Directory di evidenza del gate; se assente gli artefatti restano nel cwd. }
  EvidenceDirVariable = 'SMTP_EVIDENCE_DIR';

{ Percorso assoluto dell'eseguibile corrente: indipendente da argv[0] e dal cwd.
  FastSetString evita il cast RawUtf8(PAnsiChar), che al pin genera una assign
  AnsiString da puntatore e corrompe lo stack del chiamante. }
function CurrentExecutablePath: RawUtf8;
var
  Buffer: array[0..4095] of AnsiChar;
  Count: TSsize;
begin
  Result := '';
  Count := fpReadLink('/proc/self/exe', @Buffer[0], SizeOf(Buffer) - 1);
  if Count <= 0 then
    raise Exception.Create('Cannot resolve /proc/self/exe');
  FastSetString(Result, @Buffer[0], Count);
end;

function ProcessDescriptorCount: Integer;
var
  Directory: pDir;
  Entry: pDirent;
  Name: string;
begin
  Result := 0;
  Directory := fpOpenDir('/proc/self/fd');
  if Directory = nil then
    Exit(-1);
  try
    repeat
      Entry := fpReadDir(Directory^);
      if Entry = nil then
        Break;
      Name := StrPas(@Entry^.d_name);
      // Il descrittore usato per il conteggio è presente in entrambe le misure.
      if (Name <> '.') and (Name <> '..') then
        Inc(Result);
    until False;
  finally
    fpCloseDir(Directory^);
  end;
end;

constructor TSmtpChildRun.Create(const ACaseName: RawUtf8; ATimeoutMs: Cardinal);
var
  Folder: RawUtf8;
begin
  inherited Create;
  if (ACaseName = '') or (ATimeoutMs = 0) then
    raise Exception.Create('Invalid child run parameters');
  FCaseName := ACaseName;
  FTimeoutMs := ATimeoutMs;
  FOutcome := coIdle;
  FExitCode := -1;
  // Il runner TSynTests esegue SetCurrentDir sulla directory dell'eseguibile
  // prima di ogni caso (mormot.core.test.pas L730 e L1634-1635 al pin): un path
  // relativo finirebbe accanto al binario, non nell'evidenza del gate.
  Folder := RawUtf8(GetEnvironmentVariable(EvidenceDirVariable));
  if Folder <> '' then
    FEvidenceDir := RawUtf8(IncludeTrailingPathDelimiter(string(Folder)));
end;

destructor TSmtpChildRun.Destroy;
begin
  // Destroy di TExternalProcess attende il thread di pump senza deadline: la
  // terminazione è già avvenuta in Execute, naturale o con kill bounded.
  FProcess.Free;
  FProcess := nil;
  inherited Destroy;
end;

function TSmtpChildRun.ArtifactPath(const Suffix: RawUtf8): RawUtf8;
begin
  Result := FEvidenceDir + FCaseName + Suffix;
end;

procedure TSmtpChildRun.Execute(const Arguments: array of TRunArg);
var
  CommandLine: array of TRunArg;
  HeapPath: RawUtf8;
  Environment: RawUtf8;
  Started: Int64;
  Code: Integer;
  I: Integer;
begin
  if FOutcome <> coIdle then
    raise Exception.Create('Child run already executed');
  if FProcess <> nil then
    raise Exception.Create('Child process already owned');
  HeapPath := ArtifactPath('-heap.log');
  mormot.core.os.DeleteFile(HeapPath);
  mormot.core.os.DeleteFile(ArtifactPath('.log'));
  SetLength(CommandLine, Length(Arguments) + 1);
  CommandLine[0] := CurrentExecutablePath;
  for I := 0 to High(Arguments) do
    CommandLine[I + 1] := Arguments[I];
  Environment := 'HEAPTRC=log=' + HeapPath + #0#0;
  FProcess := TExternalProcess.Create;
  // wrkdir = directory di evidenza, come il cwd che wire_test.py passa al figlio.
  if not FProcess.Start(CommandLine, Environment, FEvidenceDir,
    RUN_PROCESS + [roCloseChildren]) then
  begin
    FOutcome := coStartFailed;
    Exit;
  end;
  Started := SysUtils.GetTickCount64;
  Code := FProcess.WaitFor(FTimeoutMs);
  FElapsedMs := SysUtils.GetTickCount64 - Started;
  FRunningAfterWait := FProcess.Running;
  if Code < 0 then
  begin
    // -1 non certifica la terminazione: kill esplicito e bounded prima del Free.
    FOutcome := coTimeout;
    FProcess.Terminate(0);
    FRunningAfterWait := FProcess.Running;
  end
  else
  begin
    FOutcome := coCompleted;
    FExitCode := Code;
  end;
  FOutput := FProcess.ReadAvailable; // stderr unito a stdout da RUN_PROCESS
  if not mormot.core.os.FileFromString(FOutput, ArtifactPath('.log')) then
    raise Exception.Create('Cannot write child output artifact');
  FHeapReportExists := mormot.core.os.FileExists(HeapPath);
  if FHeapReportExists then
    FHeapReport := mormot.core.os.StringFromFile(HeapPath);
end;

end.
