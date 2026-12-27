#Requires -Version 5.1
<#
.SYNOPSIS
    C盘安全清理与迁移规划助手 v1.5

.DESCRIPTION
    先分类识别 C 盘内容，生成用户确认报告，再决定是否清理或迁移。
    只读模式（Wizard / Classify / Analyze / Report / PlanMove / Duplicates）不修改系统。

.PARAMETER Mode
    Wizard | Classify | Analyze | Report | Clean | PlanMove | Duplicates | RestorePoint

.PARAMETER TargetDrive
    PlanMove 模式的目标盘符，默认 D:\

.PARAMETER DryRun
    Clean 模式下只预览，不删除

.EXAMPLE
    .\clean_c_drive.ps1 -Mode Wizard

.EXAMPLE
    .\clean_c_drive.ps1 -Mode Classify

.EXAMPLE
    .\clean_c_drive.ps1 -Mode Clean -DryRun
#>

[CmdletBinding()]
param(
    [ValidateSet("Wizard", "Classify", "Analyze", "Report", "Clean", "PlanMove", "Duplicates", "RestorePoint")]
    [string]$Mode = "Classify",

    [string]$TargetDrive = "D:\",

    [switch]$DryRun,

    [switch]$CreateRestorePoint,

    [int]$LargeFileThresholdMB = 0,

    [int]$DuplicateMinSizeMB = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

# ---------------------------------------------------------------------------
# 初始化
# ---------------------------------------------------------------------------

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = Split-Path -Parent $ScriptRoot
$ConfigPath = Join-Path $ProjectRoot "config\safe_clean_config.json"
$Desktop = [Environment]::GetFolderPath("Desktop")
$Script:LogEntries = @()
$Script:SkippedPaths = @()
$Script:LongPaths = @()
$Script:NeverTouchHits = @()

function Expand-ConfigPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    return $expanded
}

function Load-Config {
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        throw "配置文件不存在: $ConfigPath"
    }
    $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8
    return ($raw | ConvertFrom-Json)
}

function Initialize-Logging {
    param($Config)
    if (-not $Config.log.enabled) { return $null }

    $logDir = Expand-ConfigPath $Config.log.directory
    if (-not (Test-Path -LiteralPath $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    $logFile = Join-Path $logDir ("clean_{0:yyyyMMdd_HHmmss}.log" -f (Get-Date))
    return $logFile
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet("info", "warn", "error")]
        [string]$Level = "info"
    )
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level.ToUpper(), $Message
    $Script:LogEntries += $line
    if ($Level -eq "error") { Write-Host $line -ForegroundColor Red }
    elseif ($Level -eq "warn") { Write-Host $line -ForegroundColor Yellow }
    else { Write-Host $line }
}

function Flush-Log {
    param([string]$LogFile)
    if ($LogFile -and $Script:LogEntries.Count -gt 0) {
        $Script:LogEntries | Add-Content -LiteralPath $LogFile -Encoding UTF8
    }
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -lt 1KB) { return "{0:N0} B" -f $Bytes }
    if ($Bytes -lt 1MB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    if ($Bytes -lt 1GB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    return "{0:N2} GB" -f ($Bytes / 1GB)
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-ReparsePoint {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
    }
    catch {
        return $false
    }
}

function Test-LongPath {
    param(
        [string]$Path,
        [int]$Threshold
    )
    if ($Path.Length -ge $Threshold) {
        $Script:LongPaths += $Path
        return $true
    }
    return $false
}

function Test-PathAccessible {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    if ($Config.skipReparsePoints -and (Test-ReparsePoint -Path $Path)) {
        Write-Log "跳过 ReparsePoint: $Path" "warn"
        return $false
    }
    try {
        $null = Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop | Select-Object -First 1
        return $true
    }
    catch [UnauthorizedAccessException] {
        Write-Log "无权限访问，已跳过: $Path" "warn"
        $Script:SkippedPaths += $Path
        return $false
    }
    catch {
        Write-Log "无法访问，已跳过: $Path - $($_.Exception.Message)" "warn"
        $Script:SkippedPaths += $Path
        return $false
    }
}

function Get-DirectorySize {
    param(
        [string]$Path,
        [int]$LongPathThreshold = 240,
        [switch]$SkipReparse
    )
    if (-not (Test-Path -LiteralPath $Path)) {
        return @{ Bytes = 0; FileCount = 0; Accessible = $false; SkippedReparse = $false }
    }
    if ($SkipReparse -and (Test-ReparsePoint -Path $Path)) {
        Write-Log "跳过 ReparsePoint（大小统计）: $Path" "warn"
        return @{ Bytes = 0; FileCount = 0; Accessible = $false; SkippedReparse = $true }
    }
    if (-not (Test-PathAccessible -Path $Path)) {
        return @{ Bytes = 0; FileCount = 0; Accessible = $false; SkippedReparse = $false }
    }

    $total = [long]0
    $count = 0
    try {
        $files = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue
        foreach ($f in $files) {
            Test-LongPath -Path $f.FullName -Threshold $LongPathThreshold | Out-Null
            if ($SkipReparse) {
                $dir = Split-Path -Parent $f.FullName
                if (Test-ReparsePoint -Path $dir) { continue }
            }
            try {
                $total += $f.Length
                $count++
            }
            catch { }
        }
    }
    catch [UnauthorizedAccessException] {
        Write-Log "部分目录无权限: $Path" "warn"
        $Script:SkippedPaths += $Path
    }
    return @{ Bytes = $total; FileCount = $count; Accessible = $true; SkippedReparse = $false }
}

function Get-RunningProcessWarnings {
    param([string[]]$ProcessNames)
    $running = @()
    foreach ($name in $ProcessNames) {
        $procs = Get-Process -Name $name -ErrorAction SilentlyContinue
        if ($procs) {
            $running += $name
        }
    }
    return ($running | Select-Object -Unique)
}

function Test-NeverTouchPath {
    param([string]$Path)
    foreach ($ntp in $Config.neverTouchPaths) {
        $expanded = Expand-ConfigPath $ntp
        if ($Path -like "$expanded*") {
            return $true
        }
    }
    return $false
}

function Get-ProtectedUserPaths {
    $paths = @()
    if ($Config.PSObject.Properties.Name -contains "protectedUserPaths") {
        foreach ($p in $Config.protectedUserPaths) {
            $expanded = Expand-ConfigPath $p
            if (-not [string]::IsNullOrWhiteSpace($expanded)) {
                $paths += $expanded
            }
        }
    }
    return $paths
}

function Test-ProtectedUserPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }

    $normalizedPath = $Path.TrimEnd('\')
    foreach ($protected in Get-ProtectedUserPaths) {
        $normalizedProtected = $protected.TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($normalizedProtected)) { continue }

        if ($normalizedPath -ieq $normalizedProtected) { return $true }
        if ($normalizedPath.ToLowerInvariant().StartsWith($normalizedProtected.ToLowerInvariant() + "\")) {
            return $true
        }
    }
    return $false
}

