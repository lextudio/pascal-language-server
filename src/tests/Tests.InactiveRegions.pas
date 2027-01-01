{ Tests for the notifications about code that conditional compilation leaves out.

  Usage:
    testlsp --suite=TTestInactiveRegions
}
unit Tests.InactiveRegions;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, fpjson, jsonparser,
  CodeCache, CodeToolManager, LazFileUtils,
  LSP.Messages, LSP.Streaming, LSP.Basic, LSP.General,
  PasLS.General, PasLS.Settings, PasLS.CheckInactiveRegions, PasLS.Projects;

type

  { TTestInactiveRegions }

  TTestInactiveRegions = class(TTestCase)
  private
    FDir: String;
    FTransport: TMessageTransport;
    FSavedSettings: TServerSettings;
    procedure Initialize(const aCapabilities: String);
    function Check(const aSource: String): String;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestClangdNotification;
    procedure TestElse;
    procedure TestNoRegions;
    procedure TestOwnNotification;
    procedure TestDefinesOfProject;
    procedure TestUnitPathOfProject;
  end;

implementation

const
  ClangdCapabilities = '{"textDocument": {"inactiveRegionsCapabilities": {"inactiveRegions": true}}}';

type

  { TMessageCollector: keeps the last message }

  TMessageCollector = class(TMessageTransport)
  private
    FLast: String;
  protected
    procedure DoSendMessage(aMessage: TJSONData); override;
    procedure DoSendDiagnostic(const aMessage: UTF8String); override;
  end;

procedure TMessageCollector.DoSendMessage(aMessage: TJSONData);
begin
  FLast := aMessage.AsJSON;
end;

procedure TMessageCollector.DoSendDiagnostic(const aMessage: UTF8String);
begin
  // not needed
end;

procedure TTestInactiveRegions.Initialize(const aCapabilities: String);
var
  JSON: TJSONData;
  Params: TLSPInitializeParams;
  Request: TInitialize;
begin
  JSON := GetJSON('{"processId": null, "clientInfo": {"name": "testlsp", "version": "1"},' +
    ' "rootUri": "' + PathToURI(FDir) + '", "capabilities": ' + aCapabilities + ',' +
    ' "initializationOptions": {"documentSymbols": false, "workspaceSymbols": false}}');
  Params := nil;
  Request := nil;
  try
    Params := specialize TLSPStreaming<TLSPInitializeParams>.ToObject(JSON);
    Request := TInitialize.Create(nil);
    Request.Transport := FTransport;
    Request.Process(Params).Free;
  finally
    Request.Free;
    Params.Free;
    JSON.Free;
  end;
end;

{ "method: regions" of the notification for a unit with aSource; a region is
  startLine:startCharacter-endLine:endCharacter }
function TTestInactiveRegions.Check(const aSource: String): String;
var
  Code: TCodeBuffer;
  JSON: TJSONData;
  Regions: TJSONArray;
  I: Integer;
begin
  Code := CodeToolBoss.CreateFile(FDir + PathDelim + 'regions.pas');
  Code.Source := aSource;
  CheckInactiveRegions(FTransport, Code, 'file:///regions.pas');
  JSON := GetJSON(TMessageCollector(FTransport).FLast);
  try
    Result := JSON.FindPath('method').AsString + ':';
    Regions := JSON.FindPath('params.regions') as TJSONArray;
    if JSON.FindPath('params.textDocument') = nil then
      begin
      AssertEquals('uri', 'file:///regions.pas', JSON.FindPath('params.uri').AsString);
      for I := 0 to Regions.Count - 1 do
        Result := Result + Format(' %d:%d-%d:%d', [Regions[I].FindPath('startLine').AsInteger, Regions[I].FindPath('startCol').AsInteger,
          Regions[I].FindPath('endLine').AsInteger, Regions[I].FindPath('endCol').AsInteger]);
      end
    else
      begin
      AssertEquals('uri', 'file:///regions.pas', JSON.FindPath('params.textDocument.uri').AsString);
      for I := 0 to Regions.Count - 1 do
        Result := Result + Format(' %d:%d-%d:%d', [Regions[I].FindPath('start.line').AsInteger, Regions[I].FindPath('start.character').AsInteger,
          Regions[I].FindPath('end.line').AsInteger, Regions[I].FindPath('end.character').AsInteger]);
      end;
  finally
    JSON.Free;
  end;
end;

procedure TTestInactiveRegions.SetUp;
begin
  inherited SetUp;
  FSavedSettings := TServerSettings.Create;
  FSavedSettings.Assign(ServerSettings);
  FTransport := TMessageCollector.Create;
  // a folder per test: CodeTools caches what it found in a folder
  FDir := GetTempFileName('', 'pasls-' + TestName);
  ForceDirectories(FDir);
  // resolve symlinks (macOS: /var is /private/var), as the server's own paths are
  FDir := GetPhysicalFilename(FDir, pfeOriginal);
end;

