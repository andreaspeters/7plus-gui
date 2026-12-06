unit u7plus;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  T7PlusHeader = record
    PartNo: Integer;
    PartCount: Integer;
    BinBytes: Integer;
    BlockLines: Integer;
    Name: string;
  end;

  TPartEntry = record
    Path: string;
    Name: string;
    PartNo: Integer;
    Missing: Boolean;
  end;
  TPartEntries = array of TPartEntry;

function FindStartLine(const Lines: TStringArray): Integer;
function ParseHeader(const Line: RawByteString; out H: T7PlusHeader): Boolean;
function LineCrcValid(const Line: RawByteString): Boolean;
function Crc2Valid(const Line: RawByteString): Boolean;
function RebuildLine(var Line: RawByteString): Boolean;
function DecodeCodeLine(const Line: RawByteString; ACount: Integer): TBytes;
function DecodePart(const Lines: TStringArray; AStart: Integer;
  ABinBytes, ABlockLines, APartNo, APartCount: Integer): TBytes;

function EncodeCodeLine(const Data: TBytes; ALineNo: Integer): RawByteString;
function EncodeHeader(APartNo, APartCount, ABinBytes, ABlockLines: Integer;
  const AName: string): RawByteString;
function EncodeParts(const Data: TBytes; ABlockLines: Integer;
  const AName: string): TStringArray;

function Is7PlusFile(const Path: string): Boolean;
function FindPartFiles(const FirstPath: string): TStringArray;
function FindPartEntries(const FirstPath: string): TPartEntries;
function ReadTextLines(const Path: string): TStringArray;
function DecodeFiles(const Paths: TStringArray; out Data: TBytes;
  out AName: string): Boolean;
function EncodeToFile(const Data: TBytes; ABlockLines: Integer;
  const AName, AOutDir: string): Integer;
var
  LastRebuiltLines: Integer;
function RepairParts(const Paths: TStringArray; const OutDir: string): Integer;
function ExtractParts(const LogPath, OutDir: string): Integer;
function JoinParts(const Paths: TStringArray; const OutPath: string): Boolean;
procedure WriteLinesToFile(const Path: string; const Lines: TStringArray);
function GenerateErrorReport(const Paths: TStringArray; const OutPath: string): Boolean;
function GenerateCorrection(const ErrPath, OriginalPath, OutPath: string): Boolean;
function ApplyCorrection(const Paths: TStringArray; const CorPath: string): Boolean;
function CorrectionFromErr(const ErrPath, OutPath: string): Boolean;

implementation

var
  DecodeTable: array[0..255] of Byte;
  CodeTable: array[0..215] of Byte;
  CrcTable: array[0..255] of Word;

procedure InitTables;
const
  Remainders: array[0..7] of Word =
    ($9188, $48C4, $2462, $1231, $8108, $4084, $2042, $1021);
var
  i, m: Integer;
  r, mask: Word;
  j: Integer;
begin
  for i := 0 to 255 do DecodeTable[i] := 255;
  j := 0;
  for i := $21 to $29 do begin DecodeTable[i] := j; Inc(j); end;
  for i := $2B to $7E do begin DecodeTable[i] := j; Inc(j); end;
  for i := $80 to $90 do begin DecodeTable[i] := j; Inc(j); end;
  DecodeTable[$92] := j; Inc(j);
  for i := $94 to $FC do begin DecodeTable[i] := j; Inc(j); end;
  for i := 0 to 215 do
    if i < j then CodeTable[i] := i; // filled below from the alphabet
  j := 0;
  for i := $21 to $29 do begin CodeTable[j] := i; Inc(j); end;
  for i := $2B to $7E do begin CodeTable[j] := i; Inc(j); end;
  for i := $80 to $90 do begin CodeTable[j] := i; Inc(j); end;
  CodeTable[j] := $92; Inc(j);
  for i := $94 to $FC do begin CodeTable[j] := i; Inc(j); end;

  for i := 0 to 255 do
  begin
    r := 0;
    mask := $0080;
    for m := 0 to 7 do
    begin
      if (i and mask) <> 0 then r := r xor Remainders[m];
      mask := mask shr 1;
    end;
    CrcTable[i] := r;
  end;
end;

function CrcCalc(ACrc: Word; AByte: Byte): Word; inline;
begin
  Result := CrcTable[ACrc shr 8] xor ((ACrc and $FF) shl 8 or AByte);
end;

function FindStartLine(const Lines: TStringArray): Integer;
var i: Integer;
begin
  Result := -1;
  for i := 0 to High(Lines) do
    if Copy(Lines[i], 1, 8) = ' go_7+. ' then Exit(i);
end;

function NextToken(const S: RawByteString; var Pos: Integer): RawByteString;
begin
  Result := '';
  while (Pos <= Length(S)) and (S[Pos] = ' ') do Inc(Pos);
  while (Pos <= Length(S)) and (S[Pos] <> ' ') do
  begin
    Result := Result + S[Pos];
    Inc(Pos);
  end;
