// Pascal Language Server
// Copyright 2020 Ryan Joseph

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
unit PasLS.DocumentSymbol;

{$mode objfpc}{$H+}

interface

uses
  { RTL }
  Classes,  FPJson, FPJsonRPC,
  { Code Tools }
  CodeToolManager, CodeCache,
  { Protocol }
  LSP.Base, LSP.Basic, LSP.BaseTypes, LSP.Streaming, LSP.DocumentSymbol, PasLS.Symbols;

Type
  { The document symbol request is sent from the client to the server. The returned result is either:

    * SymbolInformation[] which is a flat list of all symbols found in a given text document.
      Then neither the symbol’s location range nor the symbol’s container name should be used to infer a hierarchy.
    * DocumentSymbol[] which is a hierarchy of symbols found in a given text document. }

    TDocumentSymbolRequest = class(specialize TLSPRequest<TDocumentSymbolParams, TLSPStreamable>)
      function DoExecute(const Params: TJSONData; AContext: TJSONRPCCallContext): TJSONData; override;
    end;

// The names of a file for the symbols of the workspace, such as 'TClass.Method'.
procedure CollectSymbols(Code: TCodeBuffer; Target: TSymbolItems);

implementation

uses
  { RTL }
  SysUtils,
  { Syntax }
  PasSyntax.Parser, PasSyntax.Outline,
  { Protocol }
  PasLS.Settings, PasLS.Syntax;
{ TSymbolWriter }

type
  { Turns the outline of a file into the symbols of the protocol, in the form that the client wants.

    In both, the methods in the implementation belong to their class, which then is there a second time. }

  TSymbolWriter = class
  private
    FPositions: TSourcePositions;
    FUri: string;
    FFlat: TSymbolItems;
    FPart: TOutlineKind;
    FOverloads: TStringList;
    function IsExcluded(Kind: TOutlineKind): Boolean;
    function NameWithPolicy(Item: TOutlineItem; out Name: string): Boolean;
    procedure AddFlat(Kind: TSymbolKind; const Name: string; Start, Stop: Integer);
    procedure WriteFlat(Item: TOutlineItem; const Path: string; InType: Boolean);
    procedure WriteTree(Item: TOutlineItem; Target: TDocumentSymbolItems);
  public
    constructor Create(Code: TCodeBuffer);
    destructor Destroy; override;
    function Flat(Root: TOutlineItem): TJSONData;
    function Hierarchical(Root: TOutlineItem): TJSONData;
  end;

const
  SymbolKinds: array[TOutlineKind] of TSymbolKind = (TSymbolKind._File, TSymbolKind._Namespace, TSymbolKind._Namespace, TSymbolKind._Class,
    TSymbolKind._Interface, TSymbolKind._Struct, TSymbolKind._Enum, TSymbolKind._EnumMember, TSymbolKind._TypeParameter, TSymbolKind._Constant,
    TSymbolKind._Variable, TSymbolKind._Field, TSymbolKind._Property, TSymbolKind._Function, TSymbolKind._Method);
  Parts = [TOutlineKind.InterfacePart, TOutlineKind.ImplementationPart];

constructor TSymbolWriter.Create(Code: TCodeBuffer);
begin
  inherited Create;
  FPositions := TSourcePositions.Create(Code.Source);
  FUri := PathToURI(Code.Filename);
  FFlat := TSymbolItems.Create;
  FOverloads := TStringList.Create;
  FOverloads.Sorted := True;
end;

destructor TSymbolWriter.Destroy;
begin
  FOverloads.Free;
  FFlat.Free;
  FPositions.Free;
  inherited Destroy;
end;

function TSymbolWriter.IsExcluded(Kind: TOutlineKind): Boolean;
begin
  case Kind of
    TOutlineKind.FieldItem: Result := ServerSettings.IsSymbolExcluded(TExcludableSymbol.esFields);
    TOutlineKind.PropertyItem: Result := ServerSettings.IsSymbolExcluded(TExcludableSymbol.esProperties);
    TOutlineKind.ConstItem: Result := ServerSettings.IsSymbolExcluded(TExcludableSymbol.esConstants);
    TOutlineKind.EnumValue: Result := ServerSettings.IsSymbolExcluded(TExcludableSymbol.esEnumMembers);
  else
    Result := False;
  end;
end;

