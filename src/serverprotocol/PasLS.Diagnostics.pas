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
unit PasLS.Diagnostics;

{$mode objfpc}{$H+}

interface


uses
  { RTL }
  Classes, Types, fgl, StrUtils,
  { Code Tools }
  CodeToolManager, CodeCache,
  { Protocol }
  LSP.BaseTypes, LSP.Base, LSP.Basic, LSP.Window, LSP.Messages, LSP.Diagnostics;

Type
  { TDiagnosticsHandler }

  TDiagnosticsHandler = Class
  private
    procedure AddCodeToolError(Diagnostics: TPublishDiagnostics; aTransport: TMessageTransport);
    procedure AddUserDiagnostic(Diagnostics: TPublishDiagnostics; aTransport: TMessageTransport; UserMessage: String);
    procedure ClearDiagnostics(aTransport: TMessageTransport; Code: TCodeBuffer);
    procedure ShowErrorMessage(aTransport: TMessageTransport;  const MessageString: String);
  Public
    // Publishes all syntax errors of the file. IsEditing: only that, without messages for the user.
    procedure CheckSyntax(aTransport : TMessageTransport; Code: TCodeBuffer; IsEditing: Boolean = False);
    procedure SendDiagnosticMessage(aTransport : TMessageTransport; UserMessage: String = '');
  end;

Function DiagnosticsHandler : TDiagnosticsHandler;
procedure PublishCodeToolsError(aTransport : TMessageTransport; const aMessage : string);

implementation

uses
  SysUtils, LazFileUtils, PasSyntax.Lexer, PasSyntax.Parser, PasLS.Settings, PasLS.Syntax;

var
  _DiagnosticsHandler :  TDiagnosticsHandler;

Function DiagnosticsHandler : TDiagnosticsHandler;

begin
  if _DiagnosticsHandler=Nil then
    _DiagnosticsHandler:=TDiagnosticsHandler.Create;
  Result:=_DiagnosticsHandler;
end;

procedure PublishCodeToolsError(aTransport: TMessageTransport;
  const aMessage: string);
begin
  DiagnosticsHandler.SendDiagnosticMessage(aTransport,aMessage);
end;

Procedure TDiagnosticsHandler.AddUserDiagnostic(Diagnostics : TPublishDiagnostics; aTransport: TMessageTransport; UserMessage : String);

begin
  // Message on stdErr
  aTransport.SendDiagnostic(UserMessage);
  // Actual diagnostic
  Diagnostics.Add('',
                   UserMessage,
                   0,
                   0,
                   // TODO: code tools error ID is too large (int64), what should we do?
                   1{CodeToolBoss.ErrorID},
                   TDiagnosticSeverity.Error);

end;

Procedure TDiagnosticsHandler.ShowErrorMessage(aTransport : TMessageTransport; const MessageString : String);

var
  ShowMessage: TShowMessageNotification;

begin
  ShowMessage:=TShowMessageNotification.Create(TMessageType.Error, '⚠️ '+MessageString);
  try
    ShowMessage.Send(aTransport);
  finally
    ShowMessage.Free;
  end;
end;


Procedure TDiagnosticsHandler.AddCodeToolError(Diagnostics : TPublishDiagnostics; aTransport: TMessageTransport);

Var
  MessageString : String;
  aLine,aCol : Integer;
  aFileName : string;
  aErrorMessage : String;

begin
  aErrorMessage:=CodeToolBoss.ErrorMessage;
  if aErrorMessage='' then
    exit;
  aLine:=CodeToolBoss.ErrorLine;
  aCol:=CodeToolBoss.ErrorColumn;
  if CodeToolBoss.ErrorCode<> nil then
    begin
    if StartsStr('In front of code.',  aErrorMessage) then
      Exit;
    aFileName:=CodeToolBoss.ErrorCode.FileName;
    MessageString:=aFileName+': ';
    end
  else
    begin
    aFileName:='';
    MessageString:='';
    end;
  MessageString := MessageString+Format('"%s" @ %d:%d;',[aErrorMessage,aLine,aCol]);
  // Message on stdErr
  aTransport.SendDiagnostic('Syntax Error -> %s',[MessageString]);
  // Show message in the gui also
  if ServerSettings.showSyntaxErrors then
    ShowErrorMessage(aTransport, MessageString);
  if aFileName<>'' then
    Diagnostics.Add(aFileName,
                    aErrorMessage,
                    aLine - 1,
                    aCol - 1,
                    // TODO: code tools error ID is too large (int64), what should we do?
                    1{CodeToolBoss.ErrorID},
                    TDiagnosticSeverity.Error);
end;

{ Publish the last code tools error as a diagnostics }

procedure TDiagnosticsHandler.SendDiagnosticMessage(aTransport : TMessageTransport; UserMessage: String = '');
var
  Notification: TPublishDiagnostics;

begin
  Notification:=TPublishDiagnostics.Create;
  try
    if UserMessage <> '' then
      AddUserDiagnostic(Notification,aTransport,UserMessage)
    else if (CodeToolBoss.ErrorCode<>Nil) then
      AddCodeToolError(Notification,aTransport);
    // The errors that CheckSyntax published would be lost.
    if not ServerSettings.publishDiagnostics or ServerSettings.checkSyntax then
      exit;
    if Notification.HaveDiagnostics then
      Notification.Send(aTransport);
  finally
    Notification.Free;
  end;