end;

function ParseHeader(const Line: RawByteString; out H: T7PlusHeader): Boolean;
var
  Pos: Integer;
  T: array[0..6] of RawByteString;
  i: Integer;
begin
  Result := False;
  FillChar(H, SizeOf(H), 0);
  if Copy(Line, 1, 8) <> ' go_7+. ' then Exit;
  Pos := 9;
  for i := 0 to 6 do T[i] := NextToken(Line, Pos);
  if (T[1] <> 'of') or (T[0] = '') or (T[2] = '') or (T[3] = '') or
     (T[4] = '') or (T[6] = '') then Exit;
  H.PartNo := StrToIntDef(T[0], 0);
  H.PartCount := StrToIntDef(T[2], 0);
  H.BinBytes := StrToIntDef(T[4], 0);
  H.BlockLines := StrToIntDef('$' + T[6], 0);
  H.Name := string(T[3]);
  Result := (H.PartNo > 0) and (H.PartCount > 0) and (H.BinBytes > 0) and
            (H.BlockLines > 0);
end;

function LineCrcValid(const Line: RawByteString): Boolean;
var
  i: Integer;
  Calc, Stored: LongWord;
begin
  Result := False;
  if Length(Line) < 67 then Exit;
  Calc := 0;
  for i := 1 to 64 do Calc := CrcCalc(Calc, Byte(Line[i]));
  Calc := Calc and $3FFF;
  Stored := LongWord(DecodeTable[Byte(Line[67])]) * $B640 +
            LongWord(DecodeTable[Byte(Line[66])]) * $D8 +
            LongWord(DecodeTable[Byte(Line[65])]);
  Stored := Stored and $3FFF;
  Result := Calc = Stored;
end;

function Crc2Valid(const Line: RawByteString): Boolean;
var
  C, Stored: Word;
  i: Integer;
begin
  Result := False;
  if Length(Line) < 69 then Exit;
  C := 0;
  for i := 67 downto 1 do C := CrcCalc(C, Byte(Line[i]));
  C := C and $7FFF;
  Stored := Word(DecodeTable[Byte(Line[69])]) * 216 +
            Word(DecodeTable[Byte(Line[68])]);
  Result := C = Stored;
end;

function RebuildLine(var Line: RawByteString): Boolean;
var
  L, j, k, Mode: Integer;
  Candidate, Original: RawByteString;
begin
  Result := False;
  Original := Line;
  L := Length(Line);
  if L = 68 then Mode := 1       { a character was lost }
  else if L = 69 then Mode := 2  { a character was replaced }
  else if L = 70 then Mode := 3  { a character was inserted }
  else Exit;
  for j := 0 to 66 do
    for k := 0 to 215 do
    begin
      case Mode of
        1:
          begin
            if j > Length(Original) then Continue;
            Candidate := Copy(Original, 1, j) + AnsiChar(CodeTable[k]) +
                         Copy(Original, j + 1, Length(Original) - j);
          end;
        2:
          begin
            Candidate := Original;
            if (j + 1) > Length(Candidate) then Continue;
            Candidate[j + 1] := AnsiChar(CodeTable[k]);
          end;
        3:
          begin
            if (j + 2) > Length(Original) + 1 then Continue;
            Candidate := Copy(Original, 1, j) +
                         Copy(Original, j + 2, Length(Original) - j - 1);
          end;
      else
        Continue;
      end;
      if Length(Candidate) <> 69 then Continue;
      if Crc2Valid(Candidate) and LineCrcValid(Candidate) then
      begin
        Line := Candidate;
        Exit(True);
      end;
    end;
end;

function DecodeCodeLine(const Line: RawByteString; ACount: Integer): TBytes;
var
  After: array[0..15] of QWord;
  g, i, k, Half, j: Integer;
begin
  SetLength(Result, 0);
  if Length(Line) < 64 then Exit;
  for g := 0 to 15 do
  begin
    After[g] := 0;
    for i := 3 downto 0 do
      After[g] := After[g] * 216 + DecodeTable[Byte(Line[g * 4 + i + 1])];
  end;
  if ACount > 62 then ACount := 62;
  SetLength(Result, ACount);
  k := 0;
  for Half := 0 to 1 do
  begin
    for i := 0 to 6 do
      After[Half * 8 + i] := (After[Half * 8 + i] shl (i + 1)) or
                             (After[Half * 8 + i + 1] shr (30 - i));
    After[Half * 8 + 7] := After[Half * 8 + 7] shl 8;
    for j := 0 to 7 do
    begin
      for i := 3 downto 1 do
      begin
        if k >= ACount then Exit;
        Result[k] := Byte(After[Half * 8 + j] shr (i * 8));
        Inc(k);
      end;
      if (j = 7) or (k >= ACount) then Break;
      Result[k] := Byte(After[Half * 8 + j]);
      Inc(k);
    end;
  end;
end;

