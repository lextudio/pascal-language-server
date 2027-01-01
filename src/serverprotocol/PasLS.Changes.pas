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
unit PasLS.Changes;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, LSP.Basic, LSP.Messages;

// The commands that change the source, with pascal-frontend. Each one sends its edits to the editor; Uri is the document.
procedure CompleteCodeAt(Transport: TMessageTransport; const Uri: string; Position: TPosition);
procedure RemoveEmptyMethodsAt(Transport: TMessageTransport; const Uri: string; Position: TPosition);
procedure RemoveUnusedUnitsOf(Transport: TMessageTransport; const Uri: string);
procedure InvertAssignmentsIn(Transport: TMessageTransport; const Uri: string; Range: TRange);

implementation

uses
  LSP.Base, LSP.BaseTypes, LSP.WorkSpace, PasSyntax.Semantics, PasSyntax.Services, PasSyntax.Refactoring, PasLS.Settings, PasLS.Workspace,
  PasLS.Navigation, PasLS.Engine;

procedure Send(Transport: TMessageTransport; const Uri: string; const Edits: TSourceEdits);
var
  Params: TApplyWorkspaceEditParams;
  Document: TTextDocumentEdit;
  Message: TWorkspaceApplyEditRequest;
  Edit: TSourceEdit;
  TextEdit: TTextEdit;
  Place: TPlace;
begin
  Message := nil;
  Params := TApplyWorkspaceEditParams.Create;
  try
    Document := Params.edit.documentChanges.Add;
    Document.textDocument.uri := Uri;
    // The same as in DoApplyEdit: the server does not keep the versions of the client.
    if ClientInfo.name = TClients.SublimeTextLSP then
      Document.textDocument.version := nil
    else
      Document.textDocument.version := 0;
    Place.FileName := URIToPath(Uri);
    for Edit in Edits do
      begin
      TextEdit := Document.edits.Add;
      Place.Start := Edit.Start;
      Place.Stop := Edit.Stop;
      PascalEngine.SetRange(TextEdit.range, Place);
      TextEdit.newText := Edit.Text;
      end;
    Message := TWorkspaceApplyEditRequest.Create(Transport);
    Message.Execute(Params, 'workspace/applyEdit');
  finally
    Params.Free;
    Message.Free;
  end;
end;

procedure CompleteCodeAt(Transport: TMessageTransport; const Uri: string; Position: TPosition);
var
  Refactoring: TRefactoring;
  Edits: TSourceEdits;
  FileName: string;
begin
  PascalEngine.Start;
  FileName := URIToPath(Uri);
  Refactoring := TRefactoring.Create(PascalEngine.Services);
  try
    Edits := Refactoring.CompleteCode(FileName, PascalEngine.OffsetOf(FileName, Position));
  finally
    Refactoring.Free;
  end;
  if Length(Edits) = 0 then
    Transport.SendDiagnostic('Nothing to complete here')
  else
    Send(Transport, Uri, Edits);
end;

// Has the text the name as a word?
function HasWord(const Text, Name: string): Boolean;
var
  P: Integer;
begin
  P := Pos(Name, Text);
  while P > 0 do
    begin
    if ((P = 1) or not (Text[P - 1] in ['a'..'z', '0'..'9', '_'])) and ((P + Length(Name) > Length(Text))
      or not (Text[P + Length(Name)] in ['a'..'z', '0'..'9', '_'])) then
      exit(True);
    P := Pos(Name, Text, P + 1);
    end;
  Result := False;
end;

// A form can have it as the handler of an event, and another unit can call it.
function IsUsedElsewhere(Method: TSymbol; const FileName: string): Boolean;
var
  Files: TStringList;
  Name, Extension, Form, LowerName: string;
  Places: TPlaceArray;
  Count: Integer;
begin
  Result := True;
  LowerName := LowerCase(Method.Name);
  for Extension in ['.lfm', '.dfm', '.fmx'] do
    begin
    Form := ChangeFileExt(FileName, Extension);
    if FileExists(Form) and HasWord(LowerCase(PascalEngine.Host.GetText(Form)), LowerName) then
      exit;
    end;
  Files := FilesOf(Method, FileName);
  try
    for Name in Files do
      begin
      if (Name = FileName) or not FileExists(Name) or not HasWord(LowerCase(PascalEngine.Host.GetText(Name)), LowerName) then
        continue;
      Places := nil;
      Count := 0;
      PascalEngine.Services.FindReferences(Name, Method, False, Places, Count);
      if Count > 0 then
        exit;
      end;
  finally
    Files.Free;
  end;
  Result := False;
end;

procedure RemoveEmptyMethodsAt(Transport: TMessageTransport; const Uri: string; Position: TPosition);
var
  Refactoring: TRefactoring;
  Methods: TSymbolArray;
  FileName: string;
  I, Count: Integer;
begin
  PascalEngine.Start;
  FileName := URIToPath(Uri);
  Refactoring := TRefactoring.Create(PascalEngine.Services);
  try
    Methods := Refactoring.FindEmptyMethods(FileName, PascalEngine.OffsetOf(FileName, Position));
    Count := 0;
    for I := 0 to High(Methods) do
      if not IsUsedElsewhere(Methods[I], FileName) then
        begin
        Methods[Count] := Methods[I];
        Inc(Count);
        end;
    SetLength(Methods, Count);
    if Count = 0 then
      Transport.SendDiagnostic('No empty methods that nothing uses')
    else
      begin
      Send(Transport, Uri, Refactoring.RemoveMethods(Methods));
      Transport.SendDiagnostic('Removed %d empty method(s)', [Count]);
      end;
  finally
    Refactoring.Free;
  end;
end;

procedure RemoveUnusedUnitsOf(Transport: TMessageTransport; const Uri: string);
var
  Refactoring: TRefactoring;
  Names: TStringList;
  Edits: TSourceEdits;
begin
  PascalEngine.Start;
  Names := TStringList.Create;
  Refactoring := TRefactoring.Create(PascalEngine.Services);
  try
    Edits := Refactoring.RemoveUnusedUnits(URIToPath(Uri), Names);
    if Length(Edits) = 0 then
      Transport.SendDiagnostic('No unused units to remove')
    else
      begin
      Send(Transport, Uri, Edits);
      Transport.SendDiagnostic('Removed %d unused unit(s): %s', [Names.Count, Names.CommaText]);
      end;
  finally
    Refactoring.Free;
    Names.Free;
  end;
end;

procedure InvertAssignmentsIn(Transport: TMessageTransport; const Uri: string; Range: TRange);
var
  Refactoring: TRefactoring;
  Edits: TSourceEdits;
  FileName: string;
begin
  PascalEngine.Start;
  FileName := URIToPath(Uri);
  Refactoring := TRefactoring.Create(PascalEngine.Services);
  try
    Edits := Refactoring.InvertAssignments(FileName, PascalEngine.OffsetOf(FileName, Range.start), PascalEngine.OffsetOf(FileName, Range.&end));
  finally
    Refactoring.Free;
  end;
  if Length(Edits) > 0 then
    Send(Transport, Uri, Edits);
end;

end.
