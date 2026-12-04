# mpv 直播 / B站 播放脚本

一组 Windows PowerShell 脚本，用 **mpv + yt-dlp** 播放 B站、抖音、Kick、虎牙直播，以及 B站 视频（VOD），支持把**弹幕实时转成字幕**显示，并可统一调整默认设置。

## 目录结构

`mpv.exe` 所在的文件夹名字随意（例如 `mpv`、`mpv_good`），本仓库放在它下面即可：

```
mpv\                          ← 文件夹名随意
├─ mpv.exe                    ← 必需
├─ yt-dlp.exe                 ← 必需（或 yt-dlp 在 PATH 里）
└─ mpv-scripts\               ← 本仓库
   ├─ play_live.ps1
   ├─ play_vod.ps1
   ├─ lib\
   │  ├─ play_quick.ps1        ← 快速播放直播的公共引擎（不能直接运行）
   │  ├─ settings.json         ← 保存设置后生成
   │  └─ quick_live.json       ← 快速播放脚本的配置（个人，不提交）
   ├─ settings.ps1
   ├─ quick\                  ← 快速播放脚本都放这个文件夹（整个目录不提交）
   │  ├─ play_<名字>.ps1
   │  ├─ play_0259.ps1
   │  └─ play_259.ps1
   ├─ cookies\                 ← Cookie 都放这个文件夹
   │  ├─ bili_cookies.txt
   │  ├─ douyin_cookies.txt
   │  ├─ kick_cookies.txt
   │  └─ huya_cookies.txt
```

脚本会自动向上找 `mpv.exe`：放在 mpv 目录的任意子文件夹里都能运行；直接和 `mpv.exe` 放在一起也可以。
设置和快速脚本的配置（`settings.json`、`quick_live.json`）都放在 `lib` 子目录，快速播放脚本放在 `quick` 子目录，Cookie 放在 `cookies` 子目录，整个文件夹搬走时一起带走。

## 环境要求