function DecodePart(const Lines: TStringArray; AStart: Integer;
  ABinBytes, ABlockLines, APartNo, APartCount: Integer): TBytes;
var
  i, Rest, LineCount, Count, OldLen, Rebuilt: Integer;
  Line: RawByteString;
  Chunk: TBytes;
begin
  SetLength(Result, 0);
  Rest := ABinBytes mod 62;
  if Rest = 0 then Rest := 62;
  LineCount := 0;
  Rebuilt := 0;
  i := AStart + 1;
  while i <= High(Lines) do
  begin
    Line := Lines[i];
    if Copy(Line, 1, 9) = ' stop_7+.' then Break;
    if Length(Line) >= 67 then
    begin
      if not LineCrcValid(Line) then
      begin
        if not RebuildLine(Line) then
          raise Exception.CreateFmt('bad CRC in part %d line %d', [APartNo, LineCount]);
        Inc(Rebuilt);
      end;
      Count := 62;
      if (APartNo = APartCount) and (LineCount = ((ABinBytes + 61) div 62 - 1) mod ABlockLines) then
        Count := Rest;
      Chunk := DecodeCodeLine(Line, Count);
      OldLen := Length(Result);
      SetLength(Result, OldLen + Length(Chunk));
      if Length(Chunk) > 0 then
        Move(Chunk[0], Result[OldLen], Length(Chunk));
      Inc(LineCount);
    end;
    Inc(i);
  end;
  LastRebuiltLines := Rebuilt;
end;

procedure SetMiniCrc(var Line: RawByteString; AIndex: Integer);
var
  i: Integer;
  C: Word;
begin
  C := 0;
  for i := 1 to AIndex do C := CrcCalc(C, Byte(Line[i]));
  C := C mod 216;
  if Length(Line) < AIndex then SetLength(Line, AIndex);
  Line[AIndex + 1] := AnsiChar(CodeTable[C]);
end;

procedure AddCrc2(var Line: RawByteString);
var
  i: Integer;
  C: Word;
begin
  C := 0;
  for i := 67 downto 1 do C := CrcCalc(C, Byte(Line[i]));
  C := C and $7FFF;
  if Length(Line) < 69 then SetLength(Line, 69);
  Line[68] := AnsiChar(CodeTable[C mod 216]);
  Line[69] := AnsiChar(CodeTable[C div 216]);
end;

function EncodeCodeLine(const Data: TBytes; ALineNo: Integer): RawByteString;
var
  After: array[0..15] of QWord;
  Half, j, k, i, Pos, BytePos, StartK: Integer;
  V: QWord;
  C: Word;
begin
  for Half := 0 to 1 do
  begin
    BytePos := Half * 31;
    for j := 0 to 7 do
    begin
      V := 0;
      if j = 7 then StartK := 2 else StartK := 3;
      for k := StartK downto 0 do
      begin
        if BytePos < Length(Data) then
          V := (V shl 8) or Data[BytePos]
        else
          V := V shl 8;
        Inc(BytePos);
      end;
      After[Half * 8 + j] := V;
    end;
    After[Half * 8 + 7] := After[Half * 8 + 7] or ((After[Half * 8 + 6] and $7F) shl 24);
    After[Half * 8 + 6] := (After[Half * 8 + 6] shr 7) or ((After[Half * 8 + 5] and $3F) shl 25);
    After[Half * 8 + 5] := (After[Half * 8 + 5] shr 6) or ((After[Half * 8 + 4] and $1F) shl 26);
    After[Half * 8 + 4] := (After[Half * 8 + 4] shr 5) or ((After[Half * 8 + 3] and $0F) shl 27);
    After[Half * 8 + 3] := (After[Half * 8 + 3] shr 4) or ((After[Half * 8 + 2] and $07) shl 28);
    After[Half * 8 + 2] := (After[Half * 8 + 2] shr 3) or ((After[Half * 8 + 1] and $03) shl 29);
    After[Half * 8 + 1] := (After[Half * 8 + 1] shr 2) or ((After[Half * 8] and $01) shl 30);
    After[Half * 8] := After[Half * 8] shr 1;
  end;

  SetLength(Result, 69);
  Pos := 1;
  for i := 0 to 15 do
  begin
    for k := 0 to 2 do
    begin
      Result[Pos] := AnsiChar(CodeTable[After[i] mod 216]);
      Inc(Pos);
      After[i] := After[i] div 216;
    end;
    Result[Pos] := AnsiChar(CodeTable[After[i]]);
    Inc(Pos);
  end;

  C := 0;
  for i := 1 to 64 do C := CrcCalc(C, Byte(Result[i]));
  After[0] := QWord(ALineNo and $1FF) shl 14 or QWord(C and $3FFF);
  for k := 0 to 1 do
  begin
    Result[Pos] := AnsiChar(CodeTable[After[0] mod 216]);
    Inc(Pos);
    After[0] := After[0] div 216;
  end;
  Result[Pos] := AnsiChar(CodeTable[After[0]]);
  AddCrc2(Result);
