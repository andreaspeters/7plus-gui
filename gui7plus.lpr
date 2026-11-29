program gui7plus;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  {$IFDEF HASAMIGA}
  athreads,
  {$ENDIF}
  Interfaces, // this includes the LCL widgetset
  Forms, Classes, SysUtils, uMain, u7plus
  { you can add units after this };

{$R *.res}

var
  FirstArg: string;
  Paths: TStringArray;
  Data: TBytes;
  OutName, OutPath: string;
  F: TFileStream;

begin
  { Headless decode: 7plus <file.pNN> }
  if ParamCount >= 1 then
  begin
    FirstArg := ParamStr(1);
    if FileExists(FirstArg) and Is7PlusFile(FirstArg) then
    begin
      Paths := FindPartFiles(FirstArg);
      if DecodeFiles(Paths, Data, OutName) then
      begin
        OutPath := IncludeTrailingPathDelimiter(ExtractFileDir(Paths[0])) + OutName;
        F := TFileStream.Create(OutPath, fmCreate);
        try
          if Length(Data) > 0 then F.WriteBuffer(Data[0], Length(Data));
        finally F.Free; end;
        WriteLn('Decoded ', OutPath, ' (', Length(Data), ' bytes) from ',
          Length(Paths), ' part(s).');
        if LastRebuiltLines > 0 then
          WriteLn(LastRebuiltLines, ' line(s) repaired.');
        Halt(0);
      end
      else
      begin
        WriteLn(StdErr, 'Decode failed: ', FirstArg);
        Halt(1);
      end;
    end;
  end;

  RequireDerivedFormResource:=True;
  Application.Scaled:=True;
  {$PUSH}{$WARN 5044 OFF}
  Application.MainFormOnTaskbar:=True;
  {$POP}
  Application.Initialize;
  Application.CreateForm(TtfMain, tfMain);
  Application.Run;
end.
