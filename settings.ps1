# settings.ps1 — 调整播放脚本的默认行为
# 设置保存在 lib\settings.json；play_live.ps1 / play_259.ps1 / play_vod.ps1 启动时读取

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$libDir = Join-Path $scriptDir "lib"
if (-not (Test-Path $libDir)) { New-Item -ItemType Directory -Path $libDir -Force | Out-Null }
$cfgPath = Join-Path $libDir "settings.json"
$quickPath = Join-Path $libDir "quick_live.json"

$platformList = @(
    [pscustomobject]@{ Key = 'LiveFormatBilibili'; Name = 'B站 (Bilibili)'; Default = 'source-4' }
    [pscustomobject]@{ Key = 'LiveFormatDouyin';   Name = '抖音 (Douyin)';   Default = 'FULL_HD1' }
    [pscustomobject]@{ Key = 'LiveFormatKick';     Name = 'Kick';           Default = 'best' }
    [pscustomobject]@{ Key = 'LiveFormatHuya';     Name = '虎牙 (Huya)';    Default = 'best' }
)

function New-DefaultCfg {
    return [ordered]@{
        LiveDanmaku         = $true
        LiveFilterEmoticon  = $false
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

function Parse-OnOff($v) {
    $s = "$v".Trim().ToLower()
    if ($s -match '^(1|on|开|是|true|y|yes)$') { return $true }
    if ($s -match '^(0|off|关|否|false|n|no)$') { return $false }
    return $null
}

function Get-QuickEntries {
    $entries = [ordered]@{}
    if (Test-Path $quickPath) {
        try {
            $obj = Get-Content $quickPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $obj.PSObject.Properties) { $entries[$p.Name] = $p.Value }
        } catch {
            Write-Host "quick_live.json 读取失败，已按空列表处理。" -ForegroundColor Yellow
        }
    }
    return $entries
}

function Save-QuickEntries($entries) {
    $json = $entries | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($quickPath, $json + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
}

function Get-QuickCache($q) {
    $v = [int64]$q.CacheMB
    if ($v -le 0) { return [int64]$cfg.LiveCacheMB }
    return $v
}

function Get-QuickDanmaku($q) {
    if ($null -ne $q.Danmaku) { return [bool]$q.Danmaku }
    return [bool]$cfg.LiveDanmaku
}

function Get-QuickLog($q) {
    if ($null -ne $q.Log) { return [bool]$q.Log }
    return [bool]$cfg.LiveLog
}

function Get-QuickFormat($q) {
    if ($q.Format) { return "$($q.Format)" }
    if ($cfg.LiveFormatBilibili) { return $cfg.LiveFormatBilibili }
    if ($cfg.LiveFormat) { return $cfg.LiveFormat }
    return "source-4"
}

function Add-GitExclude([string]$FileName) {
    # 快速播放脚本是个人脚本，写进本地 .git/info/exclude，避免误提交
    $gitDir = Join-Path $scriptDir ".git"
    if (-not (Test-Path $gitDir)) { return }
    $infoDir = Join-Path $gitDir "info"
    if (-not (Test-Path $infoDir)) { New-Item -ItemType Directory -Path $infoDir -Force | Out-Null }
    $ex = Join-Path $infoDir "exclude"
    $line = "/" + $FileName
    $text = ""
    if (Test-Path $ex) { $text = Get-Content $ex -Raw -ErrorAction SilentlyContinue }
    if ($text -and $text.Contains($line)) { return }
    [System.IO.File]::AppendAllText($ex, $line + "`r`n")
}

function New-QuickScript {
    Clear-Host
    Write-Host "=== 新建快速播放直播（B站）===" -ForegroundColor Cyan
    $name = Read-Host "给脚本起个名字（如 259、主播名）"
    if (-not $name -or -not $name.Trim()) { return }
    $name = $name.Trim()
    $safe = ($name -replace '[^\w\-]+', '_').Trim('_')
    if (-not $safe) {
        Write-Host "名字无效。" -ForegroundColor Red
        Read-Host "按回车返回"
        return
    }
    $entryKey = "play_$safe"
    $file = Join-Path $scriptDir ($entryKey + ".ps1")
    if ($entryKey -in @('play_live', 'play_vod', 'play_quick') -or (Test-Path $file) -or $quickEntries.Contains($entryKey)) {
        Write-Host "已存在 $entryKey.ps1，请换个名字。" -ForegroundColor Red
        Read-Host "按回车返回"
        return
    }
    $room = (Read-Host "B站直播间号（纯数字）").Trim()
    if ($room -notmatch '^\d+$') {
        Write-Host "房间号无效，应为纯数字。" -ForegroundColor Red
        Read-Host "按回车返回"
        return
    }

    $quickEntries[$entryKey] = [pscustomobject]@{
        Name     = $name
        Platform = "bilibili"
        Room     = $room
        CacheMB  = [int64]$cfg.LiveCacheMB
        Danmaku  = [bool]$cfg.LiveDanmaku
        Format   = [string]$cfg.LiveFormatBilibili
        Log      = [bool]$cfg.LiveLog
    }
    Save-QuickEntries $quickEntries

    $template = @'
# 快速播放直播：__NAME__（B站 房间 __ROOM__）
# 由 settings.ps1 生成；修改设置请运行 settings.ps1
$engine = Join-Path $PSScriptRoot "lib\play_quick.ps1"
if (-not (Test-Path $engine)) {
    Write-Host "找不到 lib\play_quick.ps1（快速播放引擎），请把它放回原位置。" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}
& $engine -Entry "__ENTRY__"
'@
    $content = $template.Replace('__NAME__', $name).Replace('__ROOM__', $room).Replace('__ENTRY__', $entryKey)
    [System.IO.File]::WriteAllText($file, $content, (New-Object System.Text.UTF8Encoding($true)))
    Add-GitExclude ($entryKey + ".ps1")

    Write-Host ""
    Write-Host "已创建：$file" -ForegroundColor Green
    Write-Host "双击它即可播放；设置可在本菜单里继续调整。" -ForegroundColor DarkGray
    Read-Host "按回车返回"
}

function Edit-QuickEntry($Key) {
    while ($true) {
        $q = $quickEntries[$Key]
        if (-not $q) { return }
        Clear-Host
        Write-Host ("=== {0}（B站 房间 {1}）===" -f $q.Name, $q.Room) -ForegroundColor Cyan
        Write-Host ("  1. 缓存上限   [{0} MB]" -f (Get-QuickCache $q))
        Write-Host ("  2. 加载弹幕   [{0}]" -f (Show-OnOff (Get-QuickDanmaku $q)))
        Write-Host ("  3. 流格式     [{0}]" -f (Get-QuickFormat $q))
        Write-Host ("  4. 记录日志   [{0}]" -f (Show-OnOff (Get-QuickLog $q)))
        Write-Host "  d. 删除这个快速脚本" -ForegroundColor DarkGray
        Write-Host "  b. 返回" -ForegroundColor DarkGray
        $c = Read-Host "选择"
        if (-not $c -or $c -eq 'b') { return }

        switch ($c) {
            '1' {
                $v = Read-Host "  缓存上限 MB（当前生效 $((Get-QuickCache $q))，0 = 跟随全局 $($cfg.LiveCacheMB)）"
                $n = [int64]0
                if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 0) {
                    $q.CacheMB = $n
                    Save-QuickEntries $quickEntries
                }
            }
            '2' {
                $q.Danmaku = -not (Get-QuickDanmaku $q)
                Save-QuickEntries $quickEntries
            }
            '3' {
                $v = Read-Host "  流格式（留空 = 跟随全局）"
                if ($v) { $q.Format = $v.Trim() } else { $q.Format = "" }
                Save-QuickEntries $quickEntries
            }
            '4' {
                $q.Log = -not (Get-QuickLog $q)
                Save-QuickEntries $quickEntries
            }
            'd' {
                $ok = Read-Host "  确认删除 $Key.ps1？输入 y 确认"
                if ($ok -match '^(y|yes|是)$') {
                    $f = Join-Path $scriptDir ($Key + ".ps1")
                    if (Test-Path $f) { Remove-Item $f -Force }
                    $quickEntries.Remove($Key)
                    Save-QuickEntries $quickEntries
                    Write-Host "  已删除。" -ForegroundColor Green
                    Start-Sleep -Milliseconds 600
                    return
                }
            }
        }
    }
}

function BatchEditQuick {
    $keys = @($quickEntries.Keys)
    if ($keys.Count -eq 0) {
        Write-Host "还没有快速播放脚本，先按 n 新建一个。" -ForegroundColor Yellow
        Start-Sleep -Milliseconds 900
        return
    }
    Clear-Host
    Write-Host "=== 批量修改快速播放脚本 ===" -ForegroundColor Cyan
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $q = $quickEntries[$keys[$i]]
        Write-Host ("  {0}. {1}  房间 {2}" -f ($i + 1), $q.Name, $q.Room)
    }
    $sel = Read-Host "选择脚本（如 1,3；a=全部）"
    $idx = @()
    if ($sel -match '^(a|all|全部)$') {
        $idx = @(0..($keys.Count - 1))
    } else {
        foreach ($s in ($sel -split '[,，\s]+')) {
            $n = 0
            if ([int]::TryParse($s, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) { $idx += ($n - 1) }
        }
        $idx = @($idx | Sort-Object -Unique)
    }
    if ($idx.Count -eq 0) {
        Write-Host "没有有效的脚本序号。" -ForegroundColor Yellow
        Start-Sleep -Milliseconds 800
        return
    }

    Write-Host ""
    Write-Host "  1. 缓存上限   2. 加载弹幕   3. 流格式   4. 记录日志"
    $what = Read-Host "要统一修改哪一项"

    switch ($what) {
        '1' {
            $v = Read-Host "  统一缓存上限 MB（0 = 跟随全局 $($cfg.LiveCacheMB)）"
            $n = [int64]0
            if (-not $v -or -not [int64]::TryParse($v, [ref]$n) -or $n -lt 0) { return }
            foreach ($i in $idx) { $quickEntries[$keys[$i]].CacheMB = $n }
        }
        '2' {
            $on = Parse-OnOff (Read-Host "  统一加载弹幕？(on/off)")
            if ($null -eq $on) { return }
            foreach ($i in $idx) { $quickEntries[$keys[$i]].Danmaku = $on }
        }
        '3' {
            $v = Read-Host "  统一流格式（留空 = 跟随全局）"
            foreach ($i in $idx) {
                if ($v) { $quickEntries[$keys[$i]].Format = $v.Trim() } else { $quickEntries[$keys[$i]].Format = "" }
            }
        }
        '4' {
            $on = Parse-OnOff (Read-Host "  统一记录日志？(on/off)")
            if ($null -eq $on) { return }
            foreach ($i in $idx) { $quickEntries[$keys[$i]].Log = $on }
        }
        default { return }
    }

    Save-QuickEntries $quickEntries
    Write-Host "已修改 $($idx.Count) 个快速播放脚本。" -ForegroundColor Green
    Start-Sleep -Milliseconds 800
}

function Show-QuickLiveMenu {
    while ($true) {
        Clear-Host
        Write-Host "=== 快速播放直播（B站）===" -ForegroundColor Cyan
        $keys = @($quickEntries.Keys)
        if ($keys.Count -eq 0) {
            Write-Host "  （还没有快速播放脚本）" -ForegroundColor DarkGray
        } else {
            for ($i = 0; $i -lt $keys.Count; $i++) {
                $q = $quickEntries[$keys[$i]]
                $fmt = Get-QuickFormat $q
                Write-Host ("  {0}. {1}  房间 {2}  [缓存 {3} MB / 弹幕 {4} / 日志 {5} / 流 {6}]" -f `
                    ($i + 1), $q.Name, $q.Room, (Get-QuickCache $q), (Show-OnOff (Get-QuickDanmaku $q)), (Show-OnOff (Get-QuickLog $q)), $fmt)
            }
        }
        Write-Host ""
        Write-Host "  n. 新建快速播放脚本" -ForegroundColor Yellow
        Write-Host "  m. 多选脚本，统一修改同一个设置" -ForegroundColor Yellow
        Write-Host "  b. 返回" -ForegroundColor DarkGray
        $c = Read-Host "选择"
        if (-not $c -or $c -eq 'b') { return }
        if ($c -eq 'n') { New-QuickScript; continue }
        if ($c -eq 'm') { BatchEditQuick; continue }
        $n = 0
        if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) {
            Edit-QuickEntry $keys[$n - 1]
        }
    }
}

$cfg = Get-Cfg
$quickEntries = Get-QuickEntries
$running = $true
while ($running) {
    Clear-Host
    Write-Host "=== 播放脚本设置 ===" -ForegroundColor Cyan
    Write-Host ("  1. 直播：默认加载弹幕      [{0}]" -f (Show-OnOff $cfg.LiveDanmaku))
    Write-Host ("  2. 直播：过滤表情弹幕      [{0}]  （过滤 [xxx] 形式的弹幕）" -f (Show-OnOff $cfg.LiveFilterEmoticon))
    Write-Host ("  3. 直播：全局流格式        [{0}]" -f (Show-GlobalLiveFmt))
    Write-Host "  4. 直播：分平台流格式      (B站 / 抖音 / Kick / 虎牙，可多选统一修改)" -ForegroundColor Yellow
    Write-Host ("  5. 直播：缓存上限          [{0} MB]" -f $cfg.LiveCacheMB)
    Write-Host ("  6. 直播：记录日志          [{0}]" -f (Show-OnOff $cfg.LiveLog))
    Write-Host ("  7. 视频：默认加载弹幕      [{0}]" -f (Show-OnOff $cfg.VodDanmaku))
    Write-Host ("  8. 视频：默认加载字幕      [{0}]" -f (Show-OnOff $cfg.VodSubtitle))
    Write-Host ("  9. 视频：默认流格式        [{0}]" -f (Show-VodFmt $cfg.VodFormat))
    Write-Host (" 10. 视频：缓存上限          [{0}]" -f (Show-VodCache $cfg.VodCacheMB))
    Write-Host (" 11. 快速播放直播（B站）    [已创建 {0} 个]" -f $quickEntries.Count) -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  s. 保存并退出    r. 恢复默认    q. 不保存退出" -ForegroundColor DarkGray
    $choice = Read-Host "选择"

    switch ($choice) {
        '1' { $cfg.LiveDanmaku = -not $cfg.LiveDanmaku }
        '2' { $cfg.LiveFilterEmoticon = -not $cfg.LiveFilterEmoticon }
        '3' {
            Write-Host "  常见值：source-4（B站原画）、best、1080p；留空 = 各平台默认"
            $v = Read-Host "  新的全局流格式（回车保持当前，输入 - 清空）"
            if ($v -eq '-') { $cfg.LiveFormat = "" }
            elseif ($v) { $cfg.LiveFormat = $v.Trim() }
        }
        '4' { Edit-PlatformFormats }
        '5' {
            $v = Read-Host "  直播缓存上限 MB（当前 $($cfg.LiveCacheMB)，最小 256）"
            $n = [int64]0
            if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 256) {
                $cfg.LiveCacheMB = $n
            } else {
                Write-Host "  输入无效，保持不变。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 700
            }
        }
        '6' { $cfg.LiveLog = -not $cfg.LiveLog }
        '7' { $cfg.VodDanmaku = -not $cfg.VodDanmaku }
        '8' { $cfg.VodSubtitle = -not $cfg.VodSubtitle }
        '9' {
            Write-Host "  常见值：bv*+ba/b（最高画质视频+音频）、bv*（仅视频）；留空 = bv*+ba/b"
            $v = Read-Host "  新的默认流格式（回车恢复默认）"
            if ($v) { $cfg.VodFormat = $v.Trim() } else { $cfg.VodFormat = "bv*+ba/b" }
        }
        '10' {
            $v = Read-Host "  视频缓存上限 MB（当前 $($cfg.VodCacheMB)，0 = 按视频大小自适应）"
            $n = [int64]0
            if ($v -and [int64]::TryParse($v, [ref]$n) -and $n -ge 0) {
                $cfg.VodCacheMB = $n
            } else {
                Write-Host "  输入无效，保持不变。" -ForegroundColor Yellow
                Start-Sleep -Milliseconds 700
            }
        }
        '11' { Show-QuickLiveMenu }
        's' {
            Save-Cfg $cfg
            Save-QuickEntries $quickEntries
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
