# play_quick.ps1 — 快速播放直播的公共引擎（不能直接运行）
# 由 settings.ps1 生成的 play_<名字>.ps1 带 -Entry 参数调用；配置和 Cookie 都在脚本目录（上一级）
param([string]$Entry)

# 引擎位于 lib 子目录，脚本目录是它的上一级；再往上一级找 mpv.exe
$libDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$scriptDir = Split-Path -Parent $libDir
$rootDir = Split-Path -Parent $scriptDir
if (-not (Test-Path (Join-Path $rootDir "mpv.exe"))) { $rootDir = $scriptDir }
$mpv = Join-Path $rootDir "mpv.exe"
$ydl = "yt-dlp"
# Cookie 统一放在脚本目录下的 cookies 文件夹
$cookieDir = Join-Path $scriptDir "cookies"
$biliCk = Join-Path $cookieDir "bili_cookies.txt"
if (-not (Test-Path $mpv)) {
    Write-Host "找不到 $mpv，请把脚本放在 mpv.exe 所在目录（或其子目录）里。" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

function Get-Settings {
    # 读取 settings.json（由 settings.ps1 生成）；缺失或损坏时用默认值
    $cfg = [ordered]@{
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
    $path = Join-Path $libDir "settings.json"
    if (Test-Path $path) {
        try {
            $j = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($cfg.Keys)) {
                $v = $j.$k
                if ($null -eq $v) { continue }
                if ($v -is [bool]) { $cfg[$k] = $v }
                elseif ($v -is [int] -or $v -is [long] -or $v -is [double]) { $cfg[$k] = [int64]$v }
                else { $cfg[$k] = "$v" }
            }
        } catch { }
    }
    return [pscustomobject]$cfg
}
$cfg = Get-Settings

# ---- 读取快速播放条目的独立设置 ----
$quickPath = Join-Path $libDir "quick_live.json"
$entries = @{}
if (Test-Path $quickPath) {
    try {
        $obj = Get-Content $quickPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $obj.PSObject.Properties) { $entries[$p.Name] = $p.Value }
    } catch { }
}

if (-not $Entry) {
    Write-Host "缺少条目名：请运行由 settings.ps1 生成的 play_<名字>.ps1，不要直接运行 play_quick.ps1。" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}
$q = $entries[$Entry]
if (-not $q) {
    Write-Host "quick_live.json 里找不到条目 $Entry。" -ForegroundColor Red
    Write-Host "请运行 settings.ps1 的「快速播放直播」重新创建。" -ForegroundColor DarkGray
    Read-Host "按回车退出"
    exit 1
}

$name = if ($q.Name) { "$($q.Name)" } else { $Entry }
$room = "$($q.Room)".Trim()
if ($room -notmatch '^\d+$') {
    Write-Host "房间号无效：$room（应为纯数字）" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}
