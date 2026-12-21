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
    'companion/dist/udf',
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

function Initialize-DebugCompanion {
    # Only reuse the exact JAR that passed the build's class inventory check.
    # A legacy stamp containing only the source signature forces one rebuild.
    $repoUdf = Join-Path $projectRoot 'companion/dist/udf/xiugou-udf.exe'
    $stageUdf = Join-Path $stageRoot 'dist/udf/xiugou-udf.exe'
    $udfReady = (-not (Test-Path -LiteralPath $repoUdf -PathType Leaf)) -or
        (Test-Path -LiteralPath $stageUdf -PathType Leaf)
    if ($udfReady -and
        (Test-Path -LiteralPath $jar -PathType Leaf) -and
        (Test-Path -LiteralPath $signatureFile -PathType Leaf)) {
        $stamp = @(Get-Content -LiteralPath $signatureFile)
        if ($stamp.Count -eq 2 -and $stamp[0] -eq $sourceSignature -and
            $stamp[1] -eq (Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash) {
            Write-Host 'Debug Companion is current.'
            return
        }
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
    & $buildScript.FullName -StagingDirectory $stageRoot -SkipNativeUdf
    if ($LASTEXITCODE -ne 0) {
        throw "Debug Companion build failed with exit code $LASTEXITCODE."
    }
    $digest = (Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash
    [IO.File]::WriteAllLines($signatureFile, [string[]]@($sourceSignature, $digest), [Text.Encoding]::ASCII)
    Write-Host "Built Debug Companion from current sources: $jar"
}

# Serialize clean/build/stamp for this checkout, including concurrent flutter runs.
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $stageRoot))
$deadline = [DateTime]::UtcNow.AddMinutes(5)
while ($true) {
    try {
        $lock = [IO.File]::Open("$stageRoot.lock", 'OpenOrCreate', 'ReadWrite', 'None')
        break
    } catch [IO.IOException] {
        if (($_.Exception.HResult -band 0xffff) -ne 32 -or [DateTime]::UtcNow -ge $deadline) { throw }
        Start-Sleep -Milliseconds 250
    }
}
try {
    Initialize-DebugCompanion
} finally { $lock.Dispose() }
