# play_vod.ps1 — 用 mpv + yt-dlp 播放 B 站视频
# 输入 BV 号 / av 号 / 视频链接，最高画质从头播放，
# 整段视频缓存在内存里（--cache-on-disk=no，全程不写硬盘），可同时开多个窗口
# 脚本可以放在 mpv 目录下的子文件夹里：优先用上一级目录（mpv.exe 所在处）的资源
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$rootDir = Split-Path -Parent $scriptDir
if (-not (Test-Path (Join-Path $rootDir "mpv.exe"))) { $rootDir = $scriptDir }
$mpv = Join-Path $rootDir "mpv.exe"
$ydl = "yt-dlp"
# Cookie 统一放在脚本目录下的 cookies 文件夹
$cookieDir = Join-Path $scriptDir "cookies"
$biliCk = Join-Path $cookieDir "bili_cookies.txt"

function Get-Settings {
    # 读取 settings.json（由 settings.ps1 生成）；缺失或损坏时用默认值
    $cfg = [ordered]@{
        LiveDanmaku = $true
        LiveFormat  = ""
        LiveCacheMB = 6144
        LiveLog     = $true
        VodDanmaku  = $true
        VodSubtitle = $true
        VodFormat   = "bv*+ba/b"
        VodCacheMB  = 0
    }
    $path = Join-Path $scriptDir "lib\settings.json"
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
$vodFormat = if ($cfg.VodFormat) { $cfg.VodFormat } else { "bv*+ba/b" }

$inp = Read-Host "输入 BV 号 / av 号 / 视频链接 (q=退出)"
if (-not $inp) { exit 1 }
$inp = $inp.Trim()
if ($inp -eq "q") { exit 0 }

if ($inp -match "bilibili\.com") {
    $u = $inp
} elseif ($inp -match "^(BV[0-9A-Za-z]+|av\d+)$") {
    $u = "https://www.bilibili.com/video/$inp"
} else {
    Write-Host "输入不像是 B 站号或视频链接。" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}

# 多 P 视频：先查分P列表，只有 1 P 就直接播，多个就让用户选
$bvid = $null
if ($inp -match "(BV[0-9A-Za-z]+)") { $bvid = $Matches[1] }
$aid = $null
if (-not $bvid -and $inp -match "^av(\d+)$") { $aid = $Matches[1] }

$pages = @()
$apiOk = $false
if ($bvid -or $aid) {
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    $ckArg = @()
    if (Test-Path $biliCk) { $ckArg = @("-b", $biliCk) }
    $api = if ($bvid) { "https://api.bilibili.com/x/web-interface/view?bvid=$bvid" } else { "https://api.bilibili.com/x/web-interface/view?aid=$aid" }
    # PowerShell 5 默认按控制台代码页(936)解码外部命令输出，接口是 UTF-8，
    # 不临时切成 UTF-8 的话中文分P标题会变成乱码
    $oldEnc = $null
    try {
        $oldEnc = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    } catch { }
    $resp = (& curl.exe -s -A $ua @ckArg $api 2>$null) | Out-String
    if ($oldEnc) { [Console]::OutputEncoding = $oldEnc }
    $view = $null
    try { $view = $resp | ConvertFrom-Json } catch { }
    if ($view -and $view.code -eq 0) {
        $pages = @($view.data.pages)
        $bvid = $view.data.bvid
        $apiOk = $true
    }
}

if ($pages.Count -gt 1) {
    Write-Host "该视频共 $($pages.Count) 个分P：" -ForegroundColor Yellow
    foreach ($pg in $pages) {
        $pt = if ($pg.part) { $pg.part } else { "P$($pg.page)" }
        Write-Host ("  {0,3}. {1}" -f $pg.page, $pt)
    }
    $defaultP = 1
    if ($inp -match "[?&]p=(\d+)") {
        $defaultP = [int]$Matches[1]
        if ($defaultP -lt 1 -or $defaultP -gt $pages.Count) { $defaultP = 1 }
    }
    $sel = Read-Host "输入分P序号 (回车=$defaultP)"
    if (-not $sel) { $sel = "$defaultP" }
    $n = [int]$defaultP
    if (-not [int]::TryParse($sel, [ref]$n) -or $n -lt 1 -or $n -gt $pages.Count) {
        Write-Host "序号无效，按第 1 P 播放。" -ForegroundColor Yellow
        $n = 1
    }
    $u = "https://www.bilibili.com/video/" + $bvid + "?p=$n"
    Write-Host "已选 P$n" -ForegroundColor Green
} elseif ($apiOk -and $bvid) {
    $u = "https://www.bilibili.com/video/$bvid"
}

$ck = @()
if (Test-Path $biliCk) { $ck = @("--cookies", $biliCk) }

Write-Host "解析最高画质 ($vodFormat)..." -ForegroundColor Cyan
$raw = (& $ydl -j --no-warnings -f $vodFormat @ck $u 2>$null | Out-String)

$videoUrl = $null
$audioUrl = $null
$totalBytes = [int64]0
$info = $null
try { $info = $raw | ConvertFrom-Json } catch { $info = $null }

if ($info) {
    $fmts = @()
    if ($info.requested_formats) { $fmts = @($info.requested_formats) } else { $fmts = @($info) }
    $vf = $fmts | Where-Object { $_.vcodec -and $_.vcodec -ne "none" } | Select-Object -First 1
    $af = $fmts | Where-Object { $_.vcodec -eq "none" -and $_.acodec -and $_.acodec -ne "none" } | Select-Object -First 1
    if ($vf) { $videoUrl = $vf.url }
    if (-not $videoUrl -and $info.url) { $videoUrl = $info.url }
    if ($af) { $audioUrl = $af.url }
    foreach ($f in @($vf, $af)) {
        if (-not $f) { continue }
        if ($f.filesize) { $totalBytes += [int64]$f.filesize }
        elseif ($f.filesize_approx) { $totalBytes += [int64]$f.filesize_approx }
    }
}

# JSON 里没拿到直链时退回 -g（一行视频、一行音频）
if (-not $videoUrl) {
    $lines = @(& $ydl -g --no-warnings -f $vodFormat @ck $u 2>$null | Where-Object { $_ -match "^https?://" })
    if ($lines.Count -ge 1) { $videoUrl = $lines[0] }
    if ($lines.Count -ge 2) { $audioUrl = $lines[1] }
}

if (-not $videoUrl) {
    Write-Host "取不到视频直链：可能需要登录 Cookie、视频受限或已删除。" -ForegroundColor Red
    Write-Host "可先手动跑一次：$ydl -F --cookies $biliCk `"$u`"" -ForegroundColor DarkGray
    Read-Host "按回车退出"
    exit 1
}

# ---- 字幕：有就加载进 mpv，多份时让用户选 ----
function Get-SubtitleLangs {
    param([string]$Url, [string[]]$CookieArgs)
    # yt-dlp 的 -j 输出里没有字幕列表，只能用 --list-subs 拿
    # 它被管道捕获时按系统 ANSI 代码页输出，不切解码中文会乱码
    $oldEnc = $null
    try {
        $oldEnc = [Console]::OutputEncoding
        $ansi = [System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage
        [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding($ansi)
    } catch { }
    $lines = @(& $ydl --list-subs --no-warnings @CookieArgs $Url 2>&1 | ForEach-Object { "$_" })
    if ($oldEnc) { try { [Console]::OutputEncoding = $oldEnc } catch { } }

    $list = @()
    $inTable = $false
    foreach ($ln in $lines) {
        if ($ln -match 'Available subtitles') { $inTable = $true; continue }
        if (-not $inTable) { continue }
        if ($ln -match '^\s*Language\s+Formats') { continue }
        if (-not $ln.Trim()) { continue }
        if ($ln -match '^\s*(\S+)\s+(\S+)') {
            $code = $Matches[1]
            $fmts = $Matches[2]
            # danmaku/xml 是弹幕不是字幕，播不了也看不懂
            if ($code -eq 'danmaku' -or $fmts -notmatch 'srt|vtt|ass|ssa|json') { continue }
            if (@($list | Where-Object { $_.Code -eq $code }).Count -gt 0) { continue }
            $list += [pscustomobject]@{ Code = $code; Formats = $fmts }
        }
    }
    return $list
}

function Get-SubtitleName([string]$Code) {
    if ($Code -match '^ai-zh') { return "中文（AI 自动生成）" }
    if ($Code -match '^zh-Hans|^zh-CN|^zh$') { return "简体中文" }
    if ($Code -match '^zh-Hant|^zh-TW|^zh-HK') { return "繁體中文" }
    if ($Code -match '^en') { return "English" }
    if ($Code -match '^ja') { return "日本語" }
    return $Code
}

# ---- 弹幕 / 字幕：都做成外挂字幕轨，可在 mpv 里用 # 切换 ----
$subDir = Join-Path $env:TEMP ("mpv_sub_" + $PID)
Remove-Item $subDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $subDir -Force | Out-Null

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

function Convert-DanmakuToSrt {
    # 每条弹幕显示 2 秒，并且固定出现在它原本发出的时间点；
    # 落在上一条 2 秒窗口内的弹幕直接跳过（否则一路排队，片尾能落后几十分钟）
    param([string]$XmlPath, [string]$OutPath, [double]$HoldSeconds = 2.0)
    $raw = [System.IO.File]::ReadAllText($XmlPath, [System.Text.Encoding]::UTF8)
    $items = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches($raw, '(?s)<d p="([^"]*)">(.*?)</d>')) {
        $p = $m.Groups[1].Value.Split(',')
        $t = 0.0
        if (-not [double]::TryParse($p[0], [ref]$t)) { continue }
        $text = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
        $text = ($text -replace '\s*[\r\n]+\s*', ' ').Trim()
        if (-not $text) { continue }
        [void]$items.Add([pscustomobject]@{ T = $t; Text = $text })
    }
    if ($items.Count -eq 0) { return 0 }

    $sb = New-Object System.Text.StringBuilder
    $cursor = 0.0
    $idx = 0
    foreach ($it in ($items | Sort-Object T)) {
        if ($it.T -lt $cursor) { continue }
        $start = $it.T
        $end = $start + $HoldSeconds
        $cursor = $end
        $idx++
        [void]$sb.AppendLine("$idx")
        [void]$sb.AppendLine((Format-SrtTime $start) + " --> " + (Format-SrtTime $end))
        [void]$sb.AppendLine($it.Text)
        [void]$sb.AppendLine()
    }
    [System.IO.File]::WriteAllText($OutPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
    return $idx
}

$subFiles = @()

# 1) 弹幕：默认总是加载（可在 settings.json 关闭）
if ($cfg.VodDanmaku) {
    $dmBase = Join-Path $subDir "danmaku"
    $dmArgs = @("--skip-download", "--write-subs", "--sub-langs", "danmaku", "--sub-format", "xml", "-o", $dmBase, "--no-warnings") + $ck + @($u)
    & $ydl @dmArgs 2>&1 | Out-Null
    $dmXml = Get-ChildItem "$dmBase*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($dmXml) {
        $dmSrt = Join-Path $subDir "danmaku.srt"
        $dmCount = Convert-DanmakuToSrt -XmlPath $dmXml.FullName -OutPath $dmSrt
        if ($dmCount -gt 0) {
            $subFiles += $dmSrt
            Write-Host ("弹幕已转为字幕轨：{0} 条，每条显示 2 秒" -f $dmCount) -ForegroundColor Green
        } else {
            Write-Host "该视频没有弹幕，跳过弹幕字幕。" -ForegroundColor DarkGray
        }
    } else {
        Write-Host "取不到弹幕，本次没有弹幕字幕。" -ForegroundColor DarkGray
    }
}

# 2) 视频自带字幕：单份自动加载；多份可选单条或全部
# 必须用 @() 包一层：函数只有 1 条结果时返回的是单个对象，
# 单个对象的 .Count 取不到值，会把"有 1 份字幕"误判成"没有字幕"
$subLangs = @()
if ($cfg.VodSubtitle) { $subLangs = @(Get-SubtitleLangs -Url $u -CookieArgs $ck) }
$chosenList = @()
if ($subLangs.Count -eq 1) {
    $chosenList = @($subLangs[0])
    Write-Host ("发现字幕：" + (Get-SubtitleName $subLangs[0].Code) + " (" + $subLangs[0].Code + ")，将自动加载（与弹幕同时存在）") -ForegroundColor Green
} elseif ($subLangs.Count -gt 1) {
    Write-Host "该视频有 $($subLangs.Count) 份字幕：" -ForegroundColor Yellow
    for ($i = 0; $i -lt $subLangs.Count; $i++) {
        Write-Host ("  {0}. {1} ({2})  [{3}]" -f ($i + 1), (Get-SubtitleName $subLangs[$i].Code), $subLangs[$i].Code, $subLangs[$i].Formats)
    }
    Write-Host "  a. 全部（每份各占一条字幕轨）" -ForegroundColor DarkGray
    $sel = Read-Host "输入序号 (回车=1，a=全部，0=只要弹幕不要字幕)"
    $n = 1
    if ($sel -eq '0') {
        $chosenList = @()
    } elseif ($sel -match '^(a|all|全部)$') {
        $chosenList = $subLangs
    } elseif ($sel -and [int]::TryParse($sel, [ref]$n) -and $n -ge 1 -and $n -le $subLangs.Count) {
        $chosenList = @($subLangs[$n - 1])
    } else {
        $chosenList = @($subLangs[0])
    }
}

foreach ($c in $chosenList) {
    $b = Join-Path $subDir $c.Code
    $dl = @("--skip-download", "--write-subs", "--sub-langs", $c.Code, "--sub-format", "srt", "-o", $b, "--no-warnings") + $ck + @($u)
    & $ydl @dl 2>&1 | Out-Null
    $got = Get-ChildItem "$b.*" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($got) {
        # 重命名成 <语言>.srt，mpv 轨道列表里显示更清楚
        $final = Join-Path $subDir ($c.Code + ".srt")
        if ($got.FullName -ne $final) { Move-Item $got.FullName $final -Force }
        $subFiles += $final
        Write-Host ("字幕已就绪：" + (Split-Path $final -Leaf)) -ForegroundColor Green
    } else {
        Write-Host ("字幕 " + $c.Code + " 下载失败，已跳过。") -ForegroundColor Yellow
    }
}

# 缓存上限按整段视频大小来定，够装下整段即可全部留在内存
if ($totalBytes -gt 0) {
    $cacheBytes = [int64]($totalBytes * 1.1) + 128MB
} else {
    $cacheBytes = 2GB
}
if ($cacheBytes -lt 512MB) { $cacheBytes = 512MB }

# 缓存要占真实内存：开多个播放器时，按"剩余提交内存 ÷ (已有播放器数+1)"封顶，
# 否则后开的实例会把提交量吃满，先开的那个分配失败就停止预读（表现为"不再继续缓存"）
function Get-CacheBudget {
    param([int64]$WantBytes)
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    if (-not $os) { return $WantBytes }
    $freeCommit = [int64]$os.FreeVirtualMemory * 1KB
    $freePhys = [int64]$os.FreePhysicalMemory * 1KB
    $instances = @(Get-Process mpv -ErrorAction SilentlyContinue).Count + 1
    $byCommit = [int64](($freeCommit - 1GB) / $instances)
    $byPhys = [int64](($freePhys - 768MB) / $instances)
    $cap = [Math]::Min($byCommit, $byPhys)
    if ($cap -lt 256MB) { $cap = 256MB }
    if ($WantBytes -gt $cap) { return $cap }
    return $WantBytes
}

$wantBytes = $cacheBytes
# settings.json 里可以给视频缓存设一个固定上限（0 = 按视频大小自适应）
$cfgCap = [int64]$cfg.VodCacheMB * 1MB
if ($cfgCap -gt 0 -and $wantBytes -gt $cfgCap) { $wantBytes = $cfgCap }
$cacheBytes = Get-CacheBudget -WantBytes $wantBytes

if ($totalBytes -gt 0) {
    Write-Host ("视频约 {0:N0} MB，整段缓存上限 {1:N0} MB" -f ($totalBytes / 1MB), ($cacheBytes / 1MB)) -ForegroundColor Green
} else {
    Write-Host ("拿不到文件大小，缓存上限按 {0:N0} MB" -f ($cacheBytes / 1MB)) -ForegroundColor Yellow
}

if ($cacheBytes -lt $wantBytes) {
    $osInfo = Get-CimInstance Win32_OperatingSystem
    $running = @(Get-Process mpv -ErrorAction SilentlyContinue).Count
    Write-Host ("上限由 {0:N0} MB 下调为 {1:N0} MB：空闲物理 {2:N0} MB、剩余提交 {3:N0} MB，已有 {4} 个播放器在跑。" -f `
        ($wantBytes / 1MB), ($cacheBytes / 1MB), ($osInfo.FreePhysicalMemory / 1KB), ($osInfo.FreeVirtualMemory / 1KB), $running) -ForegroundColor Yellow
    Write-Host "这样后开的实例不会抢光内存，先前那个才能继续缓存。" -ForegroundColor DarkGray
}