function Find-NeverTouchFiles {
    param([string[]]$SearchRoots)
    $hits = @()
    foreach ($pattern in $Config.neverTouchFiles) {
        foreach ($root in $SearchRoots) {
            if (-not (Test-Path -LiteralPath $root)) { continue }
            try {
                $found = Get-ChildItem -LiteralPath $root -Recurse -Filter $pattern -Force -ErrorAction SilentlyContinue |
                    Select-Object -First 5
                foreach ($f in $found) {
                    $hits += [PSCustomObject]@{
                        Name = $f.Name
                        Path = $f.FullName
                        Bytes = [int64]$f.Length
                        Size = Format-Size $f.Length
                    }
                }
            }
            catch { }
        }
    }
    return $hits
}

function Get-CDriveInfo {
    $drive = Get-PSDrive -Name C -ErrorAction SilentlyContinue
    if (-not $drive) {
        $vol = Get-Volume -DriveLetter C -ErrorAction SilentlyContinue
        if ($vol) {
            return @{
                TotalGB = [math]::Round($vol.Size / 1GB, 1)
                UsedGB  = [math]::Round(($vol.Size - $vol.SizeRemaining) / 1GB, 1)
                FreeGB  = [math]::Round($vol.SizeRemaining / 1GB, 1)
                FreePct = if ($vol.Size -gt 0) { [math]::Round(100 * $vol.SizeRemaining / $vol.Size, 0) } else { 0 }
            }
        }
        return @{ TotalGB = 0; UsedGB = 0; FreeGB = 0; FreePct = 0 }
    }
    $used = $drive.Used
    $free = $drive.Free
    $total = $used + $free
    return @{
        TotalGB = [math]::Round($total / 1GB, 1)
        UsedGB  = [math]::Round($used / 1GB, 1)
        FreeGB  = [math]::Round($free / 1GB, 1)
        FreePct = if ($total -gt 0) { [math]::Round(100 * $free / $total, 0) } else { 0 }
    }
}

function Get-AllDrivesInfo {
    $result = @()
    foreach ($vol in Get-Volume | Where-Object { $_.DriveLetter }) {
        $letter = "{0}:" -f $vol.DriveLetter
        $result += [PSCustomObject]@{
            Drive    = $letter
            TotalGB  = [math]::Round($vol.Size / 1GB, 1)
            FreeGB   = [math]::Round($vol.SizeRemaining / 1GB, 1)
            FreePct  = if ($vol.Size -gt 0) { [math]::Round(100 * $vol.SizeRemaining / $vol.Size, 0) } else { 0 }
            FileSystem = $vol.FileSystem
        }
    }
    return $result | Sort-Object Drive
}