procedure TTestInactiveRegions.TearDown;
begin
  DeleteFile(FDir + PathDelim + 'regions.lpi');
  RemoveDir(FDir);
  FTransport.Free;
  ServerSettings.Assign(FSavedSettings);
  FSavedSettings.Free;
  ClientShowsInactiveRegions := false;
  inherited TearDown;
end;

{ Lines and UTF-16 characters from 0, from behind the directive to the next one,
  with either kind of comment }
procedure TTestInactiveRegions.TestClangdNotification;
begin
  Initialize(ClangdCapabilities);
  AssertEquals('textDocument/inactiveRegions: 3:16-5:0 6:26-6:33', Check(
    'unit Regions;' + #10 +
    'interface' + #10 +
    'implementation' + #10 +
    '{$IFDEF UNKNOWN}' + #10 +
    'const A = 1;' + #10 +
    '{$ENDIF}' + #10 +
    '{ '#$C3#$A4#$F0#$9F#$98#$80' } (*$IFDEF UNKNOWN*) B; { }{$ENDIF}' + #10 +
    'end.' + #10));
end;

{ The branch that is compiled is no region }
procedure TTestInactiveRegions.TestElse;
begin
  Initialize(ClangdCapabilities);
  AssertEquals('textDocument/inactiveRegions: 4:7-6:0 8:16-10:0', Check(
    'unit Regions;' + #10 +
    '{$DEFINE KNOWN}' + #10 +
    '{$IFDEF KNOWN}' + #10 +
    'interface' + #10 +
    '{$ELSE}' + #10 +
    'nothing' + #10 +
    '{$ENDIF}' + #10 +
    'implementation' + #10 +
    '{$IFDEF UNKNOWN}' + #10 +
    'nothing' + #10 +
    '{$ELSE}' + #10 +
    'const A = 1;' + #10 +
    '{$ENDIF}' + #10 +
    'end.' + #10));
end;

{ The client has to hear that there are none any more }
procedure TTestInactiveRegions.TestNoRegions;
begin
  Initialize(ClangdCapabilities);
  AssertEquals('textDocument/inactiveRegions:', Check(
    'unit Regions;' + #10 +
    'interface' + #10 +
    'implementation' + #10 +
    'end.' + #10));
end;

{ A client without clangd's extension gets the notification it always got }
procedure TTestInactiveRegions.TestOwnNotification;
begin
  Initialize('{}');
  AssertEquals('pasls.inactiveRegions: 4:17-6:1', Check(
    'unit Regions;' + #10 +
    'interface' + #10 +
    'implementation' + #10 +
    '{$IFDEF UNKNOWN}' + #10 +
    'const A = 1;' + #10 +
    '{$ENDIF}' + #10 +
    'end.' + #10));
end;

{ -d in the custom options of the project is a define of its sources }
procedure TTestInactiveRegions.TestDefinesOfProject;
begin
  with TStringList.Create do
    try
      Text :=
        '<?xml version="1.0"?>' + LineEnding +
        '<CONFIG><ProjectOptions/><CompilerOptions><Other>' +
        '<CustomOptions Value="-dFIRST&#xA;-dSECOND:=2 -vh"/>' +
        '</Other></CompilerOptions></CONFIG>';
      SaveToFile(FDir + PathDelim + 'regions.lpi');
    finally
      Free;
    end;
  Initialize(ClangdCapabilities);
  AssertEquals('textDocument/inactiveRegions: 9:15-11:0', Check(
    'unit Regions;' + #10 +
    'interface' + #10 +
    '{$IFDEF FIRST}' + #10 +
    'const A = 1;' + #10 +
    '{$ENDIF}' + #10 +
    '{$IF SECOND=2}' + #10 +
    'const B = 1;' + #10 +
    '{$ENDIF}' + #10 +
    'implementation' + #10 +
    '{$IFNDEF FIRST}' + #10 +
    'const C = 1;' + #10 +
    '{$ENDIF}' + #10 +
    'end.' + #10));
end;
{ The unit path in the compiler options of the project is used for its sources }
procedure TTestInactiveRegions.TestUnitPathOfProject;
var
  UnitPath: String;
begin
  with TStringList.Create do
    try
      Text :=
        '<?xml version="1.0"?>' + LineEnding +
        '<CONFIG><ProjectOptions/><CompilerOptions><SearchPaths>' +
        '<OtherUnitFiles Value="shapes;common/more"/>' +
        '</SearchPaths></CompilerOptions></CONFIG>';
      SaveToFile(FDir + PathDelim + 'regions.lpi');
    finally
      Free;
    end;
  Initialize(ClangdCapabilities);
  UnitPath := Projects.OptionsFor(FDir + PathDelim + 'regions.pas').UnitPaths.CommaText;
  AssertTrue('Unit path: ' + UnitPath, Pos(FDir + PathDelim + 'shapes', UnitPath) > 0);
end;

initialization
  RegisterTest(TTestInactiveRegions);

end.
