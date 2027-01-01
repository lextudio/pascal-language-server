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

unit PasLS.FoldingRange;

{$mode objfpc}{$H+}

interface

uses
  fpjson, fpjsonrpc, LSP.Base, LSP.Basic, LSP.BaseTypes, LSP.FoldingRange;

type
  { TFoldingRangeRequest

    Answers with the parts of a document that can be folded: sections, types, routines, blocks, comments and regions. }

  TFoldingRangeRequest = class(specialize TLSPRequest<TFoldingRangeParams, TLSPStreamable>)
    function DoExecute(const Params: TJSONData; AContext: TJSONRPCCallContext): TJSONData; override;
  end;

var
  // A client that hides whole lines. The line with the 'end' stays visible then.
  ClientFoldsOnlyLines: Boolean = False;

implementation

uses
  Classes, SysUtils, CodeToolManager, CodeCache, LSP.Streaming, PasSyntax.Parser, PasSyntax.Folding, PasLS.Syntax;

function TFoldingRangeRequest.DoExecute(const Params: TJSONData; AContext: TJSONRPCCallContext): TJSONData;
var
  Input: TFoldingRangeParams;
  Code: TCodeBuffer;
  Tree: TSyntaxResult;
  Fold: TFold;
  Item: TJSONObject;
  Positions: TSourcePositions;
  Line, Character: Integer;
begin
  Input := specialize TLSPStreaming<TFoldingRangeParams>.ToObject(Params);
  try
    Code := CodeToolBoss.FindFile(Input.textDocument.LocalPath);
  finally
    Input.Free;
  end;
  if Code = nil then
    exit(TJSONNull.Create);
  Result := TJSONArray.Create;
  Tree := ParseCode(Code);
  Positions := TSourcePositions.Create(Code.Source);
  try
    for Fold in BuildFolds(Code.Source, Tree) do
      begin
      Item := TJSONObject.Create(['startLine', Fold.FirstLine]);
      if not ClientFoldsOnlyLines then
        begin
        Positions.GetPosition(Fold.Stop, Line, Character);
        Item.Add('endLine', Line);
        Item.Add('endCharacter', Character);
        end
      else if not Fold.HasEndLine then
        Item.Add('endLine', Fold.LastLine)
      else if Fold.LastLine - 1 > Fold.FirstLine then
        Item.Add('endLine', Fold.LastLine - 1)
      else
        begin
        Item.Free;
        continue;
        end;
      case Fold.Kind of
        TFoldKind.Comment: Item.Add('kind', 'comment');
        TFoldKind.Imports: Item.Add('kind', 'imports');
        TFoldKind.Region: Item.Add('kind', 'region');
      end;
      TJSONArray(Result).Add(Item);
      end;
  finally
    Positions.Free;
    Tree.Root.Release;
  end;
end;

end.
