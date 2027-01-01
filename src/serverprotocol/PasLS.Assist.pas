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
unit PasLS.Assist;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, LSP.Base, LSP.Basic, LSP.Completion, LSP.SignatureHelp, PasSyntax.Tree, PasSyntax.Semantics, PasSyntax.Services;

// The answers of pascal-frontend while somebody types.
procedure CompleteAt(const FileName: string; Position: TPosition; List: TCompletionList);
// Nil outside of a call.
function SignatureAt(const FileName: string; Position: TPosition): TSignatureHelp;

implementation

uses
  LSP.BaseTypes, PasLS.Settings, PasLS.Engine;

const
  Kinds: array[TSymbolKind] of TCompletionItemKind = (TCompletionItemKind.ModuleItem, TCompletionItemKind.ClassItem, TCompletionItemKind.TypeParameterItem,
    TCompletionItemKind.ConstantItem, TCompletionItemKind.VariableItem, TCompletionItemKind.FieldItem, TCompletionItemKind.VariableItem,
    TCompletionItemKind.PropertyItem, TCompletionItemKind.FunctionItem, TCompletionItemKind.EnumMemberItem, TCompletionItemKind.KeywordItem,
    TCompletionItemKind.VariableItem, TCompletionItemKind.VariableItem, TCompletionItemKind.FunctionItem);
  Keywords: array[0..57] of string = ('and', 'array', 'as', 'begin', 'case', 'class', 'const', 'constructor', 'destructor', 'div', 'do', 'downto', 'else',
    'end', 'except', 'exit', 'finalization', 'finally', 'for', 'function', 'if', 'implementation', 'in', 'inherited', 'initialization', 'interface', 'is',
    'mod', 'nil', 'not', 'object', 'of', 'on', 'operator', 'or', 'out', 'packed', 'procedure', 'program', 'property', 'raise', 'record', 'repeat',
    'resourcestring', 'set', 'shl', 'shr', 'then', 'threadvar', 'to', 'try', 'type', 'unit', 'until', 'uses', 'var', 'while', 'with');

function KindOfSymbol(Symbol: TSymbol): TCompletionItemKind;
begin
  Result := Kinds[Symbol.Kind];
  if Symbol.Kind = TSymbolKind.Intrinsic then
    begin
    if Symbol.Container = Symbol.Upper then
      Result := TCompletionItemKind.ClassItem;
    exit;
    end;
  if Symbol.Module = nil then
    exit;
  if (Symbol.Kind = TSymbolKind.Routine) and not ServerSettings.minimalisticCompletions and (Symbol.Scope <> nil) and (Symbol.Scope.Kind = TScopeKind.Members) then
    begin
    Result := TCompletionItemKind.MethodItem;
    if Symbol.IsConstructor then
      Result := TCompletionItemKind.ConstructorItem;
    end;
  if (Symbol.Kind = TSymbolKind.TypeName) and (Symbol.TypeNode >= 0) then
    case Symbol.Module.KindOf(Symbol.TypeNode) of
      TSyntaxKind.RecordType: Result := TCompletionItemKind.StructItem;
      TSyntaxKind.InterfaceType: Result := TCompletionItemKind.InterfaceItem;
      TSyntaxKind.EnumType: Result := TCompletionItemKind.EnumItem;
    end;
end;

// How well a name fits what was typed: 0 if it begins with it, 1 if it has it, and -1 if not.
function MatchOf(const UpperName, UpperPrefix: string): Integer;
var
  P: Integer;
begin
  P := Pos(UpperPrefix, UpperName);
  if (UpperPrefix = '') or (P = 1) then
    Result := 0
  else if (P > 1) and (Length(UpperPrefix) > 1) then
    Result := 1
  else
    Result := -1;
end;

// The name as the unit has it in its first line. Files often have small letters only.
function UnitNameIn(const FileName, Name: string): string;
var
  Stream: TFileStream;
  Text: string;
  P: Integer;
begin
  Result := Name;
  try
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  except
    on EStreamError do
      exit;
  end;
  try
    SetLength(Text, 8192);
    SetLength(Text, Stream.Read(Text[1], Length(Text)));
  finally
    Stream.Free;
  end;
  P := Pos(LowerCase(Name) + ';', LowerCase(Text));
  if P > 0 then
    Result := Copy(Text, P, Length(Name));
