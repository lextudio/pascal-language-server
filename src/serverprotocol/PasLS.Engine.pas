// Pascal Language Server

// This file is part of Pascal Language Server.

// Pascal Language Server is free software: you can redistribute it
// and/or modify it under the terms of the GNU General Public License
// as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.

// Pascal Language Server is distributed in the hope that it will be
// useful, but WITHOUT ANY WARRANTY; without even the implied warranty
// of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.

// You should have received a copy of the GNU General Public License
// along with Pascal Language Server.  If not, see
// <https://www.gnu.org/licenses/>.
unit PasLS.Engine;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Contnrs, LSP.Base, LSP.Basic, PasSyntax.Includes, PasSyntax.Semantics, PasSyntax.Services, PasSyntax.SourceFolders,
  PasLS.Syntax;

type
  { TEditorHost

    Gives the sources to pascal-frontend: the text of the editor for what is open, and the files of the search paths for the units. }

  TEditorHost = class(TSourceHost)
  private
    type
      TFolder = class
        Files: TStringList; // The names in small letters, with '=' and the real name.
        Time: TDateTime;
        ReadAt: TDateTime;
        constructor Create;
        destructor Destroy; override;
      end;
  private
    FFolders: TFPHashObjectList;
    FPaths: TFPHashObjectList;
    FLibrary: TSourceLibrary;
    function GetLibrary: TSourceLibrary;
    function FolderOf(const Path: string): TFolder;
    function FindIn(const Path, Name: string): string;
  public
    constructor Create;
    destructor Destroy; override;
    function GetStamp(const FileName: string; out Stamp: Int64): Boolean; override;
    function GetText(const FileName: string): string; override;
    function FindUnit(const Name, InFile, FromFile: string): string; override;
    procedure GetContext(const FileName: string; out Defines: TStringList; out Includes: TIncludeFiles); override;
    // The folders in which the units for a file can be, without those of the compiler and of Lazarus.
    function SearchPath(const FileName: string): TStringList;
    // The names that can stand behind 'uses', as 'name=file'.
    procedure GetUnitFiles(const FileName: string; Units: TStrings);
    property SourceLibrary: TSourceLibrary read GetLibrary;
  end;

  { TPascalEngine

    The semantic layer of pascal-frontend for the requests of the protocol. Start comes before each of them. }

  TPascalEngine = class
  private
    FHost: TEditorHost;
    FEngine: TEngine;
    FServices: TServices;
    FPositions: TFPHashObjectList;
    FMainFiles: TStringList;
    FVersion: Integer;
    // What is being read in advance, and the next of its units; -1 before the file itself.
    FPrepared: string;
    FNextUnit: Integer;
    procedure CreateParts;
    procedure FreeParts;
    function PositionsOf(const FileName: string): TSourcePositions;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Start;
    // The file is open or has changed: read it and its units when there is time.
    procedure Prepare(const FileName: string);
    // Does the next part of it. False if there is none.
    function PrepareNext: Boolean;
    // The unit or program that an include file belongs to; otherwise empty.
    function MainFileOf(const FileName: string): string;
    function OffsetOf(const FileName: string; Position: TPosition): Integer;
    procedure SetRange(Range: TRange; const Place: TPlace);
    // Nil if the place is none.
    function LocationOf(const Place: TPlace): TLocation;
    function SymbolAt(const FileName: string; Position: TPosition; out Module: TModule; out Token: Integer): TFound;
    // A program or unit as it is in its own file, and not where it is used.
    function UnitOf(Symbol: TSymbol; From: TModule): TSymbol;
    property Host: TEditorHost read FHost;
    property Engine: TEngine read FEngine;
    property Services: TServices read FServices;
  end;

function PascalEngine: TPascalEngine;
// The paths and defines have changed.
procedure ResetPascalEngine;
function CanBeUnit(const FileName: string): Boolean;

implementation

uses
  DateUtils, FileUtil, CodeToolManager, CodeCache, PasSyntax.Files, PasSyntax.Projects, PasLS.TextLoop, PasLS.Projects;

const
  UnitExtensions: array[0..2] of string = ('.pas', '.pp', '.p');

var
  _PascalEngine: TPascalEngine;

function PascalEngine: TPascalEngine;
begin
  if _PascalEngine = nil then
    _PascalEngine := TPascalEngine.Create;
  Result := _PascalEngine;
end;

procedure ResetPascalEngine;
begin
  FreeAndNil(_PascalEngine);
end;

function CanBeUnit(const FileName: string): Boolean;
var
  Extension, Known: string;
