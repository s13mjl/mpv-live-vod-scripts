# 所有路径都相对脚本所在目录，整个文件夹搬走也能直接用
# 脚本可以放在 mpv 目录下的子文件夹里：优先用上一级目录（mpv.exe 所在处）的资源，
# 找不到就退回脚本自身目录，两种情况都能直接运行
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$rootDir = Split-Path -Parent $scriptDir
if (-not (Test-Path (Join-Path $rootDir "mpv.exe"))) { $rootDir = $scriptDir }
$mpv = Join-Path $rootDir "mpv.exe"
$ydl = "yt-dlp"
# Cookie 统一放在脚本目录下的 cookies 文件夹
$cookieDir = Join-Path $scriptDir "cookies"
$biliCk = Join-Path $cookieDir "bili_cookies.txt"
$kickCk = Join-Path $cookieDir "kick_cookies.txt"
$douyinCk = Join-Path $cookieDir "douyin_cookies.txt"
$huyaCk = Join-Path $cookieDir "huya_cookies.txt"
$hw = "d3d11va"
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

function Get-PlatformFormat([string]$Platform) {
    # 分平台设置 > 全局 LiveFormat；都为空则由调用处使用平台默认
    $v = switch ($Platform) {
        'bilibili' { $cfg.LiveFormatBilibili }
        'douyin'   { $cfg.LiveFormatDouyin }
        'kick'     { $cfg.LiveFormatKick }
        'huya'     { $cfg.LiveFormatHuya }
    }
    if ($v) { return $v }
    return $cfg.LiveFormat
}

function Refresh-Cookies {
    Write-Host "正在从 Edge 导出 Cookie..." -ForegroundColor Yellow

    # yt-dlp --cookies-from-browser edge 在 Edge 127+ (v20 ABE 加密) 下无法解密 cookie。
    # 改用 xaitax/Chrome-App-Bound-Encryption-Decryption (chromelevator) 注入 msedge.exe
    # 调用 IElevator COM 接口解密 v20 cookie，然后写回 Netscape 格式文件。
    $chromelevator = Join-Path $scriptDir "chromelevator_x64.exe"
    if (-not (Test-Path $chromelevator)) { $chromelevator = Join-Path $rootDir "chromelevator_x64.exe" }
    if (-not (Test-Path $chromelevator)) {
        Write-Host "  找不到 chromelevator_x64.exe！" -ForegroundColor Red
        Write-Host "  请从以下地址下载并放到脚本目录：" -ForegroundColor DarkGray
        Write-Host "  https://github.com/xaitax/Chrome-App-Bound-Encryption-Decryption/releases" -ForegroundColor DarkGray
        Read-Host "按回车返回"
        return
    }

    $edge = Get-Process -Name "msedge" -ErrorAction SilentlyContinue
    if ($edge) {
        Write-Host "  Edge 正在运行，Cookie 数据库可能被锁；脚本不会关闭 Edge。" -ForegroundColor Yellow
        Write-Host "  想提高解密成功率就自己关掉 Edge 再按回车（直接回车则带着锁尝试）。" -ForegroundColor DarkGray
        Read-Host "  按回车继续"
    }

    $outBase = Join-Path $env:TEMP "chromelev_output"
    if (Test-Path $outBase) { Remove-Item $outBase -Recurse -Force }

    Write-Host "  正在解密 Edge cookie (v20 ABE)..." -ForegroundColor Gray
    & $chromelevator -o $outBase edge 2>&1 | ForEach-Object {
        Write-Host "  $_" -ForegroundColor DarkGray
    }

    $cookiesJson = Join-Path $outBase "Edge\Default\cookies.json"
    if (-not (Test-Path $cookiesJson)) {
        Write-Host "  Cookie 解密失败！未找到输出文件。" -ForegroundColor Red
        Read-Host "按回车返回"
        return
    }

    # Cookie 写到脚本目录下的 cookies 文件夹
    if (-not (Test-Path $cookieDir)) { New-Item -ItemType Directory -Path $cookieDir -Force | Out-Null }
    $pyScript = @"
import json, os
with open(r"$cookiesJson", "rb") as f:
    cookies = json.loads(f.read().decode("utf-8", errors="replace"))

targets = {
    "bilibili": (".bilibili.com", ["SESSDATA", "bili_jct", "DedeUserID"]),
    "kick":     (".kick.com",     []),
    "douyin":   (".douyin.com",   []),
    "huya":     (".huya.com",    []),
}

for name, (host_suffix, needed_names) in targets.items():
    matched = [c for c in cookies if c.get("host", "").endswith(host_suffix)]
    if needed_names:
        matched = [c for c in matched if c["name"] in needed_names]
    if not matched:
        continue
    out_path = os.path.join(r"$cookieDir", name + "_cookies.txt")
    lines = ["# Netscape HTTP Cookie File", "# This is a generated file!  Do not edit.", ""]
    for c in matched:
        exp = c.get("expires", 0)
        if exp > 1e15:
            exp = int(exp / 1e6 - 11644473600)
        elif exp > 1e9:
            exp = int(exp)
        else:
            exp = 0
        lines.append("\t".join([
            c["host"],
            "TRUE",
            c.get("path", "/"),
            "TRUE" if c.get("is_secure") else "FALSE",
            str(exp),
            c["name"],
            c.get("value", "")
        ]))
    with open(out_path, "w", encoding="utf-8", newline="") as f:
        f.write("\n".join(lines) + "\n")
    print(f"  {name}: {len(matched)} cookies -> {out_path}")
"@
    $pyScript | python -

    if ($edge -and -not (Get-Process -Name "msedge" -ErrorAction SilentlyContinue)) {
        Write-Host ""
        Write-Host "  Edge 已被关闭，重新打开中..." -ForegroundColor Gray
        Start-Process "msedge"
        Start-Sleep -Seconds 2
    }

    Write-Host "Cookie 刷新完成！" -ForegroundColor Green
    Read-Host "按回车返回"
}

