unit uMain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls, ImgList, Buttons, Spin, u7plus;

type
  TtfMain = class(TForm)
    lblPath: TLabel;
    lvParts: TListView;
    spbFolder: TSpeedButton;
    spbSearch: TSpeedButton;
    spb7Plus: TSpeedButton;
    btnClose: TButton;
    RBPartSize: TRadioButton;
    RBParts: TRadioButton;
    SPPartSize: TSpinEdit;
    SPParts: TSpinEdit;
    lblBytes: TLabel;
    lblAmount: TLabel;
    OpenDialog: TOpenDialog;
    DirDialog: TSelectDirectoryDialog;
    ImageList1: TImageList;
    procedure FolderClick(Sender: TObject);
    procedure SearchClick(Sender: TObject);
    procedure SevenPlusClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure RBPartSizeClick(Sender: TObject);
    procedure RBPartsClick(Sender: TObject);
  private
    FSelectedFile: string;
    FSilent: Boolean;
    FLastError: string;
    FLastMessage: string;
    procedure RefreshPathLabel;
    procedure PreviewFile;
    function BlockLinesFor(ADataSize: Integer): Integer;
    procedure SearchClickRepair;
    procedure FillList(const Paths: TStringArray; ABytes: Int64; ATyp: string = '7+');
  public
    property SelectedFile: string read FSelectedFile write FSelectedFile;
    property Silent: Boolean read FSilent write FSilent;
    property LastError: string read FLastError write FLastError;
    property LastMessage: string read FLastMessage write FLastMessage;
    procedure LoadFile(const APath: string);
  end;

var
  tfMain: TtfMain;

implementation

{$R *.lfm}

procedure TtfMain.RefreshPathLabel;
var
  D: string;
  Paths: TStringArray;
begin
  D := ExtractFileDir(FSelectedFile);
  if D = '' then D := 'D:\PROGRAMS\FP2\7PLUS\';
  Paths := FindPartFiles(FSelectedFile);
  lblPath.Caption := D + ' : ' + IntToStr(Length(Paths)) + ' part(s)';
end;

procedure TtfMain.FillList(const Paths: TStringArray; ABytes: Int64; ATyp: string);
var
  Item: TListItem;
  F: TFileStream;
  i: Integer;
  D: TDateTime;
begin
  lvParts.Items.Clear;
  for i := 0 to High(Paths) do
  begin
    Item := lvParts.Items.Add;
    Item.Caption := ATyp;
    Item.SubItems.Add(IntToStr(i + 1));
    Item.SubItems.Add(ExtractFileName(Paths[i]));
    F := TFileStream.Create(Paths[i], fmOpenRead or fmShareDenyNone);
    try
      Item.SubItems.Add(IntToStr(F.Size));
    finally F.Free; end;
    D := FileDateToDateTime(FileAge(Paths[i]));
    Item.SubItems.Add(FormatDateTime('dd.mm.yyyy', D));
    Item.SubItems.Add(FormatDateTime('hh:nn', D));
  end;
  FLastMessage := Format('%d parts, %d bytes', [Length(Paths), ABytes]);
end;

function TtfMain.BlockLinesFor(ADataSize: Integer): Integer;
var
  CodeLines: Integer;
begin
  CodeLines := (ADataSize + 61) div 62;
  if CodeLines = 0 then CodeLines := 1;
  if RBParts.Checked then
  begin
    Result := (CodeLines + SPParts.Value - 1) div SPParts.Value;
    if Result < 1 then Result := 1;
    if Result > 512 then Result := 512;
  end
  else
  begin
    Result := SPPartSize.Value div 62;
    if Result < 1 then Result := 1;
    if Result > 512 then Result := 512;
  end;
end;

procedure TtfMain.RBPartSizeClick(Sender: TObject);
begin
  RBParts.Checked := False;
  SPPartSize.Enabled := True;
  SPParts.Enabled := False;
end;

procedure TtfMain.RBPartsClick(Sender: TObject);
begin
  RBPartSize.Checked := False;
  SPParts.Enabled := True;
  SPPartSize.Enabled := False;
end;

