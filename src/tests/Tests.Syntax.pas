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

unit Tests.Syntax;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, fpjson, CodeCache,
  LSP.Base, LSP.Basic, LSP.Messages;

type
  { The requests that only need the syntax tree: symbols, folding and syntax errors. }

  TTestSyntax = class(TTestCase)
  private
    FTransport: TMessageTransport;
    FDispatcher: TLSPLocalDispatcher;
    FHierarchical, FFlat, FCheck, FPublish: Boolean;
    FFiles: TStringList;
    function Open(const Name, Text: string): TCodeBuffer;
    function OpenPart(const Text: string): TCodeBuffer;
    function Ask(const Method, Text: string): string;
    function Errors(Code: TCodeBuffer; IsEditing: Boolean = False): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestSymbols;
    procedure TestFlatSymbols;
    procedure TestExcludedSymbols;
    procedure TestOverloads;
    procedure TestSymbolsOfBrokenCode;
    procedure TestSymbolRanges;
    procedure TestFolding;
    procedure TestFoldingOfLines;
    procedure TestErrors;
    procedure TestNoErrors;
    procedure TestErrorInAnIncludeFile;
    procedure TestErrorInTheOpenIncludeFile;
    procedure TestIncludeFileWithoutAUnit;
    procedure TestCodeToolsDoNotReplaceTheErrors;
    procedure TestTextOfTheEditorStays;
  end;

implementation

uses
  CodeToolManager, PasLS.AllCommands, PasLS.Diagnostics, PasLS.FoldingRange, PasLS.Settings, PasLS.Symbols;

type
  TRecordingTransport = class(TMessageTransport)
    Last: TJSONObject;
    Diagnostics: Integer;
    destructor Destroy; override;
    procedure DoSendMessage(Message: TJSONData); override;
    procedure DoSendDiagnostic(const Message: UTF8String); override;
  end;

destructor TRecordingTransport.Destroy;
begin
  Last.Free;
  inherited Destroy;
end;

procedure TRecordingTransport.DoSendMessage(Message: TJSONData);
begin
  FreeAndNil(Last);
  Last := Message.Clone as TJSONObject;
end;

procedure TRecordingTransport.DoSendDiagnostic(const Message: UTF8String);
begin
  Inc(Diagnostics);
end;

