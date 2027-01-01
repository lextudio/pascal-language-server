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

unit Tests.Requests;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, fpjson, CodeCache, LSP.Base, LSP.Basic, LSP.Messages;

type
  { The requests about names, completion and the commands, answered by pascal-frontend.

    In the texts, '|' is the position of the cursor, and '^' a line end. }

  TTestRequests = class(TTestCase)
  private
    FDir: string;
    FTransport: TMessageTransport;
    FDispatcher: TLSPLocalDispatcher;
    FAnswer: TJSONObject;
    FCursor: TJSONObject;
    FCursorFile: string;
    procedure Put(const Name, Text: string);
    function Ask(const Method: string; Extra: TJSONObject = nil): TJSONData;
    function Run(const Command: string): string;
    function Place(Location: TJSONObject): string;
    function PlaceOf(const Method: string): string;
    function Places(const Method: string; Extra: TJSONObject = nil): string;
    function Labels: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestDeclaration;
    procedure TestDeclarationOfAUnit;
    procedure TestDeclarationOfAParameter;
    procedure TestIncludeFile;
    procedure TestInsideAnIncludeFile;
    procedure TestImplementation;
    procedure TestHover;
    procedure TestHighlights;
    procedure TestReferences;
    procedure TestRename;
    procedure TestRenameOfOverrides;
    procedure TestNoRename;
    procedure TestCompletion;
    procedure TestCompletionOfUnits;
    procedure TestCompletionWithoutACall;
    procedure TestSignature;
    procedure TestUnsavedText;
    procedure TestWorkspaceSymbols;
    procedure TestCompleteCode;
    procedure TestCompleteInterface;
    procedure TestRemoveEmptyMethods;
    procedure TestRemoveUnusedUnits;
    procedure TestInvertAssignment;
    procedure TestCodeTools;
  end;

implementation

uses
  FileUtil, LazFileUtils, CodeToolManager, PasLS.CodeUtils, PasLS.AllCommands, PasLS.Settings, PasLS.Symbols, PasLS.Projects;

type
  TEditTransport = class(TMessageTransport)
    Edits: TJSONArray;
    destructor Destroy; override;
    procedure DoSendMessage(Message: TJSONData); override;
    procedure DoSendDiagnostic(const Message: UTF8String); override;
  end;

destructor TEditTransport.Destroy;
begin
  Edits.Free;
  inherited Destroy;
end;

procedure TEditTransport.DoSendMessage(Message: TJSONData);
var
  Found: TJSONData;
begin
  Found := Message.FindPath('params.edit.documentChanges[0].edits');
  if Found = nil then
    exit;
  Edits.Free;
  Edits := Found.Clone as TJSONArray;
end;

procedure TEditTransport.DoSendDiagnostic(const Message: UTF8String);
begin
end;

procedure TTestRequests.SetUp;
begin
  inherited SetUp;
  FDir := GetTempFileName('', 'pasls-requests-' + TestName);
  ForceDirectories(FDir);
  // The same name as the server has for it, without links.
  FDir := IncludeTrailingPathDelimiter(GetPhysicalFilename(FDir, pfeOriginal));
  FTransport := TEditTransport.Create;
  FDispatcher := TLSPLocalDispatcher.Create(FTransport);
  Put('system.pas', 'unit system;^interface^type^  TObject = class^    constructor Create;^    destructor Destroy; virtual;^  end;^implementation^end.');
end;

procedure TTestRequests.TearDown;
begin
  ServerSettings.useCodeTools := False;
  FAnswer.Free;
  FCursor.Free;
  FDispatcher.Free;
  FTransport.Free;
  DeleteDirectory(FDir, False);
  inherited TearDown;
end;

procedure TTestRequests.Put(const Name, Text: string);
var
  Source: string;
  P, I, Line, Character: Integer;
  Code: TCodeBuffer;