| 依赖 | 说明 |
| --- | --- |
| Windows 10/11 | 脚本使用 PowerShell 5.1（系统自带） |
| [mpv](https://mpv.io/) | `mpv.exe` 放在脚本的上一级目录，或与脚本同目录 |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | 在 PATH 里，或把 `yt-dlp.exe` 放到 mpv 目录 |
| curl.exe | Win10 1803+ 自带，用于请求直播接口 |
| python | 仅“刷新 Cookie”功能需要（`python` 需在 PATH 里） |

## settings.ps1 — 统一设置

运行 `settings.ps1`，按数字修改，`s` 保存并退出（写入 `lib\settings.json`）：

| 设置项 | 说明 |
| --- | --- |
| 直播：默认加载弹幕 | 直播时是否把弹幕转成字幕（目前支持 B站） |
| 直播：过滤表情弹幕 | 过滤以 `[` 开头、以 `]` 结尾的 B站直播表情弹幕（默认关） |
| 直播：全局流格式 | 所有平台共用的默认值，如 `source-4`、`best`、`1080p`；留空 = 各平台默认 |
| 直播：分平台流格式 | 分别为 B站 / 抖音 / Kick / 虎牙设置；也可以多选几个平台，统一改成同一个值。优先级：分平台 > 全局 > 平台默认 |
| 直播：缓存上限 | 单个直播实例最多缓存多少 MB（默认 6144 MB） |
| 直播：记录日志 | 是否写 `live_player.log` |
| 视频：默认加载弹幕 | 播放 B站视频时是否默认加载弹幕 |
| 视频：默认加载字幕 | 播放 B站视频时是否默认加载视频自带字幕 |
| 视频：默认流格式 | 默认 `bv*+ba/b`（最高画质视频+音频） |
| 视频：缓存上限 | 0 = 按视频大小自适应；也可以填固定 MB |
| 快速播放直播（B站） | 新建/管理 `play_<名字>.ps1`；每个脚本可单独调缓存、弹幕、流格式、日志，也可多选批量修改 |

设置对 `play_live.ps1`、`play_259.ps1`、`play_vod.ps1` 都生效；`settings.json` 也可以直接用文本编辑器改。设置缺失时脚本使用默认值。

## 快速播放直播（B站）

在 `settings.ps1` 里选 **11. 快速播放直播**：

- **n. 新建快速播放脚本**：输入名字（如 `259`、主播名）和 B站 直播间号，会在 `quick` 文件夹里生成 `play_<名字>.ps1`，双击即可播放
- 选中列表里的序号，可以单独修改这个脚本的：缓存上限、是否加载弹幕、流格式、是否记录日志；也可以删除
- **m. 多选脚本，统一修改同一个设置**：输入序号（如 `1,3`）或 `a` 全选，再把某一项设置成同一个值
- 生成的脚本通过 `lib\play_quick.ps1` 播放，**不要删除或移动 `lib` 文件夹**
- `quick` 整个目录已加入 `.gitignore`，`lib\quick_live.json` 也不提交，个人直播间信息不会被误提交
- `play_259.ps1` 属于这种个人快速脚本，同样放在 `quick` 里，不纳入公开仓库

## 脚本说明

### play_live.ps1 — 多平台直播

运行后出现菜单：

```
1. 哔哩哔哩 (Bilibili)
2. 抖音 (Douyin)
3. Kick
4. 虎牙 (Huya)
5. 刷新 Cookie
q. 退出
```

- 所有平台都**手动输入房间号/频道名**，脚本里不内置任何直播间
- 输入房间号后列出 yt-dlp 解析到的所有清晰度，用 **↑ / ↓** 选择、回车确认；也可以直接敲格式 ID，Esc 取消
- 默认格式取 `settings.json` 的「直播：分平台流格式」，没填就跟随「全局流格式」，再没有就用平台默认值
- 抖音直播没有 yt-dlp 提取器，脚本直接从直播页解析 FLV/HLS 拉流地址
- 虎牙赛事房通常只给封面预览流，脚本会提示并跳过（这类房间需要官方播放器签名）
- 弹幕实时转字幕（B站），按 **Esc** 停止刷新弹幕（mpv 继续播放，不关进程）

### play_259.ps1 — 一键 B站直播

固定播放 B站 房间 `1883358196` 的默认流（默认 `source-4`，取自设置；取不到时自动回退 `best`）。
弹幕、缓存上限、日志开关都跟随 `settings.json`。

- 按 **Esc** 停止刷新弹幕（mpv 继续播放，不关进程）
- 日志写到 `mpv.exe` 所在目录的 `live_player.log`；被占用时改写到 `live_player_<PID>.log`

### play_vod.ps1 — B站视频

输入 BV 号 / av 号 / 视频链接：

- 自动取最高画质（默认 `bv*+ba/b`），从头播放
- 多 P 视频会列出每个分 P 的标题，输入序号选择
- 整段视频缓存在**内存**里（`--cache-on-disk=no`，不写硬盘）；缓存上限按视频大小自动计算，多开时按剩余内存分配
- 弹幕默认转成字幕轨加载（每条 2 秒，重叠的弹幕自动跳过，不会排队错位）
- 视频自带的字幕：只有一份时自动加载；多份时可选其中一份、全部（`a`）或只要弹幕（`0`）
- 弹幕/字幕开关、默认流格式、缓存上限都可以在 `settings.ps1` 里调整
- 在 mpv 里按 **#** 切换字幕轨，按 **v** 显示/隐藏字幕

## Cookie 说明

需要登录 Cookie 的平台，把 Cookie 文件放到脚本目录下的 **`cookies` 文件夹**：

```
mpv-scripts\cookies\bili_cookies.txt
mpv-scripts\cookies\douyin_cookies.txt
mpv-scripts\cookies\kick_cookies.txt
mpv-scripts\cookies\huya_cookies.txt
```

- `play_live.ps1` 的菜单 **5. 刷新 Cookie** 会调用 `chromelevator_x64.exe` 从 Edge 导出 Cookie，输出也写到 `cookies` 文件夹
- chromelevator 下载地址：<https://github.com/xaitax/Chrome-App-Bound-Encryption-Decryption/releases>（放在脚本目录或 mpv 目录均可）
- Cookie 文件属于敏感信息，**不要提交到仓库**（`.gitignore` 已排除）
- 脚本不会关闭你正在用的浏览器或播放器进程

## 常见问题

- **提示找不到 mpv.exe**：把脚本放到 `mpv.exe` 所在目录或其任意子目录里。
- **取不到直链 / 清晰度不全**：Cookie 过期，先刷新 Cookie；或视频需要大会员。
- **弹幕不显示**：直播弹幕依赖 `curl.exe` 访问 B站接口；未登录也可能拿不到，尝试刷新 Cookie，或检查设置里是否关闭了弹幕。
- **多开时后面的窗口缓存变小**：这是有意的——按剩余物理内存 / 提交内存平均分配，避免后开的实例把内存吃光导致先开的实例停止预读。
- **中文乱码**：请保持脚本为 UTF-8（带 BOM）编码，不要用记事本另存成 ANSI。

## 免责声明

仅供个人学习与自用，请遵守各平台的服务条款与当地法律法规。脚本不下载、不保存任何视频文件，缓存只在内存中。
