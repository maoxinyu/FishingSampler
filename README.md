# FishingSampler

FishingSampler 是为《魔兽世界》无限服与 BetterFishing 插件开发的桌面工具。它读取系统播放的声音，以预置的鱼漂音效识别咬钩，再向前台游戏发送收杆操作。使用耳机时也能采样和识别。

## 下载

| 平台 | 发布包 | 系统要求 |
| --- | --- | --- |
| macOS | [下载应用 ZIP](https://github.com/maoxinyu/FishingSampler/releases/download/macos-v1.0.0/FishingSampler-macOS-arm64.zip) | macOS 13 或更新版本，Apple 芯片 |
| Windows | [下载 FishingSampler.exe](https://github.com/maoxinyu/FishingSampler/releases/download/windows-v1.0.1/FishingSampler.exe) | Windows 10 或更新版本，支持 x86 和 x64 |

## 首次设置

先在游戏中安装并启用 **Better Fishing** 插件，中文版和英文版均可。根据所用平台设置钓鱼操作：

- **Windows**：在游戏的按键设置中，将 Better Fishing 的钓鱼施法与互动操作绑定为 **F12**。装备鱼竿、面向水面，手动确认按 F12 能甩杆，咬钩后再按 F12 能收杆
- **macOS**：在 Better Fishing 中启用双击右键甩杆，并设为钓鱼时双击右键收杆。解压并打开「鱼漂声音采样」，允许系统音频录制和辅助功能控制。发布包使用临时签名，未经 Apple 公证。如果系统阻止打开，可在「系统设置 → 隐私与安全性」中审核本次打开请求

### Windows 自动上饵的工具条设置

将**鱼饵拖到主工具条的【3】号格，鱼竿拖到主工具条的【2】号格**。如果改过键位，确认主键盘数字行的 **3** 能使用鱼饵，**2** 能选中鱼竿。工具会按这个顺序给鱼竿上饵。

## 开始钓鱼

1. 装备鱼竿，面向水面，**先手动给鱼竿上饵**。启动后会直接甩出第一杆，Windows 版首次自动补饵在钓鱼满 10 分钟时执行
2. 打开工具，点 **开始监听**。Windows 用户请确认游戏声音输出到系统默认播放设备
3. 切回游戏，按下并松开对应的启停快捷键。macOS 用户还需将鼠标放在游戏窗口内。再次按同一快捷键即可停止

| 操作 | macOS | Windows |
| --- | --- | --- |
| 开始或停止钓鱼 | Control + Option + F | Ctrl + Alt + F |
| 保存最近 3 秒的声音 | Control + Option + S | Ctrl + Alt + S |
| 甩杆及收杆 | 双击右键 | F12 |
| 收杆后再次甩杆 | 等待 2 秒 | 随机等待 1.1–1.9 或 2.1–2.9 秒，步长 0.1 秒 |

### 运行期间

- **保持游戏在前台**，让甩杆、收杆和上饵按键都能发送到游戏窗口
- **保持声音干净**。工具监听系统播放的声音。请关闭音乐、视频、语音聊天和通知提示音。游戏中保留清晰可闻的咬钩声，尽量选择安静的钓点，减少周围音效干扰
- **留意背包空间**，背包满时及时暂停钓鱼，清理出空格后再继续

两个版本都在甩杆 2 秒后开始识别咬钩。进入识别阶段后，35 秒仍未命中会停止钓鱼。

### Windows 每 10 分钟自动补饵

钓鱼满 10 分钟时，工具暂停甩杆和收杆，按主键盘 **3** 使用鱼饵，等 **1 秒**按主键盘 **2** 选中鱼竿，等 **6 秒**按一次**空格**，最后等 **2 秒**按 **F12** 重新甩杆。从这一杆起重新计时 10 分钟。

### 采集声音样本

开始监听后，听到咬钩声时按保存快捷键，即可保留按键前 3 秒的声音。点击「打开样本文件夹」可找到 48 kHz、单声道、16 位 PCM 的 WAV 文件，默认保存在当前用户「音乐」目录下的「鱼漂声音样本」文件夹。两个版本均已内置识别模板，新保存的录音可用于回听和离线分析。

## 从源码构建

**macOS** 源码位于 [FishingSampler](FishingSampler/)，使用 Swift、ScreenCaptureKit 和 Core Graphics。在 Mac 安装 Xcode 命令行工具，使用支持 Swift 5.9 或以上的 Swift 工具链。本地运行脚本还需要 OpenSSL 3；它会在当前用户目录创建专用签名密钥，以便本机更新时复用签名身份。

```sh
./script/build_and_run.sh --verify
```

在 Apple 芯片 Mac 上执行 `./script/build_and_run.sh --package` 可生成发布用 ZIP，输出在 `FishingSampler/dist/`。

**Windows** 源码位于 [FishingSamplerWindows](FishingSamplerWindows/)，使用 C、Win32、WASAPI 回环录音和 SendInput。在安装 Zig 0.13.0 的 macOS 或 Linux 上执行：

```sh
./FishingSamplerWindows/build.sh
```

生成的单文件程序位于 `FishingSamplerWindows/dist/FishingSampler.exe`。如需指定 Zig 路径，可设置环境变量 `ZIG`。仓库的 [发布工作流](.github/workflows/release.yml) 根据 `macos-v*` 和 `windows-v*` 标签分别构建并上传对应平台的产物。
