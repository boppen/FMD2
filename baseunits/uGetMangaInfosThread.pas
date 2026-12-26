{
        File: uGetMangaInfosThread.pas
        License: GPLv2
        This unit is a part of Free Manga Downloader

        -----------------

        This class allows us to get infomation on certain site and shows it
        in FMD's Manga infos tab.
}

unit uGetMangaInfosThread;

{$mode delphi}

interface

uses
  Classes, SysUtils, SyncObjs, Graphics, Dialogs, uBaseUnit, uData, FMDOptions,
  BaseThread, DBDataProcess, ImgInfos, webp, MultiLog, MemBitmap, VirtualTrees;

type

  PMangaInfoData = ^TMangaInfoData;
  TMangaInfoData = record
    Module: Pointer;
    Link, Title, AltTitles, TitleFormat, Authors, Artists, Genres, Status, Summary: String;
    NumChapter, JDN: Integer;
  end;

  PMangaListRefreshItem = ^TMangaListRefreshItem;
  TMangaListRefreshItem = record
    Module: Pointer;
    Website, Link: String;
    Info: TBaseMangaInfo;
    Fetched: Boolean;
  end;
  TMangaListRefreshItems = array of TMangaListRefreshItem;

  { TGetMangaInfosThread }

  TGetMangaInfosThread = class(TBaseThread)
  private
    FNode: PVirtualNode;
    FCover: TPicture;
    FTitle,
    FLink: String;
    FInfo: TMangaInformation;
    FIsHasMangaCover: Boolean;
  protected
    procedure Execute; override;
    procedure MainThreadSyncInfos;
    procedure MainThreadShowInfos;
    procedure MainThreadShowCover;
    procedure MainThreadShowCannotGetInfo;
    procedure LoadCover;
  public
    constructor Create(const AModule: Pointer; const ALink: String; const ANode: PVirtualNode);
    destructor Destroy; override;
    property Title: String read FTitle write FTitle;
  end;

  { TMangaListRefreshThread }

  TMangaListRefreshThread = class(TBaseThread)
  private
    FItems: TMangaListRefreshItems;
    FRequestLock: TCriticalSection;
    FProcessed: LongInt;
    function GetCount: Integer;
    function GetProcessed: Integer;
    procedure FetchItem(var AItem: TMangaListRefreshItem);
  protected
    procedure Execute; override;
  public
    constructor Create(const AItems: TMangaListRefreshItems);
    destructor Destroy; override;
    procedure Cancel;
    function SaveResults(const AViewDB: TDBDataProcess; out AViewChanged: Boolean;
      out ASaveFailed: Integer): Integer;
    property Count: Integer read GetCount;
    property Processed: Integer read GetProcessed;
  end;

function MangaListRefreshItem(const AData: TMangaInfoData): TMangaListRefreshItem;

implementation

uses
  frmMain, frmCustomMessageDlg, WebsiteModules, FMDVars, LuaWebsiteModuleHandler;

function StoredMangaInfo(const AData: TMangaInfoData): TBaseMangaInfo;
begin
  Result.Title := AData.Title;
  Result.AltTitles := AData.AltTitles;
  Result.Authors := AData.Authors;
  Result.Artists := AData.Artists;
  Result.Genres := AData.Genres;
  Result.Status := AData.Status;
  Result.Summary := AData.Summary;
  Result.NumChapter := AData.NumChapter;
end;

function MangaListRefreshItem(const AData: TMangaInfoData): TMangaListRefreshItem;
begin
  Result.Module := AData.Module;
  Result.Website := TModuleContainer(AData.Module).ID;
  Result.Link := AData.Link;
  Result.Info := StoredMangaInfo(AData);
  Result.Fetched := False;
end;

procedure PrepareMangaInfo(const AInfo: TMangaInformation; const ALink, ATitle: String);
begin
  AInfo.MangaInfo.Link := ALink;
  AInfo.MangaInfo.Title := ATitle;
  AInfo.isGenerateFolderChapterName := OptionGenerateMangaFolder;
  AInfo.isRemoveUnicode := OptionChangeUnicodeCharacter;
