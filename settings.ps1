# settings.ps1 — 调整播放脚本的默认行为
# 设置保存在同目录的 settings.json；play_live.ps1 / play_259.ps1 / play_vod.ps1 启动时读取

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$cfgPath = Join-Path $scriptDir "settings.json"

$platformList = @(
    [pscustomobject]@{ Key = 'LiveFormatBilibili'; Name = 'B站 (Bilibili)'; Default = 'source-4' }
    [pscustomobject]@{ Key = 'LiveFormatDouyin';   Name = '抖音 (Douyin)';   Default = 'FULL_HD1' }
    [pscustomobject]@{ Key = 'LiveFormatKick';     Name = 'Kick';           Default = 'best' }
    [pscustomobject]@{ Key = 'LiveFormatHuya';     Name = '虎牙 (Huya)';    Default = 'best' }
)

function New-DefaultCfg {
    return [ordered]@{
        LiveDanmaku         = $true
        LiveFormat          = ""
        LiveFormatBilibili  = ""
        LiveFormatDouyin    = ""
        LiveFormatKick      = ""
        LiveFormatHuya      = ""
        LiveCacheMB         = 6144
        LiveLog             = $true
        VodDanmaku          = $true
        VodSubtitle         = $true
        VodFormat           = "bv*+ba/b"
        VodCacheMB          = 0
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
function Show-VodFmt($v) { if ($v) { $v } else { "bv*+ba/b" } }
function Show-VodCache($v) { if ([int64]$v -le 0) { "0（按视频大小自适应）" } else { "$v MB" } }

function Show-GlobalLiveFmt {
    if ($cfg.LiveFormat) { return $cfg.LiveFormat }
    return "留空（B站 source-4，其它 best）"
}

function Show-PlatformFmt($Key, $Default) {
    $v = $cfg[$Key]
    if ($v) { return "$v（单独设置）" }
    if ($cfg.LiveFormat) { return "$($cfg.LiveFormat)（跟随全局）" }
    return "$Default（平台默认）"
}

function Edit-PlatformFormats {
    while ($true) {
        Clear-Host
        Write-Host "=== 分平台默认流格式 ===" -ForegroundColor Cyan
        for ($i = 0; $i -lt $platformList.Count; $i++) {
            $p = $platformList[$i]
            Write-Host ("  {0}. {1,-16} [{2}]" -f ($i + 1), $p.Name, (Show-PlatformFmt $p.Key $p.Default))
        }
        Write-Host ""
        Write-Host "  m. 多选平台，统一设置为同一个值" -ForegroundColor Yellow
        Write-Host "  b. 返回" -ForegroundColor DarkGray
        $c = Read-Host "选择"

        if (-not $c -or $c -eq 'b') { return }

        if ($c -eq 'm') {
            $sel = Read-Host "  选择平台，逗号分隔（如 1,2,4；a=全部）"
            $idx = @()
            if ($sel -match '^(a|all|全部)$') {
                $idx = @(0..($platformList.Count - 1))
            } else {
                foreach ($s in ($sel -split '[,，\s]+')) {
                    $n = 0
                    if ([int]::TryParse($s, [ref]$n) -and $n -ge 1 -and $n -le $platformList.Count) {
                        $idx += ($n - 1)
                    }
                }
                $idx = @($idx | Sort-Object -Unique)
            }
            if ($idx.Count -eq 0) {
                Write-Host "  没有有效的平台序号。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 800
                continue
            }
            $names = ($idx | ForEach-Object { $platformList[$_].Name }) -join '、'
            Write-Host "  将修改：$names"
            $v = Read-Host "  统一设置为（留空 = 清除这些平台的单独设置）"
            foreach ($i in $idx) {
                if ($v) { $cfg[$platformList[$i].Key] = $v.Trim() } else { $cfg[$platformList[$i].Key] = "" }
            }
            Write-Host "  已修改，按 s 保存后生效。" -ForegroundColor Green
            Start-Sleep -Milliseconds 800
            continue
        }

        $n = 0
        if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $platformList.Count) {
            $p = $platformList[$n - 1]
            $v = Read-Host ("  {0} 新的流格式（留空 = 清除单独设置）" -f $p.Name)
            if ($v) { $cfg[$p.Key] = $v.Trim() } else { $cfg[$p.Key] = "" }
            Write-Host "  已修改，按 s 保存后生效。" -ForegroundColor Green
            Start-Sleep -Milliseconds 800
        }
    }
}

$cfg = Get-Cfg
$running = $true
while ($running) {
    Clear-Host
    Write-Host "=== 播放脚本设置 ===" -ForegroundColor Cyan
    Write-Host ("  1. 直播：默认加载弹幕      [{0}]" -f (Show-OnOff $cfg.LiveDanmaku))
    Write-Host ("  2. 直播：全局流格式        [{0}]" -f (Show-GlobalLiveFmt))
    Write-Host "  3. 直播：分平台流格式      (B站 / 抖音 / Kick / 虎牙，可多选统一修改)" -ForegroundColor Yellow
    Write-Host ("  4. 直播：缓存上限          [{0} MB]" -f $cfg.LiveCacheMB)
    Write-Host ("  5. 直播：记录日志          [{0}]" -f (Show-OnOff $cfg.LiveLog))
    Write-Host ("  6. 视频：默认加载弹幕      [{0}]" -f (Show-OnOff $cfg.VodDanmaku))
    Write-Host ("  7. 视频：默认加载字幕      [{0}]" -f (Show-OnOff $cfg.VodSubtitle))
    Write-Host ("  8. 视频：默认流格式        [{0}]" -f (Show-VodFmt $cfg.VodFormat))
    Write-Host ("  9. 视频：缓存上限          [{0}]" -f (Show-VodCache $cfg.VodCacheMB))
    Write-Host ""
    Write-Host "  s. 保存并退出    r. 恢复默认    q. 不保存退出" -ForegroundColor DarkGray
    $choice = Read-Host "选择"

    switch ($choice) {
        '1' { $cfg.LiveDanmaku = -not $cfg.LiveDanmaku }
        '2' {
            Write-Host "  常见值：source-4（B站原画）、best、1080p；留空 = 各平台默认"
            $v = Read-Host "  新的全局流格式（回车保持当前，输入 - 清空）"
            if ($v -eq '-') { $cfg.LiveFormat = "" }
            elseif ($v) { $cfg.LiveFormat = $v.Trim() }
        }
        '3' { Edit-PlatformFormats }
        '4' {
            $v = Read-Host "  直播缓存上限 MB（当前 $($cfg.LiveCacheMB)，最小 256）"
            $n = [int64]0
            if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 256) {
                $cfg.LiveCacheMB = $n
            } else {
                Write-Host "  输入无效，保持不变。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 700
            }
        }
        '5' { $cfg.LiveLog = -not $cfg.LiveLog }
        '6' { $cfg.VodDanmaku = -not $cfg.VodDanmaku }
        '7' { $cfg.VodSubtitle = -not $cfg.VodSubtitle }
        '8' {
            Write-Host "  常见值：bv*+ba/b（最高画质视频+音频）、bv*（仅视频）；留空 = bv*+ba/b"
            $v = Read-Host "  新的默认流格式（回车恢复默认）"
            if ($v) { $cfg.VodFormat = $v.Trim() } else { $cfg.VodFormat = "bv*+ba/b" }
        }
        '9' {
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
