# Build script for Companion Service Jar
param(
    [string]$StagingDirectory,
    [string]$UdfSourceArchive,
    [switch]$SkipNativeUdf
)
$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcDir = Join-Path $scriptDir "src"
$libDir = Join-Path $scriptDir "lib"
# 加固壳自动解密用的 unidbg 依赖：只进编译期 classpath，不进主 jar（27 MB + 原生库），
# 运行时由 GuardPayloadProvisioner 以子进程方式使用 dist/lib-unidbg。
$unidbgDir = Join-Path $scriptDir "lib-unidbg"
if ($StagingDirectory) {
    $stagingRoot = [System.IO.Path]::GetFullPath($StagingDirectory)
    if (Test-Path -LiteralPath $stagingRoot) {
        if (-not (Test-Path -LiteralPath $stagingRoot -PathType Container) -or
            @(Get-ChildItem -LiteralPath $stagingRoot -Force).Count -ne 0) {
            throw "StagingDirectory must be new or empty: $stagingRoot"
        }
    }
    $outDir = Join-Path $stagingRoot "build"
    $distDir = Join-Path $stagingRoot "dist"
} else {
    $outDir = Join-Path $scriptDir "build"
    $distDir = Join-Path $scriptDir "dist"
}
$jarPath = Join-Path $distDir "companion-service.jar"

if (Test-Path $outDir) {
    Remove-Item -Recurse -Force $outDir
}
if (!(Test-Path $distDir)) {
    New-Item -ItemType Directory -Force -Path $distDir | Out-Null
}
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

# invariant: dist 里只允许存在一份正式产物 companion-service.jar。
# jar 先写成 companion-service-<guid>.jar 再改名，构建被中断就会留下 ~36 MB 的孤儿文件；
# 这些残渣随后会被打包步骤整目录带进发布包（曾把便携包撑到 684 MB），所以每次构建先清场。
Get-ChildItem -LiteralPath $distDir -Filter 'companion-service-*.jar' -File -ErrorAction SilentlyContinue |
    ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Force
        Write-Host "Removed stale pending jar: $($_.Name)"
    }

$compileJars = @()
$compileJars += Get-ChildItem -Path $libDir -Filter "*.jar" -ErrorAction SilentlyContinue
if (Test-Path $unidbgDir) {
    $compileJars += Get-ChildItem -Path $unidbgDir -Filter "*.jar" -ErrorAction SilentlyContinue
}
$classpath = ($compileJars | ForEach-Object { $_.FullName }) -join [System.IO.Path]::PathSeparator
$sep = [System.IO.Path]::PathSeparator

# 两个模块，两个源码目录，同一个输出目录（产物仍是自包含单 jar）：
#   android-bridge/  = 可复用的桥接内核（android.* shim / CatVod 契约 / 载荷加载 / RPC）
#   companion/       = 修狗TV 桌面端的启动壳（Main + 打包 + 运行时依赖）
$bridgeDir = Join-Path (Split-Path -Parent $scriptDir) "android-bridge"
$bridgeSrcDir = Join-Path $bridgeDir "src"
if (!(Test-Path $bridgeSrcDir)) {
    throw "android-bridge module not found: $bridgeSrcDir"
}