end;

procedure SeedStoredMangaInfo(const AInfo: TMangaInfo; const AStored: TBaseMangaInfo);
begin
  if AInfo.Title = '' then AInfo.Title := AStored.Title;
  AInfo.AltTitles := AStored.AltTitles;
  AInfo.Authors := AStored.Authors;
  AInfo.Artists := AStored.Artists;
  AInfo.Genres := AStored.Genres;
  AInfo.Status := AStored.Status;
  AInfo.Summary := AStored.Summary;
  AInfo.NumChapter := AStored.NumChapter;
end;

procedure RestoreMissingMangaInfo(const AInfo: TMangaInfo; const AStored: TBaseMangaInfo);
begin
  if AInfo.AltTitles = '' then AInfo.AltTitles := AStored.AltTitles;
  if AInfo.Authors = '' then AInfo.Authors := AStored.Authors;
  if AInfo.Artists = '' then AInfo.Artists := AStored.Artists;
  if AInfo.Genres = '' then AInfo.Genres := AStored.Genres;
  if AInfo.Summary = '' then AInfo.Summary := AStored.Summary;
end;

procedure TGetMangaInfosThread.MainThreadSyncInfos;
begin
  FInfo.SyncInfoToData(dataProcess);
  dataProcess.Commit;
end;

procedure TGetMangaInfosThread.Execute;
var
  m: TModuleContainer;

  function GetMangaInfo: Boolean;
  var
    infob: byte;
    data: PMangaInfoData;
  begin
    Result := False;
    try
      PrepareMangaInfo(FInfo, FLink, FTitle);
      data := MainForm.vtMangaList.GetNodeData(FNode);
      if Assigned(data) and (MainForm.cbSelectManga.ItemIndex<>-1) and
        (m = TModuleContainer(MainForm.cbSelectManga.Items.Objects[MainForm.cbSelectManga.ItemIndex])) then
      begin
        SeedStoredMangaInfo(FInfo.MangaInfo, StoredMangaInfo(data^));
        FInfo.MangaInfo.Link := data^.Link;
      end;

      infob := FInfo.GetInfoFromURL(FLink);

      if Terminated or isExiting then Exit;
      if infob <> NO_ERROR then Exit;

      //set back if title changed
      if (FInfo.MangaInfo.Title <> '') and (FInfo.MangaInfo.Title <> FTitle) then
        FTitle := FInfo.MangaInfo.Title;

      data := MainForm.vtMangaList.GetNodeData(FNode);
      if Assigned(data) and dataProcess.WebsiteLoaded(m.ID) then //todo: use tmodulecontainer
        begin
          if not m.InformationAvailable then
            RestoreMissingMangaInfo(FInfo.MangaInfo, StoredMangaInfo(data^));

          if not (Terminated or isExiting) then
            Synchronize(MainThreadSyncInfos);
        end;
      Result := True;
    except
      on E: Exception do
        MainForm.ExceptionHandler(Self, E);
    end;
  end;

begin
  m := TModuleContainer(FInfo.Module);
  try
    if not GetMangaInfo then
    begin
      if not (Terminated or isExiting) then
        Synchronize(MainThreadShowCannotGetInfo);
    end
    else
    begin
      if Terminated or isExiting then Exit;
      Synchronize(MainThreadShowInfos);
      FCover.Clear;
      // If there's cover then we will load it to the TPicture component.
      if OptionEnableLoadCover and (Trim(FInfo.MangaInfo.CoverLink) <> '') then
        try
          FInfo.HTTP.Document.Clear;
          if FInfo.HTTP.GET(FInfo.MangaInfo.CoverLink) then
            LoadCover;
        except
        end;
      if not (Terminated or isExiting) then
        Synchronize(MainThreadShowCover);
    end;
  except
    on E: Exception do
      MainForm.ExceptionHandler(Self, E);
  end;
end;

