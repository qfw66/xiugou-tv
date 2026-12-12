$ErrorActionPreference = 'Stop'

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$stageRoot = [IO.Path]::GetFullPath((Join-Path $projectRoot '.build/windows-debug-companion'))
if (Test-Path -LiteralPath $stageRoot) {
    $existingStage = Get-Item -LiteralPath $stageRoot -Force
    if (-not $existingStage.PSIsContainer -or
        ($existingStage.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Debug Companion staging path must be an ordinary directory: $stageRoot"
    }
}

$inputRoots = @(
    'android-bridge/src', 'android-bridge/resources',
    'companion/src', 'companion/lib', 'companion/lib-unidbg', 'companion/libs',
    'companion/pyshell', 'companion/pyruntime', 'companion/noderuntime', 'companion/phpruntime'
)
$inputs = [Collections.Generic.List[IO.FileInfo]]::new()
foreach ($relativeRoot in $inputRoots) {
    $path = Join-Path $projectRoot $relativeRoot
    if (Test-Path -LiteralPath $path -PathType Container) {
        foreach ($file in (Get-ChildItem -LiteralPath $path -File -Recurse -Force)) {
            $inputs.Add($file)
        }
    }
}
$buildScript = Get-Item -LiteralPath (Join-Path $projectRoot 'companion/build.ps1')
$inputs.Add($buildScript)
$inputs.Add((Get-Item -LiteralPath $PSCommandPath))
$signatureLines = @(
    $inputs |
        Sort-Object FullName |
        ForEach-Object {
            $relative = $_.FullName.Substring($projectRoot.Length).TrimStart('\', '/')
            "{0}`t{1}`t{2}" -f $relative, $_.Length, $_.LastWriteTimeUtc.Ticks
        }
)
$sha256 = [Security.Cryptography.SHA256]::Create()
try {
    $sourceSignature = ([BitConverter]::ToString(
        $sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes(($signatureLines -join "`n")))
    )).Replace('-', '')
} finally {
    $sha256.Dispose()
}

$jar = Join-Path $stageRoot 'dist/companion-service.jar'
$signatureFile = Join-Path $stageRoot '.source-signature'
if ((Test-Path -LiteralPath $jar -PathType Leaf) -and
    (Test-Path -LiteralPath $signatureFile -PathType Leaf) -and
    ((Get-Content -LiteralPath $signatureFile -Raw).Trim() -eq $sourceSignature)) {
    Write-Host 'Debug Companion is current.'
    exit 0
}

$javac = Get-Command javac.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$jarTool = Get-Command jar.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $javac -or -not $jarTool) {
    throw 'Building the Debug Companion requires JDK 21+ (javac and jar on PATH).'
}
$compilerVersion = (& $javac.Source -version 2>&1 | Out-String).Trim()
if ($LASTEXITCODE -ne 0 -or $compilerVersion -notmatch '^javac\s+(\d+)' -or [int]$Matches[1] -lt 21) {
    throw "Building the Debug Companion requires JDK 21+; found '$compilerVersion'."
}

if (Test-Path -LiteralPath $stageRoot) {
    Remove-Item -LiteralPath $stageRoot -Recurse -Force
}

$companionBuild = Join-Path $projectRoot 'companion/build.ps1'
& $companionBuild -StagingDirectory $stageRoot -SkipNativeUdf
if ($LASTEXITCODE -ne 0) {
    throw "Debug Companion build failed with exit code $LASTEXITCODE."
}
if (-not (Test-Path -LiteralPath $jar -PathType Leaf) -or (Get-Item -LiteralPath $jar).Length -eq 0) {
    throw 'Debug Companion build did not produce companion-service.jar.'
}
[IO.File]::WriteAllText($signatureFile, $sourceSignature, [Text.Encoding]::ASCII)
Write-Host "Built Debug Companion from current sources: $jar"
