# SPDX-License-Identifier: LGPL-2.1-or-later
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [Parameter(Mandatory)][string]$WorkDirectory,
    [string]$SourceArchive
)
$ErrorActionPreference = 'Stop'
$filename = 'libudfread_1.2.0.orig.tar.xz'
$sha256 = 'BB477CBD4CFBFC7787D9D05B71EE5E70430F5CFEBF1297497F7E83547958050F'
$work = [IO.Path]::GetFullPath($WorkDirectory)
$out = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $work | Out-Null
function Assert-SourceArchive([string]$file) {
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha256) {
        throw 'Unexpected libudfread source archive SHA-256'
    }
}
if (!$SourceArchive) {
    $SourceArchive = Join-Path $PSScriptRoot $filename
    if (!(Test-Path -LiteralPath $SourceArchive -PathType Leaf)) {
        $SourceArchive = Join-Path $work $filename
        if (!(Test-Path -LiteralPath $SourceArchive -PathType Leaf)) {
            $pending = Join-Path $work ([Guid]::NewGuid().ToString('N') + '.tar.xz')
            try {
                Invoke-WebRequest -UseBasicParsing -Uri "https://deb.debian.org/debian/pool/main/libu/libudfread/$filename" -OutFile $pending
                Assert-SourceArchive $pending
                Move-Item -LiteralPath $pending -Destination $SourceArchive -Force
            } finally {
                if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending -Force }
            }
        }
    }
}
$archive = (Resolve-Path -LiteralPath $SourceArchive).Path
Assert-SourceArchive $archive
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
if (!(Test-Path -LiteralPath $vswhere -PathType Leaf)) { throw 'Visual Studio Build Tools (x64 C++) are required to build the UDF helper' }
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or !$vs) { throw 'Cannot locate the MSVC x64 toolchain' }
$vars = Join-Path $vs 'VC/Auxiliary/Build/vcvars64.bat'
$stage = Join-Path $work ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
Push-Location -LiteralPath $stage
try {
    & tar.exe -xf $archive
    if ($LASTEXITCODE -ne 0) { throw 'Cannot extract libudfread source' }
    $src = 'libudfread-1.2.0\src'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'udf_main.c'), (Join-Path $PSScriptRoot 'udf_msvc.h') -Destination $stage
    $command = 'call "{0}" >nul && cl.exe /nologo /O2 /MT /std:c11 /W2 /D_CRT_SECURE_NO_WARNINGS /D_CRT_NONSTDC_NO_DEPRECATE /DHAVE_FCNTL_H /FIudf_msvc.h /I. /I{1} udf_main.c {1}\udfread.c {1}\ecma167.c {1}\default_blockinput.c /link /OUT:xiugou-udf.exe /MACHINE:X64 /INCREMENTAL:NO /Brepro' -f $vars, $src
    & $env:ComSpec /d /c $command
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath 'xiugou-udf.exe' -PathType Leaf)) { throw 'Could not build xiugou-udf.exe' }
    New-Item -ItemType Directory -Force -Path $out | Out-Null
    Copy-Item -LiteralPath 'xiugou-udf.exe', 'libudfread-1.2.0\COPYING', 'udf_main.c', 'udf_msvc.h' -Destination $out -Force
    $targetSource = Join-Path $out $filename
    if ($archive -ne $targetSource) { Copy-Item -LiteralPath $archive -Destination $targetSource -Force }
    $targetBuild = Join-Path $out 'build.ps1'
    if ($PSCommandPath -ne $targetBuild) { Copy-Item -LiteralPath $PSCommandPath -Destination $targetBuild -Force }
} finally {
    Pop-Location
    Remove-Item -LiteralPath $stage -Recurse -Force
}