end;

function EncodeHeader(APartNo, APartCount, ABinBytes, ABlockLines: Integer;
  const AName: string): RawByteString;
var
  S: RawByteString;
  CodeBytes: Integer;
  LinesInPart, i: Integer;
begin
  LinesInPart := ABlockLines;
  if (APartNo = APartCount) and (ABinBytes > 0) then
  begin
    i := ABinBytes mod (ABlockLines * 62);
    LinesInPart := (i + 61) div 62;
    if LinesInPart = 0 then LinesInPart := ABlockLines;
  end;
  CodeBytes := LinesInPart * 64;
  S := Format(' go_7+. %.3d of %.3d %-12s %.7d %.4X %.3X (7PLUS v2.2) ',
    [APartNo, APartCount, AName, ABinBytes, CodeBytes, ABlockLines]);
  S := S + #$B0#$B1#$B2 + '*';
  SetMiniCrc(S, 66);
  AddCrc2(S);
  Result := S;
end;

function EncodeParts(const Data: TBytes; ABlockLines: Integer;
  const AName: string): TStringArray;
var
  LineCount, PartCount, p, l, i, Rest, Count, BytePos: Integer;
  Chunk: TBytes;
  Line: RawByteString;
begin
  SetLength(Result, 0);
  LineCount := (Length(Data) + 61) div 62;
  PartCount := (LineCount + ABlockLines - 1) div ABlockLines;
  if PartCount = 0 then PartCount := 1;
  for p := 1 to PartCount do
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := EncodeHeader(p, PartCount, Length(Data), ABlockLines, AName);
    for l := 0 to ABlockLines - 1 do
    begin
      BytePos := ((p - 1) * ABlockLines + l) * 62;
      if BytePos >= Length(Data) then Break;
      Count := 62;
      if (p = PartCount) and (BytePos + 62 > Length(Data)) then
        Count := Length(Data) - BytePos;
      SetLength(Chunk, Count);
      for i := 0 to Count - 1 do Chunk[i] := Data[BytePos + i];
      Line := EncodeCodeLine(Chunk, l);
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Line;
    end;
  end;
end;

function Is7PlusFile(const Path: string): Boolean;
var Lines: TStringArray;
begin
  Result := False;
  try
    Lines := ReadTextLines(Path);
    Result := FindStartLine(Lines) >= 0;
  except
    Result := False;
  end;
end;

function FindPartFiles(const FirstPath: string): TStringArray;
var
  BaseName, Dir, Path: string;
  i: Integer;
begin
  SetLength(Result, 0);
  BaseName := ChangeFileExt(ExtractFileName(FirstPath), '');
  Dir := IncludeTrailingPathDelimiter(ExtractFileDir(FirstPath));
  i := 1;
  while i <= 255 do
  begin
    Path := Dir + BaseName + Format('.p%.2d', [i]);
    if FileExists(Path) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Path;
    end
    else if i > 1 then
      Break;
    Inc(i);
  end;
  if Length(Result) = 0 then
  begin
    SetLength(Result, 1);
    Result[0] := FirstPath;
  end;
end;

function FindPartEntries(const FirstPath: string): TPartEntries;
  procedure AddEntry(const APath, AName: string; APartNo: Integer;
    AMissing: Boolean);
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)].Path := APath;
    Result[High(Result)].Name := AName;
    Result[High(Result)].PartNo := APartNo;
    Result[High(Result)].Missing := AMissing;
  end;

  function ResolvePart(const Dir, Name: string; out APath: string): Boolean;
  var
    SR: TSearchRec;
  begin
    APath := Dir + Name;
    Result := FileExists(APath);
    if Result then Exit;
    Result := False;
    if FindFirst(Dir + '*', faAnyFile and not faDirectory, SR) = 0 then
    try
      repeat
        if CompareText(SR.Name, Name) = 0 then
        begin
          APath := Dir + SR.Name;
          Result := True;
          Break;
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;

  function CountFromHeader(out AName: string): Integer;
  var
    Lines: TStringArray;
    H: T7PlusHeader;
    Tokens: array of RawByteString;
    Start, Pos, j: Integer;
    T: RawByteString;
  begin
    Result := 0;
    AName := '';
    try
      Lines := ReadTextLines(FirstPath);
      Start := FindStartLine(Lines);
      if Start < 0 then Exit;
      if ParseHeader(Lines[Start], H) then
      begin
        Result := H.PartCount;
        AName := H.Name;
        Exit;
      end;
      { Lenient fallback: the header is still usable even when a
        secondary field is malformed — read "<no> of <count>". }
      SetLength(Tokens, 0);
      Pos := 1;
      while Pos <= Length(Lines[Start]) do
      begin
        T := NextToken(Lines[Start], Pos);
        if T = '' then Break;
        SetLength(Tokens, Length(Tokens) + 1);
        Tokens[High(Tokens)] := T;
      end;
      for j := 1 to High(Tokens) - 1 do
        if Tokens[j] = 'of' then
        begin
          Result := StrToIntDef(string(Tokens[j + 1]), 0);
          if (Result > 0) and (j + 2 <= High(Tokens)) then
            AName := string(Tokens[j + 2]);
          Exit;
        end;
    except
      Result := 0;
      AName := '';
    end;
  end;

