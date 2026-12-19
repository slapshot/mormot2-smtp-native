{ Preflight nativo del repository: controlli di sorgente, completezza esatta del
  log della suite nativa e autoqualifica del verificatore stesso.

  Sostituisce scripts/preflight.py nel gate nativo zero-Python; preflight.py resta
  nel gate comparativo come riferimento indipendente fino alla review di parità.
  Differenza dichiarata: la compilazione AST dei file Python (compile()) non è
  riproducibile nativamente e non è più un prerequisito del gate nativo; la
  presenza degli oracoli Python conservati è invece verificata nativamente, così
  che la loro cancellazione anticipata venga rilevata senza interprete.

  Nessuna dipendenza da motore regex: i controlli usano scanner espliciti su
  literali, verificati dai self-test positivi e negativi. }
program SmtpPreflight;

{$mode delphi}{$H+}

uses
  cthreads, SysUtils, Classes,
  mormot.core.base, mormot.core.os, mormot.core.test;

const
  SuccessMarker = '! All tests passed successfully.';
  AggregatePrefix = 'Total assertions failed for all test suits:';
  SourceUnitPrefix = 'mormot.ext.smtp.';
  SourceUnitNames: array[0..7] of string = (
    'channel', 'channel.mormot', 'client', 'dns', 'endpoint', 'mime',
    'reply', 'session');
  ForbiddenLiterals: array[0..1] of string = ('/home/', 'native.smtp.');
  ForbiddenDependencies: array[0..3] of string = (
    'mormot.db.', 'mormot.orm.', 'mormot.rest.', 'mormot.soa.');
  AllowedUsesNames: array[0..1] of string = ('sysutils', 'classes');
  AllowedUsesPrefixes: array[0..3] of string = (
    'mormot.core.', 'mormot.net.', 'mormot.lib.', 'mormot.ext.smtp.');
  RetainedOracles: array[0..3] of string = (
    'labs/smtp-01/wire_test.py',
    'labs/smtp-01/tls_test.py',
    'labs/smtp-01/load_test.py',
    'examples/consumer/template/scripts/fixture.py');
  ShellScripts: array[0..1] of string = (
    'scripts/gate.sh', 'scripts/gate-native.sh');

type
  ESmtpPreflight = class(Exception);

  { Verificatore senza stato: ogni metodo riceve la radice o il testo da
    controllare e solleva ESmtpPreflight sul primo difetto, come preflight.py. }
  TSmtpPreflightChecks = class
  public
    class procedure Fail(const Message: string);
    class function ReadText(const Path: string): string;
    class procedure CollectFiles(const Folder, Extension: string;
      Recursive: Boolean; List: TStringList);
    class procedure CheckUnitInventory(const Root: string);
    class procedure CheckForbiddenLiterals(const Root: string);
    class procedure CheckSourceUnitRules(const Root: string);
    class procedure CheckRetainedOracles(const Root: string);
    class procedure CheckShellSyntax(const Root: string);
    class procedure CheckMarkdownLinks(const Root: string);
    class procedure VerifySource(const Root: string);
    class function StripAnsi(const Text: string): string;
    class procedure VerifyNativeLog(const LogText: string);
  end;

  { Autoqualifica del verificatore: controlli positivi e negativi su albero
    sintetico e log sintetico, mai sul repository reale. }
  TSmtpPreflightSelfTests = class(TSynTestCase)
  private
    FRoot: string;
    FSerial: Integer;
    procedure BuildSyntheticTree(const Defect: string);
    procedure RemoveTree(const Folder: string);
    procedure SaveText(const Path, Content: string);
    function ExpectFailure(const Defect, Reason: string; out Detail: string): Boolean;
    function SyntheticLog(WithTiming: Boolean): string;
  published
    procedure ValidNativeLogPasses;
    procedure NativeLogDefectsDetected;
    procedure ValidSourceTreePasses;
    procedure SourceDefectsDetected;
    procedure ShellSyntaxDefectDetected;
  end;

  TSmtpPreflightSuite = class(TSynTestsLogged)
  published
    procedure PreflightInfrastructure;
  end;

function BeginsWith(const S, Prefix: string): Boolean;
begin
  Result := (Length(S) >= Length(Prefix)) and (Copy(S, 1, Length(Prefix)) = Prefix);