procedure TtfMain.PreviewFile;
var
  Paths: TStringArray;
  Lines: TStringArray;
  H: T7PlusHeader;
  Start: Integer;
  F: TFileStream;
  Size: Int64;
begin
  if FSelectedFile = '' then Exit;
  if Is7PlusFile(FSelectedFile) then
  begin
    Paths := FindPartFiles(FSelectedFile);
    Lines := ReadTextLines(FSelectedFile);
    Start := FindStartLine(Lines);
    if (Start >= 0) and ParseHeader(Lines[Start], H) then
      FillList(Paths, H.BinBytes)
    else
      FillList(Paths, 0);
  end
  else
  begin
    SetLength(Paths, 1);
    Paths[0] := FSelectedFile;
    F := TFileStream.Create(FSelectedFile, fmOpenRead or fmShareDenyNone);
    try Size := F.Size; finally F.Free; end;
    FillList(Paths, Size, 'FILE');
  end;
end;

procedure TtfMain.LoadFile(const APath: string);
begin
  FSelectedFile := APath;
  RefreshPathLabel;
  PreviewFile;
end;

procedure TtfMain.FolderClick(Sender: TObject);
begin
  if OpenDialog.Execute then
  begin
    LoadFile(OpenDialog.FileName);
  end;
end;

procedure TtfMain.SearchClick(Sender: TObject);
begin
  SearchClickRepair;
end;

procedure TtfMain.SevenPlusClick(Sender: TObject);
var
  Paths: TStringArray;
  Data: TBytes;
  F: TFileStream;
  AName, Dir, FirstPart: string;
  Parts: Integer;
begin
  if FSelectedFile = '' then
  begin
    FLastMessage := 'Please select a file first.';
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
    Exit;
  end;
  if Is7PlusFile(FSelectedFile) then
  begin
    FLastMessage := 'File is already a 7PLUS part.';
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
    Exit;
  end;
  try
    Dir := ExtractFileDir(FSelectedFile);
    F := TFileStream.Create(FSelectedFile, fmOpenRead or fmShareDenyNone);
    try
      SetLength(Data, F.Size);
      if F.Size > 0 then F.ReadBuffer(Data[0], F.Size);
    finally F.Free; end;
    AName := ExtractFileName(FSelectedFile);
    Parts := EncodeToFile(Data, BlockLinesFor(Length(Data)), AName, Dir);
    FirstPart := IncludeTrailingPathDelimiter(Dir) + LowerCase(ChangeFileExt(AName, '')) + '.p01';
    Paths := FindPartFiles(FirstPart);
    FLastMessage := Format('Encoded: %d parts', [Parts]);
    LoadFile(FirstPart);
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      if not FSilent then MessageDlg('Error: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;
end;

procedure TtfMain.SearchClickRepair;
var
  Paths: TStringArray;
  Fixed: Integer;
  Dir: string;
  RepairedData: TBytes;
  OutName: string;
  OutPath: string;
  Out: TFileStream;
begin
  if FSelectedFile = '' then
  begin
    FLastMessage := 'Please select a file first.';
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
    Exit;
  end;
  if not Is7PlusFile(FSelectedFile) then
  begin
    FLastMessage := 'No 7PLUS file to analyze.';
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
    Exit;
  end;
  try
    Dir := ExtractFileDir(FSelectedFile);
    Paths := FindPartFiles(FSelectedFile);
    Fixed := RepairParts(Paths, Dir);
    if DecodeFiles(Paths, RepairedData, OutName) then
    begin
      OutPath := IncludeTrailingPathDelimiter(Dir) + OutName;
      Out := TFileStream.Create(OutPath, fmCreate);
      try
        if Length(RepairedData) > 0 then Out.WriteBuffer(RepairedData[0], Length(RepairedData));
      finally Out.Free; end;
    end;
    FLastMessage := Format('Analyzed: %d parts, %d line(s) repaired.', [Length(Paths), Fixed]);
    LoadFile(FSelectedFile);
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      if not FSilent then MessageDlg('Error: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;
end;

procedure TtfMain.CloseClick(Sender: TObject);
begin
  Close;
end;

end.