var
  BaseName, HeaderBase, Dir, Path, Name: string;
  ExpectedCount, Highest, i: Integer;
  OldPaths: TStringArray;
begin
  SetLength(Result, 0);
  BaseName := ChangeFileExt(ExtractFileName(FirstPath), '');
  Dir := IncludeTrailingPathDelimiter(ExtractFileDir(FirstPath));
  ExpectedCount := CountFromHeader(HeaderBase);
  if (HeaderBase <> '') then
  begin
    HeaderBase := ChangeFileExt(ExtractFileName(HeaderBase), '');
    if FileExists(Dir + HeaderBase + Format('.p%.2d', [1])) and
       (not FileExists(Dir + BaseName + Format('.p%.2d', [1]))) then
      BaseName := HeaderBase;
  end;
  { Existing parts can outnumber the count in a stale or wrong header. }
  Highest := 0;
  for i := 1 to 255 do
  begin
    Path := Dir + BaseName + Format('.p%.2d', [i]);
    if ResolvePart(Dir, BaseName + Format('.p%.2d', [i]), Path) then Highest := i;
  end;
  if Highest > ExpectedCount then ExpectedCount := Highest;
  if ExpectedCount < 1 then
  begin
    OldPaths := FindPartFiles(FirstPath);
    for i := 0 to High(OldPaths) do
      AddEntry(OldPaths[i], ExtractFileName(OldPaths[i]), i + 1, False);
    Exit;
  end;
  for i := 1 to ExpectedCount do
  begin
    Name := BaseName + Format('.p%.2d', [i]);
    if ResolvePart(Dir, Name, Path) then
      AddEntry(Path, ExtractFileName(Path), i, False)
    else
      AddEntry('', Name, i, True);
  end;
end;

function ReadTextLines(const Path: string): TStringArray;
var
  F: TFileStream;
  Raw, Cur: RawByteString;
  b: Byte;
  i: Integer;
begin
  Result := nil;
  F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Raw, F.Size);
    if F.Size > 0 then F.ReadBuffer(Raw[1], F.Size);
  finally
    F.Free;
  end;
  Cur := '';
  for i := 1 to Length(Raw) do
  begin
    b := Byte(Raw[i]);
    if b = $0D then Continue;
    if b = $0A then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Cur;
      Cur := '';
    end
    else
      Cur := Cur + AnsiChar(b);
  end;
  if Cur <> '' then
  begin
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Cur;
  end;
end;

function DecodeFiles(const Paths: TStringArray; out Data: TBytes;
  out AName: string): Boolean;
var
  Lines: TStringArray;
  H: T7PlusHeader;
  Start: Integer;
  Chunk: TBytes;
  OldLen, i, TotalRebuilt: Integer;
begin
  Result := False;
  SetLength(Data, 0);
  AName := '';
  TotalRebuilt := 0;
  for i := 0 to High(Paths) do
  begin
    Lines := ReadTextLines(Paths[i]);
    Start := FindStartLine(Lines);
    if (Start < 0) or (not ParseHeader(Lines[Start], H)) then Exit;
    if i = 0 then AName := H.Name;
    Chunk := DecodePart(Lines, Start, H.BinBytes, H.BlockLines, H.PartNo, H.PartCount);
    Inc(TotalRebuilt, LastRebuiltLines);
    OldLen := Length(Data);
    SetLength(Data, OldLen + Length(Chunk));
    if Length(Chunk) > 0 then Move(Chunk[0], Data[OldLen], Length(Chunk));
  end;
  LastRebuiltLines := TotalRebuilt;
  Result := True;
end;

function BuildStopLine(APartNo, APartCount: Integer; const AName: string): RawByteString;
var
  S, T: RawByteString;
begin
  S := StringOfChar(' ', 62) + #$B0#$B1#$B2#$DB;
  T := Format(' stop_7+. (%s.P%.2X/%.2X) [0]',
    [UpperCase(AName), APartNo, APartCount]);
  if Length(T) > 62 then SetLength(T, 62);
  Move(T[1], S[1], Length(T));
  SetMiniCrc(S, 66);
  AddCrc2(S);
  Result := S;
end;

function EncodeToFile(const Data: TBytes; ABlockLines: Integer;
  const AName, AOutDir: string): Integer;
var
  Parts: TStringArray;
  F: TFileStream;
  FileName: string;
  i, p, PartCount: Integer;
  S: RawByteString;
