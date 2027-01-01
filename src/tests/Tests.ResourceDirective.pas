{ Tests for resource directives in the syntax check (TSourceParser).

  Usage:
    testlsp --suite=TTestResourceDirective
}
unit Tests.ResourceDirective;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Types, fpcunit, testregistry,
  CodeCache, CodeToolManager, PasLS.Parser;

type

  { TTestResourceDirective }

  TTestResourceDirective = class(TTestCase)
  private
    FDir: String;
    FErrors: TStringList;
    procedure ParserError(Sender: TObject; const aError, aFileName: string; aCode, aLine, aCol: Integer);
    procedure Check(const aStatement: String);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TestFormResource;
    procedure TestErrorAfterFormResource;
  end;

implementation

const
  UnitFile = 'resourceform.pas';
  FormFile = 'resourceform.lfm';

procedure TTestResourceDirective.ParserError(Sender: TObject; const aError, aFileName: string; aCode, aLine, aCol: Integer);
begin
  FErrors.Add(Format('%d: %s', [aLine, aError]));
end;

{ Parses a unit with a form resource and, after it, a procedure with aStatement }
procedure TTestResourceDirective.Check(const aStatement: String);
var
  Parser: TSourceParser;
  Args: TStringDynArray;
  Code: TCodeBuffer;
begin
  Code := CodeToolBoss.CreateFile(FDir + UnitFile);
  Code.Source :=
    'unit ResourceForm;' + LineEnding +
    'interface' + LineEnding +
    'implementation' + LineEnding +
    '{$R *.lfm}' + LineEnding +
    'procedure Run;' + LineEnding +
    'var I: Integer;' + LineEnding +
    'begin' + LineEnding +
    aStatement + LineEnding +
    'end;' + LineEnding +
    'end.' + LineEnding;
  SetLength(Args, 1);
  Args[0] := Code.Filename;
  Parser := TSourceParser.Create;
  try
    Parser.Code := Code;
    Parser.OSTarget := 'linux';
    Parser.CPUTarget := 'x86_64';
    Parser.CommandLine := Args;
    Parser.OnError := @ParserError;
    Parser.ParseSource.Free;
  finally
    Parser.Free;
  end;
end;

procedure TTestResourceDirective.SetUp;
begin
  inherited SetUp;
  FErrors := TStringList.Create;
  FDir := IncludeTrailingPathDelimiter(GetTempFileName('', 'pasls-' + TestName));
  ForceDirectories(FDir);
  with TStringList.Create do
    try
      Text := 'object Form1: TForm1' + LineEnding + 'end';
      SaveToFile(FDir + FormFile);
    finally
      Free;
    end;
end;

procedure TTestResourceDirective.TearDown;
begin
  DeleteFile(FDir + FormFile);
  RemoveDir(FDir);
  FErrors.Free;
  inherited TearDown;
end;

procedure TTestResourceDirective.TestFormResource;
begin
  Check('I := 1;');
  AssertEquals('Errors', '', Trim(FErrors.Text));
end;

procedure TTestResourceDirective.TestErrorAfterFormResource;
begin
  Check('I := ;');
  AssertEquals('Number of errors: ' + FErrors.Text, 1, FErrors.Count);
  AssertTrue('Line of the error: ' + FErrors[0], Pos('8: ', FErrors[0]) = 1);
end;

initialization
  RegisterTest(TTestResourceDirective);

end.
