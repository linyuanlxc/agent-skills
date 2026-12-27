#Requires -Version 5.1
<#
.SYNOPSIS
    将本项目发布到 https://github.com/dww911/c-drive-cleaner-skill
#>
$ErrorActionPreference = "Stop"
$gh = "C:\Program Files\GitHub CLI\gh.exe"
if (-not (Test-Path -LiteralPath $gh)) {
    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($ghCmd) { $gh = $ghCmd.Source } else { throw "未找到 gh，请先安装 GitHub CLI: winget install GitHub.cli" }
}

$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

& $gh auth status 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "请先在浏览器完成 GitHub 登录（账号 dww911）..." -ForegroundColor Yellow
    & $gh auth login --hostname github.com --git-protocol https --web
}

$desc = "一个不乱删文件的 Windows C 盘安全清理与迁移规划 Skill：先分类识别 C 盘内容，再生成用户确认报告，最后再决定是否清理或迁移。"

& $gh repo view dww911/c-drive-cleaner-skill 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Host "创建仓库 dww911/c-drive-cleaner-skill ..." -ForegroundColor Cyan
    & $gh repo create c-drive-cleaner-skill --public `
        --description $desc `
        --source . `
        --remote origin `
        --push
}
else {
    Write-Host "仓库已存在，推送到 main ..." -ForegroundColor Cyan
    git push -u origin main
}

Write-Host ""
Write-Host "完成: https://github.com/dww911/c-drive-cleaner-skill" -ForegroundColor Green
