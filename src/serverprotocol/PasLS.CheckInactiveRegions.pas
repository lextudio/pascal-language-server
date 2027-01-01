// Pascal Language Server
// Copyright 2023 Michael Van Canneyt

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
//
// Adapted from fork at:
// https://github.com/coolchyni/pascal-language-server
//  (codetoolsutil unit)
//
unit PasLS.CheckInactiveRegions;

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, FileProcs, LazUtilities,
  // Codetools
  ExprEval,DefineTemplates,CodeToolManager,CodeCache,LinkScanner,sourcelog,
  BasicCodeTools,
  //pasls
  LSP.Messages;

type

  { TCheckInactiveRegions }

  TCheckInactiveRegions = class
  private
    FTransport: TMessageTransport;
  Public
    Constructor Create(aTransport : TMessageTransport);
    procedure Execute(Code:TCodeBuffer;uri:String);
    { Both, with the directives as pascal-frontend reads them }
    procedure ExecuteSyntax(Code: TCodeBuffer; const uri: String);
    { The same for a client that knows clangd's textDocument/inactiveRegions }
    procedure ExecuteForDocument(Code: TCodeBuffer; const uri: String);
    Property Transport : TMessageTransport Read FTransport;
  end;

Procedure CheckInactiveRegions(aTransport : TMessageTransport; aCode : TCodeBuffer; aURI : String);

var
  // The client announced textDocument.inactiveRegionsCapabilities
  ClientShowsInactiveRegions: Boolean = false;

implementation

uses LazUTF8, LSP.Basic, PasSyntax.Lexer, PasSyntax.Parser, PasLS.Settings, PasLS.Syntax, PasLS.InactiveRegions;

Procedure CheckInactiveRegions(aTransport : TMessageTransport; aCode : TCodeBuffer; aURI : String);
begin
  if ServerSettings.CheckInactiveRegions then
    With TCheckInactiveRegions.Create(aTransport) do
      try
        aTransport.SendDiagnostic('Checking inactive regions');
        if not ServerSettings.useCodeTools then
          ExecuteSyntax(aCode,aURI)
        else if ClientShowsInactiveRegions then
          ExecuteForDocument(aCode,aURI)
        else
          Execute(aCode,aURI);
      finally
        Free;
      end;
end;

constructor TCheckInactiveRegions.Create(aTransport: TMessageTransport);
begin
  FTransport:=aTransport;
end;

procedure TCheckInactiveRegions.ExecuteSyntax(Code: TCodeBuffer; const uri: String);
var
  Tree: TSyntaxResult;
  Item: TTrivia;
  Notification: TInactiveRegionsNotification;
  DocumentNotification: TDocumentInactiveRegionsNotification;
  Region: TInputRegion;
  Range: TInactiveRange;
  Positions: TSourcePositions;
  Line, Character: Integer;
begin
  if Code = nil then
    exit;
  Tree := ParseCode(Code);
  Positions := TSourcePositions.Create(Code.Source);
  Notification := TInactiveRegionsNotification.Create;
  DocumentNotification := TDocumentInactiveRegionsNotification.Create;
  try
    Notification.InactiveRegionParams.uri := uri;
    DocumentNotification.RegionsParams.textDocument.uri := uri;
    for Item in Tree.Trivia do
      begin
      if Item.Kind <> TTriviaKind.Inactive then
        continue;
      Range := DocumentNotification.RegionsParams.regions.Add;
      Positions.GetPosition(Item.Start, Line, Character);
      Range.start.line := Line;
      Range.start.character := Character;
      Positions.GetPosition(Item.Stop, Line, Character);
      Range.&end.line := Line;
      Range.&end.character := Character;
      // This one counts from 1, and in bytes.
      Region := Notification.InactiveRegionParams.regions.Add;
      Code.AbsoluteToLineCol(Item.Start + 1, Line, Character);
      Region.startLine := Line;
      Region.startCol := Character;
      if Item.Stop < Code.SourceLength then
        begin
        Code.AbsoluteToLineCol(Item.Stop + 1, Line, Character);
        Region.endLine := Line;
        Region.endCol := Character;
        end
      else
        Region.endLine := 999999;
      end;
    // Also without a region: the client has to forget the previous ones.
    if ClientShowsInactiveRegions then
      DocumentNotification.Send(Transport)
    else
      Notification.Send(Transport);
  finally
    DocumentNotification.Free;
    Notification.Free;
    Positions.Free;
    Tree.Root.Release;
  end;
end;

procedure TCheckInactiveRegions.Execute(Code:TCodeBuffer;uri:String);

  Procedure GetDirectivePos(Scanner: TLinkScanner;Dir : PLSDirective; Out Line,Col : integer);
  var
    acode:Pointer;
    cursorPos:Integer;
  begin
    Scanner.CleanedPosToCursor(Dir^.CleanPos,cursorPos,acode);
    TSourceLog(acode).AbsoluteToLineCol(cursorPos,line,col);
  end;

var   
  Notification: TInactiveRegionsNotification;
  Regions: TRegionsItems;
  CurrentRegion: TInputRegion;
  Scanner: TLinkScanner;
  Dir: PLSDirective;
  i, line,col: Integer;
  DirectiveText : string;

begin
  if (Code=nil) or Not CodeToolBoss.ExploreUnitDirectives(Code,Scanner) then
    exit;
  Notification := TInactiveRegionsNotification.Create;
  try
    Notification.InactiveRegionParams.uri:=uri;
    // Easy access
    Regions:=Notification.InactiveRegionParams.regions;
    CurrentRegion:=nil;
    for i:=0 to Scanner.DirectiveCount-1 do
      begin
        Dir:=Scanner.Directives[i];
        if (Dir^.Code<>Pointer(Code)) then
          Continue;
        GetDirectivePos(Scanner,Dir,Line,Col);
        DirectiveText:=ExtractCommentContent(Scanner.CleanedSrc,Dir^.CleanPos,Scanner.NestedComments);
        Case Dir^.State of
        lsdsInactive:
          if Not Assigned(CurrentRegion) then
            begin
              CurrentRegion:=Regions.Add;
              CurrentRegion.startline:=line;
              CurrentRegion.startCol:=col+length(DirectiveText)+2;
              CurrentRegion.endline:=999999; // will be corrected when end of region is found
            end;
        lsdsActive:
          if Assigned(CurrentRegion) then
            begin
              CurrentRegion.endline:=line;
              CurrentRegion.endCol:=col;
              CurrentRegion:=Nil;
            end;
        lsdsSkipped:
           ;
        end;
      end;
    // We must always send: if after an edit the previous ranges become invalid, we need to notify the client.
    Notification.Send(Transport);
  finally
    Notification.Free;
  end;
end;

procedure TCheckInactiveRegions.ExecuteForDocument(Code: TCodeBuffer; const uri: String);
var
  Scanner: TLinkScanner;

  { Position is a 1-based index into the source in bytes; the protocol counts
    lines and UTF-16 characters from 0 }
  procedure SetPosition(aPosition: TPosition; Position: Integer);
  var
    Line, Col: Integer;
  begin
    Code.AbsoluteToLineCol(Position, Line, Col);
    aPosition.line := Line - 1;
    aPosition.character := Length(UTF8ToUTF16(Copy(Code.Source, Position - Col + 1, Col - 1)));
  end;

var
  Notification: TDocumentInactiveRegionsNotification;
  Region: TInactiveRange;
  Dir: PLSDirective;
  CursorCode: Pointer;
  I, Position: Integer;
begin
  if (Code = nil) or not CodeToolBoss.ExploreUnitDirectives(Code, Scanner) then
    exit;
  Notification := TDocumentInactiveRegionsNotification.Create;
  try
    Notification.RegionsParams.textDocument.uri := uri;
    Region := nil;
    for I := 0 to Scanner.DirectiveCount - 1 do
      begin
      Dir := Scanner.Directives[I];
      if Dir^.Code <> Pointer(Code) then
        continue;
      Scanner.CleanedPosToCursor(Dir^.CleanPos, Position, CursorCode);
      case Dir^.State of
        lsdsInactive:
          if Region = nil then
            begin
            Region := Notification.RegionsParams.regions.Add;
            // the code after the directive
            SetPosition(Region.start, Position + FindCommentEnd(Scanner.CleanedSrc, Dir^.CleanPos, Scanner.NestedComments) - Dir^.CleanPos);
            end;
        lsdsActive:
          if Region <> nil then
            begin
            SetPosition(Region.&end, Position);
            Region := nil;
            end;
      end;
      end;
    // without an {$ENDIF}: to the end of the file
    if Region <> nil then
      SetPosition(Region.&end, Code.SourceLength + 1);
    // Also without a region: the client has to forget the previous ones.
    Notification.Send(Transport);
  finally
    Notification.Free;
  end;
end;

end.
