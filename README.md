# Skydive iOS (TrollStore)

面向 **TrollStore（巨魔商店）** 环境的独立原生 iOS Skydive 客户端（已在 **iPhone 14 Pro / iOS 16.3.1** 实测验证全套底层能力）。

- **无需越狱**：通过 CoreTrust 签名赋予私有 entitlements 实现无感抓屏、全局触控/滑动/按键、中文输入（剪贴板 + `HID ⌘V`）、全局透明悬浮标注层与用户接手监听。
- **无需 Mac 端 / Python**：内置开源 [`livekit/webrtc-xcframework`](https://github.com/livekit/webrtc-xcframework) 的 `ios-arm64` 切片（通过 [Tools/fetch_webrtc.py](Tools/fetch_webrtc.py) 按 HTTP Range 仅拉取 ~5.6 MB），纯 Swift/ObjC 原生构建，无 SPM 依赖。
- **轻量登录态**：支持从「文件」导入或直接粘贴 `~/.codex/auth.json`（或 `access_token`），存储在当前设备 Keychain / 本机目录。

## 构建

需要 Xcode（含 iPhoneOS SDK）、`ldid` 和 Python 3：

```sh
./build.sh
```

产物为同目录的 **`SkydiveiOS.tipa`**（可通过 `WEBRTC_FRAMEWORK_PATH` 指定本地 `LiveKitWebRTC.framework`）。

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
- 物理按键（Home、多任务手势、回车/退格/Tab/空格；为避免误触 SOS，`lock` / `volume_up` / `volume_down` 已禁用）
- 中文文字输入（`UIPasteboard` + `HID ⌘V`）
- 全局穿透悬浮标注层：`SVSystemOverlayWindow` + `SBSAccessibilityWindowHostingController`（需 `com.apple.springboard.accessibility-window-hosting`），可在 SpringBoard 和其他 App 上方显示状态条、`computer.ink` 绘图与文字标注
- `IOHIDEventSystemClientRegisterEventCallback` 被动用户触摸监听（用户接手时自动跳过过期指令）

## 注意事项

- iOS 无第三方公开 `AXUIElement` 界面树，会话使用纯视觉坐标。
- 部分银行、密码框、DRM 视频等受保护图层可能出现黑帧或拒绝粘贴。
- 仅用于个人设备测试与授权账号使用。