end;

{ Where the directive of an include file stands in the main file. Errors in the include file are shown there. }

function FindDirective(const Tree: TSyntaxResult; const Source: string; FileIndex: Integer): TTrivia;
var
  Item: TTrivia;
  Name: string;
begin
  Result := Default(TTrivia);
  Name := LowerCase(ExtractFileNameOnly(Tree.Files[FileIndex]));
  for Item in Tree.Trivia do
    if (Item.Kind = TTriviaKind.Directive) and (Pos(Name, LowerCase(Copy(Source, Item.Start + 1, Item.Stop - Item.Start))) > 0) then
      exit(Item);
end;

procedure TDiagnosticsHandler.CheckSyntax(aTransport: TMessageTransport; Code: TCodeBuffer; IsEditing: Boolean);
const
  // After a broken line there can be many that nobody reads.
  MaxErrors = 100;
var
  MainCode: TCodeBuffer;
  Tree: TSyntaxResult;
  Error: TSyntaxError;
  Directive: TTrivia;
  Positions: TSourcePositions;
  Diagnostics: TPublishDiagnostics;
  Text: string;
  Own, Start, Stop, Line, Character, Count: Integer;
  Tool: TCodeTool;
begin
  if not ServerSettings.checkSyntax then
    exit;
  if ServerSettings.useCodeTools then
    begin
    Diagnostics := TPublishDiagnostics.Create;
    try
      if CodeToolBoss.Explore(Code, Tool, True) then
        Diagnostics.Clear(Code.Filename)
      else
        AddCodeToolError(Diagnostics, aTransport);
      if ServerSettings.publishDiagnostics then
        Diagnostics.Send(aTransport);
    finally
      Diagnostics.Free;
    end;
    exit;
    end;
  // An include file only makes sense in its unit.
  MainCode := CodeToolBoss.GetMainCode(Code);
  if MainCode = nil then
    MainCode := Code;
  Diagnostics := TPublishDiagnostics.Create;
  Tree := ParseCode(MainCode);
  Positions := TSourcePositions.Create(Code.Source);
  try
    Diagnostics.Clear(Code.Filename);
    Own := High(Tree.Files);
    while (Own >= 0) and (CompareFilenames(Tree.Files[Own], Code.Filename) <> 0) do
      Dec(Own);
    // Nothing is known about an include file without a unit.
    if (MainCode = Code) and (CompareText(ExtractFileExt(Code.Filename), '.inc') = 0) then
      Own := -1;
    Count := 0;
    if Own >= 0 then
      for Error in Tree.Errors do
        begin
        if (Error.FileIndex <> Own) and (Own <> 0) then
          continue;
        Inc(Count);
        if Count > MaxErrors then
          break;
        Text := Error.Message;
        if Error.FileIndex = Own then
          begin
          Start := Error.Position;
          Stop := Start;
          while (Stop < Length(Code.Source)) and (Code.Source[Stop + 1] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) do
            Inc(Stop);
          if (Stop = Start) and (Stop < Length(Code.Source)) and (Code.Source[Stop + 1] > ' ') then
            Inc(Stop);
          end
        else
          begin
          Directive := FindDirective(Tree, Code.Source, Error.FileIndex);
          Start := Directive.Start;
          Stop := Directive.Stop;
          Text := 'In ' + ExtractFileName(Tree.Files[Error.FileIndex]) + ': ' + Text;
          end;
        Diagnostics.Add(Code.Filename, Text, 0, 0, 1, TDiagnosticSeverity.Error);
        with Diagnostics.DiagnosticParams.diagnostics do
          begin
          Positions.SetRange(Items[Count - 1].range, Start, Stop);
          Items[Count - 1].source := 'pasls';
          // The errors have no numbers, and editors show one that is there.
          Items[Count - 1].code.Free;
          Items[Count - 1].code := nil;
          end;
        // While somebody types, half a statement is no news.
        if IsEditing then
          continue;
        Positions.GetPosition(Start, Line, Character);
        Text := Format('%s(%d,%d) : %s', [Code.Filename, Line + 1, Character + 1, Text]);
        aTransport.SendDiagnostic(Text);
        if ServerSettings.showSyntaxErrors then
          ShowErrorMessage(aTransport, Text);
        end;
    if ServerSettings.publishDiagnostics then
      Diagnostics.Send(aTransport);
  finally
    Positions.Free;
    Tree.Root.Release;
    Diagnostics.Free;
  end;
end;
procedure TDiagnosticsHandler.ClearDiagnostics(aTransport : TMessageTransport; Code: TCodeBuffer);
var
  Diagnostics: TPublishDiagnostics;
begin
  if not ServerSettings.publishDiagnostics then
    Exit;
  Diagnostics:=TPublishDiagnostics.Create;
  try
    Diagnostics.Clear(Code.FileName);
    Diagnostics.Send(aTransport);
  finally
    Diagnostics.Free;
  end;
end;


Initialization

Finalization
  _DiagnosticsHandler.Free;
end.