begin
  Extension := LowerCase(ExtractFileExt(FileName));
  for Known in UnitExtensions do
    if Known = Extension then
      exit(True);
  Result := False;
end;

{ TEditorHost.TFolder }

constructor TEditorHost.TFolder.Create;
begin
  inherited Create;
  Files := TStringList.Create;
  Files.UseLocale := False;
end;

destructor TEditorHost.TFolder.Destroy;
begin
  Files.Free;
  inherited Destroy;
end;

{ TEditorHost }

constructor TEditorHost.Create;
begin
  inherited Create;
  FFolders := TFPHashObjectList.Create(True);
  FPaths := TFPHashObjectList.Create(True);
end;

destructor TEditorHost.Destroy;
begin
  FLibrary.Free;
  FPaths.Free;
  FFolders.Free;
  inherited Destroy;
end;

function TEditorHost.GetLibrary: TSourceLibrary;
begin
  if FLibrary = nil then
    begin
    FLibrary := TSourceLibrary.Create(Projects.Os, Projects.Cpu);
    FLibrary.AddRoot(Projects.CompilerSources);
    // The compiler does not find those of Lazarus by itself. The packages of the project are in its search path.
    FLibrary.AddRoot(Projects.Lazarus, False);
    end;
  Result := FLibrary;
end;

// The folder is read again when it has changed. A question looks at each folder once.
function TEditorHost.FolderOf(const Path: string): TFolder;
var
  Info: TSearchRec;
  Item: TFolderEntry;
  Time: TDateTime;
begin
  Result := TFolder(FFolders.Find(Path));
  if (Result <> nil) and (MilliSecondsBetween(Now, Result.ReadAt) < 1000) and (Result.Files.Count > 0) then
    exit;
  Time := 0;
  if FindFirst(ExcludeTrailingPathDelimiter(Path), faAnyFile, Info) = 0 then
    Time := Info.TimeStamp;
  FindClose(Info);
  // What was written in the same moment as the folder was read can be missing.
  if (Result <> nil) and (Result.Time = Time) and (SecondsBetween(Result.ReadAt, Time) > 2) then
    begin
    Result.ReadAt := Now;
    exit;
    end;
  if Result = nil then
    begin
    Result := TFolder.Create;
    FFolders.Add(Path, Result);
    end;
  Result.Files.Sorted := False;
  Result.Files.Clear;
  for Item in ListFolder(Path) do
    if not Item.IsFolder then
      Result.Files.Add(LowerCase(Item.Name) + '=' + Item.Name);
  Result.Files.Sorted := True;
  Result.Time := Time;
  Result.ReadAt := Now;
end;

// Name is in small letters.
function TEditorHost.FindIn(const Path, Name: string): string;
var
  Folder: TFolder;
  I: Integer;
begin
  Result := '';
  Folder := FolderOf(Path);
  Folder.Files.Find(Name + '=', I);
  if (I < Folder.Files.Count) and Folder.Files[I].StartsWith(Name + '=') then
    Result := Path + Copy(Folder.Files[I], Length(Name) + 2, MaxInt);
end;

function TEditorHost.SearchPath(const FileName: string): TStringList;
var
  Directory, Path: string;
begin
  Directory := ExtractFilePath(FileName);
  Result := TStringList(FPaths.Find(Directory));
  if Result <> nil then
    exit;
  Result := TStringList.Create;
  FPaths.Add(Directory, Result);
  Result.Add(Directory);
  for Path in Projects.OptionsFor(FileName).UnitPaths do
    if Result.IndexOf(Path) < 0 then
      Result.Add(Path);
end;

function TEditorHost.GetStamp(const FileName: string; out Stamp: Int64): Boolean;
var
  Code: TCodeBuffer;
begin
  Code := CodeToolBoss.FindFile(FileName);
  if Code = nil then
    exit(inherited GetStamp(FileName, Stamp));
  if not Code.Modified and Code.FileOnDiskHasChanged then
    Code.Reload;
  Stamp := -1 - Int64(Code.ChangeStep);
  Result := True;
end;

function TEditorHost.GetText(const FileName: string): string;
var
  Code: TCodeBuffer;
begin
  Code := CodeToolBoss.FindFile(FileName);
  if Code <> nil then
    Result := Code.Source
  else
    Result := inherited GetText(FileName);
end;

function TEditorHost.FindUnit(const Name, InFile, FromFile: string): string;
var
  Path, Extension, LowerName: string;
  Code: TCodeBuffer;
