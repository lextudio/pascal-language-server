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
unit PasLS.Navigation;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, LSP.Base, LSP.Basic, LSP.Hover, LSP.DocumentHighlight, LSP.Rename, LSP.CallHierarchy, LSP.DocumentSymbol,
  PasSyntax.Tree, PasSyntax.Lexer, PasSyntax.Semantics, PasSyntax.Services;

// The answers of pascal-frontend to the questions about a name. Each one is nil if there is nothing to say.
function DeclarationAt(const FileName: string; Position: TPosition): TLocation;
// From the declaration of a routine to its body, and back.
function ImplementationAt(const FileName: string; Position: TPosition): TLocation;
function HoverAt(const FileName: string; Position: TPosition): THoverResponse;
// The same name in the file, or the keywords that belong together.
procedure FindHighlights(const FileName: string; Position: TPosition; Items: TDocumentHighlightItems);
procedure FindReferencesAt(const FileName: string; Position: TPosition; WithDeclaration: Boolean; Items: TLocationItems);
function PrepareRenameAt(const FileName: string; Position: TPosition): TPrepareRenameResult;
function RenameAt(const FileName: string; Position: TPosition; const NewName: string): TWorkspaceEdit;
function CallItemAt(const FileName: string; Position: TPosition): TCallHierarchyItem;
procedure FindOutgoingCalls(Item: TCallHierarchyItem; Calls: TOutgoingCalls);
procedure FindIncomingCalls(Item: TCallHierarchyItem; Calls: TIncomingCalls);

// The files in which a symbol can be used.
function FilesOf(Symbol: TSymbol; const FileName: string): TStringList;

implementation

uses
  LSP.BaseTypes, PasLS.Settings, PasLS.CodeUtils, PasLS.Engine, PasLS.Projects;

function DeclarationAt(const FileName: string; Position: TPosition): TLocation;
var
  Module: TModule;
  Token, Offset, P, Start: Integer;
  Symbol: TSymbol;
  Trivia: TTrivia;
  Text, Name, Used: string;
  Place: TPlace;