begin
  Parts := EncodeParts(Data, ABlockLines, AName);
  PartCount := (Length(Data) + 61) div 62;
  PartCount := (PartCount + ABlockLines - 1) div ABlockLines;
  Result := 0;
  p := 0;
  for i := 0 to High(Parts) do
  begin
    if Copy(Parts[i], 1, 8) = ' go_7+. ' then
    begin
      if p > 0 then
      begin
        S := BuildStopLine(p, PartCount, AName) + #13#10;
        F := TFileStream.Create(FileName, fmOpenWrite);
        try
          F.Seek(0, soEnd);
          F.WriteBuffer(S[1], Length(S));
        finally F.Free; end;
      end;
      Inc(p);
      FileName := IncludeTrailingPathDelimiter(AOutDir) +
        LowerCase(ChangeFileExt(ExtractFileName(AName), '')) +
        Format('.p%.2d', [p]);
      F := TFileStream.Create(FileName, fmCreate);
      try
        S := Parts[i] + #13#10;
        F.WriteBuffer(S[1], Length(S));
      finally F.Free; end;
    end
    else
    begin
      F := TFileStream.Create(FileName, fmOpenWrite);
      try
        F.Seek(0, soEnd);
        S := Parts[i] + #13#10;
        F.WriteBuffer(S[1], Length(S));
      finally F.Free; end;
    end;
  end;
  if p > 0 then
  begin
    S := BuildStopLine(p, PartCount, AName) + #13#10;
    F := TFileStream.Create(FileName, fmOpenWrite);
    try
      F.Seek(0, soEnd);
      F.WriteBuffer(S[1], Length(S));
    finally F.Free; end;
  end;
  Result := p;
end;

function ExtractParts(const LogPath, OutDir: string): Integer;
var
  Lines: TStringArray;
  H: T7PlusHeader;
  OutName, FileName: string;
  i: Integer;
  Collecting: Boolean;
  F: TFileStream;
  S: RawByteString;
begin
  Result := 0;
  Lines := ReadTextLines(LogPath);
  Collecting := False;
  for i := 0 to High(Lines) do
  begin
    if not Collecting then
    begin
      if (Copy(Lines[i], 1, 8) = ' go_7+. ') and ParseHeader(Lines[i], H) then
      begin
        OutName := LowerCase(ChangeFileExt(ExtractFileName(H.Name), ''));
        FileName := IncludeTrailingPathDelimiter(OutDir) + OutName +
          Format('.p%.2d', [H.PartNo]);
        F := TFileStream.Create(FileName, fmCreate);
        try
          S := Lines[i] + #13#10;
          F.WriteBuffer(S[1], Length(S));
        finally F.Free; end;
        Collecting := True;
        Inc(Result);
      end;
    end
    else
    begin
      F := TFileStream.Create(FileName, fmOpenWrite);
      try
        F.Seek(0, soEnd);
        S := Lines[i] + #13#10;
        F.WriteBuffer(S[1], Length(S));
      finally F.Free; end;
      if Copy(Lines[i], 1, 9) = ' stop_7+.' then Collecting := False;
    end;
  end;
end;

function JoinParts(const Paths: TStringArray; const OutPath: string): Boolean;
var
  F, Out: TFileStream;
  Raw: RawByteString;
  i: Integer;
begin
  Result := False;
  Out := TFileStream.Create(OutPath, fmCreate);
  try
    for i := 0 to High(Paths) do
    begin
      F := TFileStream.Create(Paths[i], fmOpenRead or fmShareDenyNone);
      try
        SetLength(Raw, F.Size);
        if F.Size > 0 then F.ReadBuffer(Raw[1], F.Size);
        if Length(Raw) > 0 then Out.WriteBuffer(Raw[1], Length(Raw));
      finally F.Free; end;
    end;
  finally Out.Free; end;
  Result := True;
end;

procedure WriteLinesToFile(const Path: string; const Lines: TStringArray);
var
  F: TFileStream;
  S: RawByteString;
  i: Integer;
begin
  F := TFileStream.Create(Path, fmCreate);
  try
    for i := 0 to High(Lines) do
    begin
      S := Lines[i] + #13#10;
      if Length(S) > 0 then F.WriteBuffer(S[1], Length(S));
    end;
  finally F.Free; end;
end;

function GenerateErrorReport(const Paths: TStringArray; const OutPath: string): Boolean;
var
  Lines, AllCode: TStringArray;
  H: T7PlusHeader;
  Start, i, j, p, Local: Integer;
  Sl: TStringList;
  OutFile: TextFile;
  BinName: string;