begin
  if InFile <> '' then
    begin
    Result := StringReplace(StringReplace(InFile, '\', PathDelim, [rfReplaceAll]), '/', PathDelim, [rfReplaceAll]);
    Result := ExpandFileName(ConcatPaths([ExtractFilePath(FromFile), Result]));
    if FileExists(Result) or (CodeToolBoss.FindFile(Result) <> nil) then
      exit;
    end;
  LowerName := LowerCase(Name);
  for Path in SearchPath(FromFile) do
    for Extension in UnitExtensions do
      begin
      Result := FindIn(Path, LowerName + Extension);
      if Result <> '' then
        exit;
      end;
  // One that the editor has, but not the disk.
  for Extension in UnitExtensions do
    begin
    Code := CodeToolBoss.FindFile(ExtractFilePath(FromFile) + LowerName + Extension);
    if Code = nil then
      Code := CodeToolBoss.FindFile(ExtractFilePath(FromFile) + Name + Extension);
    if Code <> nil then
      exit(Code.Filename);
    end;
  Result := SourceLibrary.FindUnit(Name, FromFile);
end;

procedure TEditorHost.GetContext(const FileName: string; out Defines: TStringList; out Includes: TIncludeFiles);
var
  Context: TSyntaxContext;
begin
  Context := TSyntaxContext.Create(FileName);
  try
    Context.HandOver(Defines, Includes);
  finally
    Context.Free;
  end;
end;

procedure TEditorHost.GetUnitFiles(const FileName: string; Units: TStrings);
var
  Names: TStringList;
  Seen: TFPHashList;
  Path, Name, Real: string;
  I, P: Integer;
begin
  Seen := TFPHashList.Create;
  Names := TStringList.Create;
  try
    for Path in SearchPath(FileName) do
      for Name in FolderOf(Path).Files do
        begin
        P := Pos('=', Name);
        Real := Copy(Name, P + 1, MaxInt);
        if not CanBeUnit(Real) or (Path + Real = FileName) then
          continue;
        Real := ChangeFileExt(Real, '');
        if Seen.Find(LowerCase(Real)) <> nil then
          continue;
        Seen.Add(LowerCase(Real), Self);
        Units.Add(Real + '=' + Path + Copy(Name, P + 1, MaxInt));
        end;
    SourceLibrary.GetUnitNames(Names);
    for I := 0 to Names.Count - 1 do
      if Seen.Find(Names[I]) = nil then
        Units.Add(Names[I] + '=');
  finally
    Names.Free;
    Seen.Free;
  end;
end;

{ TPascalEngine }

function FindLibraryInclude(const Name, FromFile: string): string;
begin
  Result := PascalEngine.Host.SourceLibrary.FindInclude(Name, FromFile);
end;

procedure TPascalEngine.CreateParts;
begin
  FVersion := ProjectsVersion;
  FHost := TEditorHost.Create;
  FEngine := TEngine.Create(FHost);
  FServices := TServices.Create(FEngine);
end;

procedure TPascalEngine.FreeParts;
begin
  FreeAndNil(FServices);
  // It frees the host.
  FreeAndNil(FEngine);
  FHost := nil;
end;

constructor TPascalEngine.Create;
begin
  inherited Create;
  CreateParts;
  FPositions := TFPHashObjectList.Create(True);
  FMainFiles := TStringList.Create;
  FMainFiles.CaseSensitive := True;
end;

destructor TPascalEngine.Destroy;
begin
  FMainFiles.Free;
  FPositions.Free;
  FreeParts;
  inherited Destroy;
end;

procedure TPascalEngine.Start;
begin
  FPositions.Clear;
  // Other search paths or defines: nothing that was read counts any more.
  if FVersion <> ProjectsVersion then
    begin
    FreeParts;
    FMainFiles.Clear;
    CreateParts;
    end;
  FEngine.Start;
end;

procedure TPascalEngine.Prepare(const FileName: string);
begin
  // An include file needs the search for its unit, which is done when somebody asks.
  if not CanBeUnit(FileName) and (Pos(LowerCase(ExtractFileExt(FileName)) + '.', '.lpr.dpr.') = 0) then
    exit;
  FPrepared := FileName;
  FNextUnit := -1;
end;

function TPascalEngine.PrepareNext: Boolean;
var
  Module: TModule;
  I: Integer;
begin
  Result := False;
  if FPrepared = '' then
    exit;
  try
    if FNextUnit < 0 then
      Start;
    Module := FEngine.GetModule(FPrepared);
    if Module = nil then
      begin
      FPrepared := '';
      exit;
      end;
    Inc(FNextUnit);
    I := FNextUnit - 1;
    if I = 0 then
      FEngine.GetUnit('system', '', FPrepared)
    else if (I > 0) and (I <= Length(Module.UsedUnits)) then
      FEngine.GetUnit(Module.UsedUnits[I - 1].Name, Module.UsedUnits[I - 1].InFile, FPrepared);
    Result := I < Length(Module.UsedUnits);
    if not Result then
      FPrepared := '';
  except
    // The request that needs it will tell.
    on Exception do
      FPrepared := '';
  end;
end;

function PrepareNextPart: Boolean;
begin
  Result := (_PascalEngine <> nil) and _PascalEngine.PrepareNext;
end;

function TPascalEngine.PositionsOf(const FileName: string): TSourcePositions;
begin
  Result := TSourcePositions(FPositions.Find(FileName));
  if Result <> nil then
    exit;
  Result := TSourcePositions.Create(FHost.GetText(FileName));
  FPositions.Add(FileName, Result);
end;

function TPascalEngine.MainFileOf(const FileName: string): string;
var
  Candidates: TStringList;
  Name, Candidate, Text: string;
  Module: TModule;
  Used: string;
  P, I: Integer;
begin
  Result := '';
  if CanBeUnit(FileName) or (Pos(LowerCase(ExtractFileExt(FileName)) + '.', '.lpr.dpr.lpk.dpk.') > 0) then
    exit;
  // The one that had it last time.
  I := FMainFiles.IndexOfName(FileName);
  if I >= 0 then
    begin
    Result := FMainFiles.ValueFromIndex[I];
    Module := FEngine.GetModule(Result);
    if Module <> nil then
      for Used in Module.Tree.Files do
        if Used = FileName then
          exit;
    FMainFiles.Delete(I);
    Result := '';
    end;
  Name := LowerCase(ExtractFileName(FileName));
  Candidates := TStringList.Create;
  try
    FindAllFiles(Candidates, ExtractFilePath(FileName), '*.pas;*.pp;*.p;*.lpr;*.dpr', False);
    FindAllFiles(Candidates, ExtractFilePath(ExcludeTrailingPathDelimiter(ExtractFilePath(FileName))), '*.pas;*.pp;*.p;*.lpr;*.dpr', False);
    for Candidate in Candidates do
      begin
      Text := LowerCase(FHost.GetText(Candidate));
      P := Pos(ChangeFileExt(Name, ''), Text);
      if (P = 0) or (Pos('{$i', Text) = 0) then
        continue;
      Module := FEngine.GetModule(Candidate);
      if Module = nil then
        continue;
      for Used in Module.Tree.Files do
        if Used = FileName then
          begin
          FMainFiles.Add(FileName + '=' + Candidate);
          exit(Candidate);
          end;
      end;
  finally
    Candidates.Free;
  end;
end;

function TPascalEngine.OffsetOf(const FileName: string; Position: TPosition): Integer;
begin
  Result := PositionsOf(FileName).GetOffset(Position.line, Position.character);
end;

procedure TPascalEngine.SetRange(Range: TRange; const Place: TPlace);
begin
  PositionsOf(Place.FileName).SetRange(Range, Place.Start, Place.Stop);
end;

function TPascalEngine.LocationOf(const Place: TPlace): TLocation;
begin
  Result := nil;
  if Place.FileName = '' then
    exit;
  Result := TLocation.Create;
  Result.uri := PathToURI(Place.FileName);
  SetRange(Result.range, Place);
end;

function TPascalEngine.SymbolAt(const FileName: string; Position: TPosition; out Module: TModule; out Token: Integer): TFound;
begin
  Result := FServices.SymbolAt(FileName, MainFileOf(FileName), OffsetOf(FileName, Position), Module, Token);
end;

function TPascalEngine.UnitOf(Symbol: TSymbol; From: TModule): TSymbol;
var
  I: Integer;
  Module: TModule;
begin
  Result := Symbol;
  if (Symbol = nil) or (Symbol.Kind <> TSymbolKind.UnitName) or (From = nil) then
    exit;
  for I := 0 to High(From.UsedUnits) do
    if From.UsedUnits[I].Symbol = Symbol then
      begin
      Module := FEngine.GetUnit(From.UsedUnits[I].Name, From.UsedUnits[I].InFile, From.FileName);
      if (Module <> nil) and (Module.UnitSymbol <> nil) then
        Result := Module.UnitSymbol;
      exit;
      end;
end;

initialization
  FindIncludeElsewhere := @FindLibraryInclude;
  OnIdle := @PrepareNextPart;

finalization
  OnIdle := nil;
  FindIncludeElsewhere := nil;
  ResetPascalEngine;
end.
