<#
.SYNOPSIS
Builds pasls for this machine and packs it with its license, or packs the source code of such a build.

.DESCRIPTION
pasls is under the GPL, version 3 or later. Who gets the program must get the license and the source code of exactly this program too.
So a release has, for one commit and one Lazarus:

  pasls-<target>.tar.gz or .zip   the program, COPYING, the license of its Pascal front end and SOURCE.txt, one for each target
  pasls-source.tar.gz             this repository with its submodule, and the parts of Lazarus that are compiled into pasls

Build all of them from the same commit and with the same tag of Lazarus, and publish them together.

.EXAMPLE
pwsh release.ps1 -LazarusDir ~/lazarus
pwsh release.ps1 -LazarusDir ~/lazarus -Source
#>
param(
	# A git checkout of Lazarus at a release tag.
	[Parameter(Mandatory)][string] $LazarusDir,
	[string] $Output = "$PSScriptRoot/dist/release",
	# Pack the source code instead of the program.
	[switch] $Source
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

# What build_fpc.sh takes from Lazarus.
$components = 'components/codetools', 'components/lazutils', 'components/jcf2'
$LazarusDir = (Resolve-Path $LazarusDir).Path
$frontend = 'src/pascal-frontend'
if (-not (Test-Path "$PSScriptRoot/$frontend/LICENSE")) { throw "$frontend is empty: run git submodule update --init." }

if (git -C $PSScriptRoot status --porcelain --untracked-files=no) { throw 'There are changes that are not committed: the source code would not be that of the program.' }
if (git -C $LazarusDir status --porcelain --untracked-files=no -- $components) { throw "Changed files in $LazarusDir." }
$commit = git -C $PSScriptRoot rev-parse HEAD
$frontendCommit = git -C "$PSScriptRoot/$frontend" rev-parse HEAD
$lazarus = git -C $LazarusDir describe --tags --exact-match HEAD

$null = New-Item -ItemType Directory -Force $Output
$Output = (Resolve-Path $Output).Path
$work = Join-Path ([IO.Path]::GetTempPath()) "pasls-release-$([Guid]::NewGuid().ToString('N'))"
try {
	if ($Source) {
		$folder = New-Item -ItemType Directory "$work/pasls-source"
		$null = New-Item -ItemType Directory "$folder/lazarus"
		git -C $PSScriptRoot archive --format=tar -o "$work/pasls.tar" $commit
		git -C "$PSScriptRoot/$frontend" archive --format=tar -o "$work/frontend.tar" $frontendCommit
		git -C $LazarusDir archive --format=tar -o "$work/lazarus.tar" HEAD $components 'COPYING*'
		tar -xf "$work/pasls.tar" -C $folder
		tar -xf "$work/frontend.tar" -C "$folder/$frontend"
		tar -xf "$work/lazarus.tar" -C "$folder/lazarus"
		[IO.File]::WriteAllText("$folder/SOURCE.txt", "pasls $commit, https://github.com/lextudio/pascal-language-server`n${frontend}: $frontendCommit, https://github.com/lextudio/pascal-frontend`nlazarus: components of $lazarus, https://gitlab.com/freepascal.org/lazarus/lazarus`n`nBuild: LAZARUSDIR=`$PWD/lazarus src/build_fpc.sh`n")
		tar -czf "$Output/pasls-source.tar.gz" -C $work 'pasls-source'
		Write-Output "$Output/pasls-source.tar.gz"
		return
	}

	$cpu = switch ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture) { 'X64' { 'x86_64' } 'Arm64' { 'aarch64' } default { throw "No target for $_." } }
	$target = if ($IsWindows) { "$cpu-win64" } elseif ($IsMacOS) { "$cpu-darwin" } else { "$cpu-linux" }
	$env:LAZARUSDIR = $LazarusDir
	bash "$PSScriptRoot/src/build_fpc.sh" $target | Out-Host
	$program = if ($IsWindows) { 'pasls.exe' } else { 'pasls' }
	$compiler = if ($env:FPC) { $env:FPC } else { 'fpc' }
	$fpc = & $compiler -iV

	$folder = New-Item -ItemType Directory "$work/pasls-$target"
	Copy-Item "$PSScriptRoot/dist/$target/$program", "$PSScriptRoot/COPYING" $folder
	Copy-Item "$PSScriptRoot/$frontend/LICENSE" "$folder/LICENSE-pascal-frontend"
	[IO.File]::WriteAllText("$folder/SOURCE.txt", @"
pasls, the Pascal Language Server, in LeXtudio's build. It is free software under the GNU General Public License, version 3 or later
(COPYING), and comes without any warranty.

Source code: pasls-source.tar.gz, beside the file this one came in, or
  pasls     commit $commit of https://github.com/lextudio/pascal-language-server
  Pascal front end, under the MIT License (LICENSE-pascal-frontend)
            commit $frontendCommit of https://github.com/lextudio/pascal-frontend
  Lazarus   $lazarus of https://gitlab.com/freepascal.org/lazarus/lazarus ($($components -join ', '))
Compiled for $target with Free Pascal $fpc (https://www.freepascal.org), whose run-time library is under the LGPL with an exception
for linking.

"@)
	$archive = if ($IsWindows) { "$Output/pasls-$target.zip" } else { "$Output/pasls-$target.tar.gz" }
	if ($IsWindows) { Compress-Archive -Force $folder $archive } else { tar -czf $archive -C $work "pasls-$target" }
	Write-Output $archive
} finally {
	Remove-Item -Recurse -Force $work -ErrorAction Ignore
}
