<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/media/hero-night.webp">
    <img src="docs/media/hero-day.webp" alt="Skydive：说一句话，让 iPhone 自己动手" width="100%">
  </picture>
</p>

<p align="center">
  <a href="#安装">安装</a>　·　<a href="#使用">使用</a>　·　<a href="#隐私与风险">隐私与风险</a>　·　<a href="#常见问题">常见问题</a>　·　<a href="#开发">开发</a>　·　<a href="CHANGELOG.md">更新记录</a>
</p>

Skydive 是 OpenAI 的语音助手，能看着屏幕替你操作电脑，[官方只有 Mac 和 Windows 版](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)。这个项目把它带到 iPhone：点一下，说出想做的事，它就在你的手机上打开 App、点按、滑动、输入，做完告诉你结果。

它是独立的原生 App，用 TrollStore 安装，不需要越狱，也不需要 Mac 陪着。

> [!IMPORTANT]
> 这是非官方客户端，与 OpenAI 无关。它使用未公开的接口，随时可能失效；对账号有什么影响，由你自己承担。

<p align="center">
  <img src="docs/media/demo.webp" alt="演示：说一句话，助手打开提醒事项，写好内容、选好日期；再说一句，它到设置里打开深色模式" width="100%">
</p>
<p align="center"><sub>动图是 1.25 倍速，<a href="docs/media/demo.mp4">带声音的原速版本</a>可以下载观看（47 秒，3.9 MB）。<br>本页的画面都在模拟器里录制：界面、触摸和悬浮层是真实运行的代码，助手的消息、语音和账号是虚构的，快慢不代表实际速度。</sub></p>

## 它能做什么

### 在任何 App 里动手，每一下都看得见

助手的手指是一个圆点，先滑到目标上方，按下时变蓝。你一碰屏幕，它立刻松手，让你先来。遇到删除、付款这类事，它通常会先停下来问你。

<p align="center">
  <img src="docs/media/finger.webp" alt="助手的手指按下「新提醒事项」，灵动岛写着任务名" width="32%">
  <img src="docs/media/confirm.webp" alt="手指停在删除键上，灵动岛变成橙色，写明要做什么" width="32%">
  <img src="docs/media/decide.webp" alt="回到 Skydive，选择允许，或者拒绝并结束" width="32%">
</p>

### 通话长在灵动岛上

切到别的 App，甚至在多任务里划掉 Skydive，通话都不会断。岛边的一圈光告诉你它在听、在做，还是在等你。没有灵动岛的手机，顶部会有一个小胶囊。

<p align="center"><img src="docs/media/island.webp" alt="灵动岛的四种状态：你在说话、它在做事、做完了、等你决定" width="100%"></p>

### 做过的事都有记录

每次通话是一段对话：你说的话、它每一步的画面和落点、最后的结果。可以逐步回放。记录只存在这台手机上，也可以关掉。

<p align="center">
  <img src="docs/media/call.webp" alt="通话中的界面，每一步都有截图" width="32%">
  <img src="docs/media/record.webp" alt="一次通话的完整记录" width="32%">
  <img src="docs/media/replay.webp" alt="逐步回放，蓝点是手指的落点" width="32%">
</p>

### 不打开 App 也能开始

点一下桌面或锁屏上的玻璃球就开始，再点一下结束，画面停在原处。「快捷指令」里有开始通话、结束通话、切换账号和查询剩余额度，可以把「开始通话」绑到“轻点背面”。多个账号随时切换，各自的剩余额度一目了然。

<p align="center">
  <img src="docs/media/widgets.webp" alt="桌面小组件" width="32%">
  <img src="docs/media/widgets-on-air.webp" alt="通话中，玻璃球变成橙色的停止键" width="32%">
  <img src="docs/media/accounts.webp" alt="账号和各自的剩余额度" width="32%">
</p>

### 没事就挂断，说话就接通

额度按接通的时间扣，没人说话也算。所以事情做完 6 秒没有下文，Skydive 就挂断，之后只有手机自己在听；你一开口又会接通，大约 2 秒，这期间说的话不会丢。等多久可以在设置里调，3 到 60 秒。

### 天空跟着时间走

背景是实时渲染的体积云，天色随当地时间变化，手机切到深色模式就是星夜。中间的玻璃球就是开始的按钮。

<p align="center"><img src="docs/media/skies.webp" alt="清晨、白天、黄昏和深色模式下的主页" width="100%"></p>

## 安装