function Get-CookieArgs {
    param($ckFile)
    if (-not (Test-Path $ckFile)) { return @() }
    $first = Get-Content $ckFile -TotalCount 1
    if ($first -match '^# Netscape') {
        return @('--cookies', $ckFile)
    } else {
        $raw = (Get-Content $ckFile -Raw).Trim()
        return @('--add-header', ('Cookie: ' + $raw))
    }
}

function Get-DisplayText {
    # 按控制台显示宽度裁剪并补空格：中文/全角算 2 格，避免行宽超出缓冲区导致换行
    param([string]$Text, [int]$MaxCells)
    $sb = New-Object System.Text.StringBuilder
    $cells = 0
    foreach ($ch in $Text.ToCharArray()) {
        $c = [int]$ch
        $w = 1
        if (($c -ge 0x1100 -and $c -le 0x115F) -or
            ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
            ($c -ge 0xAC00 -and $c -le 0xD7A3) -or
            ($c -ge 0xF900 -and $c -le 0xFAFF) -or
            ($c -ge 0xFE30 -and $c -le 0xFE6F) -or
            ($c -ge 0xFF00 -and $c -le 0xFF60) -or
            ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $w = 2 }
        if ($cells + $w -gt $MaxCells) { break }
        [void]$sb.Append($ch)
        $cells += $w
    }
    if ($cells -lt $MaxCells) { [void]$sb.Append(' ', $MaxCells - $cells) }
    return $sb.ToString()
}

