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
unit PasLS.Projects;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, PasSyntax.Projects;

type
  { TProjectSetup

    What the client and the environment say about the project. It is kept to read the projects again when one of their files changes. }

  TProjectSetup = record
    Compiler, CompilerSources, Lazarus, Os, Cpu: string;
    // The root of the workspace, and the project or its main file; each can be empty.
    Folder, MainFile: string;
    Options: TStringArray;
  end;

procedure SetUpProjects(const Setup: TProjectSetup);
// They are read at the first use, and live until the next change. Look at the version before something of them is kept.
function Projects: TProjects;
function ProjectsVersion: Integer;
// The root of the workspace, with a delimiter at the end, or nothing.
function ProjectFolder: string;

implementation

uses
  PasLS.Settings;

var
  _Setup: TProjectSetup;
  _Projects: TProjects;
  _HasSetup: Boolean;
  _Version: Integer = 1;
  _CheckedAt: QWord;

procedure SetUpProjects(const Setup: TProjectSetup);
begin
  _Setup := Setup;
  _HasSetup := True;
  if _Setup.Folder <> '' then
    _Setup.Folder := IncludeTrailingPathDelimiter(_Setup.Folder);
  FreeAndNil(_Projects);
  Inc(_Version);
end;

procedure ReadProjects;
var
  Option, Folder: string;
begin
  // Before the client has said anything, as in a test.
  if not _HasSetup then
    begin
    _Setup.Compiler := EnvironmentSettings.pp;
    _Setup.CompilerSources := EnvironmentSettings.fpcDir;
    _Setup.Lazarus := EnvironmentSettings.lazarusDir;
    _Setup.Os := EnvironmentSettings.fpcTarget;
    _Setup.Cpu := EnvironmentSettings.fpcTargetCPU;
    end;
  _Projects := TProjects.Create;
  _Projects.Compiler := _Setup.Compiler;
  _Projects.CompilerSources := _Setup.CompilerSources;
  _Projects.Lazarus := _Setup.Lazarus;
  if _Setup.Os <> '' then
    _Projects.Os := _Setup.Os;
  if _Setup.Cpu <> '' then
    _Projects.Cpu := _Setup.Cpu;
  _Projects.Complete;
  Folder := _Setup.Folder;
  if Folder = '' then
    Folder := GetCurrentDir;
  for Option in _Setup.Options do
    _Projects.AddOption(Option, Folder);
  if _Setup.MainFile <> '' then
    _Projects.Load(_Setup.MainFile)
  else if _Setup.Folder <> '' then
    _Projects.LoadFolder(_Setup.Folder);
  _CheckedAt := GetTickCount64;
end;

function Projects: TProjects;
begin
  // The IDE writes the project when a unit or a package is added.
  if (_Projects <> nil) and (GetTickCount64 - _CheckedAt > 2000) then
    begin
    _CheckedAt := GetTickCount64;
    if _Projects.HasChanged then
      begin
      FreeAndNil(_Projects);
      Inc(_Version);
      end;
    end;
  if _Projects = nil then
    ReadProjects;
  Result := _Projects;
end;

function ProjectsVersion: Integer;
begin
  Projects;
  Result := _Version;
end;

function ProjectFolder: string;
begin
  Result := _Setup.Folder;
end;

finalization
  _Projects.Free;
end.