// Lines are divided by a stroke in the texts.
function Lines(const Text: string): string;
begin
  Result := StringReplace(Text, '|', #10, [rfReplaceAll]);
end;

procedure TTestSyntax.SetUp;
begin
  inherited SetUp;
  FHierarchical := ClientSupportsDocumentSymbol;
  FFlat := ServerSettings.flatSymbolMode;
  FCheck := ServerSettings.checkSyntax;
  FPublish := ServerSettings.publishDiagnostics;
  ClientSupportsDocumentSymbol := True;
  ServerSettings.flatSymbolMode := False;
  ServerSettings.checkSyntax := True;
  ServerSettings.publishDiagnostics := True;
  ClientFoldsOnlyLines := False;
  FFiles := TStringList.Create;
  FTransport := TRecordingTransport.Create;
  FDispatcher := TLSPLocalDispatcher.Create(FTransport);
end;

procedure TTestSyntax.TearDown;
var
  Name: string;
begin
  for Name in FFiles do
    DeleteFile(Name);
  FFiles.Free;
  ClientSupportsDocumentSymbol := FHierarchical;
  ServerSettings.flatSymbolMode := FFlat;
  ServerSettings.checkSyntax := FCheck;
  ServerSettings.publishDiagnostics := FPublish;
  ServerSettings.excludeSymbols.Clear;
  ServerSettings.excludeSymbols := ServerSettings.excludeSymbols;
  ServerSettings.overloadPolicy := TOverloadPolicy.Duplicates;
  ClientFoldsOnlyLines := False;
  FDispatcher.Free;
  FTransport.Free;
  inherited TearDown;
end;

function TTestSyntax.Open(const Name, Text: string): TCodeBuffer;
begin
  Result := CodeToolBoss.CreateFile(GetTempDir(False) + 'pasls-syntax-' + LowerCase(TestName) + Name);
  Result.Source := Lines(Text);
end;

// An include file, which is older on the disk than in the editor.
function TTestSyntax.OpenPart(const Text: string): TCodeBuffer;
begin
  Result := Open('-part.inc', ' ');
  Result.Save;
  FFiles.Add(Result.Filename);
  Result.Source := Lines(Text);
  // As when the editor changes it.
  Result.Modified := True;
end;

function TTestSyntax.Ask(const Method, Text: string): string;
var
  Msg, Response: TJSONObject;

  function Describe(Item: TJSONObject): string;
  var
    Child: TJSONEnum;
    Range: TJSONObject;
  begin
    if Method = 'textDocument/foldingRange' then
      begin
      Result := Format('%d-%d', [Item.Integers['startLine'], Item.Integers['endLine']]);
      if Item.Find('endCharacter') <> nil then
        Result := Result + Format(':%d', [Item.Integers['endCharacter']]);
      exit(Result + Copy(Item.Get('kind', ''), 1, 1));
      end;
    Result := Format('%s/%d', [Item.Strings['name'], Item.Integers['kind']]);
    if Item.Find('location') <> nil then
      begin
      Range := Item.Objects['location'].Objects['range'];
      exit(Result + Format('@%d-%d', [Range.Objects['start'].Integers['line'], Range.Objects['end'].Integers['line']]));
      end;
    if Item.Arrays['children'].Count > 0 then
      begin
      Result := Result + '(';
      for Child in Item.Arrays['children'] do
        Result := Result + Describe(TJSONObject(Child.Value)) + ' ';
      Result := TrimRight(Result) + ')';
      end;
  end;

var
  Item: TJSONEnum;
begin
  Msg := TJSONObject.Create(['jsonrpc', '2.0', 'id', 1, 'method', Method, 'params',
    TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(Open('.pas', Text).Filename)])])]);
  Response := nil;
  try
    Response := FDispatcher.ExecuteRequest(Msg) as TJSONObject;
    AssertTrue(Response.AsJSON, Response.Find('result') is TJSONArray);
    Result := '';
    for Item in Response.Arrays['result'] do
      Result := Result + Describe(TJSONObject(Item.Value)) + ' ';
    Result := TrimRight(Result);
  finally
    Response.Free;
    Msg.Free;
  end;
end;

// Each as its range and message.
function TTestSyntax.Errors(Code: TCodeBuffer; IsEditing: Boolean): string;
var
  Params, Range: TJSONObject;
  Item: TJSONEnum;
begin
  DiagnosticsHandler.CheckSyntax(FTransport, Code, IsEditing);
  Params := TRecordingTransport(FTransport).Last.Objects['params'];
  AssertEquals('file', PathToURI(Code.Filename), Params.Strings['uri']);
  Result := '';
  for Item in Params.Arrays['diagnostics'] do
    begin
    AssertTrue('no number', TJSONObject(Item.Value).Find('code') = nil);
    Range := TJSONObject(Item.Value).Objects['range'];
    Result := Result + Format('%d:%d-%d:%d %s|', [Range.Objects['start'].Integers['line'], Range.Objects['start'].Integers['character'],
      Range.Objects['end'].Integers['line'], Range.Objects['end'].Integers['character'], TJSONObject(Item.Value).Strings['message']]);
    end;
end;

const
  Symbols = 'textDocument/documentSymbol';
  Folding = 'textDocument/foldingRange';
  ClassUnit = 'unit U;|interface|type|  TA = class|    F, G: Byte;|    procedure P;|    property Q: Byte read F;|  end;|  TE = (x, y);|'
    + 'const C = 1;|procedure R;|implementation|procedure TA.P;|  procedure N;|  begin end;|begin end;|procedure R;|begin end;|procedure TA.Z;|begin end;|end.';

procedure TTestSyntax.TestSymbols;
begin
  AssertEquals('interface/3(TA/5(F/8 G/8 P/6 Q/7) TE/10(x/22 y/22) C/14 R/12) implementation/3(TA/5(P/6(N/12) Z/6) R/12)', Ask(Symbols, ClassUnit));
end;

procedure TTestSyntax.TestFlatSymbols;
begin
  ServerSettings.flatSymbolMode := True;
  AssertEquals('interface/3@1-10 TA/5@3-7 TA.F/8@4-4 TA.G/8@4-4 TA.P/6@5-5 TA.Q/7@6-6 TE/10@8-8 TE.x/22@8-8 TE.y/22@8-8 C/14@9-9 R/12@10-10 '
    + 'implementation/3@11-19 TA.P/6@12-15 TA.P.N/12@13-14 TA/5@12-19 R/12@16-17 TA.Z/6@18-19', Ask(Symbols, ClassUnit));