function Select-FormatId {
    param([string[]]$Lines, [string]$DefaultId)

    # 从 yt-dlp -F 的表格里解析出可选 ID
    $items = @()
    foreach ($ln in $Lines) {
        if (-not $ln) { continue }
        if ($ln -match '^\s*(ID\s+EXT|\[|-{3,}|Available formats|WARNING|ERROR)') { continue }
        if ($ln -match '^\s*([0-9A-Za-z][0-9A-Za-z._\-]*)\s+\S+\s') {
            $items += [pscustomobject]@{ Id = $Matches[1]; Text = $ln.Trim() }
        }
    }

    # 解析不出 ID 就退回原来的手动输入
    if ($items.Count -eq 0) {
        $v = Read-Host "Format id (Enter=$DefaultId)"
        if (-not $v) { return $DefaultId }
        return $v.Trim()
    }

    # 默认停在 source-4 / best 上，直接回车就是它
    $idx = 0
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Id -eq $DefaultId) { $idx = $i; break }
    }

    $width = 100
    try { $width = [Math]::Max(40, [Console]::BufferWidth - 1) } catch { }

    # 预留两行：上面一行显示当前格式，下面一行显示操作提示
    $selRow = 0
    try {
        Write-Host ""
        Write-Host ""
        $selRow = [Console]::CursorTop - 2
    } catch {
        $v = Read-Host "Format id (Enter=$DefaultId, 可选: $($items.Id -join ', '))"
        if (-not $v) { return $DefaultId }
        return $v.Trim()
    }

    $manual = ''
    $redraw = {
        $it = $items[$idx]
        $line = "  [{0}/{1}] {2}" -f ($idx + 1), $items.Count, $it.Text
        if ($manual) { $line += "    手动输入: $manual" }
        [Console]::SetCursorPosition(0, $selRow)
        Write-Host (Get-DisplayText $line $width) -ForegroundColor Black -BackgroundColor Cyan -NoNewline

        [Console]::SetCursorPosition(0, $selRow + 1)
        $hint = "  ↑↓ 切换格式，Enter 确认（直接回车=默认 $DefaultId）；也可直接敲 ID；Esc 取消"
        Write-Host (Get-DisplayText $hint $width) -ForegroundColor DarkGray -NoNewline
    }

    try { [Console]::CursorVisible = $false } catch { }
    try {
        while ($true) {
            & $redraw
            $k = [Console]::ReadKey($true)
            if ($k.Modifiers -band [ConsoleModifiers]::Control) { return $DefaultId }
            switch ($k.Key) {
                'UpArrow'   { if ($idx -gt 0) { $idx-- } else { $idx = $items.Count - 1 }; $manual = '' }
                'DownArrow' { if ($idx -lt $items.Count - 1) { $idx++ } else { $idx = 0 }; $manual = '' }
                'Enter'     { if ($manual) { return $manual } else { return $items[$idx].Id } }
                'Escape'    { $manual = '' }
                'Backspace' { if ($manual) { $manual = $manual.Substring(0, $manual.Length - 1) } }
                default {
                    $ch = $k.KeyChar
                    if ($ch -and [int]$ch -ge 32) { $manual += $ch }
                }
            }
        }
    } catch {
        # 宿主不支持 ReadKey（如重定向输入）时退回手动输入
        $v = Read-Host "Format id (Enter=$DefaultId)"
        if (-not $v) { return $DefaultId }
        return $v.Trim()
    } finally {
        try { [Console]::CursorVisible = $true } catch { }
        try { [Console]::SetCursorPosition(0, $selRow + 2) } catch { }
    }
}

function Get-HuyaLiveStatus {
    param($rid, $ckFile)
    # 接口不认房间别名，先从页面取数字房间号，再查官方状态：ON / OFF / REPLAY
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    $tmp = Join-Path $env:TEMP "live_room.txt"
    try {
        & curl.exe -s -L --compressed --max-time 15 -A $ua -b $ckFile -o $tmp ("https://www.huya.com/" + $rid) 2>$null
        $pg = Get-Content $tmp -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if (-not $pg) { return $null }
        $q = [char]34
        $roomNo = [regex]::Match($pg, ($q + "profileRoom" + $q + ":(\d+)")).Groups[1].Value
        if (-not $roomNo) { $roomNo = "$rid" }
        $api = "https://mp.huya.com/cache.php?m=Live&c=Index&do=profileRoom&roomid=" + $roomNo
        & curl.exe -s --max-time 15 -A $ua -e "https://www.huya.com/" -b $ckFile -o $tmp $api 2>$null
        $js = Get-Content $tmp -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if (-not $js) { return $null }
        return "$((ConvertFrom-Json $js).data.liveStatus)"
    } catch { return $null }
}