end;

procedure AddUnits(const FileName, Prefix: string; List: TCompletionList);
var
  Units: TStringList;
  Pass, I: Integer;
  Item: LSP.Completion.TCompletionItem;
  Name, Path: string;
begin
  Units := TStringList.Create;
  try
    PascalEngine.Host.GetUnitFiles(FileName, Units);
    Units.Sort;
    for Pass := 0 to 1 do
      for I := 0 to Units.Count - 1 do
        begin
        if MatchOf(UpperCase(Units.Names[I]), Prefix) <> Pass then
          continue;
        if (ServerSettings.maximumCompletions > -1) and (List.items.Count >= ServerSettings.maximumCompletions) then
          begin
          List.isIncomplete := True;
          exit;
          end;
        Path := Units.ValueFromIndex[I];
        if Path = '' then
          Path := PascalEngine.Host.SourceLibrary.FindUnit(Units.Names[I], FileName);
        Name := UnitNameIn(Path, Units.Names[I]);
        Item := List.items.Add;
        Item.&label := Name;
        Item.kind := TCompletionItemKind.ModuleItem;
        if not ServerSettings.minimalisticCompletions then
          Item.detail := Path;
        Item.sortText := Format('%.5d', [List.items.Count]);
        end;
  finally
    Units.Free;
  end;
end;

type
  TChoice = record
    Index, Match, Level: Integer;
    Upper: string;
  end;
  TChoices = array of TChoice;

// What begins with the letters comes first, then what is nearer, then by name.
function IsBefore(const A, B: TChoice): Boolean;
begin
  if A.Match <> B.Match then
    Result := A.Match < B.Match
  else if A.Level <> B.Level then
    Result := A.Level < B.Level
  else
    Result := A.Upper < B.Upper;
end;

procedure SortChoices(var Choices: TChoices; First, Last: Integer);
var
  I, J: Integer;
  Middle, Other: TChoice;
begin
  while First < Last do
    begin
    I := First;
    J := Last;
    Middle := Choices[(First + Last) div 2];
    repeat
      while IsBefore(Choices[I], Middle) do
        Inc(I);
      while IsBefore(Middle, Choices[J]) do
        Dec(J);
      if I <= J then
        begin
        Other := Choices[I];
        Choices[I] := Choices[J];
        Choices[J] := Other;
        Inc(I);
        Dec(J);
        end;
    until I > J;
    SortChoices(Choices, First, J);
    First := I;
    end;
end;

procedure CompleteAt(const FileName: string; Position: TPosition; List: TCompletionList);
var
  Completion: PasSyntax.Services.TCompletion;
  Choices: TChoices;
  Count, I, Offset, Match: Integer;
  Prefix, Text, Comment, Name, Keyword: string;
  Item: LSP.Completion.TCompletionItem;
  Found: TFound;
  Symbol: TSymbol;
  HasCall, IsAddress: Boolean;
