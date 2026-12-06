unit uMain;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls, ExtCtrls,
  ComCtrls, ImgList, Buttons, Spin, u7plus;

type

  { TtfMain }

  TtfMain = class(TForm)
    lblAmount: TLabel;
    lblBytes: TLabel;
    lblPath: TLabel;
    lvParts: TListView;
    RBParts: TRadioButton;
    RBPartSize: TRadioButton;
    spbFolder: TSpeedButton;
    spbSearch: TSpeedButton;
    spb7Plus: TSpeedButton;
    btnClose: TButton;
    SPParts: TSpinEdit;
    OpenDialog: TOpenDialog;
    DirDialog: TSelectDirectoryDialog;
    ImageList1: TImageList;
    SPPartSize: TSpinEdit;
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
    procedure EncodeSelectedFile;
    procedure DecodeSelectedFile;
    procedure FillList(const Entries: TPartEntries; ABytes: Int64; ATyp: string = '7+');
  public
    property SelectedFile: string read FSelectedFile write FSelectedFile;
    property Silent: Boolean read FSilent write FSilent;
    property LastError: string read FLastError write FLastError;
    property LastMessage: string read FLastMessage write FLastMessage;
    procedure LoadFile(const APath: string);
  published
    procedure lvPartsCustomDrawSubItem(Sender: TCustomListView; Item: TListItem;
      SubItem: Integer; State: TCustomDrawState; var DefaultDraw: Boolean);
  end;

var
  tfMain: TtfMain;

implementation

{$R *.lfm}

procedure TtfMain.RefreshPathLabel;
var
  D: string;
  Entries: TPartEntries;
  MissingCount, i: Integer;
begin
  D := ExtractFileDir(FSelectedFile);
  Entries := FindPartEntries(FSelectedFile);
  MissingCount := 0;
  for i := 0 to High(Entries) do
    if Entries[i].Missing then Inc(MissingCount);
  if MissingCount > 0 then
    lblPath.Caption := D + '  ' + IntToStr(Length(Entries)) + ' part(s), ' +
      IntToStr(MissingCount) + ' missing'
  else
    lblPath.Caption := D + '  ' + IntToStr(Length(Entries)) + ' part(s)';
end;

procedure TtfMain.FillList(const Entries: TPartEntries; ABytes: Int64; ATyp: string);
var
  Item: TListItem;
  F: TFileStream;
  i, MissingCount: Integer;
  D: TDateTime;
  E: TPartEntry;
begin
  lvParts.Items.Clear;
  MissingCount := 0;
  for i := 0 to High(Entries) do
  begin
    E := Entries[i];
    Item := lvParts.Items.Add;
    Item.Caption := ATyp;
    Item.SubItems.Add(IntToStr(E.PartNo));
    Item.SubItems.Add(E.Name);
    if E.Missing then
    begin
      Inc(MissingCount);
      Item.SubItems.Add('');
      Item.SubItems.Add('');
      Item.SubItems.Add('');
      Item.SubItems.Add('missing');
    end
    else
    begin
      F := TFileStream.Create(E.Path, fmOpenRead or fmShareDenyNone);
      try
        Item.SubItems.Add(IntToStr(F.Size));
      finally F.Free; end;
      D := FileDateToDateTime(FileAge(E.Path));
      Item.SubItems.Add(FormatDateTime('dd.mm.yyyy', D));
      Item.SubItems.Add(FormatDateTime('hh:nn', D));
      Item.SubItems.Add('ok');
    end;
  end;
  FLastMessage := Format('%d parts, %d bytes, %d missing',
    [Length(Entries), ABytes, MissingCount]);
end;

procedure TtfMain.lvPartsCustomDrawSubItem(Sender: TCustomListView;
  Item: TListItem; SubItem: Integer; State: TCustomDrawState;
  var DefaultDraw: Boolean);
var
  R: TRect;
  S: string;
begin
  if (Item.SubItems.Count < 6) or (Item.SubItems[5] <> 'missing') then Exit;
  if SubItem = 0 then
    S := Item.Caption
  else if (SubItem >= 1) and (SubItem <= Item.SubItems.Count) then
    S := Item.SubItems[SubItem - 1]
  else
    Exit;
  R := Item.DisplayRectSubItem(SubItem, drLabel);
  DefaultDraw := False;
  Sender.Canvas.Font.Color := clRed;
  Sender.Canvas.TextRect(R, R.Left + 2, R.Top + 1, S);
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
  Entries: TPartEntries;
  Lines: TStringArray;
  H: T7PlusHeader;
  Start: Integer;
  F: TFileStream;
  Size: Int64;
  E: TPartEntry;
begin
  if FSelectedFile = '' then Exit;
  if Is7PlusFile(FSelectedFile) then
  begin
    Entries := FindPartEntries(FSelectedFile);
    Lines := ReadTextLines(FSelectedFile);
    Start := FindStartLine(Lines);
    if (Start >= 0) and ParseHeader(Lines[Start], H) then
      FillList(Entries, H.BinBytes)
    else
      FillList(Entries, 0);
  end
  else
  begin
    SetLength(Entries, 1);
    E.Path := FSelectedFile;
    E.Name := ExtractFileName(FSelectedFile);
    E.PartNo := 1;
    E.Missing := False;
    Entries[0] := E;
    F := TFileStream.Create(FSelectedFile, fmOpenRead or fmShareDenyNone);
    try Size := F.Size; finally F.Free; end;
    FillList(Entries, Size, 'FILE');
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

procedure TtfMain.DecodeSelectedFile;
var
  Paths: TStringArray;
  Data: TBytes;
  F: TFileStream;
  Dir, OutName, OutPath: string;
begin
  try
    Dir := ExtractFileDir(FSelectedFile);
    Paths := FindPartFiles(FSelectedFile);
    if not DecodeFiles(Paths, Data, OutName) then
      raise Exception.Create('Decode failed for ' + FSelectedFile);
    OutPath := IncludeTrailingPathDelimiter(Dir) + OutName;
    F := TFileStream.Create(OutPath, fmCreate);
    try
      if Length(Data) > 0 then F.WriteBuffer(Data[0], Length(Data));
    finally F.Free; end;
    LoadFile(OutPath);
    FLastMessage := Format('Decoded: %s (%d bytes) from %d part(s)', [OutName, Length(Data), Length(Paths)]);
    if LastRebuiltLines > 0 then
      FLastMessage := FLastMessage + Format(' %d line(s) repaired', [LastRebuiltLines]);
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      if not FSilent then MessageDlg('Error: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;
end;

procedure TtfMain.EncodeSelectedFile;
var
  Paths: TStringArray;
  Data: TBytes;
  F: TFileStream;
  AName, Dir, FirstPart: string;
  Parts: Integer;
begin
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
    LoadFile(FirstPart);
    FLastMessage := Format('Encoded: %d parts', [Parts]);
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      if not FSilent then MessageDlg('Error: ' + E.Message, mtError, [mbOK], 0);
    end;
  end;
end;

procedure TtfMain.SevenPlusClick(Sender: TObject);
begin
  if FSelectedFile = '' then
  begin
    FLastMessage := 'Please select a file first.';
    if not FSilent then MessageDlg(FLastMessage, mtInformation, [mbOK], 0);
    Exit;
  end;
  if Is7PlusFile(FSelectedFile) then
    DecodeSelectedFile
  else
    EncodeSelectedFile;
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
