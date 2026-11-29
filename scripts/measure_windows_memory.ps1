#Requires -Version 5.1
<#
.SYNOPSIS
    Samples an already running Xiugou TV process tree; prints JSON to stdout.
.DESCRIPTION
    Verify and prepare the scene by hand before calling this script. Use the
    same build mode, window size/DPI, content, warm-up and sample settings for
    both versions. Repeat separately for home, catalog/search and playback.
    No commands, paths, arguments, environment, or app data are read from the
    observed processes. Only live descendants with a verifiable parent PID and
    creation time are counted. No process is started, stopped or attached to.
    Mode and scenario are operator labels; the script does not infer or set them.
.EXAMPLE
    .\scripts\measure_windows_memory.ps1 -AppPid 1234 -Label before -Mode Release -Scenario catalog -IncludeSamples
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [ValidateRange(1, 2147483647)] [int]$AppPid,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string]$Label,
    [Parameter(Mandatory)] [ValidateSet('Debug', 'Profile', 'Release')] [string]$Mode,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string]$Scenario,
    [ValidateRange(1, 3600)] [int]$SampleCount = 60,
    [ValidateRange(250, 60000)] [int]$IntervalMilliseconds = 1000,
    [switch]$IncludeSamples
)
$ErrorActionPreference = 'Stop'

function Read-ProcessCounters([string]$Filter) {
    Get-CimInstance -Query (
        'SELECT ProcessId, ParentProcessId, CreationDate, Name, WorkingSetSize, PrivatePageCount ' +
        "FROM Win32_Process WHERE $Filter"
    )
}

function Read-ProcessTree($Root) {
    $pending = [System.Collections.Generic.Queue[object]]::new()
    $seen = [System.Collections.Generic.HashSet[uint32]]::new()
    $pending.Enqueue($Root)
    [void]$seen.Add($Root.ProcessId)
    while ($pending.Count -gt 0) {
        $expected = $pending.Dequeue()
        $processId = $expected.ProcessId
        $branch = @(Read-ProcessCounters "ProcessId = $processId OR ParentProcessId = $processId")
        $current = $branch | Where-Object { $_.ProcessId -eq $processId } | Select-Object -First 1
        if ($null -eq $current -or $current.CreationDate -ne $expected.CreationDate) {
            if ($processId -eq $Root.ProcessId) { throw "App PID $processId exited or was reused during sampling." }
            continue
        }
        if ($null -eq $current.WorkingSetSize -or $null -eq $current.PrivatePageCount) {
            throw "Memory counters unavailable for PID $processId."
        }
        $current
        foreach ($child in $branch) {
            if ($child.ParentProcessId -eq $processId -and $null -ne $child.CreationDate -and
                $child.CreationDate -ge $current.CreationDate -and $seen.Add($child.ProcessId)) {
                $pending.Enqueue($child)
            }
        }
    }
}

function Get-Distribution([long[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $mid = [int][Math]::Floor($sorted.Count / 2)
    $median = if ($sorted.Count % 2) { $sorted[$mid] } else { ($sorted[$mid - 1] + $sorted[$mid]) / 2.0 }
    $peak = $sorted[-1]
    [pscustomobject]@{
        medianBytes = $median
        peakBytes = $peak
        medianMiB = [Math]::Round($median / 1MB, 2)
        peakMiB = [Math]::Round($peak / 1MB, 2)
    }
}

function Get-CounterSummary([object[]]$Records) {
    [pscustomobject]@{
        workingSet = Get-Distribution $Records.workingSetBytes
        private = Get-Distribution $Records.privateBytes
    }
}

$root = Read-ProcessCounters "ProcessId = $AppPid"
if ($null -eq $root -or $null -eq $root.CreationDate -or $root.Name -ne 'xiugou_tv.exe') {
    throw "Cannot identify a running xiugou_tv.exe at PID $AppPid."
}

$startedUtc = [DateTime]::UtcNow.ToString('o')
$timer = [System.Diagnostics.Stopwatch]::StartNew()
$rounds = @(for ($i = 0; $i -lt $SampleCount; $i++) {
    $elapsed = $timer.ElapsedMilliseconds
    $branch = @(Read-ProcessTree $root)
    $app = $branch[0]
    $appCounters = [pscustomobject]@{
        workingSetBytes = [long]$app.WorkingSetSize
        privateBytes = [long]$app.PrivatePageCount
    }
    [long]$childWorkingSet = 0
    [long]$childPrivate = 0
    $children = @(foreach ($child in $branch) {
        if ($child.ProcessId -eq $AppPid) { continue }
        $childWorkingSet += [long]$child.WorkingSetSize
        $childPrivate += [long]$child.PrivatePageCount
        [pscustomobject]@{
            pid = $child.ProcessId
            parentPid = $child.ParentProcessId
            name = $child.Name
            createdUtc = $child.CreationDate.ToUniversalTime().ToString('o')
            workingSetBytes = [long]$child.WorkingSetSize
            privateBytes = [long]$child.PrivatePageCount
        }
    })
    [pscustomobject]@{
        elapsedMs = $elapsed
        app = $appCounters
        children = $children
        descendants = [pscustomobject]@{ workingSetBytes = $childWorkingSet; privateBytes = $childPrivate }
        tree = [pscustomobject]@{
            workingSetBytes = $appCounters.workingSetBytes + $childWorkingSet
            privateBytes = $appCounters.privateBytes + $childPrivate
        }
    }
    if ($i -lt $SampleCount - 1) {
        $remaining = $IntervalMilliseconds - ($timer.ElapsedMilliseconds - $elapsed)
        if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]$remaining) }
    }
})
$duration = $timer.ElapsedMilliseconds

$childRows = @(foreach ($round in $rounds) {
    foreach ($child in $round.children) { $child }
})
$childSummaries = @(foreach ($group in ($childRows | Group-Object -Property pid, createdUtc)) {
    $child = $group.Group[0]
    [pscustomobject]@{
        pid = $child.pid
        parentPid = $child.parentPid
        name = $child.name
        createdUtc = $child.createdUtc
        observedSamples = $group.Count
        memory = Get-CounterSummary $group.Group
    }
})
$result = [ordered]@{
    label = $Label
    mode = $Mode
    scenario = $Scenario
    appPid = $AppPid
    appCreatedUtc = $root.CreationDate.ToUniversalTime().ToString('o')
    startedUtc = $startedUtc
    sampleCount = $rounds.Count
    intervalMs = $IntervalMilliseconds
    durationMs = $duration
    app = Get-CounterSummary $rounds.app
    descendants = Get-CounterSummary $rounds.descendants
    tree = Get-CounterSummary $rounds.tree
    children = $childSummaries
    note = 'Peaks are sampled maxima; per-child stats cover observed samples only. Tree working set can count shared pages more than once; queries within a sample are not atomic.'
}
if ($IncludeSamples) { $result['samples'] = $rounds }
[pscustomobject]$result | ConvertTo-Json -Depth 8