procedure TGetMangaInfosThread.MainThreadShowCannotGetInfo;
begin
  CenteredMessageDlg(MainForm, RS_DlgCannotGetMangaInfo, mtInformation, [mbOk], 0);
  MainForm.rmInformation.Clear;
  MainForm.tmAnimateMangaInfo.Enabled := False;
  MainForm.pbWait.Visible := False;
  MainForm.imCover.Picture.Assign(nil);
end;

procedure TGetMangaInfosThread.LoadCover;
var
  bmp:TMemBitmap;
begin
  FIsHasMangaCover:=false;
  with FInfo.HTTP do
  if GetImageStreamExt(Document)='webp' then
  begin
    bmp:=nil;
    bmp:=WebPToMemBitmap(Document);
    if Assigned(bmp) then
     try
       FCover.Bitmap:=bmp.Bitmap;
     finally
       FreeAndNil(bmp);
     end
    else
      Exit;
  end
  else
    FCover.LoadFromStream(FInfo.HTTP.Document);
  FIsHasMangaCover:=True;
end;

procedure TGetMangaInfosThread.MainThreadShowInfos;
var node: PVirtualNode;
begin
  TransferMangaInfo(mangaInfo, FInfo.MangaInfo);
  with MainForm do
  try
    if Assigned(FNode) and dataProcess.WebsiteLoaded(TModuleContainer(FInfo.Module).ID) then   //todo: use tmodulecontainer
      begin
        vtMangaList.BeginUpdate;
        dataProcess.Refresh(dataProcess.Filtered);
        vtMangaList.ReinitNode(FNode, False);
        if dataProcess.Filtered then begin
          node := vtMangaList.GetNextVisible(FNode, False);
          while Assigned(node) do begin
            vtMangaList.ReinitNode(node, False);
            node := vtMangaList.GetNextVisible(node, False);
          end;
          vtMangaList.RootNodeCount := dataProcess.RecordCount;
          MainForm.UpdateVtMangaListFilterStatus;
        end;
        vtMangaList.EndUpdate;
      end;
    ShowInformation;
  except
    on E: Exception do
      Logger.SendException(Self.ClassName+'.MainThreadShowInfos error!', E);
  end;
end;

procedure TGetMangaInfosThread.MainThreadShowCover;
begin
  MainForm.tmAnimateMangaInfo.Enabled := False;
  MainForm.pbWait.Visible := False;
  if FIsHasMangaCover then
  begin
    try
      MainForm.imCover.Picture.Assign(FCover);
    except
      on E: Exception do ;
    end;
    FCover.Clear;
  end;
end;

constructor TGetMangaInfosThread.Create(const AModule: Pointer;
  const ALink: String; const ANode: PVirtualNode);
begin
  inherited Create(True);
  FCover := MainForm.mangaCover;
  FIsHasMangaCover := False;
  FInfo := TMangaInformation.Create(Self);
  FInfo.Module := AModule;
  FLink := ALink;
  FNode := ANode;
end;

destructor TGetMangaInfosThread.Destroy;
begin
  GetInfosThread := nil;
  FCover := nil;
  FInfo.Free;
  inherited Destroy;
end;

{ TMangaListRefreshThread }

constructor TMangaListRefreshThread.Create(const AItems: TMangaListRefreshItems);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRequestLock := TCriticalSection.Create;
  FItems := AItems;
end;

destructor TMangaListRefreshThread.Destroy;
begin
  inherited Destroy;
  FRequestLock.Free;
end;

procedure TMangaListRefreshThread.Cancel;
begin
  // The HTTP object registers a terminate callback for the lifetime of the request.
  FRequestLock.Acquire;
  try
    Terminate;
  finally
    FRequestLock.Release;
  end;
end;

function TMangaListRefreshThread.GetCount: Integer;
begin
  Result := Length(FItems);
end;

function TMangaListRefreshThread.GetProcessed: Integer;
begin
  Result := InterlockedCompareExchange(FProcessed, 0, 0);
end;

procedure TMangaListRefreshThread.FetchItem(var AItem: TMangaListRefreshItem);
var
  Info: TMangaInformation;
  Status: Byte;