Write-Host "Compiling android-bridge (runtime / crawler / host)..."
$bridgeFiles = Get-ChildItem -Path $bridgeSrcDir -Filter "*.java" -Recurse | ForEach-Object { $_.FullName }
$sourceList = [IO.Path]::GetTempFileName()
try {
    # 用正斜线和逐行引号保留空格，避免源码数量或工程目录长度超过 Windows 命令行上限。
    $paths = @($bridgeFiles | ForEach-Object { '"' + $_.Replace('\', '/') + '"' })
    [IO.File]::WriteAllLines($sourceList, [string[]]$paths, [Text.UTF8Encoding]::new($false))
    $compileArgs = @('-J-Dfile.encoding=UTF-8', '-encoding', 'UTF-8', '-d', $outDir)
    if ($classpath) { $compileArgs += @('-cp', $classpath) }
    & javac @compileArgs "@$sourceList"
    if ($LASTEXITCODE -ne 0) { throw "javac (android-bridge) failed with exit code $LASTEXITCODE" }
} finally { Remove-Item -LiteralPath $sourceList -Force }

Write-Host "Compiling Companion Service Java sources..."
$javaFiles = Get-ChildItem -Path $srcDir -Filter "*.java" -Recurse | ForEach-Object { $_.FullName }
$serviceClasspath = "$outDir$sep$classpath"
& javac -encoding UTF-8 -cp $serviceClasspath -d $outDir $javaFiles
if ($LASTEXITCODE -ne 0) {
    throw "javac (companion) failed with exit code $LASTEXITCODE"
}

# Capture the compiler output before merging dependencies into the same tree.
# A successful jar command only proves it packed the files that were left.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$requiredClasses = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($name in @('com/fongmi/companion/Main.class', 'com/fongmi/bridge/AndroidBridge.class',
        'com/fongmi/companion/SpiderServer.class', 'com/fongmi/companion/ExitGuard.class',
        'com/github/catvod/crawler/Spider.class', 'android/content/Context.class')) {
    if (-not [IO.File]::Exists((Join-Path $outDir $name))) {
        throw "Companion compilation is missing $name"
    }
}
foreach ($file in [IO.Directory]::EnumerateFiles($outDir, '*.class', [IO.SearchOption]::AllDirectories)) {
    [void]$requiredClasses.Add($file.Substring($outDir.Length + 1).Replace('\', '/'))
}

# Produce a self-contained jar because the desktop launcher invokes java -jar.
$oldLocation = Get-Location
$dependencyRoot = Join-Path $outDir "_deps"
$serviceContents = @{}
try {
    if (Test-Path $dependencyRoot) { Remove-Item -Recurse -Force $dependencyRoot }
    New-Item -ItemType Directory -Force -Path $dependencyRoot | Out-Null
    foreach ($lib in (Get-ChildItem -Path $libDir -Filter "*.jar" -ErrorAction SilentlyContinue)) {
        # Account for the same Android JSON exclusion used below.
        $dependency = [IO.Compression.ZipFile]::OpenRead($lib.FullName)
        try {
            foreach ($entry in $dependency.Entries) {
                if ($entry.FullName.EndsWith('.class', [StringComparison]::Ordinal) -and
                    -not ($lib.Name -like 'json-2*' -and $entry.FullName.StartsWith('org/'))) {
                    [void]$requiredClasses.Add($entry.FullName)
                }
            }
        } finally { $dependency.Dispose() }
        $depDir = Join-Path $dependencyRoot ([System.IO.Path]::GetFileNameWithoutExtension($lib.Name))
        New-Item -ItemType Directory -Force -Path $depDir | Out-Null
        Set-Location $depDir
        & jar xf $lib.FullName
        if ($LASTEXITCODE -ne 0) { throw "Failed to unpack dependency $($lib.Name)" }
        Set-Location $oldLocation
        # Android 语义的 org.json（companion/lib/android-json-*.jar）必须胜出。
        # 载荷爬虫按 Android 的 JSONObject.getString() 语义取字段：Integer 会自动转成
        # 字符串（"0" / "447407"）。标准 JSON-java（json-20231013.jar）遇到非 String
        # 直接抛 JSONException("... is not a string")，会让整站返回 0 分类 / 空数据。
        if ($lib.Name -like 'json-2*') {
            $jsonPkg = Join-Path $depDir 'org'
            if (Test-Path $jsonPkg) { Remove-Item -Recurse -Force $jsonPkg }
        }
        Copy-Item -Path (Join-Path $depDir "*") -Destination $outDir -Recurse -Force
        $serviceDir = Join-Path $depDir "META-INF/services"
        if (Test-Path $serviceDir) {
            foreach ($serviceFile in (Get-ChildItem -Path $serviceDir -File)) {
                if (-not $serviceContents.ContainsKey($serviceFile.Name)) { $serviceContents[$serviceFile.Name] = [System.Collections.Generic.List[string]]::new() }
                foreach ($line in (Get-Content $serviceFile.FullName)) {
                    if ($line.Trim() -and -not $serviceContents[$serviceFile.Name].Contains($line.Trim())) { [void]$serviceContents[$serviceFile.Name].Add($line.Trim()) }
                }
            }
        }
    }
    $mergedServiceDir = Join-Path $outDir "META-INF/services"
    New-Item -ItemType Directory -Force -Path $mergedServiceDir | Out-Null
    foreach ($name in $serviceContents.Keys) {
        [System.IO.File]::WriteAllLines((Join-Path $mergedServiceDir $name), $serviceContents[$name])
    }
} finally {
    Set-Location $oldLocation
    if (Test-Path $dependencyRoot) { Remove-Item -Recurse -Force $dependencyRoot }
}

# 调试日志：给 okhttp3 的 Builder.build() 入口注入 HttpLogHook.install(this)。
# 发布包自带 jlink 裁剪 JRE（没有 java.instrument），-javaagent 起不来，所以改成构建期改写；
# 运行期只有 -Dxiugou.debug=true 时才真正加拦截器，关闭时是一次空调用。
$okhttpBuilder = Join-Path $outDir 'okhttp3\OkHttpClient$Builder.class'
if (Test-Path -LiteralPath $okhttpBuilder) {
    & java -cp "$outDir$sep$classpath" com.fongmi.companion.agent.PatchOkHttp $okhttpBuilder
    if ($LASTEXITCODE -ne 0) {
        Write-Host "WARN: PatchOkHttp failed (exit $LASTEXITCODE); HTTP debug logs will be unavailable"
    }
} else {
    Write-Host "WARN: okhttp3 OkHttpClient`$Builder.class not found; HTTP debug logs disabled"
}

# android-bridge/resources 下是随 jar 发布的数据（如 source-rules.properties），
# javac 不会带上非 .java 文件，必须显式复制进 jar 根目录。
$bridgeResourcesDir = Join-Path $bridgeDir "resources"
if (Test-Path $bridgeResourcesDir) {
    Copy-Item -Path (Join-Path $bridgeResourcesDir "*") -Destination $outDir -Recurse -Force
} else {
    throw "android-bridge resources not found: $bridgeResourcesDir"
}

if ($env:OS -eq 'Windows_NT' -and -not $SkipNativeUdf) {
    $udfBuild = Join-Path $scriptDir 'native/udf/build.ps1'
    & $udfBuild -OutputDirectory (Join-Path $distDir 'udf') `
        -WorkDirectory (Join-Path (Split-Path -Parent $outDir) 'udf-build') -SourceArchive $UdfSourceArchive
} elseif ($env:OS -eq 'Windows_NT' -and $SkipNativeUdf) {
    $prebuiltUdf = [System.IO.Path]::GetFullPath((Join-Path $scriptDir 'dist/udf'))
    $targetUdf = [System.IO.Path]::GetFullPath((Join-Path $distDir 'udf'))
    if (Test-Path -LiteralPath (Join-Path $prebuiltUdf 'xiugou-udf.exe') -PathType Leaf) {
        if (-not [StringComparer]::OrdinalIgnoreCase.Equals($prebuiltUdf, $targetUdf)) {
            if (Test-Path -LiteralPath $targetUdf) { Remove-Item -LiteralPath $targetUdf -Recurse -Force }
            Copy-Item -LiteralPath $prebuiltUdf -Destination $targetUdf -Recurse -Force
            Write-Host "Copied prebuilt native UDF helper -> $targetUdf"
        }
    } else {
        Write-Host 'Skipping native UDF helper for the local Debug Companion build (no prebuilt companion/dist/udf/xiugou-udf.exe).'
    }
}

Write-Host "Packaging companion-service.jar..."
$manifestContent = @"
Manifest-Version: 1.0
Main-Class: com.fongmi.companion.Main
Class-Path: lib-unidbg/jna-5.14.0.jar lib-unidbg/jna-platform-5.14.0.jar
Premain-Class: com.fongmi.companion.agent.HttpLogAgent
Agent-Class: com.fongmi.companion.agent.HttpLogAgent
Can-Retransform-Classes: true

"@
$manifestFile = Join-Path $outDir "MANIFEST.MF"
[System.IO.File]::WriteAllText($manifestFile, $manifestContent, [System.Text.Encoding]::ASCII)

# invariant: 只发布本次 jar 命令的新文件，失败时保留上一份可用 JAR。
# pending jar 放在同一磁盘的 dist 下，Move-Item 才是原子改名；try/finally 保证异常路径也不留残渣。
$pendingJarPath = Join-Path $distDir ("companion-service-" + [Guid]::NewGuid().ToString('N') + ".jar")
try {
    & jar cfm $pendingJarPath $manifestFile -C $outDir .
    if ($LASTEXITCODE -ne 0) {
        throw "jar failed with exit code $LASTEXITCODE"
    }

    $archive = [IO.Compression.ZipFile]::OpenRead($pendingJarPath)
    try {
        foreach ($name in $requiredClasses) {
            $entry = $archive.GetEntry($name)
            if ($null -eq $entry -or $entry.Length -lt 8) {
                throw "Incomplete Companion JAR: missing or truncated $name"
            }
        }
        Write-Host "Verified $($requiredClasses.Count) Companion class entries."
    } finally { $archive.Dispose() }
    Move-Item -LiteralPath $pendingJarPath -Destination $jarPath -Force
} finally {
    if (Test-Path -LiteralPath $pendingJarPath) {
        Remove-Item -LiteralPath $pendingJarPath -Force -ErrorAction SilentlyContinue
    }
}

# 复制运行时依赖（如 BouncyCastle）：需保持独立 jar（签名保留），与主 jar 并列
$libsDir = Join-Path $scriptDir "libs"
if (Test-Path $libsDir) {
    Get-ChildItem -Path $libsDir -Filter "*.jar" -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item $_.FullName -Destination $distDir -Force
        Write-Host "Copied runtime lib: $($_.Name)"
    }
}
Write-Host "Successfully built: $jarPath"

# 加固壳自动解密依赖（unidbg + unicorn）：放到 dist/lib-unidbg，由解密子进程按 classpath 引用。
# 刻意不并进主 jar：原生库 + 27 MB 会拖慢常驻服务启动，且只有首次解密才用得上。
if (Test-Path $unidbgDir) {
    $unidbgDist = Join-Path $distDir "lib-unidbg"
    New-Item -ItemType Directory -Force -Path $unidbgDist | Out-Null
    $unidbgJars = Get-ChildItem -Path $unidbgDir -Filter "*.jar" -ErrorAction SilentlyContinue
    foreach ($lib in $unidbgJars) {
        Copy-Item $lib.FullName -Destination $unidbgDist -Force
    }
    Write-Host "Copied guard-decrypt libs: $($unidbgJars.Count) jar(s) -> $unidbgDist"
} else {
    Write-Host "WARN: 缺少 $unidbgDir，加固站点将无法自动解密（退回 SpiderNull）"
}

# py 源子进程运行时：宿主基类与 runner 放到 dist/pyshell，由 PyRuntime 以子进程拉起。
# 与 lib-unidbg 同理不并进主 jar：只有 py 源用得上，且脚本目录需要能单独改。
$pyShellDir = Join-Path $scriptDir "pyshell"
if (Test-Path $pyShellDir) {
    $pyShellDist = Join-Path $distDir "pyshell"
    if (Test-Path $pyShellDist) { Remove-Item -Recurse -Force $pyShellDist }
    Copy-Item -Path $pyShellDir -Destination $pyShellDist -Recurse -Force
    Write-Host "Copied py shell runtime -> $pyShellDist"
} else {
    Write-Host "WARN: 缺少 $pyShellDir，py 源站点将无法执行"
}

# 便携 CPython（含 requests / pycryptodome / beautifulsoup4 / lxml / pyquery）：放到 dist/pyruntime。
# 缺这个目录时 PyRuntime 会回退到 PATH 上的 python，那只有开发机可用，分发包必须带上。
$pyRuntimeDir = Join-Path $scriptDir "pyruntime"
if (Test-Path $pyRuntimeDir) {
    $pyRuntimeDist = Join-Path $distDir "pyruntime"
    if (Test-Path $pyRuntimeDist) { Remove-Item -Recurse -Force $pyRuntimeDist }
    Copy-Item -Path $pyRuntimeDir -Destination $pyRuntimeDist -Recurse -Force
    Write-Host "Copied portable python runtime -> $pyRuntimeDist"
} else {
    Write-Host "WARN: 缺少 $pyRuntimeDir，py 源将退回系统 python（仅开发环境可用）"
}

# CatVod Open bundles execute in their own Node process; preserve the runtime license.
$nodeRuntimeDir = Join-Path $scriptDir "noderuntime"
$nodeDist = Join-Path $distDir 'noderuntime'
if (Test-Path -LiteralPath $nodeDist) {
    $existingNodeDist = Get-Item -LiteralPath $nodeDist -Force
    if (-not $existingNodeDist.PSIsContainer -or
        ($existingNodeDist.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        throw "Node staging target must be a regular directory: $nodeDist"
    }
    Remove-Item -LiteralPath $nodeDist -Recurse -Force
}
if (Test-Path -LiteralPath (Join-Path $nodeRuntimeDir 'node.exe') -PathType Leaf) {
    if (-not (Test-Path -LiteralPath (Join-Path $nodeRuntimeDir 'LICENSE') -PathType Leaf)) {
        throw 'Node runtime LICENSE missing'
    }
    New-Item -ItemType Directory -Force -Path $nodeDist | Out-Null
    Copy-Item -Path (Join-Path $nodeRuntimeDir '*') -Destination $nodeDist -Recurse -Force
    Write-Host "Copied Node runtime -> $nodeDist"
} else {
    Write-Host 'WARN: Node runtime missing; cat sources require Node 22+ on PATH'
}

# DZ PHP scripts execute in the portable CLI; keep upstream redistribution notices.
$phpRuntimeDir = Join-Path $scriptDir 'phpruntime'
if (Test-Path (Join-Path $phpRuntimeDir 'php.exe')) {
    foreach ($required in @('php8.dll', 'license.txt', 'readme-redist-bins.txt', 'cacert.pem', 'ext/php_curl.dll', 'ext/php_mbstring.dll', 'ext/php_openssl.dll', 'ext/php_sqlite3.dll')) {
        if (-not (Test-Path (Join-Path $phpRuntimeDir $required))) { throw "PHP runtime file missing: $required" }
    }
    $phpDist = Join-Path $distDir 'phpruntime'
    if (Test-Path $phpDist) { Remove-Item -LiteralPath $phpDist -Recurse -Force }
    Copy-Item -LiteralPath $phpRuntimeDir -Destination $phpDist -Recurse
    Write-Host "Copied portable PHP runtime -> $phpDist"
} else {
    Write-Host 'WARN: PHP runtime missing; local PHP sources require PHP 8.3+ on PATH'
}