// For a routine of a unit or program. False if the setting overloadPolicy leaves it out.
function TSymbolWriter.NameWithPolicy(Item: TOutlineItem; out Name: string): Boolean;
var
  Key: string;
  I, Count: Integer;
begin
  Name := Item.Name;
  Result := True;
  Key := IntToStr(Ord(FPart)) + '.' + Item.Container + '.' + Item.Name;
  I := FOverloads.IndexOf(Key);
  if I < 0 then
    begin
    FOverloads.Add(Key);
    exit;
    end;
  Count := PtrInt(FOverloads.Objects[I]) + 1;
  FOverloads.Objects[I] := TObject(PtrInt(Count));
  case ServerSettings.overloadPolicy of
    TOverloadPolicy.Suffix: Name := Name + '$' + IntToStr(Count);
    TOverloadPolicy.Ignore: Result := False;
  end;
end;

procedure TSymbolWriter.AddFlat(Kind: TSymbolKind; const Name: string; Start, Stop: Integer);
var
  Symbol: TSymbol;
begin
  Symbol := FFlat.Add;
  Symbol.name := Name;
  Symbol.kind := Kind;
  Symbol.location.uri := FUri;
  FPositions.SetRange(Symbol.location.range, Start, Stop);
end;

// The names have their path, such as 'TClass.Method.Nested'.
procedure TSymbolWriter.WriteFlat(Item: TOutlineItem; const Path: string; InType: Boolean);
var
  Child: TOutlineItem;
  Name, LastClass: string;
  LastClassStart, LastClassIndex: Integer;
  IsRoutine: Boolean;
begin
  LastClass := '';
  LastClassStart := 0;
  LastClassIndex := 0;
  for Child in Item.Children do
    begin
    if IsExcluded(Child.Kind) then
      continue;
    if Child.Kind in Parts then
      begin
      FPart := Child.Kind;
      if not ServerSettings.IsSymbolExcluded(TExcludableSymbol.esSectionContainers) then
        AddFlat(SymbolKinds[Child.Kind], Child.Name, Child.Start, Child.Stop);
      WriteFlat(Child, '', False);
      FPart := TOutlineKind.Source;
      continue;
      end;
    IsRoutine := Child.Kind in [TOutlineKind.RoutineItem, TOutlineKind.MethodItem];
    if IsRoutine and (FPart = TOutlineKind.InterfacePart) and ServerSettings.IsSymbolExcluded(TExcludableSymbol.esInterfaceMethodDecls) then
      continue;
    if (Child.Kind = TOutlineKind.ClassItem) and (FPart = TOutlineKind.ImplementationPart)
      and ServerSettings.IsSymbolExcluded(TExcludableSymbol.esImplClassDefs) then
      continue;
    Name := Child.Name;
    if IsRoutine and (Path = '') and not NameWithPolicy(Child, Name) then
      continue;
    if Child.Container <> '' then
      Name := Child.Container + '.' + Name;
    AddFlat(SymbolKinds[Child.Kind], Path + Name, Child.Start, Child.Stop);
    WriteFlat(Child, Path + Name + '.', not IsRoutine);
    // The class of methods that follow each other, once.
    if (Child.Container <> '') and not InType and not ((FPart = TOutlineKind.ImplementationPart)
      and ServerSettings.IsSymbolExcluded(TExcludableSymbol.esImplClassDefs)) then
      begin
      if SameText(Child.Container, LastClass) then
        FPositions.SetRange(FFlat.Items[LastClassIndex].location.range, LastClassStart, Child.Stop)
      else
        begin
        LastClass := Child.Container;
        LastClassStart := Child.Start;
        LastClassIndex := FFlat.Count;
        AddFlat(TSymbolKind._Class, LastClass, Child.Start, Child.Stop);
        end;
      end;
    end;
end;

procedure TSymbolWriter.WriteTree(Item: TOutlineItem; Target: TDocumentSymbolItems);
var
  Child: TOutlineItem;
  Classes: TStringList;
  Symbol, ClassSymbol: TDocumentSymbol;
  Items: TDocumentSymbolItems;
  Name: string;
  I, Line, Character: Integer;