function Get-DouyinLiveUrls {
    # yt-dlp 没有抖音直播提取器，会回退到 generic 然后报 Unsupported URL，
    # 所以直接从直播间网页内嵌的 stream_url 里取 FLV / HLS 拉流地址
    param([string]$Room, [string]$CkFile)
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    $tmp = Join-Path $env:TEMP ("douyin_live_" + $PID + ".html")
    $ckArgs = @()
    if ($CkFile -and (Test-Path $CkFile)) { $ckArgs = @("-b", $CkFile) }
    & curl.exe -s -L --compressed --max-time 20 -A $ua @ckArgs -o $tmp ("https://live.douyin.com/" + $Room) 2>$null
    $raw = ""
    if (Test-Path $tmp) { $raw = [System.IO.File]::ReadAllText($tmp, [System.Text.Encoding]::UTF8) }
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    if (-not $raw) { return @() }

    $flv = @{}
    $m = [regex]::Match($raw, '\\"flv_pull_url\\":\{(.*?)\}', 'Singleline')
    if ($m.Success) {
        foreach ($q in [regex]::Matches($m.Groups[1].Value, '\\"([A-Za-z0-9_]+)\\":\\"(.*?)\\"')) {
            $u = $q.Groups[2].Value.Replace('\u0026', '&').Replace('\u003d', '=').Replace('\/', '/').Replace('\"', '"')
            $flv[$q.Groups[1].Value] = $u
        }
    }
    $hls = @{}
    $m2 = [regex]::Match($raw, '\\"hls_pull_url_map\\":\{(.*?)\}', 'Singleline')
    if ($m2.Success) {
        foreach ($q in [regex]::Matches($m2.Groups[1].Value, '\\"([A-Za-z0-9_]+)\\":\\"(.*?)\\"')) {
            $u = $q.Groups[2].Value.Replace('\u0026', '&').Replace('\u003d', '=').Replace('\/', '/').Replace('\"', '"')
            $hls[$q.Groups[1].Value] = $u
        }
    }

    $list = @()
    foreach ($name in @('FULL_HD1', 'HD1', 'SD1', 'SD2', 'SD3')) {
        $hasFlv = $flv.ContainsKey($name)
        $hasHls = $hls.ContainsKey($name)
        if (-not ($hasFlv -or $hasHls)) { continue }
        $u = if ($hasFlv) { $flv[$name] } else { $hls[$name] }
        $hostName = ""
        try { $hostName = ([uri]$u).Host } catch { }
        $list += [pscustomobject]@{ Name = $name; Url = $u; IsFlv = $hasFlv; Host = $hostName }
    }
    return $list
}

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