$mpvArgs = @(
    $videoUrl
    "--hwdec=d3d11va"
    "--no-ytdl"
    "--start=0"
    "--cache=yes"
    "--cache-on-disk=no"
    # 音轨走 --audio-file 外部文件时，向后 seek 会踩 mpv 已知 bug（issue #14729）：
    # 视频按关键帧 seek（落到目标之前），音频按精确位置 seek，两者错位后音频 demuxer
    # 直接 EOF，视频继续播但没声音。--hr-seek=always 让视频也精确 seek，两边对齐。
    "--hr-seek=always"
    "--demuxer-max-bytes=$cacheBytes"
    "--demuxer-max-back-bytes=$cacheBytes"
    "--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_on_http_error=403,reconnect_on_network_error=1,reconnect_delay_max=8,reconnect_max_retries=8"
    '--http-header-fields=Referer: https://www.bilibili.com/'
    "--no-save-position-on-quit"
)
if ($audioUrl) { $mpvArgs += "--audio-file=$audioUrl" }
# 每条字幕/弹幕都是一个独立字幕轨，按加入顺序排在 mpv 的字幕列表里（弹幕在最前，默认选中）
foreach ($sf in $subFiles) { $mpvArgs += "--sub-file=$sf" }

Write-Host "正在打开 mpv..." -ForegroundColor Cyan
# mpv.exe 是 GUI 程序，用 & 调用时 PowerShell 不会等它退出（实测 0.4s 就返回），
# 紧接着执行的"播放结束删字幕"会抢在 mpv 读取之前把文件删掉（表现为没字幕），
# 所以这里必须等 mpv 真正结束。含空格的参数需要自己加引号，Start-Process 只做拼接。
$quotedArgs = $mpvArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
$mpvProc = Start-Process -FilePath $mpv -ArgumentList $quotedArgs -PassThru
$mpvProc.WaitForExit()

# 字幕/弹幕文件只在本次播放期间存在
if (Test-Path $subDir) { Remove-Item $subDir -Recurse -Force -ErrorAction SilentlyContinue }