end;

function GroupedDecimal(Value: Integer): string;
var
  Digits: string;
  I, Position: Integer;
begin
  Digits := IntToStr(Abs(Value));
  Result := '';
  Position := 0;
  for I := Length(Digits) downto 1 do
  begin
    if (Position > 0) and (Position mod 3 = 0) then
      Result := ',' + Result;
    Result := Digits[I] + Result;
    Inc(Position);
  end;
  if Value < 0 then
    Result := '-' + Result;
end;

function NormalizeSpaces(const S: string): string;
var
  I: Integer;
  Pending: Boolean;
begin
  Result := '';
  Pending := False;
  for I := 1 to Length(S) do
    if S[I] in [' ', #9, #13, #10] then
      Pending := Result <> ''
    else
    begin
      if Pending then
        Result := Result + ' ';
      Pending := False;
      Result := Result + S[I];
    end;
end;

function BeforeDoubleSpace(const S: string): string;
var
  Position: Integer;
begin
  Position := Pos('  ', S);
  if Position = 0 then
    Result := S
  else
    Result := Copy(S, 1, Position - 1);
end;

function Quoted(const S: string): string;
begin
  Result := '''' + S + '''';
end;

{ Attese esatte della suite nativa: stessi label e conteggi di preflight.py.
  Una modifica di copertura deve aggiornare qui e nei test insieme. }
procedure AppendExpectations(List: TStringList; out Total: Integer);

  procedure AddCase(const Ident: string; const Names: array of string;
    const Counts: array of Integer);
  var
    I, Subtotal: Integer;
    AssertionWord: string;
  begin
    if High(Names) <> High(Counts) then
      raise ESmtpPreflight.Create('Inconsistent expectation table');
    Subtotal := 0;
    for I := Low(Names) to High(Names) do
    begin
      if Counts[I] = 1 then
        AssertionWord := 'assertion'
      else
        AssertionWord := 'assertions';
      List.Add('- ' + Names[I] + ': ' + GroupedDecimal(Counts[I]) + ' ' +
        AssertionWord + ' passed');
      Inc(Subtotal, Counts[I]);
    end;
    List.Add('Total failed: 0 / ' + GroupedDecimal(Subtotal) + ' - ' + Ident + ' PASSED');
    Inc(Total, Subtotal);
  end;

begin
  Total := 0;
  AddCase('Smtp tests',
    ['Fragmentation', 'Invalid replies', 'Limits', 'Start tls states',
     'Acceptance boundary', 'Failures', 'Mime validation', 'Endpoint validation'],
    [95, 32, 134, 26, 122, 25, 13, 14]);
  AddCase('Smtp wire fixture tests',
    ['Fragmented greeting and multiline', 'Bad line', 'Oversize', 'Eof mid reply',
     'Slow drip global budget', 'Timeout'],
    [4, 4, 4, 4, 5, 4]);
  AddCase('Smtp wire process tests',
    ['Fragmented greeting and multiline', 'Bad line', 'Oversize', 'Eof mid reply',
     'Slow drip global budget', 'Timeout'],
    [10, 10, 10, 10, 11, 10]);
  AddCase('Smtp client contract tests',
    ['Send accepted matrix', 'Send outcome matrix', 'Auth reject no fallback',
     'Auth only matrix', 'Auth only missing capability', 'Probe matrix',
     'Missing start tls no cleartext', 'Missing auth capability',
     'Auth plain long sasl', 'Invalid mime pre connect',
     'Dns policy mismatch pre connect', 'Client one shot',
     'Options validation pre connect', 'Upgrade failure no fallback',
     'Auth challenge limit', 'Greeting transport faults'],
    [155, 175, 14, 30, 10, 18, 7, 7, 34, 10, 9, 24, 83, 14, 7, 26]);
  List.Add(AggregatePrefix + ' 0 / ' + GroupedDecimal(Total));
  List.Add(SuccessMarker);
end;

class procedure TSmtpPreflightChecks.Fail(const Message: string);
begin
  raise ESmtpPreflight.Create(Message);
end;

class function TSmtpPreflightChecks.ReadText(const Path: string): string;
var
  Content: TStringList;
begin
  if not FileExists(Path) then
    Fail('Missing file: ' + Path);
  Content := TStringList.Create;
  try
    Content.LoadFromFile(Path);
    Result := Content.Text;
  finally
    Content.Free;
  end;
end;

class procedure TSmtpPreflightChecks.CollectFiles(const Folder, Extension: string;
  Recursive: Boolean; List: TStringList);
var
  Search: TSearchRec;
  Path: string;
begin
  if not DirectoryExists(Folder) then
    Fail('Missing folder: ' + Folder);
  if FindFirst(IncludeTrailingPathDelimiter(Folder) + '*', faAnyFile, Search) = 0 then
    try
      repeat
        Path := IncludeTrailingPathDelimiter(Folder) + Search.Name;
        if (Search.Attr and faDirectory) <> 0 then
        begin
          if Recursive and (Search.Name <> '.') and (Search.Name <> '..') then
            CollectFiles(Path, Extension, True, List);
        end
        else if (Extension = '') or SameText(ExtractFileExt(Search.Name), Extension) then
          List.Add(Path);
      until FindNext(Search) <> 0;
    finally
      FindClose(Search);
    end;
end;

class procedure TSmtpPreflightChecks.CheckUnitInventory(const Root: string);
var
  Expected, Actual, Files: TStringList;
  I: Integer;
begin
  Expected := TStringList.Create;
  Actual := TStringList.Create;
  Files := TStringList.Create;
  try
    for I := Low(SourceUnitNames) to High(SourceUnitNames) do
      Expected.Add(SourceUnitPrefix + SourceUnitNames[I] + '.pas');
    Expected.Sort;
    CollectFiles(Root + '/src', '.pas', False, Files);
    for I := 0 to Files.Count - 1 do
      Actual.Add(ExtractFileName(Files[I]));
    Actual.Sort;
    if Actual.Text <> Expected.Text then
      Fail('Unexpected unit inventory: got [' + NormalizeSpaces(Actual.Text) +
        '] expected [' + NormalizeSpaces(Expected.Text) + ']');
  finally
    Files.Free;
    Actual.Free;
    Expected.Free;
  end;
end;

class procedure TSmtpPreflightChecks.CheckForbiddenLiterals(const Root: string);
var
  Files: TStringList;
  I, J: Integer;
  Lowered: string;
begin
  Files := TStringList.Create;
  try
    CollectFiles(Root + '/src', '.pas', False, Files);
    CollectFiles(Root + '/labs', '.pas', True, Files);
    CollectFiles(Root + '/labs', '.py', True, Files);
    for I := 0 to Files.Count - 1 do
    begin
      Lowered := LowerCase(ReadText(Files[I]));
      for J := Low(ForbiddenLiterals) to High(ForbiddenLiterals) do
        if Pos(ForbiddenLiterals[J], Lowered) > 0 then
          Fail('Local path or legacy namespace in ' + ExtractFileName(Files[I]));
    end;
  finally
    Files.Free;
  end;
end;

{ Prima occorrenza della parola chiave uses con boundary reali, per non scambiare
  un identificatore o testo che la contenga come sottostringa. }
function FindUsesClause(const Text: string; var Position: Integer;
  out Clause: string): Boolean;
var
  I, Semicolon: Integer;
  Previous: Char;
begin
  Result := False;
  Clause := '';
  I := Position;
  while I <= Length(Text) - 4 do
  begin
    if (LowerCase(Copy(Text, I, 4)) = 'uses') and
       (Text[I + 4] in [' ', #9, #13, #10]) then
    begin
      Previous := Text[I - 1];
      if not (Previous in ['A'..'Z', 'a'..'z', '0'..'9', '_', '.']) then
      begin
        Semicolon := PosEx(';', Text, I + 4);
        if Semicolon > 0 then
        begin
          Clause := Copy(Text, I + 4, Semicolon - I - 4);
          Position := Semicolon + 1;
          Exit(True);
        end;
      end;
    end;
    Inc(I);
  end;
  Position := Length(Text) + 1;
end;

class procedure TSmtpPreflightChecks.CheckSourceUnitRules(const Root: string);
var
  Files, Lines: TStringList;
  I, J, Position: Integer;
  Path, Text, Lowered, Stem, Clause, Name, UnitLine: string;
  Allowed: Boolean;
  K: Integer;
begin
  Files := TStringList.Create;
  Lines := TStringList.Create;
  try
    CollectFiles(Root + '/src', '.pas', False, Files);
    for I := 0 to Files.Count - 1 do
    begin
      Path := Files[I];
      Stem := LowerCase(ChangeFileExt(ExtractFileName(Path), ''));
      Text := ReadText(Path);
      Lowered := LowerCase(Text);
      for J := Low(ForbiddenDependencies) to High(ForbiddenDependencies) do
        if Pos(ForbiddenDependencies[J], Lowered) > 0 then
          Fail('Unexpected dependency in ' + ExtractFileName(Path));
      Lines.Text := Text;
      UnitLine := '';
      for J := 0 to Lines.Count - 1 do
        if BeginsWith(NormalizeSpaces(LowerCase(Trim(Lines[J]))), 'unit ') then
        begin
          UnitLine := NormalizeSpaces(Trim(LowerCase(Lines[J])));
          Break;
        end;
      if (UnitLine <> 'unit ' + Stem + ';') and
         (UnitLine <> 'unit ' + Stem + ' ;') then
        Fail('Unit/file mismatch: ' + ExtractFileName(Path) + ' declares [' + UnitLine + ']');
      Position := 1;
      while FindUsesClause(Text, Position, Clause) do
      begin
        Lines.Text := StringReplace(Clause, ',', #10, [rfReplaceAll]);
        for J := 0 to Lines.Count - 1 do
        begin
          Name := LowerCase(Trim(NormalizeSpaces(Lines[J])));
          if Name = '' then
            Continue;
          Allowed := False;
          for K := Low(AllowedUsesNames) to High(AllowedUsesNames) do
            if Name = AllowedUsesNames[K] then
              Allowed := True;
          for K := Low(AllowedUsesPrefixes) to High(AllowedUsesPrefixes) do
            if BeginsWith(Name, AllowedUsesPrefixes[K]) then
              Allowed := True;
          if not Allowed then
            Fail('Unexpected uses dependency in ' + ExtractFileName(Path) + ': ' + Name);
        end;
      end;
    end;
  finally
    Lines.Free;
    Files.Free;
  end;
end;

class procedure TSmtpPreflightChecks.CheckRetainedOracles(const Root: string);
var
  I: Integer;
  Path: string;
begin
  for I := Low(RetainedOracles) to High(RetainedOracles) do
  begin
    Path := Root + '/' + RetainedOracles[I];
    if not FileExists(Path) then
      Fail('Retained Python oracle missing: ' + RetainedOracles[I]);
    if Trim(ReadText(Path)) = '' then
      Fail('Retained Python oracle empty: ' + RetainedOracles[I]);
  end;
end;

class procedure TSmtpPreflightChecks.CheckShellSyntax(const Root: string);
var
  I, Code: Integer;
  Path: RawUtf8;
  Process: TExternalProcess;
begin
  for I := Low(ShellScripts) to High(ShellScripts) do
  begin
    if not FileExists(Root + '/' + ShellScripts[I]) then
      Fail('Missing shell script: ' + ShellScripts[I]);
    Path := RawUtf8(Root + '/' + ShellScripts[I]);
    Process := TExternalProcess.Create;
    try
      if not Process.Start(['bash', '-n', Path], '', '', RUN_PROCESS) then
        Fail('Cannot execute bash -n on ' + ShellScripts[I]);
      Code := Process.WaitFor(30000);
      if Code <> 0 then
        Fail('Shell syntax error in ' + ShellScripts[I] + ' (exit ' + IntToStr(Code) +
          '): ' + Trim(string(Process.ReadAvailable)));
    finally
      Process.Free;
    end;
  end;
end;

class procedure TSmtpPreflightChecks.CheckMarkdownLinks(const Root: string);
var
  Files: TStringList;
  I, Cursor, Open, Closing: Integer;
  Text, Target, Resolved, RootPrefix: string;
begin
  Files := TStringList.Create;
  try
    CollectFiles(Root, '.md', False, Files);
    CollectFiles(Root + '/docs', '.md', True, Files);
    RootPrefix := IncludeTrailingPathDelimiter(ExpandFileName(Root));
    for I := 0 to Files.Count - 1 do
    begin
      Text := ReadText(Files[I]);
      Cursor := 1;
      while Cursor < Length(Text) do
      begin
        Open := PosEx('](', Text, Cursor);
        if Open = 0 then
          Break;
        Closing := PosEx(')', Text, Open + 2);
        if Closing = 0 then
          Break;
        Target := Copy(Text, Open + 2, Closing - Open - 2);
        Cursor := Closing + 1;
        if Pos('#', Target) > 0 then
          Target := Copy(Target, 1, Pos('#', Target) - 1);
        if (Target = '') or (Pos('://', Target) > 0) or BeginsWith(Target, 'mailto:') then
          Continue;
        if Pos('%', Target) > 0 then
          // Nessuna decodifica percent: meglio un falso rosso che un link rotto
          // non rilevato; preflight.py usava urllib.parse.unquote.
          Fail('Percent-encoded link target not supported natively in ' +
            ExtractFileName(Files[I]) + ': ' + Target);
        Resolved := ExpandFileName(ExtractFilePath(Files[I]) + Target);
        if not BeginsWith(Resolved, RootPrefix) then
          Fail('Link escaping repository in ' + ExtractFileName(Files[I]) + ': ' + Target);
        if not FileExists(Resolved) then
          Fail('Broken local link in ' + ExtractFileName(Files[I]) + ': ' + Target);
      end;
    end;
  finally
    Files.Free;
  end;
end;

class procedure TSmtpPreflightChecks.VerifySource(const Root: string);
begin
  if not DirectoryExists(Root) then
    Fail('Missing repository root: ' + Root);
  CheckUnitInventory(Root);
  CheckForbiddenLiterals(Root);
  CheckSourceUnitRules(Root);
  CheckRetainedOracles(Root);
  CheckShellSyntax(Root);
  CheckMarkdownLinks(Root);
end;

class function TSmtpPreflightChecks.StripAnsi(const Text: string): string;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(Text) do
  begin
    if (Text[I] = #27) and (I < Length(Text)) and (Text[I + 1] = '[') then
    begin
      Inc(I, 2);
      // Sequenza CSI: il byte finale è in '@'..'~', gli intermedi sono minori.
      while (I <= Length(Text)) and not (Text[I] in ['@'..'~']) do
        Inc(I);
      Inc(I);
      Continue;
    end;
    Result := Result + Text[I];
    Inc(I);
  end;
end;

class procedure TSmtpPreflightChecks.VerifyNativeLog(const LogText: string);
var
  Lines, Found, Expected: TStringList;
  I, Total: Integer;
  Line, Actual: string;
begin
  Lines := TStringList.Create;
  Found := TStringList.Create;
  Expected := TStringList.Create;
  try
    Lines.Text := StripAnsi(LogText);
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Trim(Lines[I]);
      if BeginsWith(Line, '- ') or BeginsWith(Line, 'Total failed:') then
        Found.Add(BeforeDoubleSpace(Line))
      else if BeginsWith(Line, AggregatePrefix) then
        Found.Add(NormalizeSpaces(Line))
      else if BeginsWith(Line, '!') then
      begin
        if Line <> SuccessMarker then
          Fail('Native failure: ' + Line);
        Found.Add(Line);
      end;
    end;
    AppendExpectations(Expected, Total);
    for I := 0 to Expected.Count - 1 do
    begin
      if I < Found.Count then
        Actual := Found[I]
      else
        Actual := '(missing)';
      if Actual <> Expected[I] then
        Fail('Expected native result ' + Quoted(Expected[I]) + ', got ' + Quoted(Actual));
    end;
    if Found.Count <> Expected.Count then
      Fail('Extra native result records: ' + IntToStr(Found.Count) +
        ' instead of ' + IntToStr(Expected.Count));
  finally
    Expected.Free;
    Found.Free;
    Lines.Free;
  end;
end;

{ --------------------------------------------------------------------------- }

procedure TSmtpPreflightSelfTests.SaveText(const Path, Content: string);
begin
  ForceDirectories(ExtractFilePath(Path));
  if not FileFromString(RawByteString(Content), RawUtf8(Path)) then
    raise ESmtpPreflight.Create('Cannot write ' + Path);
end;

procedure TSmtpPreflightSelfTests.RemoveTree(const Folder: string);
var
  Search: TSearchRec;
  Path: string;
begin
  if not DirectoryExists(Folder) then
    Exit;
  if FindFirst(IncludeTrailingPathDelimiter(Folder) + '*', faAnyFile, Search) = 0 then
    try
      repeat
        Path := IncludeTrailingPathDelimiter(Folder) + Search.Name;
        if (Search.Attr and faDirectory) <> 0 then
        begin
          if (Search.Name <> '.') and (Search.Name <> '..') then
            RemoveTree(Path);
        end
        else
          SysUtils.DeleteFile(Path);
      until FindNext(Search) <> 0;
    finally
      FindClose(Search);
    end;
  RemoveDir(Folder);
end;

{ Albero sintetico minimo ma completo: otto unit di prodotto, un lab Pascal, i
  quattro oracoli Python conservati, due script di gate e un documento con link.
  Defect seleziona il difetto iniettato; 'none' produce il controllo sano. }
procedure TSmtpPreflightSelfTests.BuildSyntheticTree(const Defect: string);
var
  I: Integer;
  Name, UnitText: string;
begin
  Inc(FSerial);
  FRoot := IncludeTrailingPathDelimiter(
    IncludeTrailingPathDelimiter(GetTempDir) + 'smtp-preflight-selftest-' +
    IntToStr(SysUtils.GetTickCount64) + '-' + IntToStr(FSerial));
  RemoveTree(FRoot);
  for I := Low(SourceUnitNames) to High(SourceUnitNames) do
  begin
    Name := SourceUnitPrefix + SourceUnitNames[I];
    UnitText := 'unit ' + Name + ';' + #10 + '{$mode delphi}' + #10 +
      'interface' + #10 + 'uses SysUtils, mormot.core.base;' + #10 +
      'implementation' + #10 + 'end.' + #10;
    if (Defect = 'unit-mismatch') and (I = 0) then
      UnitText := StringReplace(UnitText, 'unit ' + Name + ';', 'unit other.name;', []);
    if (Defect = 'unexpected-uses') and (I = 0) then
      UnitText := StringReplace(UnitText, 'uses SysUtils, mormot.core.base;',
        'uses SysUtils, mormot.core.base, fpjson;', []);
    if (Defect = 'orm-dependency') and (I = 0) then
      UnitText := StringReplace(UnitText, 'uses SysUtils, mormot.core.base;',
        'uses SysUtils, mormot.orm.core;', []);
    if (Defect = 'bad-inventory') and (I = High(SourceUnitNames)) then
      Continue;
    SaveText(FRoot + 'src/' + Name + '.pas', UnitText);
  end;
  if Defect = 'forbidden-literal' then
    SaveText(FRoot + 'labs/smtp-01/lab.pas',
      'unit lab;' + #10 + '{ /home/somebody }' + #10 + 'interface' + #10 +
      'implementation' + #10 + 'end.' + #10)
  else
    SaveText(FRoot + 'labs/smtp-01/lab.pas',
      'unit lab;' + #10 + 'interface' + #10 + 'implementation' + #10 + 'end.' + #10);
  for I := Low(RetainedOracles) to High(RetainedOracles) do
    if (Defect <> 'missing-oracle') or (I <> Low(RetainedOracles)) then
      SaveText(FRoot + RetainedOracles[I], '# retained oracle' + #10);
  SaveText(FRoot + 'scripts/gate.sh',
    '#!/usr/bin/env bash' + #10 + 'set -Eeuo pipefail' + #10 + 'echo gate' + #10);
  if Defect = 'shell-syntax' then
    SaveText(FRoot + 'scripts/gate-native.sh',
      '#!/usr/bin/env bash' + #10 + 'if then fi' + #10)
  else
    SaveText(FRoot + 'scripts/gate-native.sh',
      '#!/usr/bin/env bash' + #10 + 'set -Eeuo pipefail' + #10 + 'echo native' + #10);
  if Defect = 'broken-link' then
    SaveText(FRoot + 'docs/a.md', '# A' + #10 + '[missing](missing.md)' + #10)
  else
    SaveText(FRoot + 'docs/a.md', '# A' + #10 + '[b](b.md)' + #10);
  SaveText(FRoot + 'docs/b.md', '# B' + #10);
end;

{ Il controllo negativo deve fallire per il motivo previsto: un albero sintetico
  non costruito farebbe sollevare comunque ESmtpPreflight e darebbe un falso
  positivo, quindi la ragione attesa è confrontata con il messaggio. }
function TSmtpPreflightSelfTests.ExpectFailure(const Defect, Reason: string;
  out Detail: string): Boolean;
begin
  BuildSyntheticTree(Defect);
  Result := False;
  Detail := Defect + ': no failure raised';
  try
    try
      TSmtpPreflightChecks.VerifySource(FRoot);
    except
      on E: ESmtpPreflight do
        if Pos(Reason, E.Message) > 0 then
          Result := True
        else
          Detail := Defect + ': unexpected reason [' + E.Message + ']';
    end;
  finally
    RemoveTree(FRoot);
  end;
end;

{ Log sintetico con la forma reale: righe di rumore e tempi dopo ogni record.
  WithTiming=False produce le righe nude, usate come base dei difetti. }
function TSmtpPreflightSelfTests.SyntheticLog(WithTiming: Boolean): string;
var
  Expected: TStringList;
  Total, I: Integer;
  Suffix: string;
begin
  Expected := TStringList.Create;
  try
    AppendExpectations(Expected, Total);
    CheckEqual(Total, 1170, 'aggregate expectation');
    Result := 'Generated with: Free Pascal 3.2.5' + #10 + 'noise' + #10;
    for I := 0 to Expected.Count - 1 do
    begin
      Suffix := '';
      if WithTiming and ((Pos('- ', Expected[I]) = 1) or
         BeginsWith(Expected[I], 'Total failed:')) then
        Suffix := '  12us';
      Result := Result + 'noise' + #10 + Expected[I] + Suffix + #10;
    end;
  finally
    Expected.Free;
  end;
end;

procedure TSmtpPreflightSelfTests.ValidNativeLogPasses;
begin
  TSmtpPreflightChecks.VerifyNativeLog(SyntheticLog(True));
  Check(True, 'plain log accepted');
  // Lo stesso log con colori ANSI deve passare per la stessa strada.
  TSmtpPreflightChecks.VerifyNativeLog(#27'[1;32m' + SyntheticLog(True) + #27'[0m');
  Check(True, 'colored log accepted');
end;

procedure TSmtpPreflightSelfTests.NativeLogDefectsDetected;

  function Detected(const Log: string): Boolean;
  begin
    Result := False;
    try
      TSmtpPreflightChecks.VerifyNativeLog(Log);
    except
      on E: ESmtpPreflight do
        Result := True;
    end;
  end;

var
  Valid: string;
begin
  Valid := SyntheticLog(False);
  Check(Detected(StringReplace(Valid, '- Oversize: 4 assertions passed',
    '- Oversize: 5 assertions passed', [])), 'wrong assertion count');
  Check(Detected(StringReplace(Valid, '- Bad line: 10 assertions passed' + #10, '', [])),
    'missing method');
  Check(Detected(StringReplace(Valid, SuccessMarker,
    '! Some tests FAILED: please correct the code.', [])), 'failure marker');
  Check(Detected(StringReplace(Valid, '- Timeout: 4 assertions passed',
    '!  - Timeout: 1 / 4 FAILED', [])), 'failed method line');
  Check(Detected(Valid + '- Extra: 1 assertion passed' + #10), 'extra record');
  Check(Detected(StringReplace(Valid, 'Total failed: 0 / 61 - Smtp wire process tests PASSED',
    'Total failed: 0 / 60 - Smtp wire process tests PASSED', [])), 'wrong case subtotal');
  Check(Detected(''), 'empty log');
  Check(not Detected(Valid), 'valid log still accepted');
end;

procedure TSmtpPreflightSelfTests.ValidSourceTreePasses;
begin
  BuildSyntheticTree('none');
  try
    // Verifica che lo stimolo sia davvero presente prima di accettare l'albero.
    Check(FileExists(FRoot + 'src/' + SourceUnitPrefix + 'channel.pas'),
      'synthetic tree not built');
    Check(FileExists(FRoot + RetainedOracles[0]), 'synthetic oracle not built');
    TSmtpPreflightChecks.VerifySource(FRoot);
    Check(True, 'synthetic tree accepted');
  finally
    RemoveTree(FRoot);
  end;
end;

procedure TSmtpPreflightSelfTests.SourceDefectsDetected;
var
  Detail: string;
begin
  Check(ExpectFailure('forbidden-literal', 'Local path or legacy namespace', Detail), Detail);
  Check(ExpectFailure('bad-inventory', 'Unexpected unit inventory', Detail), Detail);
  Check(ExpectFailure('unit-mismatch', 'Unit/file mismatch', Detail), Detail);
  Check(ExpectFailure('unexpected-uses', 'Unexpected uses dependency', Detail), Detail);
  Check(ExpectFailure('orm-dependency', 'Unexpected dependency in', Detail), Detail);
  Check(ExpectFailure('broken-link', 'Broken local link', Detail), Detail);
  Check(ExpectFailure('missing-oracle', 'Retained Python oracle missing', Detail), Detail);
end;

procedure TSmtpPreflightSelfTests.ShellSyntaxDefectDetected;
var
  Detail: string;
begin
  Check(ExpectFailure('shell-syntax', 'Shell syntax error', Detail), Detail);
end;

procedure TSmtpPreflightSuite.PreflightInfrastructure;
begin
  AddCase(TSmtpPreflightSelfTests);
end;

{ --------------------------------------------------------------------------- }

function RunSelfTest: Integer;
var
  Suite: TSmtpPreflightSuite;
  Passed: Boolean;
  Assertions, Failed: Integer;
begin
  // RunAsConsole interpreta la riga di comando del programma e, su opzione
  // sconosciuta, stampa l'usage con exit 0: il self-test usa l'istanza diretta e
  // richiede un conteggio assertion non nullo, così una suite vuota o filtrata
  // non può risultare in un falso PASS (KB test-suite-qualification, gate 4).
  Suite := TSmtpPreflightSuite.Create('SMTP preflight infrastructure');
  try
    Passed := Suite.Run;
    Assertions := Suite.Assertions;
    Failed := Suite.AssertionsFailed;
  finally
    Suite.Free;
  end;
  WriteLn('preflight self-test assertions: ', Assertions, ' failed: ', Failed);
  if (not Passed) or (Failed <> 0) or (Assertions = 0) then
    Exit(1);
  WriteLn('===== PREFLIGHT SELF-TEST PASS =====');
  Result := 0;
end;

function RunPreflight: Integer;
var
  Root, Mode, Argument: string;
  Index: Integer;
begin
  Result := 0;
  Root := GetCurrentDir;
  Mode := '';
  Argument := '';
  Index := 1;
  while Index <= ParamCount do
  begin
    if ParamStr(Index) = '--root' then
    begin
      if Index = ParamCount then
        Exit(2);
      Inc(Index);
      Root := ExpandFileName(ParamStr(Index));
    end
    else if ParamStr(Index) = '--source' then
      Mode := 'source'
    else if ParamStr(Index) = '--self-test' then
      Mode := 'self-test'
    else if ParamStr(Index) = '--native-log' then
    begin
      if Index = ParamCount then
        Exit(2);
      Inc(Index);
      Mode := 'native-log';
      Argument := ParamStr(Index);
    end
    else
      Exit(2);
    Inc(Index);
  end;
  if Mode = 'source' then
  begin
    TSmtpPreflightChecks.VerifySource(Root);
    WriteLn('===== SOURCE PREFLIGHT PASS =====');
  end
  else if Mode = 'native-log' then
  begin
    TSmtpPreflightChecks.VerifyNativeLog(TSmtpPreflightChecks.ReadText(Argument));
    WriteLn('===== NATIVE COMPLETENESS PASS =====');
  end
  else if Mode = 'self-test' then
    Result := RunSelfTest
  else
    Result := 2;
end;

begin
  try
    ExitCode := RunPreflight;
  except
    on E: Exception do
    begin
      WriteLn(ErrOutput, 'PREFLIGHT FAIL: ' + E.Message);
      ExitCode := 1;
    end;
  end;
end.