try {
while ($true) {
    Clear-Host
     Write-Host "=== Live Player ===" -ForegroundColor Cyan
     Write-Host "  1. 哔哩哔哩 (Bilibili)"
     Write-Host "  2. 抖音 (Douyin)"
     Write-Host "  3. Kick"
     Write-Host "  4. 虎牙 (Huya)"
     Write-Host "  5. 刷新 Cookie"
     Write-Host "  q. 退出"
     $choice = Read-Host "选择"

     if ($choice -eq "q") { break }
     if ($choice -eq "5") { Refresh-Cookies; continue }
     if ($choice -eq "1") {
         $platform = "bilibili"
         $prompt = "房间号"
         $ck = $biliCk
     } elseif ($choice -eq "2") {
         $platform = "douyin"
         $prompt = "房间号"
         $ck = $douyinCk
     } elseif ($choice -eq "3") {
         $platform = "kick"
         $prompt = "频道名"
         $ck = $kickCk
     } elseif ($choice -eq "4") {
         $platform = "huya"
         $prompt = "房间号"
         $ck = $huyaCk
     } else {
         continue
     }

    $rid = Read-Host "$prompt (q=返回)"
    if ($rid -eq "q") { continue }
    if (-not $rid) { continue }

        if ($platform -eq "bilibili") {
            $u = "https://live.bilibili.com/$rid"
        } elseif ($platform -eq "douyin") {
            $u = "https://live.douyin.com/$rid"
        } elseif ($platform -eq "huya") {
            $u = "https://www.huya.com/$rid"
        } else {
            $u = "https://kick.com/$rid"
        }

    $fid = $null
    $streamUrl = $null
    $output = @()

    if ($platform -eq "douyin") {
        # 抖音直播：yt-dlp 不支持，直接从直播间页面取拉流地址
        Write-Host "从抖音直播页取流..." -ForegroundColor Gray
        $dy = @(Get-DouyinLiveUrls -Room $rid -CkFile $ck)
        if ($dy.Count -eq 0) {
            Write-Host "取不到抖音拉流地址，可能原因：" -ForegroundColor Red
            Write-Host "  - 主播未开播" -ForegroundColor DarkGray
            Write-Host "  - 房间号不对" -ForegroundColor DarkGray
            Write-Host "  - Cookie 过期（选 5 刷新）" -ForegroundColor DarkGray
            Read-Host "按回车返回"
            continue
        }
        $dyLines = @($dy | ForEach-Object { "{0}  flv  {1}" -f $_.Name, $_.Host })
        $dyDefault = Get-PlatformFormat "douyin"
        if (-not $dyDefault) { $dyDefault = "FULL_HD1" }
        $fid = Select-FormatId -Lines $dyLines -DefaultId $dyDefault
        $picked = $dy | Where-Object { $_.Name -eq $fid } | Select-Object -First 1
        if (-not $picked) { $picked = $dy[0]; $fid = $picked.Name }
        $streamUrl = $picked.Url
        Write-Host ("已选画质: {0}   {1}" -f $fid, $picked.Host) -ForegroundColor Green
    } else {
    Write-Host ""
    Write-Host "Fetching streams..." -ForegroundColor Gray
    $a = @("-F", $u)
    $a += (Get-CookieArgs $ck)
    # yt-dlp 被管道捕获时的编码不稳定（不同版本给 UTF-8，旧版给系统 ANSI/GBK），
    # 这里落盘取原始字节：能按 UTF-8 解就按 UTF-8，否则按 ANSI，中文列才不会乱码
    $fmtOutFile = Join-Path $env:TEMP ("live_fmt_" + $PID + ".txt")
    $fmtErrFile = Join-Path $env:TEMP ("live_fmt_" + $PID + ".err")
    Remove-Item $fmtOutFile, $fmtErrFile -Force -ErrorAction SilentlyContinue
    Start-Process -FilePath $ydl -ArgumentList $a -RedirectStandardOutput $fmtOutFile -RedirectStandardError $fmtErrFile -NoNewWindow -Wait | Out-Null
    $fmtOut = @()
    foreach ($f in @($fmtOutFile, $fmtErrFile)) {
        if (-not (Test-Path $f)) { continue }
        $bytes = [System.IO.File]::ReadAllBytes($f)
        if ($bytes.Length -eq 0) { continue }
        $txt = ""
        try { $txt = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes) }
        catch { $txt = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.ANSICodePage).GetString($bytes) }
        $fmtOut += ($txt -split "`r?`n") | Where-Object { $_.Trim() }
    }
    Remove-Item $fmtOutFile, $fmtErrFile -Force -ErrorAction SilentlyContinue
    $fmtOut | ForEach-Object { Write-Host $_ }

    Write-Host ""
    # 默认格式：分平台设置 > 全局 LiveFormat > 平台默认（B站 source-4，其它 best）
    $platformFid = Get-PlatformFormat $platform
    $defaultFid = if ($platformFid) { $platformFid } elseif ($platform -eq 'bilibili') { 'source-4' } else { 'best' }
    $fid = Select-FormatId -Lines $fmtOut -DefaultId $defaultFid
    Write-Host "已选格式: $fid" -ForegroundColor Green
    if ($platform -eq "huya" -and $fid -match '^3-\d') { $fid = $fid -replace '^3-', '14-'; Write-Host "  (虎牙 3-X 线不稳，已改用同画质 14 线: $fid)" -ForegroundColor DarkGray }

    Write-Host "Getting direct URL..." -ForegroundColor Gray
    $ga = @("-g", "-f", $fid, $u)
    $ga += (Get-CookieArgs $ck)
    $output = (& $ydl $ga 2>&1)
    $streamUrl = ($output | Where-Object { $_ -match "^https?://" } | Select-Object -First 1)

    # 该清晰度不存在时（例如主播只推 720p，没有 14-4）自动回退到最高可用清晰度
    if (-not $streamUrl -and ($platform -eq "huya" -or $platform -eq "bilibili")) {
        Write-Host "  所选清晰度不可用，自动改用最高可用清晰度..." -ForegroundColor Yellow
        $ga2 = @("-g", "-f", "best", $u)
        $ga2 += (Get-CookieArgs $ck)
        $output = (& $ydl $ga2 2>&1)
        $streamUrl = ($output | Where-Object { $_ -match "^https?://" } | Select-Object -First 1)
        if ($streamUrl) { $fid = "best(自动)" }
    }
    }

    $logFile = $null
    $logOk = $false
    if ($cfg.LiveLog) {
        $logFile = Join-Path $rootDir "live_player.log"
        $logLines = @(
            "=== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==="
            "Platform: $platform"
            "Room/Channel: $rid"
            "Format: $fid"
            "ytdl output:"
        ) + @($output) + @("Stream URL: $streamUrl")
        $logText = ($logLines | ForEach-Object { "$_" }) -join "`r`n"

        # 另一个实例若正在播放，它的 Tee-Object 会一直占着 live_player.log；
        # 写不进去就换本实例自己的日志文件，绝不因为日志失败而影响开播
        $logOk = $true
        try {
            [System.IO.File]::WriteAllText($logFile, $logText + "`r`n")
        } catch {
            $logFile = Join-Path $rootDir "live_player_$PID.log"
            try {
                [System.IO.File]::WriteAllText($logFile, $logText + "`r`n")
                Write-Host "live_player.log 被其它实例占用，本次日志写到 $logFile" -ForegroundColor DarkYellow
            } catch {
                $logOk = $false
                Write-Host "日志文件写不了，本次不记录日志（不影响播放）" -ForegroundColor DarkYellow
            }
        }
    }

    if (-not $streamUrl) {
        Write-Host "获取流地址失败！可能原因：" -ForegroundColor Red
        Write-Host "  - 主播未开播" -ForegroundColor DarkGray
        Write-Host "  - Cookie 过期（选 5 刷新）" -ForegroundColor DarkGray
        Write-Host "  - 该房间没有可用流" -ForegroundColor DarkGray
        Write-Host ""
        Write-Host "yt-dlp 输出：" -ForegroundColor DarkGray
        $output | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
        if ($logOk) { Write-Host "日志已保存到 $logFile" -ForegroundColor DarkGray }
        Read-Host "按回车返回"
        continue
    }

    # 虎牙对某些房间（尤其赛事多信号房）只暴露 -imgplus.flv 封面预览流。
    # 播它必然画面卡死、声音继续、随后报错 —— 拦掉，并查官方状态说清到底为什么。
    if ($streamUrl -and $streamUrl -match "imgplus") {
        Write-Host ""
        $liveSt = $null
        if ($platform -eq "huya") { $liveSt = Get-HuyaLiveStatus $rid $ck }
        Write-Host "取不到真实视频流，已跳过（播它会画面卡死、声音继续放）" -ForegroundColor Red
        if ($liveSt -eq "ON") {
            Write-Host "  官方状态：正在直播 (ON)，但虎牙只给了封面预览流。" -ForegroundColor Yellow
            Write-Host "  这类房间（多为赛事多信号直播房）的真实流需播放器签名，yt-dlp 取不到：" -ForegroundColor DarkGray
            Write-Host "    - 新版 yt-dlp (2026.08.30) 同样只能拿到 imgplus，升级无用" -ForegroundColor DarkGray
            Write-Host "    - 改用普通主播房间可正常播放；赛事房建议在浏览器/官方客户端看" -ForegroundColor DarkGray
        } elseif ($liveSt -eq "REPLAY") {
            Write-Host "  官方状态：正在放录像/回放 (REPLAY)，没有实时流。" -ForegroundColor Yellow
        } elseif ($liveSt -eq "OFF") {
            Write-Host "  官方状态：当前未开播 (OFF)。" -ForegroundColor Yellow
        } else {
            Write-Host "  虎牙只返回了封面预览流；可能未开播、回放中，或该房间流受限制。" -ForegroundColor DarkGray
        }
        Read-Host "按回车返回"
        continue
    }

    $cacheMB = [int64]$cfg.LiveCacheMB
    if ($cacheMB -lt 256) { $cacheMB = 256 }
    $cacheBytes = $cacheMB * 1MB
    $backBytes = [Math]::Min([int64]500MB, $cacheBytes)
    Write-Host "Playing..." -ForegroundColor Cyan
    # B 站直播：弹幕转字幕。先准备好字幕文件，mpv 启动时就有字幕轨可重载
    $dmEnabled = ($platform -eq "bilibili") -and [bool]$cfg.LiveDanmaku
    $dmPipe = "lst_mpv_$PID"
    $dmSrt = $null
    $dmDir = $null
    $dmJson = $null
    if ($dmEnabled) {
        $dmDir = Join-Path $env:TEMP ("mpv_live_dm_" + $PID)
        Remove-Item $dmDir -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Path $dmDir -Force | Out-Null
        $dmSrt = Join-Path $dmDir "danmaku_live.srt"
        $dmJson = Join-Path $dmDir "dm.json"
        [System.IO.File]::WriteAllText($dmSrt, "1`r`n00:00:00,000 --> 00:00:00,100`r`n.`r`n`r`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    $mpvLog = Join-Path $env:TEMP ("live_player_mpv_" + $PID + ".log")

    if ($platform -eq "huya") {
        $mpvArgs = @($u, "--hwdec=$hw", "--input-ipc-server=\\.\pipe\$dmPipe", "--cache=yes", "--demuxer-max-bytes=$cacheBytes", "--demuxer-max-back-bytes=$backBytes", "--ytdl-format=$fid", "--ytdl-raw-options=cookies=$ck")
        # 虎牙 CDN 偶发对首次请求返回 403（约 10%），让 ffmpeg 自动重连重试
        $mpvArgs += @("--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_on_http_error=403,reconnect_on_network_error=1,reconnect_delay_max=8,reconnect_max_retries=8")
    } else {
        $mpvArgs = @($streamUrl, "--hwdec=$hw", "--no-ytdl", "--input-ipc-server=\\.\pipe\$dmPipe", "--cache=yes", "--demuxer-max-bytes=$cacheBytes", "--demuxer-max-back-bytes=$backBytes")
        # b 站/Kick/抖音直链同样可能被 CDN 间歇性拒绝，一并启用自动重连
        $mpvArgs += @("--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_on_http_error=403,reconnect_on_network_error=1,reconnect_delay_max=8,reconnect_max_retries=8")
        if ($platform -eq "bilibili") {
            $mpvArgs += @('--http-header-fields=Referer: https://live.bilibili.com/')
        } elseif ($platform -eq "douyin") {
            # 抖音 CDN 校验 UA 和 Referer，缺了会 403（用 --referrer 避免带空格的参数）
            $mpvArgs += @('--referrer=https://live.douyin.com/')
            $mpvArgs += @("--user-agent=Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36")
        }
    }
    if ($cfg.LiveLog) { $mpvArgs += "--log-file=$mpvLog" }
    if ($dmSrt) { $mpvArgs += "--sub-file=$dmSrt" }

    # 日志写到本实例刚创建的那个文件上，不会和别的实例抢同一句柄
    if ($logOk) {
        [System.IO.File]::AppendAllText($logFile, "mpv args: $mpv $($mpvArgs -join ' ')`r`n")
    }
    # 含空格的参数要自己加引号，Start-Process 只做拼接
    $quotedArgs = $mpvArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
    $mpvProc = Start-Process -FilePath $mpv -ArgumentList $quotedArgs -PassThru

    if (-not $dmEnabled) {
        Write-Host ""
        Read-Host "Press Enter"
    } else {
        Write-Host "弹幕将以字幕形式实时显示；按 Esc 停止刷新弹幕（mpv 继续播放）..." -ForegroundColor DarkGray
        $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
        $dmApi = "https://api.live.bilibili.com/xlive/web-room/v1/dM/gethistory?roomid=$rid"
        $ckArgs = @()
        if (Test-Path $ck) { $ckArgs = @("-b", $ck) }
        $seen = @{}
        $cues = New-Object System.Collections.ArrayList
        # 用队列保存新弹幕：上一条显示满 2 秒后，下一条紧接着开始，避免出现空档
        $queue = New-Object System.Collections.Queue
        while ($true) {
            Start-Sleep -Milliseconds 1000
            if ($mpvProc.HasExited) { break }
            # 只有 Esc 才停止刷新；其它按键（含回车）一律读掉丢弃。
            # 之前是"任意键停止"，控制台里一个残留按键就会让弹幕在启动十几秒后莫名中断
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
                            $mid = [string]$m.id_str
                            if (-not $mid) { $mid = "{0}|{1}|{2}" -f $m.nickname, $m.timeline, $m.text }
                            if ($seen.ContainsKey($mid)) { continue }
                            $seen[$mid] = $true
                            $txt = (([string]$m.text) -replace '\s+', ' ').Trim()
                            # 过滤 [xxx] 形式的表情弹幕（可在 settings.ps1 里开关）
                            if ($cfg.LiveFilterEmoticon -and $txt -match '^\[.*\]$') { continue }
                            if ($txt) { $queue.Enqueue($txt) }
                        }
                    }
                }
            } catch { }

            # 单轮出错（IPC 超时、字幕文件被占用等）只跳过这一轮，不能让整个弹幕循环退出
            try {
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
            } catch { }
        }
        if ($dmDir -and (Test-Path $dmDir)) { Remove-Item $dmDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
} catch {
    Write-Host ""
    Write-Host "ERROR: $_" -ForegroundColor Red
    Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
}
Read-Host "Press Enter to exit"