begin
  PascalEngine.Start;
  List.isIncomplete := False;
  Offset := PascalEngine.OffsetOf(FileName, Position);
  Completion := PascalEngine.Services.Complete(FileName, PascalEngine.MainFileOf(FileName), Offset);
  Text := PascalEngine.Host.GetText(FileName);
  Prefix := UpperCase(Copy(Text, Completion.Start + 1, Offset - Completion.Start));
  if Copy(Prefix, 1, 1) = '&' then
    Delete(Prefix, 1, 1);
  if Completion.WantsUnits then
    begin
    AddUnits(FileName, Prefix, List);
    exit;
    end;
  Choices := nil;
  SetLength(Choices, Length(Completion.Items));
  Count := 0;
  for I := 0 to High(Completion.Items) do
    begin
    Match := MatchOf(Completion.Items[I].Symbol.Upper, Prefix);
    if Match < 0 then
      continue;
    Choices[Count].Index := I;
    Choices[Count].Match := Match;
    Choices[Count].Level := Completion.Items[I].Level;
    Choices[Count].Upper := Completion.Items[I].Symbol.Upper;
    Inc(Count);
    end;
  SortChoices(Choices, 0, Count - 1);
  // The call is there already, or nobody wants one.
  I := Completion.Stop + 1;
  while (I <= Length(Text)) and (Text[I] = ' ') do
    Inc(I);
  HasCall := (I <= Length(Text)) and (Text[I] = '(');
  IsAddress := (Completion.Start > 0) and (Text[Completion.Start] = '@');
  for I := 0 to Count - 1 do
    begin
    if (ServerSettings.maximumCompletions > -1) and (List.items.Count >= ServerSettings.maximumCompletions) then
      begin
      List.isIncomplete := True;
      exit;
      end;
    Symbol := Completion.Items[Choices[I].Index].Symbol;
    Name := Symbol.Name;
    Item := List.items.Add;
    Item.&label := Name;
    Item.kind := KindOfSymbol(Symbol);
    Item.sortText := Format('%.5d', [List.items.Count]);
    if ServerSettings.minimalisticCompletions then
      continue;
    Found := Default(TFound);
    Found.Symbol := Symbol;
    Text := PascalEngine.Services.TextOf(Found);
    if Completion.Items[Choices[I].Index].Overloads > 0 then
      Text := Text + Format(' (+%d)', [Completion.Items[Choices[I].Index].Overloads]);
    Item.detail := Text;
    Comment := PascalEngine.Services.DocumentationOf(Symbol);
    if Comment <> '' then
      begin
      Item.documentation.PlainText := True;
      Item.documentation.value := Comment;
      end;
    if (Symbol.Kind = TSymbolKind.Routine) and not HasCall and not IsAddress
      and ((Completion.Items[Choices[I].Index].Overloads > 0) or (Length(ParametersOf(Symbol.Module, HeadingOf(Symbol))) > 0)) then
      if ServerSettings.insertCompletionsAsSnippets then
        begin
        Item.insertText := Name + '($0)';
        Item.insertTextFormat := TInsertTextFormat.Snippet;
        end
      else
        begin
        Item.insertText := Name;
        Item.insertTextFormat := TInsertTextFormat.PlainText;
        end;
    end;
  if ServerSettings.ignoreTextCompletions or Completion.IsMember or (Length(Completion.Items) = 0) then
    exit;
  for Keyword in Keywords do
    if MatchOf(UpperCase(Keyword), Prefix) = 0 then
      begin
      Item := List.items.Add;
      Item.&label := Keyword;
      Item.kind := TCompletionItemKind.KeywordItem;
      Item.sortText := Format('%.5d', [List.items.Count]);
      end;
end;

function SignatureAt(const FileName: string; Position: TPosition): TSignatureHelp;
var
  Call: TCallInfo;
  Found: TFound;
  Signature: TSignatureInformation;
  Parameter, Text, Comment: string;
  Parameters: TStringArray;
  I: Integer;
begin
  Result := nil;
  PascalEngine.Start;
  Call := PascalEngine.Services.CallAt(FileName, PascalEngine.MainFileOf(FileName), PascalEngine.OffsetOf(FileName, Position));
  if Length(Call.Routines) = 0 then
    exit;
  Result := TSignatureHelp.Create;
  for Found in Call.Routines do
    begin
    Signature := Result.signatures.Add;
    Parameters := PascalEngine.Services.ParameterTexts(Found.Symbol);
    Text := Found.Symbol.Name + '(';
    for I := 0 to High(Parameters) do
      begin
      if I > 0 then
        Text := Text + '; ';
      Parameter := Parameters[I];
      Text := Text + Parameter;
      Signature.parameters.Add.&label := Parameter;
      end;
    Text := Text + ')';
    if PascalEngine.Services.TypeText(Found.Symbol) <> '' then
      Text := Text + ': ' + PascalEngine.Services.TypeText(Found.Symbol);
    Signature.&label := Text;
    Comment := PascalEngine.Services.DocumentationOf(Found.Symbol);
    if Comment <> '' then
      begin
      Signature.documentation.PlainText := True;
      Signature.documentation.value := Comment;
      end;
    end;
  Result.activeSignature := Call.Best;
  Result.activeParameter := Call.Active;
end;

end.
