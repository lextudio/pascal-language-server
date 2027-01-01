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

unit PasLS.InactiveRegions;

{$mode objfpc}{$H+}

interface

uses
  { Rtl }
  SysUtils, Classes,
  { Pasls }
  LSP.Base, LSP.BaseTypes, LSP.Basic, LSP.Messages;

type
  { TInputRegion }
  TInputRegion = class(TCollectionItem)
  private
    fStartline:Integer;
    fStartCol:Integer;
    fEndline:Integer;
    fEndCol:Integer;
  Public
    Procedure Assign(aSource : TPersistent); override;
  published
    property startLine: Integer read fStartline write fStartline;
    property startCol: Integer read fStartCol write fStartCol;
    property endLine: Integer read fEndline write fEndline;
    property endCol: Integer read fEndCol write fEndCol;
  end;
   
  TRegionsItems = specialize TGenericCollection<TInputRegion>;

  { TInactiveRegionParams }
  
  TInactiveRegionParams=class(TLSPStreamable)
  private
    fUri:string;
    fFileVersion:Integer;
    fRegions:TRegionsItems;
    procedure SetRegions(AValue: TRegionsItems);
  Public
    Constructor Create; override;
    Destructor Destroy; override;
  published
    property uri : string read fUri write fUri;
    property fileVersion : Integer read fFileVersion write fFileVersion;
    property regions : TRegionsItems read fRegions write SetRegions;
  end;


  { TInactiveRegionsNotification }
  { The  message notification is sent from a server to a client to ask 
    the client to display a inactive region in the user interface. }

  TInactiveRegionsNotification = class(TNotificationMessage)
  private
    function GetParams: TInactiveRegionParams;
  public
    constructor Create; override;
    Property InactiveRegionParams: TInactiveRegionParams Read GetParams;
    destructor Destroy; override;
  end;

  { TInactiveRange: a range as an item of a list }

  TInactiveRange = class(TCollectionItem)
  private
    fRange: TRange;
    function GetEnd: TPosition;
    function GetStart: TPosition;
    procedure SetEnd(AValue: TPosition);
    procedure SetStart(AValue: TPosition);
  public
    constructor Create(aCollection: TCollection); override;
    destructor Destroy; override;
    procedure Assign(aSource: TPersistent); override;
  published
    property start: TPosition read GetStart write SetStart;
    property &end: TPosition read GetEnd write SetEnd;
  end;

  TInactiveRanges = specialize TGenericCollection<TInactiveRange>;

  { TDocumentInactiveRegionsParams }

  TDocumentInactiveRegionsParams = class(TLSPStreamable)
  private
    fTextDocument: TTextDocumentIdentifier;
    fRegions: TInactiveRanges;
    procedure SetRegions(AValue: TInactiveRanges);
    procedure SetTextDocument(AValue: TTextDocumentIdentifier);
  public
    constructor Create; override;
    destructor Destroy; override;
  published
    property textDocument: TTextDocumentIdentifier read fTextDocument write SetTextDocument;
    // Their lines and characters are zero-based, as in the protocol.
    property regions: TInactiveRanges read fRegions write SetRegions;
  end;

  { TDocumentInactiveRegionsNotification }
  { clangd's extension of the protocol for the same: for clients that announce
    textDocument.inactiveRegionsCapabilities.inactiveRegions.
    https://clangd.llvm.org/extensions#inactive-regions }

  TDocumentInactiveRegionsNotification = class(TNotificationMessage)
  private
    function GetParams: TDocumentInactiveRegionsParams;
  public
    constructor Create; override;
    destructor Destroy; override;
    property RegionsParams: TDocumentInactiveRegionsParams read GetParams;
  end;

implementation

{ TInputRegion }

procedure TInputRegion.Assign(aSource: TPersistent);

var
  Reg : TInputRegion absolute aSource;

begin
  if (aSource is TInputRegion) then
    begin
    Startline:=Reg.Startline;
    StartCol:=Reg.StartCol;
    Endline:=Reg.EndLine;
    EndCol:=Reg.EndCol;
    end
  else
    inherited Assign(aSource);
end;

{ TInactiveRegionParams }

procedure TInactiveRegionParams.SetRegions(AValue: TRegionsItems);
begin
  if fRegions=AValue then Exit;
  fRegions.Assign(AValue);
end;

constructor TInactiveRegionParams.Create;
begin
  inherited Create;
  fRegions:=TRegionsItems.Create;
end;

destructor TInactiveRegionParams.Destroy;
begin
  FreeAndNil(fRegions);
  inherited Destroy;
end;

function TInactiveRegionsNotification.GetParams: TInactiveRegionParams;
begin
  Result:=(Inherited Params) as TInactiveRegionParams
end;

constructor TInactiveRegionsNotification.Create;
begin
  params := TInactiveRegionParams.Create;
  method := 'pasls.inactiveRegions';
end;

destructor TInactiveRegionsNotification.Destroy;
begin
  FreeAndNil(fparams);
  inherited;
end;

{ TInactiveRange }

constructor TInactiveRange.Create(aCollection: TCollection);
begin
  inherited Create(aCollection);
  fRange := TRange.Create;
end;

destructor TInactiveRange.Destroy;
begin
  FreeAndNil(fRange);
  inherited Destroy;
end;

procedure TInactiveRange.Assign(aSource: TPersistent);
begin
  if aSource is TInactiveRange then
    fRange.Assign(TInactiveRange(aSource).fRange)
  else
    inherited Assign(aSource);
end;

function TInactiveRange.GetStart: TPosition;
begin
  Result := fRange.start;
end;

function TInactiveRange.GetEnd: TPosition;
begin
  Result := fRange.&end;
end;

procedure TInactiveRange.SetStart(AValue: TPosition);
begin
  fRange.start := AValue;
end;

procedure TInactiveRange.SetEnd(AValue: TPosition);
begin
  fRange.&end := AValue;
end;

{ TDocumentInactiveRegionsParams }

constructor TDocumentInactiveRegionsParams.Create;
begin
  inherited Create;
  fTextDocument := TTextDocumentIdentifier.Create;
  fRegions := TInactiveRanges.Create;
end;

destructor TDocumentInactiveRegionsParams.Destroy;
begin
  FreeAndNil(fRegions);
  FreeAndNil(fTextDocument);
  inherited Destroy;
end;

procedure TDocumentInactiveRegionsParams.SetRegions(AValue: TInactiveRanges);
begin
  if fRegions = AValue then Exit;
  fRegions.Assign(AValue);
end;

procedure TDocumentInactiveRegionsParams.SetTextDocument(AValue: TTextDocumentIdentifier);
begin
  if fTextDocument = AValue then Exit;
  fTextDocument.Assign(AValue);
end;

{ TDocumentInactiveRegionsNotification }

function TDocumentInactiveRegionsNotification.GetParams: TDocumentInactiveRegionsParams;
begin
  Result := (inherited Params) as TDocumentInactiveRegionsParams;
end;

constructor TDocumentInactiveRegionsNotification.Create;
begin
  params := TDocumentInactiveRegionsParams.Create;
  method := 'textDocument/inactiveRegions';
end;

destructor TDocumentInactiveRegionsNotification.Destroy;
begin
  FreeAndNil(fparams);
  inherited;
end;

end.