end;

procedure TTestSyntax.TestExcludedSymbols;
begin
  ServerSettings.excludeSymbols.CommaText := 'sectionContainers,interfaceMethodDecls,implClassDefs,fields,properties,constants,enumMembers';
  // The setting is read when it is assigned.
  ServerSettings.excludeSymbols := ServerSettings.excludeSymbols;
  ServerSettings.flatSymbolMode := True;
  AssertEquals('TA/5@3-7 TE/10@8-8 TA.P/6@12-15 TA.P.N/12@13-14 R/12@16-17 TA.Z/6@18-19', Ask(Symbols, ClassUnit));
end;

procedure TTestSyntax.TestOverloads;
const
  Text = 'procedure A;|begin end;|procedure A(B: Byte);|begin end;|procedure A(C: Char);|begin end;|begin end.';
begin
  AssertEquals('A/12 A/12 A/12', Ask(Symbols, Text));
  ServerSettings.overloadPolicy := TOverloadPolicy.Suffix;
  AssertEquals('A/12 A$1/12 A$2/12', Ask(Symbols, Text));
  ServerSettings.overloadPolicy := TOverloadPolicy.Ignore;
  AssertEquals('A/12', Ask(Symbols, Text));
end;

procedure TTestSyntax.TestSymbolsOfBrokenCode;
begin
  AssertEquals('A/12 B/12', Ask(Symbols, 'procedure A;|begin if then x( end;|procedure B;|begin end;|begin end.'));
end;

// The protocol wants the name inside of the range, and children inside of their parent.
procedure TTestSyntax.TestSymbolRanges;
var
  Msg, Response: TJSONObject;

  function Place(Range: TJSONObject; const Edge: string): Integer;
  begin
    Result := Range.Objects[Edge].Integers['line'] * 1000 + Range.Objects[Edge].Integers['character'];
  end;

  procedure CheckItems(Items: TJSONArray; Start, Stop: Integer);
  var
    Item: TJSONEnum;
    Symbol, Range, Selection: TJSONObject;
  begin
    for Item in Items do
      begin
      Symbol := TJSONObject(Item.Value);
      Range := Symbol.Objects['range'];
      Selection := Symbol.Objects['selectionRange'];
      AssertTrue(Symbol.AsJSON, (Start <= Place(Range, 'start')) and (Place(Range, 'end') <= Stop));
      AssertTrue(Symbol.AsJSON, (Place(Range, 'start') <= Place(Selection, 'start')) and (Place(Selection, 'end') <= Place(Range, 'end')));
      AssertTrue(Symbol.AsJSON, Place(Selection, 'start') < Place(Selection, 'end'));
      CheckItems(Symbol.Arrays['children'], Place(Range, 'start'), Place(Range, 'end'));
      end;
  end;

begin
  Msg := TJSONObject.Create(['jsonrpc', '2.0', 'id', 1, 'method', Symbols, 'params',
    TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(Open('.pas', ClassUnit).Filename)])])]);
  Response := nil;
  try
    Response := FDispatcher.ExecuteRequest(Msg) as TJSONObject;
    CheckItems(Response.Arrays['result'], 0, MaxInt);
  finally
    Response.Free;
    Msg.Free;
  end;
end;