begin
  PascalEngine.Start;
  Symbol := PascalEngine.UnitOf(PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol, Module);
  // In a body, a parameter is the one in its head; from there it goes to the interface.
  if (Symbol = nil) or (Symbol.Kind <> TSymbolKind.Parameter) or (Module.Tokens[Token].Symbol = Symbol) then
    Symbol := PascalEngine.Services.DeclarationOf(Symbol);
  Result := PascalEngine.LocationOf(PascalEngine.Services.PlaceOf(Symbol));
  if (Result <> nil) or (Module = nil) or (Module.FileName <> FileName) then
    exit;
  // On the directive of an include file: to the file.
  Offset := PascalEngine.OffsetOf(FileName, Position);
  for Trivia in Module.Tree.Trivia do
    if (Trivia.Kind = TTriviaKind.Directive) and (Trivia.Start <= Offset) and (Offset <= Trivia.Stop) then
      begin
      Text := Copy(PascalEngine.Host.GetText(FileName), Trivia.Start + 1, Trivia.Stop - Trivia.Start);
      P := Pos('$I', UpperCase(Text));
      if P = 0 then
        exit;
      while (P <= Length(Text)) and (Text[P] > ' ') do
        Inc(P);
      while (P <= Length(Text)) and (Text[P] in [' ', #9, '''']) do
        Inc(P);
      Start := P;
      while (P <= Length(Text)) and not (Text[P] in ['''', '}', '*', ' ']) do
        Inc(P);
      Name := LowerCase(ExtractFileName(StringReplace(Copy(Text, Start, P - Start), '\', '/', [rfReplaceAll])));
      if Name = '' then
        exit;
      for Used in Module.Tree.Files do
        if (Used <> FileName) and ((LowerCase(ExtractFileName(Used)) = Name) or (LowerCase(ChangeFileExt(ExtractFileName(Used), '')) = Name)) then
          begin
          Place := Default(TPlace);
          Place.FileName := Used;
          exit(PascalEngine.LocationOf(Place));
          end;
      end;
end;

// On a name in a body, the routine that it means.
function ImplementationAt(const FileName: string; Position: TPosition): TLocation;
var
  Module: TModule;
  Token, Node: Integer;
  Symbol: TSymbol;
begin
  PascalEngine.Start;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if (Symbol <> nil) and (Symbol.Kind = TSymbolKind.Routine) then
    begin
    // From a call always to the body, if there is one.
    if (Module.Tokens[Token].Symbol <> Symbol) and (Module.ChildNode(Module.Tokens[Token].Parent, TSyntaxKind.RoutineBody) < 0)
      and (Symbol.Module.ChildNode(Symbol.Node, TSyntaxKind.RoutineBody) >= 0) then
      exit(PascalEngine.LocationOf(PascalEngine.Services.PlaceOf(Symbol)));
    exit(PascalEngine.LocationOf(PascalEngine.Services.PlaceOf(PascalEngine.Services.OtherSide(Symbol))));
    end;
  Result := nil;
  if Module = nil then
    exit;
  // Elsewhere in a declaration or a body, its other side.
  Node := NodeAt(Module, FileName, PascalEngine.OffsetOf(FileName, Position) + 1);
  while Node >= 0 do
    begin
    if (Module.KindOf(Node) = TSyntaxKind.RoutineDeclaration) and (Module.Nodes[Node].Scope <> nil) then
      begin
      Result := PascalEngine.LocationOf(PascalEngine.Services.PlaceOf(PascalEngine.Services.OtherSide(Module.Nodes[Node].Scope.Owner)));
      if Result <> nil then
        exit;
      end;
    Node := Module.Nodes[Node].Parent;
    end;
end;

function HoverAt(const FileName: string; Position: TPosition): THoverResponse;
var
  Module: TModule;
  Token: Integer;
  Found: TFound;
  Text, Comment: string;
  Place: TPlace;
begin
  Result := nil;
  PascalEngine.Start;
  Found := PascalEngine.SymbolAt(FileName, Position, Module, Token);
  Text := PascalEngine.Services.TextOf(Found);
  if Text = '' then
    exit;
  Text := '```pascal' + #10 + Text + #10 + '```';
  Comment := PascalEngine.Services.DocumentationOf(PascalEngine.Services.DeclarationOf(Found.Symbol));
  if Comment <> '' then
    Text := Text + #10#10 + '---' + #10 + Comment;
  Result := THoverResponse.Create;
  Result.contents.PlainText := False;
  Result.contents.value := Text;
  Place.FileName := FileName;
  Place.Start := Module.Tokens[Token].Start;
  Place.Stop := StopOf(Module, Token);
  PascalEngine.SetRange(Result.range, Place);
end;

procedure FindHighlights(const FileName: string; Position: TPosition; Items: TDocumentHighlightItems);
var
  Module: TModule;
  Token, I, Count: Integer;
  Symbol: TSymbol;
  Places: TPlaceArray;
  Item: TChild;

  procedure Add(const Place: TPlace);
  var
    Highlight: TDocumentHighlight;
  begin
    if Place.FileName <> FileName then
      exit;
    Highlight := Items.Add;
    Highlight.kind := TDocumentHighlightKind.Text;
    PascalEngine.SetRange(Highlight.range, Place);
  end;

begin
  PascalEngine.Start;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if Module = nil then
    exit;
  Places := nil;
  Count := 0;
  if Symbol <> nil then
    begin
    PascalEngine.Services.FindReferences(Module.FileName, Symbol, False, Places, Count);
    for I := 0 to Count - 1 do
      Add(Places[I]);
    exit;
    end;
  if (Token >= 0) and (Module.Tokens[Token].Token.Kind = TSyntaxKind.Identifier) then
    exit;
  // 'begin' and 'end', or 'try', 'finally' and 'end'.
  Token := TokenBefore(Module, FileName, PascalEngine.OffsetOf(FileName, Position) + 1);
  if (Token < 0) or not (Module.Tokens[Token].Token.Kind in [TSyntaxKind.KwAnd..TSyntaxKind.KwXor])
    or not (Module.KindOf(Module.Tokens[Token].Parent) in [TSyntaxKind.Block, TSyntaxKind.AsmBlock, TSyntaxKind.IfStatement, TSyntaxKind.CaseStatement,
      TSyntaxKind.CaseElse, TSyntaxKind.ForStatement, TSyntaxKind.WhileStatement, TSyntaxKind.RepeatStatement, TSyntaxKind.WithStatement,
      TSyntaxKind.TryStatement, TSyntaxKind.ClassType, TSyntaxKind.RecordType, TSyntaxKind.ObjectType, TSyntaxKind.InterfaceType]) then
    exit;
  for Item in Module.Children(Module.Tokens[Token].Parent) do
    if (Item.Token >= 0) and (Item.Kind in [TSyntaxKind.KwAnd..TSyntaxKind.KwXor]) and (Module.Tokens[Item.Token].Token.Text <> '') then
      begin
      SetLength(Places, Count + 1);
      Places[Count].FileName := Module.FileOf(Item.Token);
      Places[Count].Start := Module.Tokens[Item.Token].Start;
      Places[Count].Stop := StopOf(Module, Item.Token);
      Inc(Count);
      end;
  // One alone says nothing.
  if Count > 1 then
    for I := 0 to Count - 1 do
      Add(Places[I]);
end;

{ References }

function IsLocal(Symbol: TSymbol): Boolean;
begin
  Result := (Symbol.Kind in [TSymbolKind.Parameter, TSymbolKind.ResultValue, TSymbolKind.SelfValue, TSymbolKind.LabelName, TSymbolKind.GenericParameter])
    or (Symbol.Module <> nil) and (Symbol.Scope <> nil) and ((Symbol.Scope.Kind in [TScopeKind.RoutineScope, TScopeKind.Inner])
    or (Symbol.Scope = Symbol.Module.ImplementationScope) or (Symbol.Visibility in [TVisibility.IsPrivate, TVisibility.StrictPrivate])
    or Symbol.Module.IsProgram);
end;

function FilesOf(Symbol: TSymbol; const FileName: string): TStringList;
var
  Root, Name: string;
  All: TStringList;
begin
  Result := TStringList.Create;
  if (Symbol.Module <> nil) and (Symbol.Module.FileName <> '') then
    Result.Add(Symbol.Module.FileName);
  if IsLocal(Symbol) then
    exit;
  if Result.IndexOf(FileName) < 0 then
    Result.Add(FileName);
  Root := FileName;
  if ServerSettings.&program <> '' then
    Root := ServerSettings.&program;
  // The whole project, if the file belongs to it.
  if (ProjectFolder <> '') and (Pos(ProjectFolder, Root) = 1) then
    Root := ProjectFolder;
  All := TStringList.Create;
  try
    GetProjectUnits(Root, All, False, nil, True);
    for Name in All do
      if Result.IndexOf(Name) < 0 then
        Result.Add(Name);
  finally
    All.Free;
  end;
end;

// Reading a text is much quicker than to understand it. A name can also be in an include file.
function CanHave(const FileName, LowerName: string): Boolean;
var
  Text: string;
  Stamp: Int64;
begin
  if not PascalEngine.Host.GetStamp(FileName, Stamp) then
    exit(False);
  Text := LowerCase(PascalEngine.Host.GetText(FileName));
  Result := (Pos(LowerName, Text) > 0) or (Pos('{$i ', Text) > 0) or (Pos('{$include', Text) > 0);
end;

function LastName(Symbol: TSymbol): string;
begin
  Result := Copy(Symbol.Name, LastDelimiter('.', Symbol.Name) + 1, MaxInt);
end;

procedure SortPlaces(var Places: TPlaceArray; Count: Integer);

  function IsLess(const A, B: TPlace): Boolean;
  begin
    if A.FileName <> B.FileName then
      Result := A.FileName < B.FileName
    else
      Result := A.Start < B.Start;
  end;

  procedure Sort(First, Last: Integer);
  var
    I, J: Integer;
    Middle, Other: TPlace;
  begin
    while First < Last do
      begin
      I := First;
      J := Last;
      Middle := Places[(First + Last) div 2];
      repeat
        while IsLess(Places[I], Middle) do
          Inc(I);
        while IsLess(Middle, Places[J]) do
          Dec(J);
        if I <= J then
          begin
          Other := Places[I];
          Places[I] := Places[J];
          Places[J] := Other;
          Inc(I);
          Dec(J);
          end;
      until I > J;
      Sort(First, J);
      First := I;
      end;
  end;

var
  I, Kept: Integer;
begin
  Sort(0, Count - 1);
  // An include file of two units was found twice.
  Kept := 0;
  for I := 0 to Count - 1 do
    if (Kept = 0) or (Places[I].FileName <> Places[Kept - 1].FileName) or (Places[I].Start <> Places[Kept - 1].Start) then
      begin
      Places[Kept] := Places[I];
      Inc(Kept);
      end;
  SetLength(Places, Kept);
end;

function CollectPlaces(Symbol: TSymbol; const FileName: string; AllOverrides: Boolean): TPlaceArray;
var
  Files: TStringList;
  Name, LowerName: string;
  Count: Integer;
begin
  Result := nil;
  Count := 0;
  LowerName := LowerCase(LastName(Symbol));
  Files := FilesOf(Symbol, FileName);
  try
    for Name in Files do
      if CanHave(Name, LowerName) then
        PascalEngine.Services.FindReferences(Name, Symbol, AllOverrides, Result, Count);
  finally
    Files.Free;
  end;
  SortPlaces(Result, Count);
end;

procedure FindReferencesAt(const FileName: string; Position: TPosition; WithDeclaration: Boolean; Items: TLocationItems);
var
  Module: TModule;
  Token: Integer;
  Symbol: TSymbol;
  Place, Declaration: TPlace;
  Item: TLocationItem;
begin
  PascalEngine.Start;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if Symbol = nil then
    exit;
  Symbol := PascalEngine.UnitOf(Symbol, Module);
  Declaration := PascalEngine.Services.PlaceOf(PascalEngine.Services.DeclarationOf(Symbol));
  for Place in CollectPlaces(Symbol, Module.FileName, False) do
    begin
    if not WithDeclaration and (Place.FileName = Declaration.FileName) and (Place.Start = Declaration.Start) then
      continue;
    Item := Items.Add;
    Item.uri := PathToURI(Place.FileName);
    PascalEngine.SetRange(Item.range, Place);
    end;
end;

{ Rename }

function IsUnder(const FileName, Folder: string): Boolean;
begin
  Result := (Folder <> '') and (Pos(IncludeTrailingPathDelimiter(Folder), FileName) = 1);
end;

// A name that belongs to the compiler or to Lazarus stays, unless they are what the user works on.
function CanRename(Symbol: TSymbol; Module: TModule): Boolean;
var
  FileName: string;
begin
  Result := False;
  if (Symbol = nil) or (Symbol.Module = nil) or (Symbol.Token < 0) or (Symbol.Kind in [TSymbolKind.UnitName, TSymbolKind.ResultValue, TSymbolKind.SelfValue,
    TSymbolKind.Intrinsic]) then
    exit;
  if not (Symbol.Name[1] in ['A'..'Z', 'a'..'z', '_', #128..#255]) then
    exit;
  FileName := Symbol.Module.FileName;
  Result := IsUnder(FileName, ProjectFolder) or (FileName = Module.FileName)
    or not (IsUnder(FileName, Projects.CompilerSources)
    or IsUnder(FileName, Projects.Lazarus));
end;

function PrepareRenameAt(const FileName: string; Position: TPosition): TPrepareRenameResult;
var
  Module: TModule;
  Token: Integer;
  Symbol, Root: TSymbol;
  Place: TPlace;
begin
  Result := nil;
  PascalEngine.Start;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if not CanRename(Symbol, Module) then
    exit;
  Root := PascalEngine.Engine.RootMethod(Symbol);
  if (Root <> nil) and not CanRename(Root, Module) then
    exit;
  Result := TPrepareRenameResult.Create;
  Place.FileName := FileName;
  Place.Start := Module.Tokens[Token].Start;
  Place.Stop := StopOf(Module, Token);
  PascalEngine.SetRange(Result.range, Place);
  Result.placeholder := Module.TextOf(Token);
end;

function IsName(const Text: string): Boolean;
var
  I: Integer;
begin
  Result := (Text <> '') and (Text[1] in ['A'..'Z', 'a'..'z', '_', '&', #128..#255]) and (Text <> '&');
  for I := 2 to Length(Text) do
    if not (Text[I] in ['A'..'Z', 'a'..'z', '_', '0'..'9', #128..#255]) then
      exit(False);
end;

function RenameAt(const FileName: string; Position: TPosition; const NewName: string): TWorkspaceEdit;
var
  Module: TModule;
  Token: Integer;
  Symbol, Root: TSymbol;
  Place: TPlace;
  Last: string;
  Document: TTextDocumentEdit;
  Edit: TTextEdit;
begin
  Result := nil;
  if not IsName(NewName) then
    exit;
  PascalEngine.Start;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if not CanRename(Symbol, Module) then
    exit;
  Root := PascalEngine.Engine.RootMethod(Symbol);
  if (Root <> nil) and not CanRename(Root, Module) then
    exit;
  Result := TWorkspaceEdit.Create;
  Last := '';
  Document := nil;
  for Place in CollectPlaces(Symbol, Module.FileName, True) do
    begin
    if Place.FileName <> Last then
      begin
      Last := Place.FileName;
      Document := Result.documentChanges.Add;
      Document.textDocument.uri := PathToURI(Last);
      if ClientInfo.name = TClients.SublimeTextLSP then
        Document.textDocument.version := nil
      else
        Document.textDocument.version := 0;
      end;
    Edit := Document.edits.Add;
    PascalEngine.SetRange(Edit.range, Place);
    Edit.newText := NewName;
    end;
end;

{ Call hierarchy }

type
  // A routine, or the code of a program.
  TCaller = record
    Module: TModule;
    Routine: TSymbol;
    Block: Integer;
  end;

const
  NoCaller: TCaller = (Module: nil; Routine: nil; Block: -1);

function BlockOf(Module: TModule; Node: Integer): Integer;
begin
  Result := -1;
  if Node >= 0 then
    Result := Module.ChildNode(Node, TSyntaxKind.Block);
end;

function CallerOf(Symbol: TSymbol): TCaller;
var
  Other: TSymbol;
begin
  Result := NoCaller;
  if (Symbol = nil) or (Symbol.Kind <> TSymbolKind.Routine) or (Symbol.Token < 0) then
    exit;
  if Symbol.Module.ChildNode(Symbol.Node, TSyntaxKind.RoutineBody) < 0 then
    begin
    Other := PascalEngine.Services.OtherSide(Symbol);
    if Other <> nil then
      Symbol := Other;
    end;
  Result.Module := Symbol.Module;
  Result.Routine := Symbol;
  Result.Block := BlockOf(Symbol.Module, Symbol.Module.ChildNode(Symbol.Node, TSyntaxKind.RoutineBody));
end;

function MakeItem(const Caller: TCaller; Collection: TCollection = nil): TCallHierarchyItem;
var
  Place, Name: TPlace;
  Last: Integer;
begin
  Result := nil;
  if Caller.Module = nil then
    exit;
  if Caller.Routine <> nil then
    begin
    Name := PascalEngine.Services.PlaceOf(Caller.Routine);
    Place := PascalEngine.Services.ExtentOf(Caller.Routine);
    end
  else
    begin
    Name.FileName := Caller.Module.FileName;
    Name.Start := Caller.Module.Tokens[Caller.Module.Nodes[Caller.Block].FirstToken].Start;
    Name.Stop := StopOf(Caller.Module, Caller.Module.Nodes[Caller.Block].FirstToken);
    Place := Name;
    // With the final '.'.
    Last := Caller.Module.Nodes[Caller.Block].EndToken;
    if (Last >= Caller.Module.TokenCount) or (Caller.Module.Tokens[Last].Token.Kind <> TSyntaxKind.Dot) then
      Dec(Last);
    Place.Stop := StopOf(Caller.Module, Last);
    end;
  Result := TCallHierarchyItem.Create(Collection);
  Result.uri := PathToURI(Name.FileName);
  PascalEngine.SetRange(Result.selectionRange, Name);
  PascalEngine.SetRange(Result.range, Place);
  Result.kind := LSP.DocumentSymbol.TSymbolKind._Function;
  if Caller.Routine = nil then
    Result.name := '<program>'
  else
    begin
    Result.name := Caller.Routine.Name;
    Name := PascalEngine.Services.PlaceOf(Caller.Routine);
    if PascalEngine.Services.ContainerName(PascalEngine.Services.DeclarationOf(Caller.Routine)) <> '' then
      begin
      Result.name := PascalEngine.Services.ContainerName(PascalEngine.Services.DeclarationOf(Caller.Routine)) + '.' + Result.name;
      Result.kind := LSP.DocumentSymbol.TSymbolKind._Method;
      end;
    end;
end;

function FindCaller(const FileName: string; Position: TPosition): TCaller;
var
  Module: TModule;
  Token: Integer;
  Symbol: TSymbol;
  Item: TChild;
begin
  PascalEngine.Start;
  Result := NoCaller;
  Symbol := PascalEngine.SymbolAt(FileName, Position, Module, Token).Symbol;
  if Symbol <> nil then
    exit(CallerOf(Symbol));
  if (Module = nil) or not Module.IsProgram or (Token >= 0) and (Module.Tokens[Token].Token.Kind = TSyntaxKind.Identifier) then
    exit;
  // On the 'begin' or the 'end.' of a program.
  Token := TokenBefore(Module, FileName, PascalEngine.OffsetOf(FileName, Position) + 1);
  for Item in Module.Children(0) do
    if (Item.Kind = TSyntaxKind.Block) and (Token >= 0)
      and ((Token = Module.Nodes[Item.Node].FirstToken) or (Token = Module.Nodes[Item.Node].EndToken - 1) or (Token = Module.Nodes[Item.Node].EndToken)) then
      begin
      Result.Module := Module;
      Result.Block := Item.Node;
      end;
end;

function CallItemAt(const FileName: string; Position: TPosition): TCallHierarchyItem;
begin
  Result := MakeItem(FindCaller(FileName, Position));
end;

// Behind an '@', the routine is not called.
function IsAddress(Module: TModule; Token: Integer): Boolean;
var
  Node, Parent: Integer;
begin
  Node := Module.Tokens[Token].Parent;
  Parent := Module.Nodes[Node].Parent;
  while (Parent >= 0) and (Module.KindOf(Parent) = TSyntaxKind.MemberAccess) do
    begin
    Node := Parent;
    Parent := Module.Nodes[Node].Parent;
    end;
  if Module.KindOf(Node) = TSyntaxKind.UnaryExpression then
    Parent := Node;
  Result := (Parent >= 0) and (Module.KindOf(Parent) = TSyntaxKind.UnaryExpression)
    and (Module.Tokens[Module.Nodes[Parent].FirstToken].Token.Kind = TSyntaxKind.At);
end;

// One entry for each routine, with all places.
procedure AddCall(Calls: TCollection; const Other: TCaller; Module: TModule; Token: Integer);
var
  Item: TCallHierarchyItem;
  Entry: TCallHierarchyCall;
  Place: TPlace;
  Range: TRange;
  I: Integer;
begin
  Item := MakeItem(Other);
  if Item = nil then
    exit;
  Place.FileName := Module.FileOf(Token);
  Place.Start := Module.Tokens[Token].Start;
  Place.Stop := StopOf(Module, Token);
  Range := TRange.Create;
  PascalEngine.SetRange(Range, Place);
  for I := 0 to Calls.Count - 1 do
    begin
    Entry := TCallHierarchyCall(Calls.Items[I]);
    if (Entry.item.uri = Item.uri) and (Entry.item.selectionRange.start.line = Item.selectionRange.start.line)
      and (Entry.item.selectionRange.start.character = Item.selectionRange.start.character) then
      begin
      Item.Free;
      Entry.fromRanges.Add(Range);
      exit;
      end;
    end;
  Entry := TCallHierarchyCall(Calls.Add);
  Entry.item := Item;
  Entry.fromRanges.Add(Range);
end;

procedure FindOutgoingCalls(Item: TCallHierarchyItem; Calls: TOutgoingCalls);
var
  Caller: TCaller;
  I: Integer;
  Symbol: TSymbol;
  FileName: string;
begin
  Caller := FindCaller(URIToPath(Item.uri), Item.selectionRange.start);
  if (Caller.Module = nil) or (Caller.Block < 0) then
    exit;
  FileName := Caller.Module.FileOf(Caller.Module.Nodes[Caller.Block].FirstToken);
  for I := Caller.Module.Nodes[Caller.Block].FirstToken to Caller.Module.Nodes[Caller.Block].EndToken - 1 do
    begin
    if (Caller.Module.Tokens[I].Token.Kind <> TSyntaxKind.Identifier) or (Caller.Module.Tokens[I].Symbol <> nil)
      or (Caller.Module.FileOf(I) <> FileName) then
      continue;
    Symbol := PascalEngine.Engine.Resolve(Caller.Module, I).Symbol;
    if (Symbol <> nil) and (Symbol.Kind = TSymbolKind.Routine) and not IsAddress(Caller.Module, I) then
      AddCall(Calls, CallerOf(Symbol), Caller.Module, I);
    end;
end;

procedure FindIncomingCalls(Item: TCallHierarchyItem; Calls: TIncomingCalls);
var
  Target, Caller: TCaller;
  Files: TStringList;
  Name, LowerName: string;
  Places: TPlaceArray;
  Count, I, Token, Node: Integer;
  Module: TModule;
begin
  Target := FindCaller(URIToPath(Item.uri), Item.selectionRange.start);
  if Target.Routine = nil then
    exit;
  LowerName := LowerCase(Target.Routine.Name);
  Files := FilesOf(PascalEngine.Services.DeclarationOf(Target.Routine), Target.Module.FileName);
  try
    for Name in Files do
      begin
      if not CanHave(Name, LowerName) then
        continue;
      Places := nil;
      Count := 0;
      PascalEngine.Services.FindReferences(Name, PascalEngine.Services.DeclarationOf(Target.Routine), False, Places, Count);
      Module := PascalEngine.Engine.GetModule(Name);
      for I := 0 to Count - 1 do
        begin
        Token := Module.NameIn(Places[I].FileName, Places[I].Start);
        if (Token < 0) or IsAddress(Module, Token) then
          continue;
        // The nearest code around it: the one of a routine, or of the program.
        Node := Module.Tokens[Token].Parent;
        while (Node >= 0) and not ((Module.KindOf(Node) = TSyntaxKind.Block)
          and (Module.KindOf(Module.Nodes[Node].Parent) in [TSyntaxKind.RoutineBody, TSyntaxKind.CompilationUnit])) do
          Node := Module.Nodes[Node].Parent;
        if Node < 0 then
          continue;
        Caller := NoCaller;
        Caller.Module := Module;
        Caller.Block := Node;
        if Module.KindOf(Module.Nodes[Node].Parent) = TSyntaxKind.RoutineBody then
          begin
          Node := Module.Nodes[Module.Nodes[Node].Parent].Parent;
          if (Node < 0) or (Module.Nodes[Node].Scope = nil) or (Module.Nodes[Node].Scope.Owner = nil) then
            continue;
          Caller.Routine := Module.Nodes[Node].Scope.Owner;
          end;
        if Module.FileOf(Module.Nodes[Caller.Block].FirstToken) = Places[I].FileName then
          AddCall(Calls, Caller, Module, Token);
        end;
      end;
  finally
    Files.Free;
  end;
end;

end.