begin
  Result := False;
  Sl := TStringList.Create;
  try
    SetLength(AllCode, 0);
    for p := 0 to High(Paths) do
    begin
      Lines := ReadTextLines(Paths[p]);
      Start := FindStartLine(Lines);
      if (Start < 0) or (not ParseHeader(Lines[Start], H)) then Exit;
      Local := 0;
      for i := Start + 1 to High(Lines) do
      begin
        if Copy(Lines[i], 1, 9) = ' stop_7+.' then Break;
        if Length(Lines[i]) >= 67 then
        begin
          if (p = 0) and (Local = 0) then BinName := UpperCase(H.Name);
          if not LineCrcValid(Lines[i]) then
            Sl.Add(Format('%.2X %.3X', [H.PartNo, Local]));
          Inc(Local);
        end;
      end;
    end;
    AssignFile(OutFile, OutPath);
    Rewrite(OutFile);
    WriteLn(OutFile, ' go_text. ' + UpperCase(ChangeFileExt(ExtractFileName(OutPath), '')) + '.ERR');
    WriteLn(OutFile, Format('7PLUS error report: %s %.3X %d', [BinName, H.BlockLines, H.BinBytes]));
    for i := 0 to Sl.Count - 1 do WriteLn(OutFile, Sl.Strings[i]);
    WriteLn(OutFile, 'FFF');
    WriteLn(OutFile, '[0]');
    WriteLn(OutFile, '00');
    WriteLn(OutFile, '________');
    WriteLn(OutFile, ' stop_text.');
    CloseFile(OutFile);
    Result := True;
  finally Sl.Free; end;
end;

function GenerateCorrection(const ErrPath, OriginalPath, OutPath: string): Boolean;
var
  Lines: TStringArray;
  Body: TStringList;
  F: TFileStream;
  OutFile: TextFile;
  Tokens: TStringList;
  i, j, PartNo, LineNo, Position: Integer;
  Data: TBytes;
  Chunk: TBytes;
  Code: RawByteString;
  S, CorrName: string;
  C: Word;
  Line: RawByteString;
begin
  Result := False;
  Lines := ReadTextLines(ErrPath);
  if Length(Lines) < 2 then Exit;
  Body := TStringList.Create;
  Tokens := TStringList.Create;
  F := nil;
  try
    Tokens.Delimiter := ' ';
    Tokens.StrictDelimiter := True;
    Tokens.DelimitedText := string(Lines[1]);
    if Tokens.Count < 4 then Exit;
    CorrName := Tokens.Strings[3];           { full name from the error report }
    PartNo := 0;
    LineNo := 0;
    for i := 2 to High(Lines) do
    begin
      S := Trim(string(Lines[i]));
      if (S = '') or (S = 'FFF') or (Copy(S, 1, 1) = '[') or
         (S = '00') or (Copy(S, 1, 9) = ' stop_text') or
         (Copy(S, 1, 9) = '7PLUS err') or (Copy(S, 1, 8) = ' go_text') then Continue;
      Tokens.DelimitedText := S;
      for j := 0 to Tokens.Count - 1 do
      begin
        if Length(Tokens.Strings[j]) = 2 then
          PartNo := StrToIntDef('$' + Tokens.Strings[j], 0)
        else if Length(Tokens.Strings[j]) = 3 then
        begin
          LineNo := StrToIntDef('$' + Tokens.Strings[j], 0);
          Body.Add(Format('%.2X %.3X', [PartNo, LineNo]));
        end;
      end;
    end;
    F := TFileStream.Create(OriginalPath, fmOpenRead or fmShareDenyNone);
    SetLength(Data, F.Size);
    if F.Size > 0 then F.ReadBuffer(Data[0], F.Size);
    F.Free;
    F := nil;

    AssignFile(OutFile, OutPath);
    Rewrite(OutFile);
    WriteLn(OutFile, ' go_text. ' + UpperCase(ChangeFileExt(ExtractFileName(OutPath), '')) + '.COR');
    WriteLn(OutFile, Format('7PLUS correction: %s %d 036 [0]',
      [UpperCase(CorrName), Length(Data)]));

    for i := 0 to Body.Count - 1 do
    begin
      Tokens.DelimitedText := Body.Strings[i];
      PartNo := StrToIntDef('$' + Tokens.Strings[0], 0);
      LineNo := StrToIntDef('$' + Tokens.Strings[1], 0);
      WriteLn(OutFile, Format(' P%.2X:', [PartNo]));
      WriteLn(OutFile, Format(' L%.3X:', [LineNo]));
      Position := LineNo * 62;
      SetLength(Chunk, 62);
      for j := 0 to 61 do
        if Position + j < Length(Data) then Chunk[j] := Data[Position + j] else Chunk[j] := 0;
      Code := EncodeCodeLine(Chunk, LineNo);
      WriteLn(OutFile, string(Code));
    end;
    WriteLn(OutFile, ' P00:');
    CloseFile(OutFile);

    { Recompute the same CRC the original writes over the correction body }
    AssignFile(OutFile, OutPath);
    Reset(OutFile);
    C := 0;
    while not Eof(OutFile) do
    begin
      ReadLn(OutFile, S);
      Line := RawByteString(S);
      if Copy(Line, 1, 6) = '7PLUS ' then C := 0;
      if (C <> 0) or (Copy(Line, 1, 6) = '7PLUS ') then
      begin
        for i := 1 to Length(Line) do C := CrcCalc(C, Byte(Line[i]));
        C := CrcTable[C shr 8] xor ((C and $FF) shl 8 or $0A);
        if Copy(Line, 1, 5) = ' P00:' then Break;
      end;
    end;
    CloseFile(OutFile);
    AssignFile(OutFile, OutPath);
    Append(OutFile);
    WriteLn(OutFile, Format('CRC %.4X', [C]));
    WriteLn(OutFile, ' stop_text.');
    CloseFile(OutFile);
    Result := True;
  finally
    Body.Free;
    Tokens.Free;
    if F <> nil then F.Free;
  end;
