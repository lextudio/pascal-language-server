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

unit PasLS.Formatting;

{$mode objfpc}{$H+}

interface

uses
  LSP.Base, LSP.Basic, LSP.Formatting, PasSyntax.Format;

type
  { TDocumentFormattingRequest

    Formats the text of the editor, and answers with the white space that changes. With the setting formattingConfig, the
    Jedi Code Formatter does it, and the answer has the lines that change. }

  TDocumentFormattingRequest = class(specialize TLSPRequest<TDocumentFormattingParams, TTextEdits>)
    function Process(var Params: TDocumentFormattingParams): TTextEdits; override;
  end;

  { TDocumentRangeFormattingRequest

    Does the same for the lines that the range touches. The whole text is parsed, but only these lines change. }

  TDocumentRangeFormattingRequest = class(specialize TLSPRequest<TDocumentRangeFormattingParams, TTextEdits>)
    function Process(var Params: TDocumentRangeFormattingParams): TTextEdits; override;
  end;

// The edits of the formatter with positions as the protocol counts them.
procedure AddFormatEdits(Edits: TTextEdits; const Source: string; const Changes: TFormatEditArray);

// The edits that make NewText of OldText. Lines that both have stay as they are.
procedure AddLineEdits(Edits: TTextEdits; const OldText, NewText: string);

implementation

uses
  Classes, SysUtils, Converter, LSP.Messages, CodeToolManager, CodeCache, LSP.Window, PasLS.Formatter, PasLS.Settings, PasLS.Syntax;

{ The formatter of pascal-frontend }

procedure AddFormatEdits(Edits: TTextEdits; const Source: string; const Changes: TFormatEditArray);
var
  Positions: TSourcePositions;
  Change: TFormatEdit;
  Edit: TTextEdit;
begin
  Positions := TSourcePositions.Create(Source);
  try
    for Change in Changes do
      begin
      Edit := Edits.Add;
      Positions.SetRange(Edit.range, Change.Position, Change.Position + Change.Length);
      Edit.newText := Change.Text;
      end;
  finally
    Positions.Free;
  end;
end;
procedure AddChanges(Edits: TTextEdits; Transport: TMessageTransport; Code: TCodeBuffer; Params: TDocumentFormattingParams; FirstLine, LastLine: Integer);
var
  Options: TFormatOptions;
  Context: TSyntaxContext;
  Refused: Integer;
  Message: TShowMessageNotification;
begin
  if Params.options.tabSize > 0 then
    begin
    Options := DefaultFormatOptions(Params.options.tabSize);
    Options.TabWidth := Params.options.tabSize;
    Options.UseTabs := not Params.options.insertSpaces;
    end
  else
    Options := DefaultFormatOptions;
  Refused := RefusedFormats;
  Context := TSyntaxContext.Create(Code.Filename);
  try
    if FirstLine < 0 then
      AddFormatEdits(Edits, Code.Source, FormatEdits(Code.Source, Options, Context.Defines, Code.Filename, Context.Includes))
    else
      AddFormatEdits(Edits, Code.Source, FormatEdits(Code.Source, Options, Context.Defines, Code.Filename, Context.Includes, FirstLine, LastLine));
  finally
    Context.Free;
  end;
  if RefusedFormats > Refused then
    begin
    Message := TShowMessageNotification.Create(TMessageType.Warning,
      'The file was not formatted, because the new spaces would have changed the meaning of the code. Please report this file.');
    try
      Message.Send(Transport);
    finally
      Message.Free;
    end;
    end;
end;

{ The Jedi Code Formatter }

type
  TLines = array of string;

// Each line has its line end, so the last one is empty when the text ends with a line end.
function SplitLines(const Text: string): TLines;
var
  Count, Start, I: Integer;
begin
  Result := nil;
  SetLength(Result, 1);
  for I := 1 to Length(Text) do
    if Text[I] = #10 then
      SetLength(Result, Length(Result) + 1);
  Count := 0;
  Start := 1;
  for I := 1 to Length(Text) do
    if Text[I] = #10 then
      begin
      Result[Count] := Copy(Text, Start, I - Start + 1);
      Inc(Count);
      Start := I + 1;
      end;
  Result[Count] := Copy(Text, Start, MaxInt);
end;

procedure AddLineEdits(Edits: TTextEdits; const OldText, NewText: string);
const
  MaxDistance = 200;