begin
  Source := StringReplace(Text, '^', #10, [rfReplaceAll]);
  P := Pos('|', Source);
  if P > 0 then
    begin
    Delete(Source, P, 1);
    Line := 0;
    Character := 0;
    for I := 1 to P - 1 do
      if Source[I] = #10 then
        begin
        Inc(Line);
        Character := 0;
        end
      else if not (Source[I] in [#$80..#$BF]) then
        Inc(Character, 1 + Ord(Source[I] >= #$F0));
    FCursor.Free;
    FCursor := TJSONObject.Create(['line', Line, 'character', Character]);
    FCursorFile := FDir + Name;
    end;
  Code := CodeToolBoss.CreateFile(FDir + Name);
  Code.Source := Source;
  Code.Save;
end;

function TTestRequests.Ask(const Method: string; Extra: TJSONObject): TJSONData;
var
  Msg, Params: TJSONObject;
  Item: TJSONEnum;
begin
  Params := TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(FCursorFile)]), 'position', FCursor.Clone]);
  if Extra <> nil then
    for Item in Extra do
      Params.Add(Item.Key, Item.Value.Clone);
  Extra.Free;
  Msg := TJSONObject.Create(['jsonrpc', '2.0', 'id', 1, 'method', Method, 'params', Params]);
  FreeAndNil(FAnswer);
  try
    FAnswer := FDispatcher.ExecuteRequest(Msg) as TJSONObject;
  finally
    Msg.Free;
  end;
  Result := FAnswer.Find('result');
  AssertNotNull(FAnswer.AsJSON, Result);
end;

function TTestRequests.Place(Location: TJSONObject): string;
var
  Range: TJSONObject;
begin
  Range := Location.Objects['range'];
  Result := Format('%d:%d-%d', [Range.Objects['start'].Integers['line'], Range.Objects['start'].Integers['character'],
    Range.Objects['end'].Integers['character']]);
  if Location.Find('uri') <> nil then
    Result := ExtractFileName(URIToPath(Location.Strings['uri'])) + ' ' + Result;
end;

function TTestRequests.PlaceOf(const Method: string): string;
var
  Answer: TJSONData;
begin
  Answer := Ask(Method);
  if Answer is TJSONObject then
    Result := Place(TJSONObject(Answer))
  else
    Result := '';
end;

function TTestRequests.Places(const Method: string; Extra: TJSONObject): string;
var
  Answer: TJSONData;
  Item: TJSONEnum;
begin
  Answer := Ask(Method, Extra);
  Result := '';
  if Answer is TJSONArray then
    for Item in Answer do
      Result := Result + Place(TJSONObject(Item.Value)) + ', ';
  Result := Copy(Result, 1, Length(Result) - 2);
end;

// What the source is after the command.
function TTestRequests.Run(const Command: string): string;
var
  Arguments: TJSONArray;
  Edits: TJSONArray;
  Code: TCodeBuffer;
  I, Start, Stop: Integer;
  Range: TJSONObject;
begin
  Arguments := TJSONArray.Create([PathToURI(FCursorFile), FCursor.Clone]);
  if Command = 'pasls.invertAssignment' then
    Arguments.Add(TJSONObject.Create(['line', 1000, 'character', 0]));
  FreeAndNil(TEditTransport(FTransport).Edits);
  Ask('workspace/executeCommand', TJSONObject.Create(['command', Command, 'arguments', Arguments]));
  Code := CodeToolBoss.FindFile(FCursorFile);
  Result := Code.Source;
  Edits := TEditTransport(FTransport).Edits;
  if Edits <> nil then
    for I := Edits.Count - 1 downto 0 do
      begin
      Range := Edits.Objects[I].Objects['range'];
      Code.LineColToPosition(Range.Objects['start'].Integers['line'] + 1, Range.Objects['start'].Integers['character'] + 1, Start);
      Code.LineColToPosition(Range.Objects['end'].Integers['line'] + 1, Range.Objects['end'].Integers['character'] + 1, Stop);
      Result := Copy(Result, 1, Start - 1) + Edits.Objects[I].Strings['newText'] + Copy(Result, Stop, MaxInt);
      end;
  Result := StringReplace(Result, #10, '^', [rfReplaceAll]);
end;

function TTestRequests.Labels: string;
var
  Item: TJSONEnum;
begin
  Result := '';
  for Item in TJSONObject(Ask('textDocument/completion')).Arrays['items'] do
    Result := Result + TJSONObject(Item.Value).Strings['label'] + ' ';
  Result := TrimRight(Result);
end;

procedure TTestRequests.TestDeclaration;
begin
  Put('b.pas', 'unit b;^interface^type^  TFirst = class^    procedure Go(A: Integer);^  end;^implementation^procedure TFirst.Go(A: Integer);^begin^end;^end.');
  Put('a.pas', 'unit a;^interface^uses b;^implementation^var F: TFirst;^begin^  {'#$E6#$BC#$A2#$F0#$9F#$98#$80'} F.G|o(1);^end.');
  AssertEquals('b.pas 4:14-16', PlaceOf('textDocument/declaration'));
  AssertEquals('b.pas 4:14-16', PlaceOf('textDocument/definition'));
  Put('a.pas', 'unit a;^interface^uses b;^implementation^var F: TFir|st;^end.');
  AssertEquals('b.pas 3:2-8', PlaceOf('textDocument/definition'));
  Put('a.pas', 'unit a;^interface^implementation^begin^  No|body;^end.');
  AssertEquals('', PlaceOf('textDocument/definition'));
end;

procedure TTestRequests.TestDeclarationOfAUnit;
begin
  Put('b.pas', 'unit b;^interface^implementation^end.');
  Put('a.pas', 'unit a;^interface^uses b|;^implementation^end.');
  AssertEquals('b.pas 0:5-6', PlaceOf('textDocument/definition'));
end;

// From the body to its head, and from there to the interface.
procedure TTestRequests.TestDeclarationOfAParameter;
const
  Source = 'unit a;^interface^procedure Go(First: Integer);^implementation^procedure Go(First: Integer);^begin^  First := 1;^end;^end.';
begin
  Put('a.pas', StringReplace(Source, '  First', '  Fir|st', []));
  AssertEquals('a.pas 4:13-18', PlaceOf('textDocument/definition'));
  Put('a.pas', StringReplace(Source, 'implementation^procedure Go(First', 'implementation^procedure Go(Fir|st', []));
  AssertEquals('a.pas 2:13-18', PlaceOf('textDocument/definition'));
end;

procedure TTestRequests.TestIncludeFile;
begin
  Put('part.inc', 'const Part = 1;');
  Put('a.pas', 'unit a;^interface^{$I pa|rt.inc}^const Other = Part;^implementation^end.');
  AssertEquals('part.inc 0:0-0', PlaceOf('textDocument/definition'));
  Put('a.pas', 'unit a;^interface^{$I part.inc}^const Other = Par|t;^implementation^end.');
  AssertEquals('part.inc 0:6-10', PlaceOf('textDocument/definition'));
end;

// What an include file means is only known in its unit.
procedure TTestRequests.TestInsideAnIncludeFile;
begin
  Put('a.pas', 'unit a;^interface^const First = 1;^{$I part.inc}^implementation^end.');
  Put('part.inc', 'const Part = Fir|st;');
  AssertEquals('a.pas 2:6-11', PlaceOf('textDocument/definition'));
end;

procedure TTestRequests.TestImplementation;
const
  Source = 'unit a;^interface^type^  TFirst = class^    procedure Go;^  end;^implementation^procedure TFirst.Go;^begin^end;^end.';
begin
  Put('a.pas', StringReplace(Source, 'Go;', 'G|o;', []));
  AssertEquals('a.pas 7:17-19', PlaceOf('textDocument/implementation'));
  Put('a.pas', StringReplace(Source, 'begin', 'be|gin', []));
  AssertEquals('a.pas 4:14-16', PlaceOf('textDocument/implementation'));
end;

procedure TTestRequests.TestHover;
var
  Answer: TJSONObject;
begin
  Put('a.pas', 'unit a;^interface^// Adds them.^function Add(A, B: Integer): Integer;^implementation^function Add(A, B: Integer): Integer;^begin^end;^begin^  Ad|d(1, 2);^end.');
  Answer := TJSONObject(Ask('textDocument/hover'));
  AssertEquals('```pascal'#10'function Add(A, B: Integer): Integer'#10'```'#10#10'---'#10'Adds them.', Answer.Objects['contents'].Strings['value']);
  AssertEquals('9:2-5', Place(Answer));
  // The type as the property has it that shows itself again.
  Put('a.pas', 'unit a;^interface^type^  TName = type string;^  TA = class^    property Name: TName read FName;^  end;^  TB = class(TA)^    property Na|me;^  end;^'
    + 'implementation^end.');
  AssertEquals('```pascal'#10'property TB.Name: TName'#10'```', TJSONObject(Ask('textDocument/hover')).Objects['contents'].Strings['value']);
  Put('a.pas', 'unit a;^interface^implementation^begin^  {| } ;^end.');
  AssertTrue(Ask('textDocument/hover') is TJSONNull);
end;

procedure TTestRequests.TestHighlights;
begin
  Put('a.pas', 'program a;^var X: Integer;^begin^  X| := X + 1;^end.');
  AssertEquals('1:4-5, 3:2-3, 3:7-8', Places('textDocument/documentHighlight'));
  Put('a.pas', 'program a;^beg|in^end.');
  AssertEquals('1:0-5, 2:0-3', Places('textDocument/documentHighlight'));
  Put('a.pas', 'program a;^begin^  try^  fina|lly^  end;^end.');
  AssertEquals('2:2-5, 3:2-9, 4:2-5', Places('textDocument/documentHighlight'));
end;

procedure TTestRequests.TestReferences;
begin
  Put('b.pas', 'unit b;^interface^procedure Go;^implementation^procedure Go;^begin^end;^end.');
  // Another one with this name.
  Put('c.pas', 'unit c;^interface^procedure Go;^implementation^procedure Go;^begin^  Go;^end;^end.');
  Put('a.pas', 'program a;^uses b;^begin^  G|o;^  b.Go;^end.');
  AssertEquals('a.pas 3:2-4, a.pas 4:4-6, b.pas 2:10-12, b.pas 4:10-12',
    Places('textDocument/references', TJSONObject.Create(['context', TJSONObject.Create(['includeDeclaration', True])])));
  AssertEquals('a.pas 3:2-4, a.pas 4:4-6, b.pas 4:10-12',
    Places('textDocument/references', TJSONObject.Create(['context', TJSONObject.Create(['includeDeclaration', False])])));
end;

procedure TTestRequests.TestRename;
var
  Changes: TJSONArray;
  I, J, Count: Integer;
begin
  Put('b.pas', 'unit b;^interface^procedure Go;^implementation^procedure Go;^begin^end;^end.');
  Put('a.pas', 'program a;^uses b;^begin^  G|o;^end.');
  AssertEquals('Go', TJSONObject(Ask('textDocument/prepareRename')).Strings['placeholder']);
  Changes := TJSONObject(Ask('textDocument/rename', TJSONObject.Create(['newName', 'Walk']))).Arrays['documentChanges'];
  AssertEquals('files', 2, Changes.Count);
  Count := 0;
  for I := 0 to Changes.Count - 1 do
    for J := 0 to Changes.Objects[I].Arrays['edits'].Count - 1 do
      begin
      Inc(Count);
      AssertEquals('Walk', Changes.Objects[I].Arrays['edits'].Objects[J].Strings['newText']);
      end;
  AssertEquals('edits', 3, Count);
  AssertTrue('no name', Ask('textDocument/rename', TJSONObject.Create(['newName', '1x'])) is TJSONNull);
end;

// Otherwise the methods would no longer belong together.
procedure TTestRequests.TestRenameOfOverrides;
var
  Changes: TJSONArray;
begin
  Put('a.pas', 'unit a;^interface^type^  TA = class^    procedure Go; virtual; abstract;^  end;^  TB = class(TA)^    procedure G|o; override;^  end;^'
    + 'implementation^procedure TB.Go;^begin^end;^end.');
  Changes := TJSONObject(Ask('textDocument/rename', TJSONObject.Create(['newName', 'Walk']))).Arrays['documentChanges'];
  AssertEquals(3, Changes.Objects[0].Arrays['edits'].Count);
end;

procedure TTestRequests.TestNoRename;
begin
  Put('a.pas', 'unit a;^interface^implementation^begin^  Writ|eLn;^end.');
  AssertTrue('a name of the compiler', Ask('textDocument/prepareRename') is TJSONNull);
  Put('a.pas', 'unit |a;^interface^implementation^end.');
  AssertTrue('a unit, which has a file', Ask('textDocument/prepareRename') is TJSONNull);
end;

procedure TTestRequests.TestCompletion;
var
  Item: TJSONObject;
begin
  Put('a.pas', 'unit a;^interface^type^  TFirst = class^    Size: Integer;^    procedure Go(A: Integer);^    procedure Stop;^  end;^implementation^var F: TFirst;^begin^  F.|^end.');
  AssertEquals('Go Size Stop Create Destroy', Labels);
  Item := TJSONObject(FAnswer.FindPath('result.items[0]'));
  AssertEquals('Go($0)', Item.Strings['insertText']);
  AssertEquals('procedure TFirst.Go(A: Integer)', Item.Strings['detail']);
  AssertEquals(2, Item.Integers['kind']);
  Put('a.pas', 'unit a;^interface^type^  TFirst = class^    Size: Integer;^    procedure Go(A: Integer);^    procedure Stop;^  end;^implementation^var F: TFirst;^begin^  F.st|^end.');
  AssertEquals('Stop Destroy', Labels);
end;

// With sources of a compiler and of Lazarus of its own, so that those of the machine do not count.
procedure TTestRequests.TestCompletionOfUnits;
var
  Setting: TProjectSetup;

  procedure PutUnit(const Folder, Name: string);
  begin
    ForceDirectories(FDir + SetDirSeparators(Folder));
    Put(SetDirSeparators(Folder) + LowerCase(Name) + '.pas', 'unit ' + Name + ';^interface^implementation^end.');
  end;

begin
  PutUnit('', 'First');
  PutUnit('fpc/rtl/inc/', 'Files');
  PutUnit('fpc/rtl/win/', 'FileWin');
  PutUnit('fpc/rtl/unix/', 'FileUnix');
  PutUnit('lazarus/lcl/', 'FileLcl');
  Setting := Default(TProjectSetup);
  Setting.Compiler := EnvironmentSettings.pp;
  Setting.CompilerSources := FDir + 'fpc';
  Setting.Lazarus := FDir + 'lazarus';
  Setting.Cpu := 'x86_64';
  try
    Setting.Os := 'linux';
    SetUpProjects(Setting);
    Put('a.pas', 'unit a;^interface^uses fi|;^implementation^end.');
    AssertEquals('Files FileUnix First', Labels);
    Setting.Os := 'win64';
    SetUpProjects(Setting);
    AssertEquals('Files FileWin First', Labels);
  finally
    Setting := Default(TProjectSetup);
    Setting.Compiler := EnvironmentSettings.pp;
    Setting.CompilerSources := EnvironmentSettings.fpcDir;
    Setting.Lazarus := EnvironmentSettings.lazarusDir;
    Setting.Os := EnvironmentSettings.fpcTarget;
    Setting.Cpu := EnvironmentSettings.fpcTargetCPU;
    SetUpProjects(Setting);
  end;
end;

procedure TTestRequests.TestCompletionWithoutACall;
begin
  Put('a.pas', 'unit a;^interface^procedure Going(A: Integer);^implementation^begin^  Goi|(1);^end.');
  AssertEquals('Going', Labels);
  AssertNull(TJSONObject(FAnswer.FindPath('result.items[0]')).Find('insertText'));
end;

procedure TTestRequests.TestSignature;
var
  Answer: TJSONObject;
begin
  Put('a.pas', 'unit a;^interface^procedure Go(A: Integer); overload;^function Go(A: string; const B: string): Boolean; overload;^implementation^begin^  Go(''x'', |);^end.');
  Answer := TJSONObject(Ask('textDocument/signatureHelp'));
  AssertEquals(2, Answer.Arrays['signatures'].Count);
  AssertEquals(1, Answer.Integers['activeSignature']);
  AssertEquals(1, Answer.Integers['activeParameter']);
  AssertEquals('Go(A: string; const B: string): Boolean', Answer.Arrays['signatures'].Objects[1].Strings['label']);
  AssertEquals('const B: string', Answer.FindPath('signatures[1].parameters[1].label').AsString);
end;

// The text of the editor counts, in the file itself and in the units that it uses.
procedure TTestRequests.TestUnsavedText;
var
  Code: TCodeBuffer;
begin
  Put('b.pas', 'unit b;^interface^procedure Go;^implementation^end.');
  Put('a.pas', 'program a;^uses b;^begin^  G|o;^end.');
  AssertEquals('b.pas 2:10-12', PlaceOf('textDocument/definition'));
  Code := CodeToolBoss.FindFile(FDir + 'b.pas');
  Code.Source := StringReplace(Code.Source, 'procedure', #10'procedure', []);
  Code.Modified := True;
  AssertEquals('b.pas 3:10-12', PlaceOf('textDocument/definition'));
end;

procedure TTestRequests.TestWorkspaceSymbols;
var
  Manager: TSymbolManager;
  Found: TJSONSerializedArray;
begin
  Put('a.pas', 'unit a;^interface^type^  TFirst = class^    procedure GoThere;^  end;^implementation^end.|');
  Manager := TSymbolManager.Create;
  try
    Manager.Reload(FDir + 'a.pas', True);
    Found := Manager.FindWorkspaceSymbols('gothere');
    try
      AssertTrue(Found.AsJSON, Pos('"TFirst.GoThere"', StringReplace(Found.AsJSON, ' ', '', [rfReplaceAll])) > 0);
    finally
      Found.Free;
    end;
  finally
    Manager.Free;
  end;
end;

procedure TTestRequests.TestCompleteInterface;
begin
  Put('a.pas', 'unit a;^^interface^^type^  IGo = interface^    procedure Go(A: Integer);^  end;^  TFi|rst = class(TInterfacedObject, IGo)^  end;^^implementation^^end.');
  AssertEquals('unit a;^^interface^^type^  IGo = interface^    procedure Go(A: Integer);^  end;^  TFirst = class(TInterfacedObject, IGo)^'
    + '    procedure Go(A: Integer);^  end;^^implementation^^procedure TFirst.Go(A: Integer);^begin^^end;^^end.', Run('pasls.completeCode'));
end;

procedure TTestRequests.TestCompleteCode;
begin
  Put('a.pas', 'unit a;^^interface^^type^  TFirst = class^    procedure G|o;^  end;^^implementation^^end.');
  AssertEquals('unit a;^^interface^^type^  TFirst = class^    procedure Go;^  end;^^implementation^^procedure TFirst.Go;^begin^^end;^^end.', Run('pasls.completeCode'));
end;

// A method that the form names stays.
procedure TTestRequests.TestRemoveEmptyMethods;
begin
  Put('a.lfm', 'object First: TFirst^  OnClick = Clicked^end');
  Put('a.pas', 'unit a;^^interface^^type^  TFirst = class^    procedure Cli|cked;^    procedure Go;^  end;^^implementation^^procedure TFirst.Clicked;^begin^end;^^'
    + 'procedure TFirst.Go;^begin^end;^^end.');
  AssertEquals('unit a;^^interface^^type^  TFirst = class^    procedure Clicked;^  end;^^implementation^^procedure TFirst.Clicked;^begin^end;^^end.',
    Run('pasls.removeEmptyMethods'));
end;

procedure TTestRequests.TestRemoveUnusedUnits;
begin
  Put('b.pas', 'unit b;^interface^type TB = Integer;^implementation^end.');
  Put('c.pas', 'unit c;^interface^implementation^end.');
  Put('a.pas', 'unit a;^interface^uses b, c;|^var V: TB;^implementation^end.');
  AssertEquals('unit a;^interface^uses b;^var V: TB;^implementation^end.', Run('pasls.removeUnusedUnits'));
end;

procedure TTestRequests.TestInvertAssignment;
begin
  Put('a.pas', 'program a;^begin^|  A := B;^  C := True;^end.');
  AssertEquals('program a;^begin^  B := A;^  C := False;^end.', Run('pasls.invertAssignment'));
end;

// Who wants CodeTools gets its answers.
procedure TTestRequests.TestCodeTools;
begin
  Put('a.pas', 'unit a;^interface^procedure Go;^implementation^procedure Go;^begin^end;^begin^  G|o;^end.');
  ServerSettings.useCodeTools := True;
  // It goes to the body.
  AssertEquals('a.pas 4:10-12', PlaceOf('textDocument/definition'));
  // Its hover begins with the file, which the one of pascal-frontend does not have.
  AssertTrue(Ask('textDocument/hover').AsJSON, Pos('a.pas', FAnswer.AsJSON) > 0);
end;

initialization
  if LSPHandlerManager.FindHandlerDefByName('', 'textDocument/references') = nil then
    RegisterAllCommands;
  RegisterTest(TTestRequests);
end.