procedure TTestSyntax.TestFolding;
begin
  // Line 8 has a character of four bytes, which counts as two.
  AssertEquals('0-2:4i 3-4:5c 5-9:4 7-8:10', Ask(Folding,
    'uses|  a,|  b;|{ c|  d }|procedure P;|begin|  if a then begin b;|  {' + #$F0#$9F#$98#$80 + '} end;  x;|end;|begin end.'));
end;

procedure TTestSyntax.TestFoldingOfLines;
begin
  ClientFoldsOnlyLines := True;
  AssertEquals('0-2i 3-4c 5-8', Ask(Folding, 'uses|  a,|  b;|{ c|  d }|procedure P;|begin|  a;|  b;|end;|begin end.'));
end;

procedure TTestSyntax.TestErrors;
var
  Code: TCodeBuffer;
  Text: string;
begin
  // A character of two bytes before the first error. All errors are there, not only the first one.
  Code := Open('.pas', 'procedure P;|begin|  { ' + #$C3#$BC + ' } a := ;|end;|procedure Q;|begin|  if then b;|end;|begin end.');
  Text := Errors(Code);
  AssertTrue(Text, Text.StartsWith('2:13-2:14 '));
  AssertTrue(Text, Pos('|6:5-6:9 ', Text) > 0);
  AssertEquals('logged', 2, TRecordingTransport(FTransport).Diagnostics);
  AssertEquals('while editing', Text, Errors(Code, True));
  AssertEquals('logged no more', 2, TRecordingTransport(FTransport).Diagnostics);
  Code.Source := 'begin end.';
  AssertEquals('corrected', '', Errors(Code, True));
end;

procedure TTestSyntax.TestNoErrors;
begin
  // The form file does not matter for the syntax.
  AssertEquals('', Errors(Open('.pas', 'unit U;|interface|implementation|{$R *.lfm}|procedure P;|begin|  a := 1;|end;|end.')));
end;

procedure TTestSyntax.TestErrorInAnIncludeFile;
var
  Part: TCodeBuffer;
  Text: string;
begin
  Part := OpenPart('a := ;');
  Text := Errors(Open('.pas', 'begin|  {$i ' + ExtractFileName(Part.Filename) + '}|end.'));
  AssertTrue(Text, Text.StartsWith(Format('1:2-1:%d In %s: ', [Length(ExtractFileName(Part.Filename)) + 7, ExtractFileName(Part.Filename)])));
end;

procedure TTestSyntax.TestErrorInTheOpenIncludeFile;
var
  Part, Main: TCodeBuffer;
  Tool: TCodeTool;
  Text: string;
begin
  Part := OpenPart('x;|a := ;');
  Main := Open('.pas', 'begin|  {$i ' + ExtractFileName(Part.Filename) + '}|b := ;|end.');
  // This is how CodeTools knows where the file belongs.
  CodeToolBoss.Explore(Main, Tool, False, True);
  AssertEquals('unit', Main.Filename, CodeToolBoss.GetMainCode(Part).Filename);
  Text := Errors(Part);
  AssertTrue(Text, Text.StartsWith('1:5-1:6 '));
  AssertEquals('only its own', 1, Length(Text.Split(['|'], TStringSplitOptions.ExcludeEmpty)));
end;

procedure TTestSyntax.TestIncludeFileWithoutAUnit;
begin
  AssertEquals('', Errors(Open('.inc', 'a := ;')));
end;

procedure TTestSyntax.TestCodeToolsDoNotReplaceTheErrors;
begin
  Errors(Open('.pas', 'begin a := ; end.'));
  FreeAndNil(TRecordingTransport(FTransport).Last);
  DiagnosticsHandler.SendDiagnosticMessage(FTransport, 'not found');
  AssertTrue('nothing published', TRecordingTransport(FTransport).Last = nil);
end;

// Also when CodeTools reads another file that includes this one.
procedure TTestSyntax.TestTextOfTheEditorStays;
var
  Part, Main: TCodeBuffer;
  Tool: TCodeTool;

  procedure Notify(const Method: string; Params: TJSONObject);
  var
    Msg: TJSONObject;
  begin
    Msg := TJSONObject.Create(['jsonrpc', '2.0', 'method', Method, 'params', Params]);
    try
      FDispatcher.ExecuteRequest(Msg).Free;
    finally
      Msg.Free;
    end;
  end;

begin
  ServerSettings.checkSyntax := False;
  Part := OpenPart('');
  Part.Modified := False;
  Main := Open('.pas', 'program P;|{$i ' + ExtractFileName(Part.Filename) + '}|begin end.');
  Notify('textDocument/didOpen', TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(Part.Filename), 'languageId', 'pascal',
    'version', 1, 'text', 'const A = 1;'])]));
  CodeToolBoss.Explore(Main, Tool, False, True);
  AssertEquals('const A = 1;', Part.Source);
  Notify('textDocument/didClose', TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(Part.Filename)])]));
  CodeToolBoss.Explore(Main, Tool, False, True);
  AssertEquals('after closing', ' ', Part.Source);
end;

initialization
  RegisterTest(TTestSyntax);

end.
