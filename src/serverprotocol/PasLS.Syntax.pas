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

unit PasLS.Syntax;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, CodeCache, LSP.Basic, PasSyntax.Parser, PasSyntax.Includes;

type
  { TSourcePositions

    Turns positions in bytes, counted from 0, into lines and characters as the protocol counts them, in UTF-16. }

  TSourcePositions = class
  private
    FSource: string;
    FLines: array of Integer;
  public
    constructor Create(const Source: string);
    procedure GetPosition(Offset: Integer; out Line, Character: Integer);
    // A character behind the end of the line is its end.
    function GetOffset(Line, Character: Integer): Integer;
    procedure SetRange(Range: TRange; Start, Stop: Integer);
  end;

  { TSyntaxContext

    What a file needs to be parsed: the defines and include folders that its project gives to its folder. Include files have
    the changes in the editor that are not saved. }

  TSyntaxContext = class
  private
    FDefines: TStringList;
    FIncludes: TIncludeFiles;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;
    // The caller owns them from now on.
    procedure HandOver(out ADefines: TStringList; out AIncludes: TIncludeFiles);
    property Defines: TStringList read FDefines;
    property Includes: TIncludeFiles read FIncludes;
  end;

var
  // For include files that are in none of the folders, such as those of the compiler's units.
  FindIncludeElsewhere: function(const Name, FromFile: string): string;

// The caller releases the root of the tree.
function ParseCode(Code: TCodeBuffer): TSyntaxResult;

implementation

uses
  CodeToolManager, PasSyntax.Projects, PasLS.Projects;

{ TSourcePositions }

constructor TSourcePositions.Create(const Source: string);
var
  P, Count: Integer;
begin
  inherited Create;
  FSource := Source;
  SetLength(FLines, 256);
  Count := 1;
  for P := 1 to Length(Source) do
    if (Source[P] = #10) or ((Source[P] = #13) and ((P = Length(Source)) or (Source[P + 1] <> #10))) then
      begin
      if Count = Length(FLines) then
        SetLength(FLines, Count * 2);
      FLines[Count] := P;
      Inc(Count);
      end;
  SetLength(FLines, Count);
end;

procedure TSourcePositions.GetPosition(Offset: Integer; out Line, Character: Integer);
var
  High, Middle, P: Integer;
begin
  Line := 0;
  High := Length(FLines) - 1;
  while Line < High do
    begin
    Middle := (Line + High + 1) div 2;
    if FLines[Middle] <= Offset then
      Line := Middle
    else
      High := Middle - 1;
    end;
  Character := 0;
  // The first byte of each character counts, and twice for one of four bytes.
  for P := FLines[Line] + 1 to Offset do
    if P <= Length(FSource) then
      case FSource[P] of
        #$80..#$BF: ;
        #$F0..#$FF: Inc(Character, 2);
      else
        Inc(Character);
      end;
end;

function TSourcePositions.GetOffset(Line, Character: Integer): Integer;
var
  Units: Integer;
begin
  if Line < 0 then
    exit(0);
  if Line > High(FLines) then
    exit(Length(FSource));
  Result := FLines[Line];
  while (Character > 0) and (Result < Length(FSource)) and not (FSource[Result + 1] in [#10, #13]) do
    begin
    Units := 1;
    if FSource[Result + 1] >= #$F0 then
      Units := 2;
    Inc(Result);
    while (Result < Length(FSource)) and (FSource[Result + 1] in [#$80..#$BF]) do
      Inc(Result);
    Dec(Character, Units);
    end;
end;

procedure TSourcePositions.SetRange(Range: TRange; Start, Stop: Integer);
var
  Line, Character, EndLine, EndCharacter: Integer;
begin
  GetPosition(Start, Line, Character);
  GetPosition(Stop, EndLine, EndCharacter);
  Range.SetRange(Line, Character, EndLine, EndCharacter);
end;

{ TEditorFiles }

type
  TEditorFiles = class(TIncludeFiles)
  protected
    function Load(const Path: string): TIncludeFile; override;
    function FindElsewhere(const Name, FromFile: string): string; override;
  end;

function TEditorFiles.FindElsewhere(const Name, FromFile: string): string;
begin
  Result := '';
  if FindIncludeElsewhere <> nil then
    Result := FindIncludeElsewhere(Name, FromFile);
end;

function TEditorFiles.Load(const Path: string): TIncludeFile;
var
  Code: TCodeBuffer;
begin
  // The editor has it, perhaps with changes.
  Code := CodeToolBoss.FindFile(Path);
  if (Code = nil) or not Code.Modified then
    exit(inherited Load(Path));
  Result := TIncludeFile.Create;
  Result.Path := Path;
  Result.Text := Code.Source;
end;

{ TSyntaxContext }

constructor TSyntaxContext.Create(const FileName: string);
var
  Options: TBuildOptions;
begin
  inherited Create;
  FDefines := TStringList.Create;
  FIncludes := TEditorFiles.Create;
  Options := Projects.OptionsFor(FileName);
  FDefines.Assign(Options.Defines);
  FIncludes.Paths.Assign(Options.IncludePaths);
end;

destructor TSyntaxContext.Destroy;
begin
  FIncludes.Free;
  FDefines.Free;
  inherited Destroy;
end;

procedure TSyntaxContext.HandOver(out ADefines: TStringList; out AIncludes: TIncludeFiles);
begin
  ADefines := FDefines;
  AIncludes := FIncludes;
  FDefines := nil;
  FIncludes := nil;
end;

function ParseCode(Code: TCodeBuffer): TSyntaxResult;
var
  Context: TSyntaxContext;
begin
  Context := TSyntaxContext.Create(Code.Filename);
  try
    Result := ParsePascal(Code.Source, Context.Defines, Code.Filename, Context.Includes);
  finally
    Context.Free;
  end;
end;

end.