function Recommend-TargetDrive {
    param([string]$Preferred)
    if ($Preferred -and (Test-Path -LiteralPath $Preferred)) {
        $letter = $Preferred.TrimEnd('\').TrimEnd(':')
        $vol = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
        if ($vol -and $vol.DriveLetter -ne 'C' -and $vol.SizeRemaining -gt 10GB) {
            return "$($vol.DriveLetter):\"
        }
    }
    $best = Get-Volume |
        Where-Object { $_.DriveLetter -and $_.DriveLetter -ne 'C' -and $_.SizeRemaining -gt 10GB } |
        Sort-Object SizeRemaining -Descending |
        Select-Object -First 1
    if ($best) { return "$($best.DriveLetter):\" }
    return "D:\"
}

function Convert-BytesToGBNumber {
    param([long]$Bytes)
    return [math]::Round($Bytes / 1GB, 2)
}

function New-ReportItem {
    param(
        [string]$Name,
        [string]$Path,
        [long]$Bytes,
        [string]$Category,
        [string]$Risk,
        [string]$Action,
        [string]$Recommendation,
        [string]$Description = "",
        [string]$Target = "",
        [string[]]$Guidance = @(),
        [bool]$Protected = $false
    )

    return [PSCustomObject]@{
        name = $Name
        path = $Path
        bytes = [int64]$Bytes
        size = Format-Size $Bytes
        size_gb = Convert-BytesToGBNumber -Bytes $Bytes
        category = $Category
        risk = $Risk
        action = $Action
        recommendation = $Recommendation
        description = $Description
        target = $Target
        guidance = @($Guidance)
        protected = $Protected
    }
}

function Test-PathContainsProtectedUserPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }

    $normalizedPath = $Path.TrimEnd('\')
    foreach ($protected in Get-ProtectedUserPaths) {
        $normalizedProtected = $protected.TrimEnd('\')
        if ([string]::IsNullOrWhiteSpace($normalizedProtected)) { continue }

        if ($normalizedProtected.ToLowerInvariant().StartsWith($normalizedPath.ToLowerInvariant() + "\")) {
            return $true
        }
    }
    return $false
}

function Get-AppGuidance {
    param([string]$Name)

    switch -Wildcard ($Name) {
        "*WeChat*" {
            return @(
                "打开微信，进入 设置 -> 文件管理。",
                "先把文件保存位置修改到非 C 盘，例如 D:\WeChatFiles。",
                "重启微信并确认新文件写入新位置后，再迁移历史文件。"
            )
        }
        "*QQ*" {
            return @(
                "打开 QQ，进入文件管理或文件保存设置。",
                "先把默认保存路径修改到非 C 盘。",
                "确认 QQ 关闭后，再复制历史文件并核对。"
            )
        }
        "*OneDrive*" {
            return @(
                "先在 OneDrive 设置中取消链接或更改同步位置。",
                "等待同步状态稳定后，再处理旧目录。",
                "不要直接剪切正在同步的 OneDrive 目录。"
            )
        }
        "*npm*" {
            return @(
                "可清理缓存：npm cache clean --force",
                "可迁移缓存位置：npm config set cache ""D:\DevCache\npm-cache"" --global"
            )
        }
        "*pip*" {
            return @(
                "可清理缓存：pip cache purge",
                "可通过 pip config 调整缓存策略，避免 C 盘长期膨胀。"
            )
        }
        "*conda*" {
            return @(
                "优先清理包缓存：conda clean --all",
                "不建议直接剪切 .conda 目录。",
                "需要迁移环境时，建议重新创建环境或修改 conda 配置。"
            )
        }
        "*Docker*" {
            return @(
                "不要直接剪切 Docker 虚拟磁盘。",
                "优先在 Docker Desktop 中调整数据位置，或使用 docker save / docker load 迁移镜像。"
            )
        }
        "*WSL*" {
            return @(
                "不要直接剪切 ext4.vhdx。",
                "推荐流程：wsl --export Ubuntu D:\WSL\Ubuntu.tar",
                "再执行 wsl --unregister Ubuntu 与 wsl --import Ubuntu D:\WSL\Ubuntu D:\WSL\Ubuntu.tar。"
            )
        }
        default {
            return @()
        }
    }
}

function Get-HealthAssessment {
    param(
        $CInfo,
        [long]$SafeCleanBytes,
        [long]$MovableBytes,
        [long]$ChangeSettingsBytes,
        [object[]]$RunningProcesses
    )

    $score = 100
    $issues = @()
    $priorities = @()

    if ($CInfo.FreePct -lt 10) {
        $score -= 25
        $issues += "C盘剩余空间低于 10%。"
    }
    elseif ($CInfo.FreePct -lt 15) {
        $score -= 18
        $issues += "C盘剩余空间低于 15%。"
    }
    elseif ($CInfo.FreePct -lt 25) {
        $score -= 8
        $issues += "C盘剩余空间低于 25%。"
    }

    if ($MovableBytes -ge 20GB) {
        $score -= 12
        $issues += "下载、桌面、图片或视频等可迁移内容占用较高。"
        $priorities += "优先生成迁移规划，把大文件复制到非 C 盘。"
    }
    elseif ($MovableBytes -ge 5GB) {
        $score -= 6
        $issues += "存在一定体量的可迁移用户文件。"
    }

    if ($ChangeSettingsBytes -ge 10GB) {
        $score -= 10
        $issues += "微信、QQ、OneDrive 或开发环境数据占用较高，需要先改设置再处理。"
        $priorities += "先修改应用默认保存路径，再迁移历史数据。"
    }

    if ($SafeCleanBytes -ge 3GB) {
        $priorities += "先运行 Clean -DryRun 预览低风险缓存清理项。"
    }

    if (@($RunningProcesses).Count -gt 0) {
        $score -= 3
        $issues += "检测到相关程序正在运行，部分文件可能被占用。"
    }

    if ($score -lt 0) { $score = 0 }
    if ($score -gt 100) { $score = 100 }

    $riskLevel = "low"
    if ($score -lt 60) { $riskLevel = "high" }
    elseif ($score -lt 80) { $riskLevel = "medium" }

    if ($priorities.Count -eq 0) {
        $priorities += "先查看分类报告，再按需执行 DryRun 或迁移规划。"
    }

    return [PSCustomObject]@{
        score = [int]$score
        risk_level = $riskLevel
        issues = @($issues)
        priorities = @($priorities)
    }
}

function New-ClassifiedReport {
    $Script:SkippedPaths = @()
    $Script:LongPaths = @()
    $Script:NeverTouchHits = @()

    $generatedAt = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $cInfo = Get-CDriveInfo
    $userName = $env:USERNAME
    $running = @(Get-RunningProcessWarnings -ProcessNames $Config.processWarnings)
    $suggestedTarget = Recommend-TargetDrive -Preferred $TargetDrive

    $safeItems = @()
    $movableItems = @()
    $changeSettingsItems = @()
    $doNotTouchItems = @()
    $protectedItems = @()
    $safeCleanBytes = [int64]0
    $movableBytes = [int64]0
    $changeSettingsBytes = [int64]0

    foreach ($target in $Config.safeCleanTargets) {
        if ($target.path -eq "RecycleBin") {
            $safeItems += New-ReportItem `
                -Name $target.name `
                -Path "回收站" `
                -Bytes 0 `
                -Category "safe_to_clean" `
                -Risk $target.risk `
                -Action "clean_after_dryrun" `
                -Recommendation "先 DryRun 预览，再确认是否清空回收站。" `
                -Description $target.description
            continue
        }

        $path = Expand-ConfigPath $target.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-ProtectedUserPath -Path $path) { continue }

        $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        if (-not $size.Accessible -and $size.SkippedReparse) { continue }

        $safeItems += New-ReportItem `
            -Name $target.name `
            -Path $path `
            -Bytes $size.Bytes `
            -Category "safe_to_clean" `
            -Risk $target.risk `
            -Action "clean_after_dryrun" `
            -Recommendation "先 DryRun 预览，再清理。" `
            -Description $target.description
        $safeCleanBytes += [int64]$size.Bytes
    }

    foreach ($dev in $Config.developerTargets) {
        if ($dev.category -ne "safe_clean_or_reconfigure") { continue }
        $path = Expand-ConfigPath $dev.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-ProtectedUserPath -Path $path) { continue }

        $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        $safeItems += New-ReportItem `
            -Name $dev.name `
            -Path $path `
            -Bytes $size.Bytes `
            -Category "safe_to_clean" `
            -Risk "低" `
            -Action "clean_or_reconfigure" `
            -Recommendation "可清理缓存；如长期占用较高，可考虑调整缓存位置。" `
            -Description $dev.description `
            -Guidance (Get-AppGuidance -Name $dev.name)
        $safeCleanBytes += [int64]$size.Bytes
    }

    foreach ($scan in $Config.scanTargets) {
        $path = Expand-ConfigPath $scan.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-NeverTouchPath -Path $path) { continue }
        if ((Test-ProtectedUserPath -Path $path) -or (Test-PathContainsProtectedUserPath -Path $path)) {
            Write-Log "跳过迁移建议中的受保护路径或其父目录: $path" "warn"
            continue
        }

        $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        if ($size.Bytes -lt 100MB) { continue }

        $folderName = Split-Path -Leaf $path
        $dest = Join-Path (Join-Path $suggestedTarget "UserFiles") $folderName
        $movableItems += New-ReportItem `
            -Name $scan.name `
            -Path $path `
            -Bytes $size.Bytes `
            -Category "safe_to_move" `
            -Risk "低" `
            -Action "copy_then_verify" `
            -Recommendation "复制到目标盘，确认能打开后，再考虑删除 C 盘原文件。" `
            -Description $scan.description `
            -Target $dest
        $movableBytes += [int64]$size.Bytes
    }

    foreach ($app in $Config.specialAppTargets) {
        foreach ($pp in $app.possiblePaths) {
            $path = Expand-ConfigPath $pp
            if (-not (Test-Path -LiteralPath $path)) { continue }
            if (Test-ProtectedUserPath -Path $path) { continue }

            $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
            $changeSettingsItems += New-ReportItem `
                -Name $app.name `
                -Path $path `
                -Bytes $size.Bytes `
                -Category "change_settings_first" `
                -Risk "中" `
                -Action "change_app_settings_first" `
                -Recommendation $app.description `
                -Description $app.description `
                -Guidance (Get-AppGuidance -Name $app.name)
            $changeSettingsBytes += [int64]$size.Bytes
            break
        }
    }

    foreach ($dev in $Config.developerTargets) {
        if ($dev.category -ne "change_settings_first") { continue }
        $path = Expand-ConfigPath $dev.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-ProtectedUserPath -Path $path) { continue }

        $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        $changeSettingsItems += New-ReportItem `
            -Name $dev.name `
            -Path $path `
            -Bytes $size.Bytes `
            -Category "change_settings_first" `
            -Risk "中" `
            -Action "change_tool_settings_first" `
            -Recommendation $dev.description `
            -Description $dev.description `
            -Guidance (Get-AppGuidance -Name $dev.name)
        $changeSettingsBytes += [int64]$size.Bytes
    }

    foreach ($ntp in $Config.neverTouchPaths) {
        $path = Expand-ConfigPath $ntp
        $doNotTouchItems += New-ReportItem `
            -Name $path `
            -Path $path `
            -Bytes 0 `
            -Category "do_not_touch" `
            -Risk "禁止" `
            -Action "do_not_move_or_delete" `
            -Recommendation "系统或软件核心目录，不应移动或删除。"
    }

    $vhdxHits = Find-NeverTouchFiles -SearchRoots @(
        (Expand-ConfigPath "%USERPROFILE%"),
        "C:\ProgramData"
    )
    foreach ($hit in $vhdxHits) {
        $guidance = if ($hit.Name -ieq "ext4.vhdx") { Get-AppGuidance -Name "WSL ext4.vhdx" } else { Get-AppGuidance -Name "Docker virtual disk" }
        $doNotTouchItems += New-ReportItem `
            -Name $hit.Name `
            -Path $hit.Path `
            -Bytes $hit.Bytes `
            -Category "do_not_touch" `
            -Risk "高" `
            -Action "do_not_move_or_delete" `
            -Recommendation "虚拟磁盘或系统关键文件，不应直接删除或剪切。" `
            -Guidance $guidance
    }

    foreach ($protectedPath in Get-ProtectedUserPaths) {
        if (-not (Test-Path -LiteralPath $protectedPath)) { continue }
        $size = Get-DirectorySize -Path $protectedPath -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        $protectedItems += New-ReportItem `
            -Name (Split-Path -Leaf $protectedPath) `
            -Path $protectedPath `
            -Bytes $size.Bytes `
            -Category "protected_user_path" `
            -Risk "受保护" `
            -Action "scan_only" `
            -Recommendation "用户配置的受保护路径：只扫描，不清理、不迁移、不生成删除建议。" `
            -Protected $true
    }

    $health = Get-HealthAssessment `
        -CInfo $cInfo `
        -SafeCleanBytes $safeCleanBytes `
        -MovableBytes $movableBytes `
        -ChangeSettingsBytes $changeSettingsBytes `
        -RunningProcesses $running

    $nextActions = @()
    if ($safeCleanBytes -gt 0) { $nextActions += "Run Clean with DryRun" }
    if ($movableBytes -gt 0) { $nextActions += "Run PlanMove and copy files before deleting originals" }
    if ($changeSettingsBytes -gt 0) { $nextActions += "Change app/tool storage settings before moving history data" }
    $nextActions += "Review c_drive_classified_review_plan.json or c_drive_report.html with an AI assistant if needed"

    return [PSCustomObject]@{
        version = $Config.version
        generated_at = $generatedAt
        user = $userName
        summary = [PSCustomObject]@{
            c_drive_total_gb = $cInfo.TotalGB
            c_drive_used_gb = $cInfo.UsedGB
            c_drive_free_gb = $cInfo.FreeGB
            c_drive_free_pct = $cInfo.FreePct
            risk_level = $health.risk_level
            recommended_target_drive = $suggestedTarget
        }
        health = $health
        estimates = [PSCustomObject]@{
            safe_to_clean_bytes = $safeCleanBytes
            safe_to_clean_gb = Convert-BytesToGBNumber -Bytes $safeCleanBytes
            safe_to_move_bytes = $movableBytes
            safe_to_move_gb = Convert-BytesToGBNumber -Bytes $movableBytes
            change_settings_first_bytes = $changeSettingsBytes
            change_settings_first_gb = Convert-BytesToGBNumber -Bytes $changeSettingsBytes
        }
        running_process_warnings = @($running)
        categories = [PSCustomObject]@{
            safe_to_clean = @($safeItems)
            safe_to_move = @($movableItems)
            change_settings_first = @($changeSettingsItems)
            do_not_touch = @($doNotTouchItems)
            protected_user_paths = @($protectedItems)
        }
        diagnostics = [PSCustomObject]@{
            skipped_paths = @($Script:SkippedPaths | Select-Object -Unique)
            long_paths = @($Script:LongPaths | Select-Object -Unique | Select-Object -First 50)
        }
        next_actions = @($nextActions)
    }
}

function Add-ReportItemsToLines {
    param(
        [System.Collections.Generic.List[string]]$Lines,
        [string]$Title,
        [object[]]$Items,
        [string]$EmptyText
    )

    $Lines.Add($Title)
    $Lines.Add("")

    $list = @($Items)
    if ($list.Count -eq 0) {
        $Lines.Add($EmptyText)
        $Lines.Add("")
        return
    }

    $idx = 1
    foreach ($item in $list) {
        $Lines.Add("$idx. $($item.name)")
        $Lines.Add("路径：$($item.path)")
        if ($item.bytes -gt 0) { $Lines.Add("估算占用：$($item.size)") }
        if (-not [string]::IsNullOrWhiteSpace($item.target)) { $Lines.Add("建议目标：$($item.target)") }
        $Lines.Add("风险等级：$($item.risk)")
        $Lines.Add("建议动作：$($item.recommendation)")
        if (-not [string]::IsNullOrWhiteSpace($item.description)) { $Lines.Add("说明：$($item.description)") }
        if (@($item.guidance).Count -gt 0) {
            $Lines.Add("操作指南：")
            foreach ($step in @($item.guidance)) {
                $Lines.Add("  - $step")
            }
        }
        $Lines.Add("")
        $idx++
    }
}

function Format-ClassifiedTextReport {
    param($Report)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("C盘分类识别报告")
    $lines.Add("生成时间：$($Report.generated_at)")
    $lines.Add("电脑用户：$($Report.user)")
    $lines.Add("")
    $lines.Add("一、磁盘概览")
    $lines.Add("")
    $lines.Add("C盘总容量：$($Report.summary.c_drive_total_gb) GB")
    $lines.Add("C盘已用容量：$($Report.summary.c_drive_used_gb) GB")
    $lines.Add("C盘剩余容量：$($Report.summary.c_drive_free_gb) GB")
    $lines.Add("C盘剩余比例：$($Report.summary.c_drive_free_pct)%")
    $lines.Add("C盘健康评分：$($Report.health.score)/100（$($Report.health.risk_level)）")
    $lines.Add("")

    if (@($Report.health.issues).Count -gt 0) {
        $lines.Add("主要问题：")
        foreach ($issue in @($Report.health.issues)) { $lines.Add("  - $issue") }
        $lines.Add("")
    }

    $lines.Add("二、释放空间预估")
    $lines.Add("")
    $lines.Add("预计可安全清理：$($Report.estimates.safe_to_clean_gb) GB")
    $lines.Add("预计可迁移空间：$($Report.estimates.safe_to_move_gb) GB")
    $lines.Add("需先改设置再处理：$($Report.estimates.change_settings_first_gb) GB")
    $lines.Add("不建议操作空间：系统目录和虚拟磁盘只提示风险，不计入可释放空间。")
    $lines.Add("")

    if (@($Report.running_process_warnings).Count -gt 0) {
        $lines.Add("运行中程序提示：检测到以下程序正在运行，部分文件可能被占用：")
        foreach ($p in @($Report.running_process_warnings)) { $lines.Add("  - $p") }
        $lines.Add("建议：清理或迁移相关目录前，可先关闭上述程序。")
        $lines.Add("")
    }

    Add-ReportItemsToLines -Lines $lines -Title "三、可直接清理" -Items $Report.categories.safe_to_clean -EmptyText "未发现明显的低风险清理项。"
    Add-ReportItemsToLines -Lines $lines -Title "四、适合迁移" -Items $Report.categories.safe_to_move -EmptyText "未发现超过阈值的可迁移用户目录。"
    Add-ReportItemsToLines -Lines $lines -Title "五、先改设置再迁移" -Items $Report.categories.change_settings_first -EmptyText "未发现需要先改设置再迁移的应用数据。"
    Add-ReportItemsToLines -Lines $lines -Title "六、不建议移动或删除" -Items $Report.categories.do_not_touch -EmptyText "未发现额外的高风险文件。"

    if (@($Report.categories.protected_user_paths).Count -gt 0) {
        Add-ReportItemsToLines -Lines $lines -Title "七、用户保护路径" -Items $Report.categories.protected_user_paths -EmptyText "未配置用户保护路径。"
    }

    if (@($Report.diagnostics.long_paths).Count -gt 0) {
        $lines.Add("长路径提示（共 $(@($Report.diagnostics.long_paths).Count) 条，仅展示前 50 条）：")
        foreach ($path in @($Report.diagnostics.long_paths)) { $lines.Add("  - $path") }
        $lines.Add("说明：本工具只识别长路径，不自动修改注册表。")
        $lines.Add("")
    }

    if (@($Report.diagnostics.skipped_paths).Count -gt 0) {
        $lines.Add("无权限或被跳过的目录（共 $(@($Report.diagnostics.skipped_paths).Count) 个）：")
        foreach ($path in @($Report.diagnostics.skipped_paths)) { $lines.Add("  - $path") }
        $lines.Add("")
    }

    $lines.Add("八、下一步建议")
    $lines.Add("")
    foreach ($priority in @($Report.health.priorities)) {
        $lines.Add("- $priority")
    }
    $lines.Add("")
    $lines.Add("推荐先运行：")
    $lines.Add("powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Clean -DryRun")
    $lines.Add("")
    $lines.Add("如果确认清理项无误，再运行：")
    $lines.Add("powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode Clean")
    $lines.Add("")
    $lines.Add("如果希望迁移用户文件，可以运行：")
    $lines.Add("powershell -ExecutionPolicy Bypass -File .\scripts\clean_c_drive.ps1 -Mode PlanMove -TargetDrive $($Report.summary.recommended_target_drive)")
    $lines.Add("")
    $lines.Add("AI 继续分析可使用：c_drive_classified_review_plan.json")
    $lines.Add("可视化查看可打开：c_drive_report.html")

    return $lines
}

function ConvertTo-HtmlSafe {
    param($Value)
    if ($null -eq $Value) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function Get-RiskCssClass {
    param([string]$Risk)
    switch ($Risk) {
        "low" { return "risk-low" }
        "低" { return "risk-low" }
        "medium" { return "risk-medium" }
        "中" { return "risk-medium" }
        "高" { return "risk-high" }
        "high" { return "risk-high" }
        "禁止" { return "risk-blocked" }
        "受保护" { return "risk-protected" }
        default { return "risk-medium" }
    }
}

function Add-HtmlItemsSection {
    param(
        [System.Collections.Generic.List[string]]$Html,
        [string]$Title,
        [object[]]$Items,
        [string]$EmptyText
    )

    $Html.Add("<section>")
    $Html.Add("<h2>$(ConvertTo-HtmlSafe $Title)</h2>")

    $list = @($Items)
    if ($list.Count -eq 0) {
        $Html.Add("<p class=""muted"">$(ConvertTo-HtmlSafe $EmptyText)</p>")
        $Html.Add("</section>")
        return
    }

    $Html.Add("<div class=""table-wrap""><table><thead><tr><th>项目</th><th>占用</th><th>建议</th><th>风险</th></tr></thead><tbody>")
    foreach ($item in $list) {
        $riskClass = Get-RiskCssClass -Risk $item.risk
        $name = ConvertTo-HtmlSafe $item.name
        $path = ConvertTo-HtmlSafe $item.path
        $size = if ($item.bytes -gt 0) { ConvertTo-HtmlSafe $item.size } else { "未估算" }
        $recommendation = ConvertTo-HtmlSafe $item.recommendation
        $risk = ConvertTo-HtmlSafe $item.risk
        $Html.Add("<tr><td><strong>$name</strong><div class=""path"">$path</div></td><td>$size</td><td>$recommendation</td><td><span class=""pill $riskClass"">$risk</span></td></tr>")
        if (@($item.guidance).Count -gt 0) {
            $guide = (@($item.guidance) | ForEach-Object { "<li>$(ConvertTo-HtmlSafe $_)</li>" }) -join ""
            $Html.Add("<tr class=""guide""><td colspan=""4""><ul>$guide</ul></td></tr>")
        }
    }
    $Html.Add("</tbody></table></div>")
    $Html.Add("</section>")
}

function Format-ClassifiedHtmlReport {
    param($Report)

    $html = New-Object System.Collections.Generic.List[string]
    $riskClass = Get-RiskCssClass -Risk $Report.health.risk_level
    $html.Add("<!doctype html>")
    $html.Add("<html lang=""zh-CN"">")
    $html.Add("<head>")
    $html.Add("<meta charset=""utf-8"">")
    $html.Add("<meta name=""viewport"" content=""width=device-width, initial-scale=1"">")
    $html.Add("<title>C盘空间诊断报告</title>")
    $html.Add("<style>")
    $html.Add("body{margin:0;background:#f6f7f9;color:#18202a;font-family:Segoe UI,Microsoft YaHei,Arial,sans-serif;line-height:1.55}main{max-width:1120px;margin:0 auto;padding:28px 20px 48px}header{padding:22px 0 10px}h1{font-size:28px;margin:0 0 8px}h2{font-size:19px;margin:26px 0 12px}.meta,.muted,.path{color:#667085}.grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:12px}.metric{background:#fff;border:1px solid #d9dee7;border-radius:8px;padding:14px}.metric b{display:block;font-size:22px;margin-top:4px}.score{display:flex;align-items:center;gap:12px;background:#fff;border:1px solid #d9dee7;border-radius:8px;padding:16px;margin:14px 0}.score-number{font-size:34px;font-weight:700}.pill{display:inline-block;border-radius:999px;padding:3px 9px;font-size:12px;font-weight:600}.risk-low{background:#e7f7ed;color:#116b36}.risk-medium{background:#fff4d6;color:#8a5a00}.risk-high{background:#ffe8e8;color:#a42424}.risk-blocked{background:#eceff3;color:#313846}.risk-protected{background:#e7edff;color:#2d4ea2}.table-wrap{overflow:auto;background:#fff;border:1px solid #d9dee7;border-radius:8px}table{width:100%;border-collapse:collapse;min-width:760px}th,td{text-align:left;vertical-align:top;padding:11px 12px;border-bottom:1px solid #edf0f4}th{font-size:13px;background:#f0f2f5;color:#475467}.guide td{background:#fbfcfe}ul{margin:6px 0 6px 20px;padding:0}.cards{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px}@media(max-width:820px){.grid,.cards{grid-template-columns:1fr}main{padding:20px 14px}h1{font-size:24px}table{min-width:640px}}")
    $html.Add("</style>")
    $html.Add("</head>")
    $html.Add("<body><main>")
    $html.Add("<header><h1>C盘空间诊断报告</h1><div class=""meta"">生成时间：$(ConvertTo-HtmlSafe $Report.generated_at)　用户：$(ConvertTo-HtmlSafe $Report.user)</div></header>")
    $html.Add("<div class=""score""><div class=""score-number"">$($Report.health.score)/100</div><div><span class=""pill $riskClass"">$(ConvertTo-HtmlSafe $Report.health.risk_level)</span><div class=""muted"">C盘健康评分</div></div></div>")
    $html.Add("<section class=""grid"">")
    $html.Add("<div class=""metric"">C盘总容量<b>$($Report.summary.c_drive_total_gb) GB</b></div>")
    $html.Add("<div class=""metric"">C盘剩余<b>$($Report.summary.c_drive_free_gb) GB</b></div>")
    $html.Add("<div class=""metric"">剩余比例<b>$($Report.summary.c_drive_free_pct)%</b></div>")
    $html.Add("<div class=""metric"">推荐目标盘<b>$(ConvertTo-HtmlSafe $Report.summary.recommended_target_drive)</b></div>")
    $html.Add("</section>")
    $html.Add("<section><h2>释放空间预估</h2><div class=""cards"">")
    $html.Add("<div class=""metric"">预计可安全清理<b>$($Report.estimates.safe_to_clean_gb) GB</b></div>")
    $html.Add("<div class=""metric"">预计可迁移空间<b>$($Report.estimates.safe_to_move_gb) GB</b></div>")
    $html.Add("<div class=""metric"">先改设置再处理<b>$($Report.estimates.change_settings_first_gb) GB</b></div>")
    $html.Add("</div></section>")

    if (@($Report.health.issues).Count -gt 0) {
        $html.Add("<section><h2>主要问题</h2><ul>")
        foreach ($issue in @($Report.health.issues)) { $html.Add("<li>$(ConvertTo-HtmlSafe $issue)</li>") }
        $html.Add("</ul></section>")
    }

    Add-HtmlItemsSection -Html $html -Title "可直接清理" -Items $Report.categories.safe_to_clean -EmptyText "未发现明显的低风险清理项。"
    Add-HtmlItemsSection -Html $html -Title "适合迁移" -Items $Report.categories.safe_to_move -EmptyText "未发现超过阈值的可迁移用户目录。"
    Add-HtmlItemsSection -Html $html -Title "先改设置再迁移" -Items $Report.categories.change_settings_first -EmptyText "未发现需要先改设置再迁移的应用数据。"
    Add-HtmlItemsSection -Html $html -Title "不建议移动或删除" -Items $Report.categories.do_not_touch -EmptyText "未发现额外的高风险文件。"

    if (@($Report.categories.protected_user_paths).Count -gt 0) {
        Add-HtmlItemsSection -Html $html -Title "用户保护路径" -Items $Report.categories.protected_user_paths -EmptyText "未配置用户保护路径。"
    }

    $html.Add("<section><h2>下一步建议</h2><ul>")
    foreach ($priority in @($Report.health.priorities)) { $html.Add("<li>$(ConvertTo-HtmlSafe $priority)</li>") }
    $html.Add("</ul><p class=""muted"">推荐先执行 Clean -DryRun；确认无误后再正式清理或生成迁移规划。</p></section>")
    $html.Add("</main></body></html>")

    return $html
}

function Export-ClassifiedReports {
    param($Report)

    $txtFile = Join-Path $Desktop "c_drive_classified_review_plan.txt"
    $jsonFile = Join-Path $Desktop "c_drive_classified_review_plan.json"
    $htmlFile = Join-Path $Desktop "c_drive_report.html"

    Format-ClassifiedTextReport -Report $Report | Set-Content -LiteralPath $txtFile -Encoding UTF8
    $Report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $jsonFile -Encoding UTF8
    Format-ClassifiedHtmlReport -Report $Report | Set-Content -LiteralPath $htmlFile -Encoding UTF8

    Write-Log "分类报告已生成: $txtFile"
    Write-Log "AI 结构化报告已生成: $jsonFile"
    Write-Log "HTML 可视化报告已生成: $htmlFile"

    return [PSCustomObject]@{
        Text = $txtFile
        Json = $jsonFile
        Html = $htmlFile
    }
}

function Invoke-ClassifyMode {
    $report = New-ClassifiedReport
    $files = Export-ClassifiedReports -Report $report
    return $files.Text
}

function Invoke-AnalyzeMode {
    $drives = Get-AllDrivesInfo
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("磁盘容量分析报告")
    $lines.Add("生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $lines.Add("")
    foreach ($d in $drives) {
        $lines.Add("$($d.Drive)  总容量: $($d.TotalGB) GB  剩余: $($d.FreeGB) GB ($($d.FreePct)%)  文件系统: $($d.FileSystem)")
    }
    $lines.Add("")
    $recommended = Recommend-TargetDrive -Preferred $TargetDrive
    $lines.Add("推荐迁移目标盘：$recommended")
    $outFile = Join-Path $Desktop "c_drive_analyze_report.txt"
    $lines | Set-Content -LiteralPath $outFile -Encoding UTF8
    Write-Log "磁盘分析报告已生成: $outFile"
}

function Invoke-ReportMode {
    $outClassify = Invoke-ClassifyMode
    $cInfo = Get-CDriveInfo
    $drives = Get-AllDrivesInfo
    $lines = Get-Content -LiteralPath $outClassify -Encoding UTF8
    $lines += ""
    $lines += "=== 完整空间报告补充 ==="
    $lines += ""
    foreach ($d in $drives) {
        $lines += "$($d.Drive): $($d.FreeGB) GB 可用 / $($d.TotalGB) GB 总计"
    }
    $outFile = Join-Path $Desktop "c_drive_full_report.txt"
    $lines | Set-Content -LiteralPath $outFile -Encoding UTF8
    Write-Log "完整报告已生成: $outFile"
}

function Remove-DirectoryContentsSafe {
    param(
        [string]$Path,
        [switch]$PreviewOnly
    )
    if (Test-NeverTouchPath -Path $Path) {
        Write-Log "拒绝清理受保护路径: $Path" "error"
        return @{ Deleted = 0; Failed = 0; Skipped = 1 }
    }
    if (Test-ProtectedUserPath -Path $Path) {
        Write-Log "拒绝清理用户保护路径: $Path" "error"
        return @{ Deleted = 0; Failed = 0; Skipped = 1 }
    }
    if (-not (Test-PathAccessible -Path $Path)) {
        return @{ Deleted = 0; Failed = 0; Skipped = 1 }
    }

    $deleted = 0
    $failed = 0
    $items = Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    foreach ($item in $items) {
        if ($Config.skipReparsePoints -and (Test-ReparsePoint -Path $item.FullName)) {
            Write-Log "跳过 ReparsePoint: $($item.FullName)" "warn"
            continue
        }
        if (Test-ProtectedUserPath -Path $item.FullName) {
            Write-Log "跳过用户保护路径: $($item.FullName)" "warn"
            continue
        }
        if ($PreviewOnly) {
            Write-Log "[DryRun] 将删除: $($item.FullName)"
            $deleted++
            continue
        }
        try {
            if ($item.PSIsContainer) {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
            }
            else {
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
            }
            $deleted++
            Write-Log "已删除: $($item.FullName)"
        }
        catch {
            $failed++
            Write-Log "删除失败（可能被占用）: $($item.FullName) - $($_.Exception.Message)" "warn"
        }
    }
    return @{ Deleted = $deleted; Failed = $failed; Skipped = 0 }
}

function Clear-RecycleBinSafe {
    param([switch]$PreviewOnly)
    if ($PreviewOnly) {
        Write-Log "[DryRun] 将清空回收站"
        return
    }
    try {
        Clear-RecycleBin -Force -ErrorAction Stop
        Write-Log "回收站已清空"
    }
    catch {
        Write-Log "回收站清空失败: $($_.Exception.Message)" "warn"
    }
}

function Invoke-CleanMode {
    $isDryRun = [bool]$DryRun
    if (-not $isDryRun -and $Config.enableDryRunByDefault) {
        Write-Log "提示：配置建议清理前先 DryRun 预览。可加 -DryRun 参数预览。" "warn"
    }

    $running = Get-RunningProcessWarnings -ProcessNames $Config.processWarnings
    if ($running.Count -gt 0) {
        Write-Log "检测到运行中程序: $($running -join ', ')。建议关闭后再清理。" "warn"
    }

    if (-not $isDryRun -and -not (Test-IsAdmin)) {
        Write-Log "正式清理建议以管理员身份运行（部分系统缓存需要权限）。" "warn"
    }

    Write-Log "清理模式: $(if ($isDryRun) { 'DryRun 预览' } else { '正式清理' })"

    foreach ($target in $Config.safeCleanTargets) {
        if ($target.path -eq "RecycleBin") {
            Clear-RecycleBinSafe -PreviewOnly:$isDryRun
            continue
        }
        $path = Expand-ConfigPath $target.path
        if (-not (Test-Path -LiteralPath $path)) {
            Write-Log "路径不存在，跳过: $path"
            continue
        }
        Write-Log "处理: $($target.name) ($path)"
        $result = Remove-DirectoryContentsSafe -Path $path -PreviewOnly:$isDryRun
        Write-Log "  删除/预览: $($result.Deleted), 失败: $($result.Failed), 跳过: $($result.Skipped)"
    }

    foreach ($dev in $Config.developerTargets) {
        if ($dev.category -ne "safe_clean_or_reconfigure") { continue }
        $path = Expand-ConfigPath $dev.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        Write-Log "处理开发者缓存: $($dev.name) ($path)"
        $result = Remove-DirectoryContentsSafe -Path $path -PreviewOnly:$isDryRun
        Write-Log "  删除/预览: $($result.Deleted), 失败: $($result.Failed)"
    }
}

function Invoke-PlanMoveMode {
    $suggestedTarget = Recommend-TargetDrive -Preferred $TargetDrive
    $targetBase = Join-Path $suggestedTarget "UserFiles"
    $lines = New-Object System.Collections.Generic.List[string]
    $previewLines = New-Object System.Collections.Generic.List[string]

    $previewLines.Add("# C盘安全迁移预览脚本")
    $previewLines.Add("# 生成时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $previewLines.Add("# 警告: 此脚本不会自动执行。请逐行审查后手动运行。")
    $previewLines.Add("")
    $previewLines.Add("# 推荐流程:")
    $previewLines.Add("# 1. 复制文件到目标盘")
    $previewLines.Add("# 2. 确认文件可正常打开")
    $previewLines.Add("# 3. 修改软件默认保存路径")
    $previewLines.Add("# 4. 再删除 C 盘原文件")
    $previewLines.Add("")

    $lines.Add("C盘迁移规划")
    $lines.Add("生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $lines.Add("建议目标盘：$suggestedTarget")
    $lines.Add("")

    $idx = 1
    foreach ($scan in $Config.scanTargets) {
        $path = Expand-ConfigPath $scan.path
        if (-not (Test-Path -LiteralPath $path)) { continue }
        if (Test-NeverTouchPath -Path $path) { continue }
        if ((Test-ProtectedUserPath -Path $path) -or (Test-PathContainsProtectedUserPath -Path $path)) {
            Write-Log "跳过迁移规划中的用户保护路径或其父目录: $path" "warn"
            continue
        }
        $size = Get-DirectorySize -Path $path -LongPathThreshold $Config.longPathWarningLength -SkipReparse:$Config.skipReparsePoints
        if ($size.Bytes -lt 50MB) { continue }

        $folderName = Split-Path -Leaf $path
        $dest = Join-Path $targetBase $folderName

        $lines.Add("$idx. $($scan.name)")
        $lines.Add("源路径：$path")
        $lines.Add("估算占用：$(Format-Size $size.Bytes)")
        $lines.Add("建议目标：$dest")
        $lines.Add("说明：$($scan.description)")
        $lines.Add("")

        $previewLines.Add("# $($scan.name)")
        $previewLines.Add("# New-Item -ItemType Directory -Path '$dest' -Force")
        $previewLines.Add("# Copy-Item -LiteralPath '$path\*' -Destination '$dest' -Recurse -Force")
        $previewLines.Add("# 确认无误后再考虑删除源目录内容")
        $previewLines.Add("")

        $idx++
    }

    $lines.Add("注意：微信、QQ、OneDrive、Docker、WSL 等请先在软件内修改路径，不要直接剪切。")

    $planFile = Join-Path $Desktop "c_drive_move_plan.txt"
    $previewFile = Join-Path $Desktop "c_drive_safe_move_preview.ps1"
    $lines | Set-Content -LiteralPath $planFile -Encoding UTF8
    $previewLines | Set-Content -LiteralPath $previewFile -Encoding UTF8
    Write-Log "迁移规划已生成: $planFile"
    Write-Log "迁移预览脚本已生成: $previewFile"
}

function Invoke-DuplicatesMode {
    $thresholdMB = if ($DuplicateMinSizeMB -gt 0) { $DuplicateMinSizeMB } else { $Config.duplicateFileThresholdMB }
    $thresholdBytes = [long]($thresholdMB * 1MB)
    $largeThresholdMB = if ($LargeFileThresholdMB -gt 0) { $LargeFileThresholdMB } else { $Config.largeFileThresholdMB }
    $largeThresholdBytes = [long]($largeThresholdMB * 1MB)

    $searchRoots = @()
    foreach ($scan in $Config.scanTargets) {
        $p = Expand-ConfigPath $scan.path
        if (
            (Test-Path -LiteralPath $p) -and
            -not (Test-ProtectedUserPath -Path $p) -and
            -not (Test-PathContainsProtectedUserPath -Path $p)
        ) {
            $searchRoots += $p
        }
    }

    Write-Log "扫描大文件（>= $(Format-Size $largeThresholdBytes)）和重复文件线索（>= $(Format-Size $thresholdBytes)）..."

    $candidates = @()
    foreach ($root in $searchRoots) {
        if (-not (Test-PathAccessible -Path $root)) { continue }
        Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.Length -ge $largeThresholdBytes) {
                $candidates += $_
            }
        }
    }

    $hashGroups = @{}
    $dupCandidates = $candidates | Where-Object { $_.Length -ge $thresholdBytes } | Sort-Object Length -Descending | Select-Object -First 50
    foreach ($file in $dupCandidates) {
        try {
            if ($Config.skipReparsePoints -and (Test-ReparsePoint -Path (Split-Path -Parent $file.FullName))) { continue }
            $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
            if (-not $hashGroups.ContainsKey($hash)) {
                $hashGroups[$hash] = @()
            }
            $hashGroups[$hash] += $file
        }
        catch {
            Write-Log "无法哈希: $($file.FullName)" "warn"
        }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("重复大文件线索报告")
    $lines.Add("生成时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $lines.Add("说明：本报告仅提供线索，不自动删除任何文件。")
    $lines.Add("")

    $lines.Add("一、大文件（Top 20）")
    $lines.Add("")
    $top = $candidates | Sort-Object Length -Descending | Select-Object -First 20
    $i = 1
    foreach ($f in $top) {
        $lines.Add("$i. $(Format-Size $f.Length)  $($f.FullName)")
        $i++
    }
    $lines.Add("")

    $lines.Add("二、疑似重复文件（相同哈希）")
    $lines.Add("")
    $dupIdx = 1
    foreach ($kv in $hashGroups.GetEnumerator()) {
        if ($kv.Value.Count -lt 2) { continue }
        $lines.Add("组 $dupIdx （$($kv.Value.Count) 个文件，$(Format-Size ($kv.Value[0].Length)) each）")
        foreach ($f in $kv.Value) {
            $lines.Add("  - $($f.FullName)")
        }
        $lines.Add("")
        $dupIdx++
    }
    if ($dupIdx -eq 1) {
        $lines.Add("未发现符合条件的重复大文件。")
    }

    $outFile = Join-Path $Desktop "duplicate_files_report.txt"
    $lines | Set-Content -LiteralPath $outFile -Encoding UTF8
    Write-Log "重复文件报告已生成: $outFile"
}

function Invoke-RestorePointMode {
    if (-not (Test-IsAdmin)) {
        Write-Log "创建系统还原点需要管理员权限。请以管理员身份重新运行 PowerShell。" "error"
        return
    }
    try {
        $desc = "C Drive Cleaner - $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
        Checkpoint-Computer -Description $desc -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Log "系统还原点已创建: $desc"
    }
    catch {
        Write-Log "创建还原点失败: $($_.Exception.Message)" "error"
        Write-Log "提示：部分 Windows 版本或组策略可能禁用了系统还原。" "warn"
    }
}

function Invoke-WizardMode {
    Write-Host ""
    Write-Host "你现在想做什么？" -ForegroundColor Cyan
    Write-Host "1. 只看看 C 盘被什么占满"
    Write-Host "2. 清理安全缓存（只做 DryRun 预览）"
    Write-Host "3. 把大文件迁移到其他盘（只生成规划）"
    Write-Host "4. 查找重复大文件"
    Write-Host "5. 生成完整报告给 AI 分析"
    Write-Host ""

    $choice = Read-Host "请输入 1-5"
    switch ($choice) {
        "1" {
            Write-Log "向导选择：分类识别"
            Invoke-ClassifyMode | Out-Null
        }
        "2" {
            Write-Log "向导选择：清理预览"
            $script:DryRun = $true
            Invoke-CleanMode
            Write-Host ""
            Write-Host "这一步只是 DryRun 预览，没有删除文件。确认无误后可手动运行 -Mode Clean。" -ForegroundColor Yellow
        }
        "3" {
            $target = Read-Host "目标盘符（直接回车使用 $TargetDrive）"
            if (-not [string]::IsNullOrWhiteSpace($target)) {
                $script:TargetDrive = $target
            }
            Write-Log "向导选择：迁移规划"
            Invoke-PlanMoveMode
        }
        "4" {
            Write-Log "向导选择：重复文件线索"
            Invoke-DuplicatesMode
        }
        "5" {
            Write-Log "向导选择：完整报告"
            Invoke-ReportMode
        }
        default {
            Write-Log "无效选择，默认生成分类报告。" "warn"
            Invoke-ClassifyMode | Out-Null
        }
    }
}

# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

Write-Host ""
Write-Host "=== C盘安全清理与迁移规划助手 v1.5 ===" -ForegroundColor Cyan
Write-Host ""

$Config = Load-Config

if ($LargeFileThresholdMB -eq 0) { $LargeFileThresholdMB = $Config.largeFileThresholdMB }
if ($DuplicateMinSizeMB -eq 0) { $DuplicateMinSizeMB = $Config.duplicateFileThresholdMB }

$LogFile = Initialize-Logging -Config $Config
Write-Log "模式: $Mode"
Write-Log "配置文件: $ConfigPath"

try {
    switch ($Mode) {
        "Wizard"       { Invoke-WizardMode }
        "Classify"     { Invoke-ClassifyMode | Out-Null }
        "Analyze"      { Invoke-AnalyzeMode }
        "Report"       { Invoke-ReportMode }
        "Clean"        { Invoke-CleanMode }
        "PlanMove"     { Invoke-PlanMoveMode }
        "Duplicates"   { Invoke-DuplicatesMode }
        "RestorePoint" { Invoke-RestorePointMode }
    }

    if ($CreateRestorePoint -and $Mode -ne "RestorePoint") {
        Write-Log "附加：尝试创建系统还原点..."
        Invoke-RestorePointMode
    }
}
catch {
    Write-Log "执行失败: $($_.Exception.Message)" "error"
    throw
}
finally {
    Flush-Log -LogFile $LogFile
    if ($LogFile) { Write-Log "日志已保存: $LogFile" }
}

Write-Host ""
Write-Host "完成。" -ForegroundColor Green
