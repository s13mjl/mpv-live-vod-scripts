# mpv 直播 / B站 播放脚本

一组 Windows PowerShell 脚本，用 **mpv + yt-dlp** 播放 B站、抖音、Kick、虎牙直播，以及 B站 视频（VOD），并支持把**弹幕实时转成字幕**显示。

## 目录结构

脚本可以放在 `mpv.exe` 所在目录下（任意子文件夹都行），脚本会自动向上找 `mpv.exe`：

```
mpv_good\
├─ mpv.exe                  ← 必需
├─ yt-dlp.exe               ← 必需（或 yt-dlp 在 PATH 里）
├─ bili_cookies.txt         ← 可选，B站 Cookie
├─ douyin_cookies.txt       ← 可选，抖音 Cookie
├─ kick_cookies.txt         ← 可选，Kick Cookie
├─ huya_cookies.txt         ← 可选，虎牙 Cookie
└─ mpv-scripts\             ← 本仓库
   ├─ play_259.ps1
   ├─ bili_live.ps1
   └─ play_vod.ps1
```

## 环境要求

| 依赖 | 说明 |
| --- | --- |
| Windows 10/11 | 脚本使用 PowerShell 5.1（系统自带） |
| [mpv](https://mpv.io/) | `mpv.exe` 放在脚本的上一级目录，或与脚本同目录 |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | 在 PATH 里，或把 `yt-dlp.exe` 放到 mpv 目录 |
| curl.exe | Win10 1803+ 自带，用于请求直播接口 |
| python | 仅“刷新 Cookie”功能需要（`python` 需在 PATH 里） |

脚本**不写绝对路径**，整个 `mpv_good` 文件夹搬到别处也能直接用。

## 脚本说明

### play_259.ps1 — 一键看 B站直播
固定播放 B站 房间 `1883358196` 的原画（`source-4`），取不到时自动回退 `best`。
弹幕会以字幕形式实时出现，每条显示 2 秒。

- 按 **Esc** 停止刷新弹幕（mpv 继续播放，不关进程）
- 直播缓存上限 6 GB（`--demuxer-max-bytes`），可往回拖 2~3 小时；多开时内存不够的实例会攒不满缓存
- 日志写到 `mpv.exe` 所在目录的 `live_player.log`；被占用时改写到 `live_player_<PID>.log`

### bili_live.ps1 — 多平台直播
运行后出现菜单：

```
1. 哔哩哔哩 (Bilibili)
2. 抖音 (Douyin)
3. Kick
4. 虎牙 (Huya)
5. 刷新 Cookie
q. 退出
```

- 输入房间号后列出 yt-dlp 解析到的所有清晰度，用 **↑ / ↓** 选择、回车确认；也可以直接敲格式 ID，Esc 取消
- 抖音直播没有 yt-dlp 提取器，脚本直接从直播页解析 FLV/HLS 拉流地址
- 虎牙赛事房通常只给封面预览流，脚本会提示并跳过（这类房间需要官方播放器签名）
- 弹幕实时转字幕，按 **Esc** 停止刷新弹幕（mpv 继续播放）

### play_vod.ps1 — B站视频
输入 BV 号 / av 号 / 视频链接：

- 自动取最高画质（`bv*+ba/b`），从头播放
- 多 P 视频会列出每个分 P 的标题，输入序号选择
- 整段视频缓存在**内存**里（`--cache-on-disk=no`，不写硬盘）；缓存上限按视频大小自动计算，多开时按剩余内存分配
- 弹幕默认转成字幕轨加载（每条 2 秒，重叠的弹幕自动跳过，不会排队错位）
- 视频自带的字幕：只有一份时自动加载；多份时可选其中一份、全部（`a`）或只要弹幕（`0`）
- 在 mpv 里按 **#** 切换字幕轨，按 **v** 显示/隐藏字幕

## Cookie 说明

B站高画质、部分直播间需要登录 Cookie。脚本读取的是 `mpv.exe` 所在目录（上一级）里的：

```
bili_cookies.txt / douyin_cookies.txt / kick_cookies.txt / huya_cookies.txt
```

- `bili_live.ps1` 的菜单 **5. 刷新 Cookie** 会调用 `chromelevator_x64.exe` 从 Edge 导出 Cookie（Edge 127+ 的 v20 ABE 加密需要它）
- 下载地址：<https://github.com/xaitax/Chrome-App-Bound-Encryption-Decryption/releases>
- Cookie 文件属于敏感信息，**不要提交到仓库**（`.gitignore` 已排除）
- 脚本不会关闭你正在用的浏览器或播放器进程

## 常见问题

- **提示找不到 mpv.exe**：把脚本放到 `mpv.exe` 所在目录或其任意子目录里。
- **取不到直链 / 清晰度不全**：Cookie 过期，先刷新 Cookie；或视频需要大会员。
- **弹幕不显示**：直播弹幕依赖 `curl.exe` 访问 B站接口；未登录也可能拿不到，尝试刷新 Cookie。
- **多开时后面的窗口缓存变小**：这是有意的——按剩余物理内存 / 提交内存平均分配，避免后开的实例把内存吃光导致先开的实例停止预读。
- **中文乱码**：请保持脚本为 UTF-8（带 BOM）编码，不要用记事本另存成 ANSI。

## 免责声明

仅供个人学习与自用，请遵守各平台的服务条款与当地法律法规。脚本不下载、不保存任何视频文件，缓存只在内存中。
