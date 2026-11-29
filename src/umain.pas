unit uMain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls, Spin, u7plus;

type
  TForm1 = class(TForm)
    rgMode: TRadioGroup;
    edFile: TEdit;
    btnBrowse: TButton;
    seLines: TSpinEdit;
    btnStart: TButton;
    memoLog: TMemo;
    OpenDialog: TOpenDialog;
    procedure BrowseClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
  private

  public

  end;

var
  Form1: TForm1;

implementation

{$R *.lfm}

procedure TForm1.BrowseClick(Sender: TObject);
begin
  OpenDialog.FileName := edFile.Text;
  OpenDialog.Options := OpenDialog.Options - [ofAllowMultiSelect];
  if rgMode.ItemIndex = 0 then
    OpenDialog.Options := OpenDialog.Options + [ofAllowMultiSelect];
  if OpenDialog.Execute then edFile.Text := OpenDialog.FileName;
end;

procedure TForm1.StartClick(Sender: TObject);
var
  Paths: TStringArray;
  Data: TBytes;
  OutName, OutDir, Path: string;
  F: TFileStream;
  Parts, i: Integer;
  BaseName: string;
begin
  memoLog.Clear;
  if edFile.Text = '' then
  begin
    memoLog.Lines.Add('Bitte zuerst eine Datei wählen.');
    Exit;
  end;
  try
    case rgMode.ItemIndex of
      0:
      begin
        SetLength(Paths, 1);
        Paths[0] := edFile.Text;
        if DecodeFiles(Paths, Data, OutName) then
        begin
          OutDir := ExtractFileDir(Paths[0]);
          Path := IncludeTrailingPathDelimiter(OutDir) + OutName;
          F := TFileStream.Create(Path, fmCreate);
          try
            if Length(Data) > 0 then F.WriteBuffer(Data[0], Length(Data));
          finally F.Free; end;
          memoLog.Lines.Add(Format('Dekodiert: %s (%d Bytes)', [Path, Length(Data)]));
        end
        else
          memoLog.Lines.Add('Dekodieren fehlgeschlagen.');
      end;
      1:
      begin
        Path := edFile.Text;
        F := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
        try
          SetLength(Data, F.Size);
          if F.Size > 0 then F.ReadBuffer(Data[0], F.Size);
        finally F.Free; end;
        OutName := ExtractFileName(Path);
        Parts := EncodeToFile(Data, seLines.Value, OutName, ExtractFileDir(Path));
        memoLog.Lines.Add(Format('Kodiert: %d Teile aus %d Bytes', [Parts, Length(Data)]));
      end;
      2:
      begin
        Parts := ExtractParts(edFile.Text, ExtractFileDir(edFile.Text));
        memoLog.Lines.Add(Format('Extrahiert: %d Teile', [Parts]));
      end;
      3:
      begin
        OutDir := ExtractFileDir(edFile.Text);
        BaseName := ChangeFileExt(ExtractFileName(edFile.Text), '');
        SetLength(Paths, 0);
        i := 1;
        while i <= 255 do
        begin
          Path := IncludeTrailingPathDelimiter(OutDir) + BaseName + Format('.p%.2d', [i]);
          if FileExists(Path) then
          begin
            SetLength(Paths, Length(Paths) + 1);
            Paths[High(Paths)] := Path;
          end;
          Inc(i);
        end;
        Path := IncludeTrailingPathDelimiter(OutDir) + 'joined.upl';
        if JoinParts(Paths, Path) then
          memoLog.Lines.Add(Format('Zusammengefuegt: %d Teile -> %s', [Length(Paths), Path]));
      end;
      4:
      begin
        OutDir := ExtractFileDir(edFile.Text);
        Path := IncludeTrailingPathDelimiter(OutDir) +
          ChangeFileExt(ExtractFileName(edFile.Text), '.cor');
        if CorrectionFromErr(edFile.Text, Path) then
          memoLog.Lines.Add('Korrekturdatei erzeugt: ' + Path)
        else
          memoLog.Lines.Add('Korrektur fehlgeschlagen (Originaldatei nicht gefunden?).');
      end;
    end;
  except
    on E: Exception do memoLog.Lines.Add('Fehler: ' + E.Message);
  end;
end;

end.