begin
  FRequestLock.Acquire;
  try
    if Terminated then Exit;
    Info := TMangaInformation.Create(Self);
  finally
    FRequestLock.Release;
  end;

  try
    Info.Module := AItem.Module;
    PrepareMangaInfo(Info, AItem.Link, AItem.Info.Title);
    SeedStoredMangaInfo(Info.MangaInfo, AItem.Info);

    try
      Status := Info.GetInfoFromURL(AItem.Link);
    finally
      // Lua caches bindings to this request's HTTP object and document stream.
      FreeLuaWebsiteModuleHandler;
    end;
    if (Status <> NO_ERROR) or Terminated then Exit;

    if not TModuleContainer(AItem.Module).InformationAvailable then
      RestoreMissingMangaInfo(Info.MangaInfo, AItem.Info);
    GetBaseMangaInfo(Info.MangaInfo, AItem.Info);
    AItem.Fetched := True;
  finally
    FRequestLock.Acquire;
    try
      Info.Free;
    finally
      FRequestLock.Release;
    end;
  end;
end;

procedure TMangaListRefreshThread.Execute;
var
  I: Integer;
begin
  for I := Low(FItems) to High(FItems) do
  begin
    if Terminated then Break;
    try
      FetchItem(FItems[I]);
    except
      on E: Exception do
        Logger.SendException(ClassName + ' [' + FItems[I].Website + '] ' + FItems[I].Link, E);
    end;
    if (not Terminated) or FItems[I].Fetched then
      InterlockedIncrement(FProcessed);
  end;
end;

function TMangaListRefreshThread.SaveResults(const AViewDB: TDBDataProcess;
  out AViewChanged: Boolean; out ASaveFailed: Integer): Integer;
var
  Groups: TStringList;
  OtherDB: TDBDataProcess;
  Item: PMangaListRefreshItem;
  Website: String;
  I, GroupIndex, Saved, Fetched: Integer;

  function SaveGroup(const ADB: TDBDataProcess; const ARows: TFPList): Integer;
  var
    Row: PMangaListRefreshItem;
    Index: Integer;
  begin
    Result := 0;
    for Index := 0 to ARows.Count - 1 do
    begin
      Row := PMangaListRefreshItem(ARows[Index]);
      // An empty response cannot distinguish zero chapters from a missing chapter list.
      if UpdateStoredMangaInfo(ADB, Row^.Link, Row^.Website, Row^.Info, Row^.Info.NumChapter = 0) then
        Inc(Result);
    end;
    if not ADB.TryCommit then Result := 0;
  end;

begin
  Result := 0;
  AViewChanged := False;
  ASaveFailed := 0;
  Fetched := 0;
  Groups := TStringList.Create;
  try
    Groups.Sorted := True;
    Groups.CaseSensitive := True;
    Groups.OwnsObjects := True;
    for I := Low(FItems) to High(FItems) do
    begin
      Item := @FItems[I];
      if not Item^.Fetched then Continue;
      Inc(Fetched);
      Website := Item^.Website;
      // The visible database also owns any websites attached by the active filter.
      if Assigned(AViewDB) and AViewDB.Connected and AViewDB.WebsiteLoaded(Website) then
        Website := '';
      if not Groups.Find(Website, GroupIndex) then
        GroupIndex := Groups.AddObject(Website, TFPList.Create);
      TFPList(Groups.Objects[GroupIndex]).Add(Item);
    end;

    for I := 0 to Groups.Count - 1 do
    begin
      if Groups[I] = '' then
      begin
        Saved := SaveGroup(AViewDB, TFPList(Groups.Objects[I]));
        Inc(Result, Saved);
        AViewChanged := Saved > 0;
      end
      else
      begin
        OtherDB := TDBDataProcess.Create;
        try
          if OtherDB.Connect(Groups[I]) then
            Inc(Result, SaveGroup(OtherDB, TFPList(Groups.Objects[I])));
        finally
          OtherDB.Free;
        end;
      end;
    end;
  finally
    Groups.Free;
  end;
  ASaveFailed := Fetched - Result;
end;

end.