var
  OldLines, NewLines: TLines;
  OldPos, NewPos, OldEnd, NewEnd, Distance, Skip: Integer;
  Found: Boolean;

  procedure AddEdit;
  var
    Edit: TTextEdit;
    Text: string;
    I: Integer;
  begin
    Text := '';
    for I := NewPos to NewEnd - 1 do
      Text := Text + NewLines[I];
    Edit := Edits.Add;
    Edit.range.start.line := OldPos;
    Edit.range.start.character := 0;
    if OldEnd <= High(OldLines) then
      begin
      Edit.range.&end.line := OldEnd;
      Edit.range.&end.character := 0;
      end
    else
      begin
      // Behind the last line, whose length the protocol counts in UTF-16.
      Edit.range.&end.line := High(OldLines);
      Edit.range.&end.character := Length(UTF8Decode(OldLines[High(OldLines)]));
      end;
    Edit.newText := Text;
  end;

begin
  OldLines := SplitLines(OldText);
  NewLines := SplitLines(NewText);
  OldPos := 0;
  NewPos := 0;
  while (OldPos <= High(OldLines)) or (NewPos <= High(NewLines)) do
    begin
    if (OldPos <= High(OldLines)) and (NewPos <= High(NewLines)) and (OldLines[OldPos] = NewLines[NewPos]) then
      begin
      Inc(OldPos);
      Inc(NewPos);
      continue;
      end;
    // The nearest line that both have again. An empty line is no sign of the same place.
    Found := False;
    for Distance := 1 to MaxDistance do
      begin
      for Skip := 0 to Distance do
        begin
        OldEnd := OldPos + Skip;
        NewEnd := NewPos + Distance - Skip;
        if (OldEnd <= High(OldLines)) and (NewEnd <= High(NewLines)) and (OldLines[OldEnd] = NewLines[NewEnd])
          and (Trim(OldLines[OldEnd]) <> '') then
          begin
          Found := True;
          break;
          end;
        end;
      if Found then
        break;
      end;
    if not Found then
      begin
      OldEnd := Length(OldLines);
      NewEnd := Length(NewLines);
      end;
    AddEdit;
    OldPos := OldEnd;
    NewPos := NewEnd;
    end;
end;

