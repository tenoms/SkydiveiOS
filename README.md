# Skydive iOS (TrollStore)

面向 **TrollStore（巨魔商店）** 环境的独立原生 iOS Skydive 客户端（已在 **iPhone 14 Pro / iOS 16.3.1** 实测验证全套底层能力）。

- **无需越狱**：通过 CoreTrust 签名赋予私有 entitlements 实现无感抓屏、全局触控/滑动/按键、中文输入（剪贴板 + `HID ⌘V`）、全局透明悬浮标注层与用户接手监听。
- **无需 Mac 端 / Python**：内置开源 [`livekit/webrtc-xcframework`](https://github.com/livekit/webrtc-xcframework) 的 `ios-arm64` 切片（通过 [Tools/fetch_webrtc.py](Tools/fetch_webrtc.py) 按 HTTP Range 仅拉取 ~5.6 MB），纯 Swift 原生构建，无 SPM 依赖。
- **轻量登录态**：支持从「文件」导入或直接粘贴 `~/.codex/auth.json`（或 `access_token`），存储在当前设备 Keychain / 本机目录。

## 构建

需要 Xcode（含 iPhoneOS SDK）、`ldid` 和 Python 3：

```sh
./build.sh
```

产物为同目录的 **`SkydiveiOS.tipa`**（可通过 `WEBRTC_FRAMEWORK_PATH` 指定本地 `LiveKitWebRTC.framework`）。

## 代码结构

| 目录 | 内容 |
|---|---|
| `Sources/App` | 界面：主页、账号页、设置页 |
| `Sources/Session` | `Session` 是界面看到的状态；`Call` 是一次连接，处理服务端消息和指令；`Service` 是两个 HTTPS 请求；另有登录态和任务历史 |
| `Sources/Phone` | 手机操作：指令回放、HID 触控按键、抓屏、悬浮层与标注。`PrivateAPI.h` 声明用到的系统私有函数 |
| `Sources/Voice` | 麦克风、播报、Siri 嗓音 |
| `Sources/WebRTC` | 连接、带时间戳的 H.264 编码器、音频输入 |

离线回归在 iPhone 模拟器里回放标注、触控、按键和信令指令，不联网也不需要账号：

```sh
./Tests/offline.sh "iPhone 14 Pro"   # 省略设备名则使用已启动的模拟器
```

## 安装与使用

1. 将 `SkydiveiOS.tipa` 隔空投送到手机，**必须使用 TrollStore 安装**（普通侧载不会保留私有 entitlements）。
2. 打开 **Skydive**，点击左上角 **「导入账号」**，粘贴或从文件导入 Mac 上 `~/.codex/auth.json` 的内容。
3. 可先点主界面的 **「抓一帧测试 / 返回桌面 / 多任务」** 确认权限生效。
4. 点 **「开始语音控制」** 启动语音会话（iOS 端精简掉了文字任务输入框，但仍保留 `computer.text` 剪贴板粘贴能力供助手向其他 App 输入中文）；切回桌面或其他 App 后，顶部小胶囊状态栏与屏幕标注仍会通过系统级托管窗口浮在最上层，助手可直接操作手机。
5. 回到 **Skydive** 点 **「停止」** 结束会话。

## 已在 iOS 16.3.1 实测通过的能力

- `CARenderServerRenderDisplay` + `IOSurface` + `Accelerate vImage` 前后台无感抓屏（缩放为 `CVPixelBuffer` 送入 WebRTC，连续编码稳定运行）
- `LiveKitWebRTC` H.264 编码链路：配置 BWE 码率下限、远端 SDP 应用后再推帧，并内置编码停滞自动恢复（重启编码器并强制关键帧）
- `IOHIDEventSystemClientDispatchEvent` 全局点击、双击、长按、滑动（`senderID = 0x8000000817319371`）与状态化指针动作（`move → click/drag → move → release`）
- 物理按键（Home、多任务手势、回车/退格/Tab/空格；为避免误触 SOS，代码中不含锁屏和音量键）
- 中文文字输入（`UIPasteboard` + `HID ⌘V`）
- 全局穿透悬浮标注层：系统级 `UIWindow` 子类 + `SBSAccessibilityWindowHostingController`（需 `com.apple.springboard.accessibility-window-hosting`），可在 SpringBoard 和其他 App 上方显示状态条、`computer.ink` 绘图与文字标注
- `IOHIDEventSystemClientRegisterEventCallback` 被动用户触摸监听

## 语音播报（1.2 起，1.3 支持 Siri 嗓音）

- 朗读助手的回答（`text1` 标注）、任务结果、确认请求和断线提示。会话中点小喇叭，或在「设置 → 语音播报回复」开关，立即生效；「试听」不需要开始会话。
- 默认使用 **Siri 的声音**，与系统「设置 → Siri 与搜索 → Siri 声音」一致。由系统服务 `sirittsd` 合成（私有框架 `SiriTTSService`，不需要额外权限），边合成边播放。
- **不留缓存（1.4 起）**：`sirittsd` 会把念过的句子以可重放的音频存在 `/var/mobile/Library/Caches/com.apple.sirittsd/SynthesisCache/`，保留最近 500 句，没有过期时间，也没有按请求关闭的选项。App 在文件刚出现时就将其移除，声音不受影响；旧版留下的句子再次念到时也会一并清除。清不掉时，运行日志会写“系统缓存里留有这句话的音频”。
- **不联网**：请求带有 `privacySensitive` 标记。没有它，手机发热或处于低电量模式时，系统可能把文字发给苹果的服务器合成。
- 该语言没有安装 Siri 嗓音、系统版本不支持或 3 秒没有响应时，自动改用 `AVSpeechSynthesizer` 的系统嗓音。运行日志会写明每句用的是哪一种。
- 外放时，播报期间会暂停上传麦克风，避免助手听到自己；播完约 0.6 秒恢复。触摸屏幕可打断。耳机和蓝牙通话设备不受此限制，可以直接插话。
- 服务端不下发语音，所以播报在本机合成。

## 1.5 的改动

代码重组并精简约一半，能力不变。顺带修复两个旧问题：

- **编码器恢复**：以前重启编码器后不再产出画面，现在会从关键帧继续。
- **抬手事件**：以前偶尔会被标成“仍在触摸”，原因是私有函数的参数宽度声明有误。

## 1.1 的改动

- **标注**：支持橡皮擦、选区剪切和文字底色开关，不再把它们误画成红线、红框；圆形按采样点平滑，方框保留直角；文字换行后自动避让。未知工具会如实报错，不再当画笔画出。
- **动作顺序**：触摸和按键统一排队播放，同批到达的“粘贴 + 回车”“滑动 + 点击”不会抢跑或重叠，播放结束后才回执。
- **键盘**：支持逐字符按键、`cmd` 等修饰键按住，以及方向键、翻页键和组合键。
- **用户接手**：手指触屏时立即松开虚拟手指、清空队列，并跳过基于旧画面的指令。
- **状态条**：显示当前任务名；「设置 → 最近任务」可查看本机历史。
- 界面固定为竖屏，保证标注坐标与屏幕一致。

## 注意事项

- iOS 无第三方公开 `AXUIElement` 界面树，会话使用纯视觉坐标。
- 部分银行、密码框、DRM 视频等受保护图层可能出现黑帧或拒绝粘贴。
- 仅用于个人设备测试与授权账号使用。
