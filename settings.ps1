# settings.ps1 — 调整播放脚本的默认行为
# 设置保存在同目录的 settings.json；play_live.ps1 / play_259.ps1 / play_vod.ps1 启动时读取

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$cfgPath = Join-Path $scriptDir "settings.json"

function New-DefaultCfg {
    return [ordered]@{
        LiveDanmaku = $true
        LiveFormat  = ""
        LiveCacheMB = 6144
        LiveLog     = $true
        VodDanmaku  = $true
        VodSubtitle = $true
        VodFormat   = "bv*+ba/b"
        VodCacheMB  = 0
    }
}

function Get-Cfg {
    $cfg = New-DefaultCfg
    if (Test-Path $cfgPath) {
        try {
            $j = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($cfg.Keys)) {
                $v = $j.$k
                if ($null -eq $v) { continue }
                if ($v -is [bool]) { $cfg[$k] = $v }
                elseif ($v -is [int] -or $v -is [long] -or $v -is [double]) { $cfg[$k] = [int64]$v }
                else { $cfg[$k] = "$v" }
            }
        } catch {
            Write-Host "settings.json 读取失败，已按默认设置载入。" -ForegroundColor Yellow
        }
    }
    return $cfg
}

function Save-Cfg($cfg) {
    $json = $cfg | ConvertTo-Json
    [System.IO.File]::WriteAllText($cfgPath, $json + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
}

function Show-OnOff($v) { if ($v) { "开" } else { "关" } }
function Show-LiveFmt($v) { if ($v) { $v } else { "(平台默认：B站 source-4，其它 best)" } }
function Show-VodFmt($v) { if ($v) { $v } else { "bv*+ba/b" } }
function Show-VodCache($v) { if ([int64]$v -le 0) { "0（按视频大小自适应）" } else { "$v MB" } }

$cfg = Get-Cfg
$running = $true
while ($running) {
    Clear-Host
    Write-Host "=== 播放脚本设置 ===" -ForegroundColor Cyan
    Write-Host ("  1. 直播：默认加载弹幕    [{0}]" -f (Show-OnOff $cfg.LiveDanmaku))
    Write-Host ("  2. 直播：默认流格式      [{0}]" -f (Show-LiveFmt $cfg.LiveFormat))
    Write-Host ("  3. 直播：缓存上限        [{0} MB]" -f $cfg.LiveCacheMB)
    Write-Host ("  4. 直播：记录日志        [{0}]" -f (Show-OnOff $cfg.LiveLog))
    Write-Host ("  5. 视频：默认加载弹幕    [{0}]" -f (Show-OnOff $cfg.VodDanmaku))
    Write-Host ("  6. 视频：默认加载字幕    [{0}]" -f (Show-OnOff $cfg.VodSubtitle))
    Write-Host ("  7. 视频：默认流格式      [{0}]" -f (Show-VodFmt $cfg.VodFormat))
    Write-Host ("  8. 视频：缓存上限        [{0}]" -f (Show-VodCache $cfg.VodCacheMB))
    Write-Host ""
    Write-Host "  s. 保存并退出    r. 恢复默认    q. 不保存退出" -ForegroundColor DarkGray
    $choice = Read-Host "选择"

    switch ($choice) {
        '1' { $cfg.LiveDanmaku = -not $cfg.LiveDanmaku }
        '2' {
            Write-Host "  常见值：source-4（B站原画）、best、1080p；留空 = 平台默认"
            $v = Read-Host "  新的默认流格式（回车恢复平台默认）"
            if ($v) { $cfg.LiveFormat = $v.Trim() } else { $cfg.LiveFormat = "" }
        }
        '3' {
            $v = Read-Host "  直播缓存上限 MB（当前 $($cfg.LiveCacheMB)，最小 256）"
            $n = [int64]0
            if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 256) {
                $cfg.LiveCacheMB = $n
            } else {
                Write-Host "  输入无效，保持不变。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 700
            }
        }
        '4' { $cfg.LiveLog = -not $cfg.LiveLog }
        '5' { $cfg.VodDanmaku = -not $cfg.VodDanmaku }
        '6' { $cfg.VodSubtitle = -not $cfg.VodSubtitle }
        '7' {
            Write-Host "  常见值：bv*+ba/b（最高画质视频+音频）、bv*（仅视频）；留空 = bv*+ba/b"
            $v = Read-Host "  新的默认流格式（回车恢复默认）"
            if ($v) { $cfg.VodFormat = $v.Trim() } else { $cfg.VodFormat = "bv*+ba/b" }
        }
        '8' {
            $v = Read-Host "  视频缓存上限 MB（当前 $($cfg.VodCacheMB)，0 = 按视频大小自适应）"
            $n = [int64]0
            if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 0) {
                $cfg.VodCacheMB = $n
            } else {
                Write-Host "  输入无效，保持不变。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 700
            }
        }
        's' {
            Save-Cfg $cfg
            Write-Host ""
            Write-Host "已保存到 $cfgPath" -ForegroundColor Green
            $running = $false
        }
        'r' {
            $cfg = New-DefaultCfg
            Write-Host "已恢复默认值，按 s 保存后生效。" -ForegroundColor Yellow
            Start-Sleep -Milliseconds 800
        }
        'q' { $running = $false }
    }
}