// The formatter writes the line ends of the system. The text keeps the ones it has.
function WithLineEndsOf(const Text, Original: string): string;
begin
  Result := StringReplace(Text, #13#10, #10, [rfReplaceAll]);
  if Pos(#13#10, Original) > 0 then
    Result := StringReplace(Result, #10, #13#10, [rfReplaceAll]);
end;

// Puts markers around the lines, as JCF does for a selection in Lazarus.
function MarkLines(const Text: string; FirstLine, LastLine: Integer): string;
var
  Lines: TLines;
  I: Integer;
begin
  Lines := SplitLines(Text);
  Result := '';
  for I := 0 to High(Lines) do
    begin
    if I = FirstLine then
      Result := Result + FORMAT_START + #10;
    Result := Result + Lines[I];
    if (I = LastLine) or ((I = High(Lines)) and (LastLine > I)) then
      begin
      if I = High(Lines) then
        Result := Result + #10;
      Result := Result + FORMAT_END + #10;
      end;
    end;
end;

// The empty lines at the start and at the end of a text, and what is between them.
procedure SplitEmptyLines(const Text: string; out Before, Content, After: string);
var
  Lines: TLines;
  First, Last, I: Integer;
begin
  Before := '';
  Content := '';
  After := '';
  Lines := SplitLines(Text);
  First := 0;
  while (First <= High(Lines)) and (Trim(Lines[First]) = '') do
    Inc(First);
  Last := High(Lines);
  while (Last > First) and (Trim(Lines[Last]) = '') do
    Dec(Last);
  for I := 0 to High(Lines) do
    if I < First then
      Before := Before + Lines[I]
    else if I <= Last then
      Content := Content + Lines[I]
    else
      After := After + Lines[I];
end;

// Text with its lines between the markers taken from Formatted, which still has the markers.
function TakeMarkedLines(const Text, Formatted: string; FirstLine, LastLine: Integer; out NewText: string): Boolean;
var
  Lines: TLines;
  Start, Finish, I: Integer;
  Indentation, Part, Selected, Before, After, NewBefore, Content, NewContent, NewAfter: string;
begin
  Start := Pos(FORMAT_START, Formatted);
  Finish := Pos(FORMAT_END, Formatted);
  Result := (Start > 0) and (Finish > Start);
  if not Result then
    exit;
  Start := Start + Length(FORMAT_START);
  Lines := SplitLines(Text);
  // Inside an expression the formatter may write code behind the start marker and before the end marker, in the same line.
  while (Start < Finish) and (Formatted[Start] in [' ', #9, #13]) do
    Inc(Start);
  Indentation := '';
  if Formatted[Start] = #10 then
    Inc(Start)
  else if FirstLine <= High(Lines) then
    Indentation := Copy(Lines[FirstLine], 1, Length(Lines[FirstLine]) - Length(TrimLeft(Lines[FirstLine])));
  while (Finish > Start) and (Formatted[Finish - 1] in [' ', #9]) do
    Dec(Finish);
  Part := Indentation + Copy(Formatted, Start, Finish - Start);
  if (Part <> '') and (Part[Length(Part)] <> #10) then
    if Pos(#13#10, Text) > 0 then
      Part := Part + #13#10
    else
      Part := Part + #10;
  Selected := '';
  for I := FirstLine to LastLine do
    if I <= High(Lines) then
      Selected := Selected + Lines[I];
  // The formatter takes the markers for lines of the code, and adds or removes empty lines next to them.
  SplitEmptyLines(Selected, Before, Content, After);
  SplitEmptyLines(Part, NewBefore, NewContent, NewAfter);
  if (Content <> '') and (Content[Length(Content)] <> #10) then
    NewContent := TrimRight(NewContent);
  Part := Before + NewContent + After;
  NewText := '';
  for I := 0 to FirstLine - 1 do
    NewText := NewText + Lines[I];
  NewText := NewText + Part;
  for I := LastLine + 1 to High(Lines) do
    NewText := NewText + Lines[I];
end;

// FirstLine is -1 for the whole document.
function FormatDocument(Transport: TMessageTransport; Params: TDocumentFormattingParams; FirstLine, LastLine: Integer): TTextEdits;
var
  Input: string;
  Code: TCodeBuffer;
  Formatter: TFileFormatter;
  Formatted, NewText, Error: string;
  ErrorLine: Integer;
  Done: Boolean;
  Message: TShowMessageNotification;
begin
  Result := TTextEdits.Create;
  Code := CodeToolBoss.FindFile(Params.textDocument.LocalPath);
  if (Code = nil) or (Trim(Code.Source) = '') then
    exit;
  if (ServerSettings.formattingConfig = '') or not FileExists(ServerSettings.formattingConfig) then
    begin
    AddChanges(Result, Transport, Code, Params, FirstLine, LastLine);
    exit;
    end;
  Formatter := TFileFormatter.Create(Transport);
  try
    if FirstLine < 0 then
      Input := Code.Source
    else
      Input := MarkLines(Code.Source, FirstLine, LastLine);
    Done := Formatter.FormatText(Code.Filename, Input, ServerSettings.formattingConfig,
      Params.options.tabSize, Params.options.insertSpaces, Formatted, Error, ErrorLine);
    if Done then
      begin
      NewText := WithLineEndsOf(Formatted, Code.Source);
      if FirstLine >= 0 then
        Done := TakeMarkedLines(Code.Source, WithLineEndsOf(Formatted, Code.Source), FirstLine, LastLine, NewText);
      end;
    if Done then
      AddLineEdits(Result, Code.Source, NewText)
    else
      begin
      // Each marker is a line of its own.
      if (FirstLine >= 0) and (ErrorLine > LastLine + 2) then
        Dec(ErrorLine);
      if (FirstLine >= 0) and (ErrorLine > FirstLine + 1) then
        Dec(ErrorLine);
      if ErrorLine > 0 then
        Error := Format('Line %d: %s', [ErrorLine, Error]);
      Message := TShowMessageNotification.Create(TMessageType.Warning, 'The file was not formatted. ' + Error);
      try
        Message.Send(Transport);
      finally
        Message.Free;
      end;
      end;
  finally
    Formatter.Free;
  end;
end;

{ TDocumentFormattingRequest }

function TDocumentFormattingRequest.Process(var Params: TDocumentFormattingParams): TTextEdits;
begin
  Result := FormatDocument(Transport, Params, -1, -1);
end;

{ TDocumentRangeFormattingRequest }

function TDocumentRangeFormattingRequest.Process(var Params: TDocumentRangeFormattingParams): TTextEdits;
var
  LastLine: Integer;
begin
  LastLine := Params.range.&end.line;
  // A selection of whole lines ends at the start of the next one.
  if (Params.range.&end.character = 0) and (LastLine > Params.range.start.line) then
    Dec(LastLine);
  Result := FormatDocument(Transport, Params, Params.range.start.line, LastLine);
end;

end.