| 需要 | 说明 |
| --- | --- |
| 系统 | iOS 16.0 到 16.6.1、16.7 RC 或 17.0，也就是 [TrollStore 支持的版本](https://github.com/opa334/TrollStore#trollstore)中 iOS 16 以上的部分 |
| TrollStore | 先按[安装指南](https://ios.cfw.guide/installing-trollstore)装好。普通侧载会丢掉必需的权限，不能用 |
| 账号 | 能使用 Skydive 的 ChatGPT 账号，套餐和地区见 [OpenAI 的说明](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)。额度与 Codex 共用 |
| Codex 登录 | 一台登录过 Codex 的电脑，用来取得登录信息，只在导入时用到 |

只在 **iPhone 14 Pro、iOS 16.3.1** 上完整测试过。其他机型和系统版本、iPad 都没有验证，其中 iOS 17.0 的小组件可能只显示一行提示。欢迎用 Issue 告诉我你的结果。

1. 从 [Releases](../../releases/latest) 下载 `SkydiveiOS.tipa`，在手机上用 TrollStore 打开并安装。
2. 在电脑上找到 `~/.codex/auth.json`，用隔空投送发到手机，或者复制它的内容。
3. 打开 Skydive，点玻璃球，选「从剪贴板粘贴」或「从文件选择」。

> [!WARNING]
> `auth.json` 等同于你的登录密码。不要发给别人，也不要贴进 Issue。

## 使用

**开始**　点玻璃球，直接说话，不用等它接通。

**打断**　碰一下屏幕，它就停手，也不再往下念。用耳机时可以直接插话。

**结束**　回到 Skydive 点橙色按钮，点一下通话中的小组件，或者让它自己挂断。

常用的设置：

| 设置 | 作用 |
| --- | --- |
| 允许操作手机 | 关掉后只看不动手，用画线和文字指给你看 |
| 操作速度 | “从容”让你看清它要点哪里，来得及接手；“快速”直接点下去 |
| 没事时自动挂断 | 短一些更省额度，长一些接着说时不用等 |
| 划掉后继续通话 | 关掉后，在多任务里划掉 Skydive 就结束通话 |
| 给助手的长期说明 | 例如“打车默认用高德” |

## 隐私与风险

- **发出去的内容**　接通时，你的声音和整块屏幕的画面会实时发给 OpenAI，包括屏幕上的聊天、通知和账单。待命时不发声音和画面。不想让它看到的内容，先不要打开。
- **发给谁**　只连接 OpenAI，没有中转服务器，也没有统计或分析代码。
- **留在手机上的**　登录信息存在钥匙串里，通话记录和截图存在 App 自己的文件夹里。朗读用系统嗓音在本机合成。
- **很大的权限**　要在其他 App 里动手，它必须离开沙盒，并能抓屏、模拟触摸、不经询问使用麦克风。[权限清单](docs/internals.md#权限)写明了每一项的用途。请只安装自己信任的来源，或者[自己构建](#构建)。
- **它会犯错**　是否先问你，由助手自己判断，不是 App 强制的。转账、下单、删除时请看着它，随时可以碰一下屏幕接手。

## 常见问题

<details>
<summary><b>一直连不上，或者提示“连不上 OpenAI”</b></summary>

先确认手机能打开 `chatgpt.com`。主页的提示会写明原因，点它会重新检查。提示登录失效时，在电脑上打开一次 Codex，再重新导入。
</details>

<details>
<summary><b>能说话，但它不动手</b></summary>

确认是用 TrollStore 安装的，「设置 → 允许操作手机」是打开的。然后在「设置 → 诊断」里试试截取屏幕和回到桌面。
</details>

<details>
<summary><b>说了话没有反应</b></summary>

看通话界面下方的声纹：竖条表示听到了人声，流动的圆点表示麦克风在工作。「设置 → 诊断」的运行日志会写明录到多响、发出多少语音包，以及对方有没有收到。
</details>

<details>
<summary><b>找不到小组件或快捷指令</b></summary>

安装或升级后，要先打开一次 Skydive，它才会向系统登记。
</details>

<details>
<summary><b>有的页面它看不见，或者输入不了</b></summary>

部分银行 App、密码框和受版权保护的视频不允许抓屏或粘贴，助手看到的是黑屏。
</details>

<details>
<summary><b>删除 Skydive 后，添加小组件的列表里还有它</b></summary>

这是系统留下的登记。重新安装会恢复正常；在 TrollStore 的设置里重建图标缓存应当也能清除，这一点还没有实测。
</details>

## 开发

约 4600 行 Swift 和 Metal，另有约 1000 行测试和脚本，没有包管理器，唯一的第三方依赖是 [LiveKit 的 WebRTC](https://github.com/livekit/webrtc-xcframework)。

### 构建

需要 macOS、Xcode、Python 3 和 `ldid`（`brew install ldid`）。用 Xcode 16.2 验证过。

```sh
git clone https://github.com/tenoms/SkydiveiOS.git
cd SkydiveiOS
./build.sh
```

得到 `SkydiveiOS.tipa`。第一次构建会从 LiveKit 的发布包里只取出 iPhone 用的那一份，约 5.6 MB；已经有的话，用 `WEBRTC_FRAMEWORK_PATH` 指定 `LiveKitWebRTC.framework`。

GitHub 也会[自动构建](.github/workflows/build.yml)：代码推送到 `main` 时检查能否打包，推送 `v2.9.1` 这样的标签时发布到 Releases，说明取自 `CHANGELOG.md`。全程不需要 Apple ID、证书或描述文件，`ldid` 只负责写入权限。

### 不用真机也能改

```sh
./Tests/preview.sh "iPhone 14 Pro"   # 真实界面，由虚构的助手演一遍完整过程
./Tests/offline.sh "iPhone 14 Pro"   # 回放标注、触控、按键、听音和账号的离线检查
```

两者都不联网，也不需要账号。省略设备名时使用已启动的模拟器。模拟器不认私有权限，抓屏、触摸和悬浮层最终要在真机上确认。

### 工作原理

```mermaid
flowchart TB
  app["App、小组件、快捷指令"]
  service["OpenAI"]
  subgraph talk["独立的通话进程"]
    core["Call<br/>处理消息和指令"]
    ear["Ear<br/>听"]
    eye["ScreenCapture<br/>看"]
    hand["PhoneActions<br/>做"]
    show["Overlay、Island<br/>显示"]
  end
  system["系统和其他 App"]
  app <-->|"Unix 套接字"| core
  service <-->|"WebRTC：声音、画面、指令"| core
  ear --> core
  eye --> core
  core --> hand
  core --> show
  hand -->|"触摸、按键、系统接口"| system
  system -->|"静止后的画面"| eye
```

- **通话在独立的进程里**　在多任务里划掉 App 时，系统会强制结束它，后台保活挡不住。通话进程自成一组，不受影响；重新打开 App 会接回同一次通话。
- **只给助手看静止的画面**　操作期间不发画面，等屏幕静下来再发一张。每帧都带着拍摄时间，针对旧画面的指令会作废。
- **能一步到位就不模拟手势**　回桌面、多任务、搜索和打开 App 直接交给系统，0.15 到 0.7 秒画面到位。
- **小组件属于藏在里面的另一个 App**　iOS 16 点小组件一定会打开它所属的 App，所以让一个没有图标、只在后台启动的 App 来接这一下。

每一处为什么这样做，见[实现笔记](docs/internals.md)。

### 代码在哪里

| 目录 | 内容 |
| --- | --- |
| [`Sources/App`](Sources/App) | 界面。`HomeView` 主页，`LiveView` 通话中，`DiveView` 记录与回放，`Sky` 和 `Sky.metal` 天空，`Shortcuts` 快捷指令 |
| [`Sources/Session`](Sources/Session) | `Session` 是界面看到的状态，`Call` 处理助手的消息和指令，`Outpost` 是独立的进程，`Line` 连接两边，`Briefing` 是开始时告诉助手的内容 |
| [`Sources/Phone`](Sources/Phone) | 抓屏、触摸、手势、悬浮层、标注和灵动岛。用到的私有 C 函数都声明在 `PrivateAPI.h` |
| [`Sources/Voice`](Sources/Voice) | 麦克风、听音、朗读和 Siri 嗓音 |
| [`Sources/WebRTC`](Sources/WebRTC) | 连接、带时间戳的 H.264 编码器、音频输入 |
| [`Widgets`](Widgets) | 小组件，以及它所属的隐藏 App |
| [`Tests`](Tests)、[`Tools`](Tools) | 模拟器里的检查和预览，打包脚本 |

### 参与

最有用的是在其他机型和系统版本上的测试结果。提 Issue 时请写明机型、iOS 版本和 Skydive 版本，附上「设置 → 诊断」里的运行日志，并先删去日志里的任务内容和其他私人信息。提交代码前请跑一遍 `./Tests/offline.sh`；涉及抓屏、触摸、悬浮层或声音的改动，请说明在哪台真机上试过。

## 致谢

- [TrollStore](https://github.com/opa334/TrollStore)：没有它，这一切都不可能
- [LiveKit WebRTC](https://github.com/livekit/webrtc-xcframework)：实时连接
- [TrollSpeed](https://github.com/Lessica/TrollSpeed)：独立进程的做法
- [TrollVNC](https://github.com/owngoal-dev/TrollVNC)：得知屏幕方向的做法

Skydive、ChatGPT 和 Codex 是 OpenAI 的产品名称，这里只用来说明本项目与什么配合使用。