begin
  Classes := TStringList.Create;
  try
    for Child in Item.Children do
      begin
      if IsExcluded(Child.Kind) then
        continue;
      if Child.Kind in Parts then
        FPart := Child.Kind;
      Name := Child.Name;
      if (Item.Kind in Parts + [TOutlineKind.Source]) and (Child.Kind in [TOutlineKind.RoutineItem, TOutlineKind.MethodItem])
        and not NameWithPolicy(Child, Name) then
        continue;
      Items := Target;
      if Child.Container <> '' then
        begin
        I := Classes.IndexOf(Child.Container);
        if I >= 0 then
          begin
          ClassSymbol := TDocumentSymbol(Classes.Objects[I]);
          FPositions.GetPosition(Child.Stop, Line, Character);
          ClassSymbol.range.&end.line := Line;
          ClassSymbol.range.&end.character := Character;
          end
        else
          begin
          ClassSymbol := Target.Add;
          ClassSymbol.name := Child.Container;
          ClassSymbol.kind := TSymbolKind._Class;
          FPositions.SetRange(ClassSymbol.range, Child.Start, Child.Stop);
          FPositions.SetRange(ClassSymbol.selectionRange, Child.NameStart, Child.NameStop);
          Classes.AddObject(Child.Container, ClassSymbol);
          end;
        Items := ClassSymbol.children;
        end;
      Symbol := Items.Add;
      Symbol.name := Name;
      Symbol.kind := SymbolKinds[Child.Kind];
      FPositions.SetRange(Symbol.range, Child.Start, Child.Stop);
      FPositions.SetRange(Symbol.selectionRange, Child.NameStart, Child.NameStop);
      WriteTree(Child, Symbol.children);
      if Child.Kind in Parts then
        FPart := TOutlineKind.Source;
      end;
  finally
    Classes.Free;
  end;
end;

function TSymbolWriter.Flat(Root: TOutlineItem): TJSONData;
begin
  WriteFlat(Root, '', False);
  Result := specialize TLSPStreaming<TSymbolItems>.ToJSON(FFlat);
end;

function TSymbolWriter.Hierarchical(Root: TOutlineItem): TJSONData;
var
  Items: TDocumentSymbolItems;
begin
  Items := TDocumentSymbolItems.Create;
  try
    WriteTree(Root, Items);
    Result := specialize TLSPStreaming<TDocumentSymbolItems>.ToJSON(Items);
  finally
    Items.Free;
  end;
end;

procedure CollectSymbols(Code: TCodeBuffer; Target: TSymbolItems);
var
  Tree: TSyntaxResult;
  Root: TOutlineItem;
  Writer: TSymbolWriter;
  I: Integer;
begin
  Tree := ParseCode(Code);
  Root := BuildOutline(Tree);
  Writer := TSymbolWriter.Create(Code);
  try
    Writer.WriteFlat(Root, '', False);
    for I := 0 to Writer.FFlat.Count - 1 do
      // The parts of a unit are no names.
      if Writer.FFlat.Items[I].kind <> TSymbolKind._Namespace then
        with Target.Add do
          begin
          name := Writer.FFlat.Items[I].name;
          kind := Writer.FFlat.Items[I].kind;
          location.uri := Writer.FUri;
          location.range.Assign(Writer.FFlat.Items[I].location.range);
          end;
  finally
    Writer.Free;
    Root.Free;
    Tree.Root.Release;
  end;
end;

{ TDocumentSymbolRequest }

function TDocumentSymbolRequest.DoExecute(const Params: TJSONData; AContext: TJSONRPCCallContext): TJSONData;
var
  Input: TDocumentSymbolParams;
  Code: TCodeBuffer;
  Tree: TSyntaxResult;
  Root: TOutlineItem;
  Writer: TSymbolWriter;
begin
  Input := specialize TLSPStreaming<TDocumentSymbolParams>.ToObject(Params);
  try
    Code := CodeToolBoss.FindFile(Input.textDocument.LocalPath);
  finally
    Input.Free;
  end;
  if Code = nil then
    exit(TJSONNull.Create);
  if ServerSettings.useCodeTools then
    begin
    Result := SymbolManager.FindDocumentSymbols(Code.Filename);
    if Result = nil then
      Result := TJSONNull.Create;
    exit;
    end;
  Tree := ParseCode(Code);
  Root := BuildOutline(Tree);
  Writer := TSymbolWriter.Create(Code);
  try
    if GetSymbolMode = smHierarchical then
      Result := Writer.Hierarchical(Root)
    else
      Result := Writer.Flat(Root);
  finally
    Writer.Free;
    Root.Free;
    Tree.Root.Release;
  end;
end;

end.
