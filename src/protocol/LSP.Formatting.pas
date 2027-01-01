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

unit LSP.Formatting;

{$mode objfpc}{$H+}

interface

uses
  Classes, LSP.BaseTypes, LSP.Basic;

type
  { TFormattingOptions }

  TFormattingOptions = class(TLSPStreamable)
  private
    fTabSize: Integer;
    fInsertSpaces: Boolean;
  public
    procedure Assign(Source: TPersistent); override;
  published
    // Size of a tab in spaces.
    property tabSize: Integer read fTabSize write fTabSize;
    // Prefer spaces over tabs.
    property insertSpaces: Boolean read fInsertSpaces write fInsertSpaces;
  end;

  { TDocumentFormattingParams
    https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/#textDocument_formatting }

  TDocumentFormattingParams = class(TLSPStreamable)
  private
    fTextDocument: TTextDocumentIdentifier;
    fOptions: TFormattingOptions;
    procedure SetTextDocument(AValue: TTextDocumentIdentifier);
    procedure SetOptions(AValue: TFormattingOptions);
  public
    constructor Create; override;
    destructor Destroy; override;
    procedure Assign(Source: TPersistent); override;
  published
    // The document to format.
    property textDocument: TTextDocumentIdentifier read fTextDocument write SetTextDocument;
    // The format options.
    property options: TFormattingOptions read fOptions write SetOptions;
  end;

  { TDocumentRangeFormattingParams }

  TDocumentRangeFormattingParams = class(TDocumentFormattingParams)
  private
    fRange: TRange;
    procedure SetRange(AValue: TRange);
  public
    constructor Create; override;
    destructor Destroy; override;
    procedure Assign(Source: TPersistent); override;
  published
    // The range to format
    property range: TRange read fRange write SetRange;
  end;

implementation

{ TFormattingOptions }

procedure TFormattingOptions.Assign(Source: TPersistent);
var
  Src: TFormattingOptions absolute Source;
begin
  if Source is TFormattingOptions then
    begin
    TabSize := Src.TabSize;
    InsertSpaces := Src.InsertSpaces;
    end
  else
    inherited Assign(Source);
end;

{ TDocumentFormattingParams }

constructor TDocumentFormattingParams.Create;
begin
  inherited Create;
  fTextDocument := TTextDocumentIdentifier.Create;
  fOptions := TFormattingOptions.Create;
end;

destructor TDocumentFormattingParams.Destroy;
begin
  fTextDocument.Free;
  fOptions.Free;
  inherited Destroy;
end;

procedure TDocumentFormattingParams.SetTextDocument(AValue: TTextDocumentIdentifier);
begin
  if fTextDocument <> AValue then
    fTextDocument.Assign(AValue);
end;

procedure TDocumentFormattingParams.SetOptions(AValue: TFormattingOptions);
begin
  if fOptions <> AValue then
    fOptions.Assign(AValue);
end;

procedure TDocumentFormattingParams.Assign(Source: TPersistent);
var
  Src: TDocumentFormattingParams absolute Source;
begin
  if Source is TDocumentFormattingParams then
    begin
    TextDocument := Src.TextDocument;
    Options := Src.Options;
    end
  else
    inherited Assign(Source);
end;

{ TDocumentRangeFormattingParams }

constructor TDocumentRangeFormattingParams.Create;
begin
  inherited Create;
  fRange := TRange.Create;
end;

destructor TDocumentRangeFormattingParams.Destroy;
begin
  fRange.Free;
  inherited Destroy;
end;

procedure TDocumentRangeFormattingParams.SetRange(AValue: TRange);
begin
  if fRange <> AValue then
    fRange.Assign(AValue);
end;

procedure TDocumentRangeFormattingParams.Assign(Source: TPersistent);
begin
  if Source is TDocumentRangeFormattingParams then
    Range := TDocumentRangeFormattingParams(Source).Range;
  inherited Assign(Source);
end;

end.