end;

function ApplyCorrection(const Paths: TStringArray; const CorPath: string): Boolean;
var
  Lines: TStringArray;
  i, j, PartNo, LineNo, Start, Local: Integer;
  CodeByPart: array of TStringArray;
  S: string;
begin
  Result := False;
  SetLength(CodeByPart, Length(Paths));
  for i := 0 to High(CodeByPart) do SetLength(CodeByPart[i], 0);
  Lines := ReadTextLines(CorPath);
  PartNo := 0;
  LineNo := 0;
  for i := 0 to High(Lines) do
  begin
    S := Trim(string(Lines[i]));
    if Copy(S, 1, 4) = ' P0' then PartNo := StrToIntDef(Copy(S, 3, 2), 0) - 1
    else if Copy(S, 1, 4) = ' L0' then LineNo := StrToIntDef(Copy(S, 3, 3), 0)
    else if Length(Lines[i]) = 69 then
    begin
      if (PartNo >= 0) and (PartNo < Length(CodeByPart)) then
      begin
        SetLength(CodeByPart[PartNo], LineNo + 1);
        CodeByPart[PartNo][LineNo] := Lines[i];
      end;
    end;
  end;
  for j := 0 to High(Paths) do
  begin
    Lines := ReadTextLines(Paths[j]);
    Start := FindStartLine(Lines);
    if Start < 0 then Exit;
    Local := 0;
    for i := Start + 1 to High(Lines) do
    begin
      if Copy(Lines[i], 1, 9) = ' stop_7+.' then Break;
      if Length(Lines[i]) >= 67 then
      begin
        if (Local <= High(CodeByPart[j])) and (CodeByPart[j][Local] <> '') then
          Lines[i] := CodeByPart[j][Local];
        Inc(Local);
      end;
    end;
    WriteLinesToFile(Paths[j], Lines);
  end;
  Result := True;
end;

function CorrectionFromErr(const ErrPath, OutPath: string): Boolean;
var
  Lines: TStringArray;
  Tokens: TStringList;
  S, OriginalPath, ErrName: string;
begin
  Result := False;
  Lines := ReadTextLines(ErrPath);
  if Length(Lines) < 2 then Exit;
  Tokens := TStringList.Create;
  try
    Tokens.Delimiter := ' ';
    Tokens.StrictDelimiter := True;
    Tokens.DelimitedText := string(Lines[1]);
    if Tokens.Count < 4 then Exit;
    ErrName := Tokens.Strings[3];
    OriginalPath := IncludeTrailingPathDelimiter(ExtractFileDir(ErrPath)) +
      LowerCase(ErrName);
    if not FileExists(OriginalPath) then
      OriginalPath := IncludeTrailingPathDelimiter(ExtractFileDir(ErrPath)) + ErrName;
    if not FileExists(OriginalPath) then Exit;
    Result := GenerateCorrection(ErrPath, OriginalPath, OutPath);
  finally Tokens.Free; end;
end;

function RepairParts(const Paths: TStringArray; const OutDir: string): Integer;
var
  Lines: TStringArray;
  H: T7PlusHeader;
  Start, i, j, Fixed: Integer;
  OutPath: string;
  L: RawByteString;
begin
  Result := 0;
  for i := 0 to High(Paths) do
  begin
    Lines := ReadTextLines(Paths[i]);
    Start := FindStartLine(Lines);
    if (Start < 0) or (not ParseHeader(Lines[Start], H)) then Continue;
    Fixed := 0;
    for j := Start + 1 to High(Lines) do
    begin
      if Copy(Lines[j], 1, 9) = ' stop_7+.' then Break;
      if Length(Lines[j]) >= 67 then
      begin
        if not LineCrcValid(Lines[j]) then
        begin
          L := Lines[j];
          if RebuildLine(L) then
          begin
            Lines[j] := L;
            Inc(Fixed);
          end;
        end;
      end;
    end;
    if Fixed > 0 then
    begin
      OutPath := IncludeTrailingPathDelimiter(OutDir) +
        LowerCase(ChangeFileExt(ExtractFileName(H.Name), '')) +
        Format('.p%.2d.repaired', [H.PartNo]);
      WriteLinesToFile(OutPath, Lines);
    end;
    Inc(Result, Fixed);
  end;
end;

initialization
  InitTables;

end.
