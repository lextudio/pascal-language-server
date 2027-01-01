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


unit Tests.Formatting;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Contnrs, fpcunit, testregistry, fpjson,
  LSP.Base, LSP.Basic, LSP.Messages;

type
  TTestFormatting = class(TTestCase)
  private
    FTransport: TMessageTransport;
    FDispatcher: TLSPLocalDispatcher;
    FConfig, FJcfFile: string;
    procedure UseJcf(Indentation: Integer = 2);
    function Format(const Text: string; FirstLine: Integer = -1; EndLine: Integer = -1; TabSize: Integer = 2): string;
    procedure Check(const Name, Expected, Actual: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestDocument;
    procedure TestTabSize;
    procedure TestOnlyTheRangeChanges;
    procedure TestRangeToTheEnd;
    procedure TestFormattedRangeStays;
    procedure TestRangeInAnExpression;
    procedure TestLineEndsStay;
    procedure TestNoLineEndAtTheEnd;
    procedure TestOnlyWhatIsInvalidStays;
    procedure TestTabs;
    procedure TestIncludeFileOfTheEditor;
    procedure TestWithJcf;
    procedure TestInvalidTextIsNotChangedByJcf;
    procedure TestConfigurationFile;
    procedure TestUnchangedLinesAreNotSent;
  end;

implementation

uses
  CodeCache, CodeToolManager, PasLS.AllCommands, PasLS.Formatting, PasLS.Settings;

type
  TRecordingTransport = class(TMessageTransport)
    Messages: string;
    procedure DoSendMessage(Message: TJSONData); override;
    procedure DoSendDiagnostic(const Message: UTF8String); override;
  end;

procedure TRecordingTransport.DoSendMessage(Message: TJSONData);
begin
  Messages := Messages + Message.AsJSON;
end;

procedure TRecordingTransport.DoSendDiagnostic(const Message: UTF8String);
begin
end;

const
  Header = 'unit U;'#10#10'interface'#10#10'implementation'#10#10;
  // 'procedure P;' is line 6. The signs have no common style, which the formatter would follow.
  Body = 'procedure P;'#10'begin'#10'a:=1;'#10'b:= 2;'#10'c :=3;'#10'end;'#10#10'end.'#10;

procedure TTestFormatting.SetUp;
begin
  inherited SetUp;
  FConfig := ServerSettings.formattingConfig;
  ServerSettings.formattingConfig := '';
  FTransport := TRecordingTransport.Create;
  FDispatcher := TLSPLocalDispatcher.Create(FTransport);
end;

procedure TTestFormatting.TearDown;
begin
  ServerSettings.formattingConfig := FConfig;
  if FJcfFile <> '' then
    DeleteFile(FJcfFile);
  FDispatcher.Free;
  FTransport.Free;
  inherited TearDown;
end;

// Sends the request and makes the edits of the answer. EndLine is the line after the range.
// A settings file of the Jedi Code Formatter, which makes the server use it.
procedure TTestFormatting.UseJcf(Indentation: Integer);
begin
  FJcfFile := GetTempFileName(GetTempDir(False), 'jcf');
  with TStringList.Create do
    try
      Text := SysUtils.Format('<JediCodeFormatSettings><Indent><IndentationSpaces> %d </IndentationSpaces></Indent></JediCodeFormatSettings>', [Indentation]);
      SaveToFile(FJcfFile);
    finally
      Free;
    end;
  ServerSettings.formattingConfig := FJcfFile;
end;

function TTestFormatting.Format(const Text: string; FirstLine, EndLine, TabSize: Integer): string;
var
  Path, Method: string;
  Code: TCodeBuffer;
  Params, Msg, Response, Range: TJSONObject;
  Edits: TJSONArray;
  I: Integer;

  function Offset(Position: TJSONObject): Integer;
  var
    Line: Integer;
    Before: UnicodeString;
  begin
    Result := 1;
    for Line := 1 to Position.Integers['line'] do
      Result := Pos(#10, Text, Result) + 1;
    // The protocol counts in UTF-16.
    Before := Copy(UTF8Decode(Copy(Text, Result, MaxInt)), 1, Position.Integers['character']);
    Result := Result + Length(UTF8Encode(Before));
  end;

begin
  Path := GetTempDir(False) + 'pasls-formatting-test.pas';
  Code := CodeToolBoss.CreateFile(Path);
  Code.Source := Text;
  Params := TJSONObject.Create(['textDocument', TJSONObject.Create(['uri', PathToURI(Path)]),
    'options', TJSONObject.Create(['tabSize', TabSize, 'insertSpaces', True])]);
  Method := 'textDocument/formatting';
  if FirstLine >= 0 then
    begin
    Method := 'textDocument/rangeFormatting';
    Params.Add('range', TJSONObject.Create(['start', TJSONObject.Create(['line', FirstLine, 'character', 0]),
      'end', TJSONObject.Create(['line', EndLine, 'character', 0])]));
    end;
  Msg := TJSONObject.Create(['jsonrpc', '2.0', 'id', 1, 'method', Method, 'params', Params]);
  Response := nil;
  try
    Response := FDispatcher.ExecuteRequest(Msg) as TJSONObject;
    AssertTrue(Response.AsJSON, Response.Find('result') is TJSONArray);
    Edits := Response.Arrays['result'];
    Result := Text;
    for I := Edits.Count - 1 downto 0 do
      begin
      Range := Edits.Objects[I].Objects['range'];
      Result := Copy(Result, 1, Offset(Range.Objects['start']) - 1) + Edits.Objects[I].Strings['newText']
        + Copy(Result, Offset(Range.Objects['end']), MaxInt);
      end;
  finally
    Response.Free;
    Msg.Free;
  end;
end;

procedure TTestFormatting.Check(const Name, Expected, Actual: string);
begin
  AssertEquals(Name, StringReplace(Expected, #13, '\r', [rfReplaceAll]), StringReplace(Actual, #13, '\r', [rfReplaceAll]));
end;

procedure TTestFormatting.TestDocument;
begin
  Check('formatted', Header + 'procedure P;'#10'begin'#10'  a := 1;'#10'  b := 2;'#10'  c := 3;'#10'end;'#10#10'end.'#10, Format(Header + Body));
end;

procedure TTestFormatting.TestTabSize;
begin
  Check('formatted', Header + 'procedure P;'#10'begin'#10'    a := 1;'#10'    b := 2;'#10'    c := 3;'#10'end;'#10#10'end.'#10,
    Format(Header + Body, -1, -1, 4));
end;

procedure TTestFormatting.TestOnlyTheRangeChanges;
begin
  Check('one line', Header + 'procedure P;'#10'begin'#10'a:=1;'#10'  b := 2;'#10'c :=3;'#10'end;'#10#10'end.'#10, Format(Header + Body, 9, 10));
  Check('two lines', Header + 'procedure P;'#10'begin'#10'  a := 1;'#10'  b := 2;'#10'c :=3;'#10'end;'#10#10'end.'#10, Format(Header + Body, 8, 10));
end;

procedure TTestFormatting.TestRangeToTheEnd;
begin
  Check('with a line end', Header + 'procedure P;'#10'begin'#10'a:=1;'#10'b:= 2;'#10'  c := 3;'#10'end;'#10#10'end.'#10, Format(Header + Body, 10, 14));
  Check('without a line end', Header + 'procedure P;'#10'begin'#10'a:=1;'#10'b:= 2;'#10'  c := 3;'#10'end;'#10#10'end.', Format(Header + TrimRight(Body), 10, 14));
end;

procedure TTestFormatting.TestFormattedRangeStays;
var
  Text: string;
  First, Last: Integer;
begin
  Text := Format('unit U;'#10'interface'#10'uses Classes;'#10'const A=1;'#10'implementation'#10#10 + Body);
  for First := 0 to 19 do
    for Last := First + 1 to 20 do
      Check(SysUtils.Format('lines %d to %d', [First, Last - 1]), Text, Format(Text, First, Last));
end;

// What the formatter does not change: without spaces and line ends.
function Bare(const Text: string): string;
var
  C: Char;
begin
  Result := '';
  for C in Text do
    if C > ' ' then
      Result := Result + C;
end;

procedure TTestFormatting.TestRangeInAnExpression;
var
  Text, Actual, LineEnd: string;
  First, Last: Integer;
begin
  for LineEnd in TStringArray.Create(#10, #13#10) do
    begin
    Text := Header + 'procedure P(A, B, C: Integer);'#10'begin'#10'  if (A=1)'#10'  and (B=2)'#10'  and (C=3)'#10'  and (A=C) then begin'#10
      + '    P(A,'#10'      B,'#10'      C);'#10'  end;'#10'end;'#10#10'end.'#10;
    Text := StringReplace(Text, #10, LineEnd, [rfReplaceAll]);
    for First := 0 to 18 do
      for Last := First + 1 to 19 do
        begin
        Actual := Format(Text, First, Last);
        Check(SysUtils.Format('lines %d to %d', [First, Last - 1]), LowerCase(Bare(Text)), LowerCase(Bare(Actual)));
        AssertEquals('line ends', LineEnd = #13#10, Pos(#13#10, Actual) > 0);
        end;
    end;
end;

procedure TTestFormatting.TestLineEndsStay;
var
  Text, Expected: string;
begin
  Text := StringReplace(Header + Body, #10, #13#10, [rfReplaceAll]);
  Expected := StringReplace(Format(Header + Body), #10, #13#10, [rfReplaceAll]);
  Check('document', Expected, Format(Text));
  Check('range', StringReplace(Format(Header + Body, 9, 10), #10, #13#10, [rfReplaceAll]), Format(Text, 9, 10));
end;

procedure TTestFormatting.TestNoLineEndAtTheEnd;
begin
  // The last line has a character of four bytes, which the protocol counts as two.
  Check('formatted', Header + 'end. // '#$F0#$9F#$98#$80, Format(Header + 'end. // '#$F0#$9F#$98#$80'  '));
end;

procedure TTestFormatting.TestOnlyWhatIsInvalidStays;
begin
  Check('document', Header + 'procedure P;'#10'begin'#10'  a := 1;'#10'  if then;'#10'end;'#10'end.'#10,
    Format(Header + 'procedure P;'#10'begin'#10'a:=1;'#10'if then;'#10'end;'#10'end.'#10));
  AssertEquals('messages', '', TRecordingTransport(FTransport).Messages);
end;

procedure TTestFormatting.TestTabs;
begin
  Check('they stay', Header + 'procedure P;'#10'begin'#10#9'a;'#10#9'if b then'#10#9#9'c;'#10#9'd;'#10'end;'#10#10'end.'#10,
    Format(Header + 'procedure P;'#10'begin'#10#9'a;'#10#9'if b then'#10#9#9'c;'#10'd;'#10'end;'#10#10'end.'#10));
end;

procedure TTestFormatting.TestIncludeFileOfTheEditor;
var
  Text: string;
  Part: TCodeBuffer;
begin
  // The file on the disk is older.
  Part := CodeToolBoss.CreateFile(GetTempDir(False) + 'pasls-formatting-test.inc');
  Part.Source := ' ';
  Part.Save;
  Part.Source := '{$define THERE}';
  Part.Modified := True;
  Text := Header + '{$i pasls-formatting-test.inc}'#10'{$ifdef THERE}'#10'procedure P;'#10'begin'#10'a:=1;'#10'end;'#10'{$else}'#10'x:=1;'#10'{$endif}'#10'end.'#10;
  Check('its define counts', StringReplace(Text, 'a:=1', '  a := 1', []), Format(Text));
  DeleteFile(Part.Filename);
end;

procedure TTestFormatting.TestWithJcf;
begin
  UseJcf;
  Check('document', Header + 'procedure P;'#10'begin'#10'  a := 1;'#10'  b := 2;'#10'  c := 3;'#10'end;'#10#10'end.'#10, Format(Header + Body));
  Check('one line', Header + 'procedure P;'#10'begin'#10'a:=1;'#10'  b := 2;'#10'c :=3;'#10'end;'#10#10'end.'#10, Format(Header + Body, 9, 10));
  TestRangeInAnExpression;
  TestFormattedRangeStays;
  TestLineEndsStay;
end;

procedure TTestFormatting.TestInvalidTextIsNotChangedByJcf;
var
  Text: string;
begin
  UseJcf;
  Text := Header + 'procedure P;'#10'begin'#10'a:=1;'#10'if then;'#10'end;'#10'end.'#10;
  Check('document', Text, Format(Text));
  AssertTrue(TRecordingTransport(FTransport).Messages, Pos('Line 10:', TRecordingTransport(FTransport).Messages) > 0);
  TRecordingTransport(FTransport).Messages := '';
  Check('range before it', Text, Format(Text, 8, 9));
  AssertTrue(TRecordingTransport(FTransport).Messages, Pos('Line 10:', TRecordingTransport(FTransport).Messages) > 0);
  TRecordingTransport(FTransport).Messages := '';
  Check('range with it', Text, Format(Text, 8, 11));
  AssertTrue(TRecordingTransport(FTransport).Messages, Pos('Line 10:', TRecordingTransport(FTransport).Messages) > 0);
end;

procedure TTestFormatting.TestConfigurationFile;
begin
  UseJcf(6);
  AssertTrue('the file wins over the tab size', Pos(#10'      a', Format(Header + Body)) > 0);
  DeleteFile(FJcfFile);
  // A file that is not there is the same as none.
  Check('no file', Header + 'procedure P;'#10'begin'#10'  a := 1;'#10'  b := 2;'#10'  c := 3;'#10'end;'#10#10'end.'#10, Format(Header + Body));
end;

procedure TTestFormatting.TestUnchangedLinesAreNotSent;
var
  Edits: TTextEdits;
begin
  Edits := TTextEdits.Create;
  try
    AddLineEdits(Edits, 'a'#10'b'#10'c'#10'd'#10, 'a'#10'B'#10'c'#10'x'#10'd'#10);
    AssertEquals('edits', 2, Edits.Count);
    AssertEquals('replaced', 'B'#10, TTextEdit(Edits.Items[0]).newText);
    AssertEquals('first line', 1, TTextEdit(Edits.Items[0]).range.start.line);
    AssertEquals('end line', 2, TTextEdit(Edits.Items[0]).range.&end.line);
    AssertEquals('inserted', 'x'#10, TTextEdit(Edits.Items[1]).newText);
    AssertEquals('at', 3, TTextEdit(Edits.Items[1]).range.start.line);
    AssertEquals('nothing replaced', 3, TTextEdit(Edits.Items[1]).range.&end.line);
    Edits.Clear;
    AddLineEdits(Edits, 'a'#10, 'a'#10);
    AssertEquals('same', 0, Edits.Count);
  finally
    Edits.Free;
  end;
end;

initialization
  RegisterTest(TTestFormatting);

end.