$platform = if ($q.Platform) { "$($q.Platform)" } else { "bilibili" }
if ($platform -ne "bilibili") {
    Write-Host "当前快速播放只支持 B站（条目平台：$platform）" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

$dmEnabled = if ($null -ne $q.Danmaku) { [bool]$q.Danmaku } else { [bool]$cfg.LiveDanmaku }
$logEnabled = if ($null -ne $q.Log) { [bool]$q.Log } else { [bool]$cfg.LiveLog }
$cacheMB = [int64]$q.CacheMB
if ($cacheMB -le 0) { $cacheMB = [int64]$cfg.LiveCacheMB }
if ($cacheMB -lt 256) { $cacheMB = 256 }

$qFmt = "$($q.Format)"
if ($qFmt) { $fid = $qFmt }
elseif ($cfg.LiveFormatBilibili) { $fid = $cfg.LiveFormatBilibili }
elseif ($cfg.LiveFormat) { $fid = $cfg.LiveFormat }
else { $fid = "source-4" }

$hw = "d3d11va"
$u = "https://live.bilibili.com/$room"

Write-Host "正在获取 $name（房间 $room）的直链 ($fid)..." -ForegroundColor Cyan

$ga = @("-g", "-f", $fid, "--cookies", $biliCk, $u)
$output = (& $ydl $ga 2>&1)
$streamUrl = ($output | Where-Object { $_ -match "^https?://" } | Select-Object -First 1)

if (-not $streamUrl) {
    Write-Host "$fid 不可用，自动回退 best..." -ForegroundColor Yellow
    $ga2 = @("-g", "-f", "best", "--cookies", $biliCk, $u)
    $output = (& $ydl $ga2 2>&1)
    $streamUrl = ($output | Where-Object { $_ -match "^https?://" } | Select-Object -First 1)
    if ($streamUrl) { $fid = "best(自动)" }
}

if (-not $streamUrl) {
    Write-Host "获取流地址失败！可能未开播或 Cookie 过期。" -ForegroundColor Red
    $output | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
    Read-Host "按回车退出"
    exit 1
}

Write-Host "直链: $streamUrl" -ForegroundColor Gray
Write-Host "画质: $fid" -ForegroundColor Green

# ---- 直播弹幕转字幕：轮询弹幕接口，按播放进度写 SRT，再让 mpv 重载 ----
$dmPipe = "lst_mpv_$PID"
$dmDir = Join-Path $env:TEMP ("mpv_live_dm_" + $PID)
Remove-Item $dmDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $dmDir -Force | Out-Null
$dmSrt = Join-Path $dmDir "danmaku_live.srt"
$dmJson = Join-Path $dmDir "dm.json"
# 先写一条占位 cue，保证 mpv 启动时就有字幕轨可重载
[System.IO.File]::WriteAllText($dmSrt, "1`r`n00:00:00,000 --> 00:00:00,100`r`n.`r`n`r`n", (New-Object System.Text.UTF8Encoding($false)))

function Format-SrtTime([double]$Sec) {
    # 注意：[int]$ts.TotalHours 是四舍五入（58 分钟会被算成 1 小时），必须用整数毫秒做截断
    $totalMs = [int64][Math]::Round($Sec * 1000)
    if ($totalMs -lt 0) { $totalMs = 0 }
    $h = [int][Math]::Floor($totalMs / 3600000)
    $m = [int][Math]::Floor(($totalMs % 3600000) / 60000)
    $s = [int][Math]::Floor(($totalMs % 60000) / 1000)
    $ms = [int]($totalMs % 1000)
    return ("{0:00}:{1:00}:{2:00},{3:000}" -f $h, $m, $s, $ms)
}

function Write-DanmakuSrt {
    # 每次都按内存中的弹幕列表整份重写：文件内容永远等于这份列表，
    # 不会出现"旧时间线残留 + 新时间线"导致的同一条弹幕重复/重叠
    param($Cues, [string]$Path)
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    foreach ($c in $Cues) {
        $i++
        [void]$sb.AppendLine("$i")
        [void]$sb.AppendLine((Format-SrtTime $c.S) + " --> " + (Format-SrtTime $c.E))
        [void]$sb.AppendLine($c.T)
        [void]$sb.AppendLine()
    }
    if ($i -eq 0) {
        # 空列表也要有合法字幕，否则 mpv 会认为字幕轨无效
        [void]$sb.AppendLine("1")
        [void]$sb.AppendLine("00:00:00,000 --> 00:00:00,100")
        [void]$sb.AppendLine(".")
        [void]$sb.AppendLine()
    }
    [System.IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-MpvIpc([string]$Json, [string]$PipeName) {
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream(".", $PipeName)
    try { $pipe.Connect(800) } catch { $pipe.Dispose(); return $null }
    $sw = New-Object System.IO.StreamWriter($pipe)
    $sr = New-Object System.IO.StreamReader($pipe)
    $sw.WriteLine($Json)
    $sw.Flush()
    $res = $null
    $deadline = (Get-Date).AddMilliseconds(800)
    while ((Get-Date) -lt $deadline) {
        $line = $sr.ReadLine()
        if ($null -eq $line) { break }
        $o = $line | ConvertFrom-Json
        if ($o.request_id -eq 1) { $res = $o; break }
    }
    $pipe.Dispose()
    return $res
}

Write-Host "正在打开 mpv..." -ForegroundColor Cyan

$cacheBytes = $cacheMB * 1MB
$backBytes = [Math]::Min([int64]500MB, $cacheBytes)

$mpvArgs = @(
    $streamUrl,
    "--hwdec=$hw",
    "--no-ytdl",
    "--input-ipc-server=\\.\pipe\$dmPipe",
    "--cache=yes",
    "--demuxer-max-bytes=$cacheBytes",
    "--demuxer-max-back-bytes=$backBytes",
    "--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_on_http_error=403,reconnect_on_network_error=1,reconnect_delay_max=8,reconnect_max_retries=8",
    '--http-header-fields=Referer: https://live.bilibili.com/'
)
if ($dmEnabled) { $mpvArgs += "--sub-file=$dmSrt" }
if ($logEnabled) { $mpvArgs += "--log-file=$(Join-Path $env:TEMP ("live_player_mpv_" + $PID + ".log"))" }

# 已有播放器在跑时不打扰它（不关任何进程），只是提醒一句
$running = Get-Process -Name mpv -ErrorAction SilentlyContinue
if ($running) {
    Write-Host "已有 mpv 在运行 (PID $($running.Id -join ', '))，本次会再开一个窗口。" -ForegroundColor Yellow
}

# 日志（写在 mpv.exe 所在目录；可在 settings.ps1 的快速播放设置里关闭）
$logFile = $null
if ($logEnabled) {
    $logFile = Join-Path $rootDir "live_player.log"
    $header = @(
        "=== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
        "Quick: $name ($Entry)"
        "Platform: bilibili"
        "Room: $room"
        "Format: $fid"
        "Stream URL: $streamUrl"
        "mpv args: $mpv $($mpvArgs -join ' ')"
    ) -join "`r`n"
    try {
        [System.IO.File]::WriteAllText($logFile, $header + "`r`n")
    } catch {
        # 主日志被别的实例占着：换本实例自己的日志，别让这次运行一点记录都不留
        $logFile = Join-Path $rootDir "live_player_$PID.log"
        try {
            [System.IO.File]::WriteAllText($logFile, $header + "`r`n")
            Write-Host "live_player.log 被其它实例占用，本次日志写到 $logFile" -ForegroundColor DarkYellow
        } catch {
            Write-Host "日志文件写不了，本次不记录日志（不影响播放）" -ForegroundColor DarkYellow
        }
    }
}

# 含空格的参数要自己加引号，Start-Process 只做拼接
$quotedArgs = $mpvArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
$mpvProc = Start-Process -FilePath $mpv -ArgumentList $quotedArgs -PassThru

if ($dmEnabled) {
    Write-Host "弹幕将以字幕形式实时显示；按 Esc 停止刷新弹幕（mpv 继续播放）..." -ForegroundColor DarkGray
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    $dmApi = "https://api.live.bilibili.com/xlive/web-room/v1/dM/gethistory?roomid=$room"
    $ckArgs = @()
    if (Test-Path $biliCk) { $ckArgs = @("-b", $biliCk) }

    $seen = @{}
    $cues = New-Object System.Collections.ArrayList
    # 用队列保存新弹幕：上一条显示满 2 秒后，下一条紧接着开始，避免出现空档
    $queue = New-Object System.Collections.Queue
    while ($true) {
        Start-Sleep -Milliseconds 1000
        if ($mpvProc.HasExited) { break }
        $keyPressed = $false
        try { $keyPressed = [Console]::KeyAvailable } catch { }
        if ($keyPressed) {
            $k = $null
            try { $k = [Console]::ReadKey($true) } catch { }
            if ($k -and $k.Key -eq [ConsoleKey]::Escape) { break }
        }

        # 拉最新一批弹幕，只保留没见过的
        try {
            & curl.exe -s --max-time 5 -A $ua -e "https://live.bilibili.com/" @ckArgs -o $dmJson $dmApi 2>$null
            if (Test-Path $dmJson) {
                $j = [System.IO.File]::ReadAllText($dmJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($j.code -eq 0) {
                    foreach ($m in @($j.data.room)) {
                        $id = [string]$m.id_str
                        if (-not $id) { $id = "{0}|{1}|{2}" -f $m.nickname, $m.timeline, $m.text }
                        if ($seen.ContainsKey($id)) { continue }
                        $seen[$id] = $true
                        $txt = (([string]$m.text) -replace '\s+', ' ').Trim()
                        # 过滤 [xxx] 形式的表情弹幕（可在 settings.ps1 里开关）
                        if ($cfg.LiveFilterEmoticon -and $txt -match '^\[.*\]$') { continue }
                        if ($txt) { $queue.Enqueue($txt) }
                    }
                }
            }
        } catch { }

        # 每轮都取一次播放位置：既用于写入弹幕，也用于发现用户拖动了进度条
        $r = Invoke-MpvIpc '{"command":["get_property","time-pos"],"request_id":1}' $dmPipe
        $pos = $null
        if ($r -and $r.error -eq "success") { $pos = [double]$r.data }

        if ($null -ne $pos -and $queue.Count -gt 0) {
            # 弹幕对应的是"此刻直播画面"的内容，而播放器通常落后直播边缘（缓存、暂停、拖动都会改变滞后量）。
            # 所以要把字幕安排在"直播边缘时刻"(demuxer-cache-time)，等画播到那里再显示；
            # 若按当前播放位置写，字幕就会提前一个滞后量，一快进/回退就会整体错位。
            $edge = $null
            $ec = Invoke-MpvIpc '{"command":["get_property","demuxer-cache-time"],"request_id":1}' $dmPipe
            if ($ec -and $ec.error -eq "success") { $edge = [double]$ec.data }
            $slot = if ($null -ne $edge -and $edge -gt $pos) { $edge } else { $pos }
            # 每一条显示 2 秒，下一条从上一个人结束的时刻开始，中间不留空隙
            $start = $slot
            if ($cues.Count -gt 0) {
                $lastEnd = [double]$cues[$cues.Count - 1].E
                if ($lastEnd -gt $start) { $start = $lastEnd }
            }
            while ($queue.Count -gt 0) {
                $text = [string]$queue.Dequeue()
                [void]$cues.Add([pscustomobject]@{ S = $start; E = $start + 2; T = $text })
                $start += 2
            }
            Write-DanmakuSrt -Cues $cues -Path $dmSrt
            Invoke-MpvIpc '{"command":["sub-reload"],"request_id":1}' $dmPipe | Out-Null
        }
    }

    if (Test-Path $dmDir) { Remove-Item $dmDir -Recurse -Force -ErrorAction SilentlyContinue }
} else {
    # 不加载弹幕时仍然等播完再退出（不关闭任何进程）
    $mpvProc.WaitForExit()
    if (Test-Path $dmDir) { Remove-Item $dmDir -Recurse -Force -ErrorAction SilentlyContinue }
}
