# 实现笔记

README 讲怎么用、怎么改，这里讲为什么是现在这样。各版本改了什么见[更新记录](../CHANGELOG.md)。除非另有说明，结论都在 iPhone 14 Pro、iOS 16.3.1 上得到。

- [从一句话到一次点按](#从一句话到一次点按)
- [权限](#权限)
- [操作速度](#操作速度)
- [语音播报](#语音播报)
- [改代码前要知道的事](#改代码前要知道的事)

## 从一句话到一次点按

1. **听**　`Microphone` 录音，`Ear` 判断有没有人声，并把轻重不同的声音拉到同样响度。iOS 上的 WebRTC 不做自动增益，手机录到的人声又很轻，不处理时服务端会漏听。
2. **看**　`ScreenCapture` 用 `CARenderServerRenderDisplay` 抓整块屏幕，用 vImage 缩小并转正。手指圆点和灵动岛光环设置了 `disableUpdateMask`，不会出现在这张图里；标注会，因为助手要擦掉自己画的东西。
3. **送**　`TimedEncoder` 把每一帧的拍摄时间写进 H.264 的 SEI。助手的每条指令都带着它所依据的那一帧的时间，画面太旧或屏幕刚转过方向时，指令作废并如实回报。
4. **做**　`PhoneActions` 把指令排成一队，一次只播一个。`HID` 在独立线程上每秒发 120 次触摸事件；能由系统一步完成的，如回桌面、多任务、搜索、打开 App，交给 `SpringBoard`。
5. **等**　操作期间不发画面。先等变化出现，再等画面静止，然后立刻发一张。助手收到比上次操作更新的画面才会继续想，所以给它切换到一半的画面，它就会点错。

真正的手指一碰到屏幕，排着的动作全部取消，正按着的虚拟手指抬起，基于旧画面的指令报告为“已跳过”。

## 权限

`entitlements.plist` 里的每一项都有用处。TrollStore 安装时会保留它们，普通侧载不会。

| 用途 | 权限 |
| --- | --- |
| 离开沙盒 | `platform-application`、`com.apple.private.security.no-sandbox`、`com.apple.private.security.no-container` |
| 发送触摸和按键，察觉用户的手指 | `com.apple.backboard.client`、`com.apple.private.hid.client.*`、`com.apple.private.hid.manager.client` |
| 抓屏，显示悬浮层 | `com.apple.QuartzCore.*`、`com.apple.private.IOSurface.protected-access`、`com.apple.springboard.accessibility-window-hosting` |
| 使用 GPU、JPEG 和 IOSurface 硬件 | `com.apple.security.iokit-user-client-class` |
| 知道系统的灵动岛在哪里 | `com.apple.springboard.system-component-layout-monitoring` |
| 打开 App | `com.apple.frontboard.launchapplications`、`com.apple.backboardd.launchapplications` |
| 回桌面、多任务、搜索、控制中心、通知中心 | `com.apple.accessibility.physicalinteraction.client`、`com.apple.assistivetouch.daemon` |
| 在后台输入文字 | `com.apple.Pasteboard.background-access`、`com.apple.Pasteboard.paste-unchecked` |
| 不经询问使用麦克风，并能在后台开始录音 | `com.apple.private.tcc.allow`、`com.apple.private.mediaexperience.startrecordinginthebackground.allow` |
| 登记和更新小组件 | `com.apple.private.mobileinstall.allowedSPI`、`com.apple.private.MobileContainerManager.allowed`、`com.apple.chronod.toolservices` |
| 与小组件共用账号 | `keychain-access-groups` |
| 真机调试 | `get-task-allow` |

## 操作速度

「操作速度」对应 Mac 版 Skydive 的 Mouse speed，是手指移到目标的速率，不是动作之间的停顿。公式和「均衡」档取自 Mac 版：

```
用时 = 600 × ln(1 + 距离 / 100) / ln 7 ÷ 速率        均衡 5200 点/秒，快速立即到达
```

手指沿临界阻尼弹簧的曲线移动，起步快，到位慢。搬到手机上改了三处：

- 手机屏幕约为电脑的一半，所以距离按两倍算。
- 「从容」取 1300，比 Mac 版再慢一半。手指是凭空出现的，得先被看见才来得及接手。
- 拖动和滑动不受档位影响。在触摸屏上换个速度，可能就成了另一个手势。

300 点的距离，「从容」约 0.46 秒，「均衡」约 0.12 秒。实时协议里的移动指令没有速度字段，助手无法逐次指定。

## 语音播报

- 朗读助手的回答（`text1` 标注）、任务结果、确认请求和断线提示。会话中点小喇叭，或在「设置 → 朗读回答」开关，立即生效；「试听」不需要开始会话。
- 默认使用 **Siri 的声音**，与系统「设置 → Siri 与搜索 → Siri 声音」一致。由系统服务 `sirittsd` 合成（私有框架 `SiriTTSService`，不需要额外权限），边合成边播放。
- **不留缓存**：`sirittsd` 会把念过的句子以可重放的音频存在 `/var/mobile/Library/Caches/com.apple.sirittsd/SynthesisCache/`，保留最近 500 句，没有过期时间，也没有按请求关闭的选项。App 在文件刚出现时就将其移除，声音不受影响；旧版留下的句子再次念到时也会一并清除。清不掉时，运行日志会写“系统缓存里留有这句话的音频”。
- **不联网**：请求带有 `privacySensitive` 标记。没有它，手机发热或处于低电量模式时，系统可能把文字发给苹果的服务器合成。
- 该语言没有安装 Siri 嗓音、系统版本不支持或 3 秒没有响应时，自动改用 `AVSpeechSynthesizer` 的系统嗓音。运行日志会写明每句用的是哪一种。
- **音量**：播报跟随媒体音量，和听音乐、看视频是同一个滑块。以前录音用的是 `.voiceChat` 模式，系统会改用通话音量：同样 1/8 的刻度，在 iPhone 14 Pro 上通话是 −50.8 dB，媒体是 −33.5 dB。Siri 嗓音还会先拉到播客的响度（−15 dB，最多放大 15 dB，由系统自带的限幅器防止破音），运行日志会写明放大了多少。
- 外放时，播报期间会暂停上传麦克风，避免助手听到自己；播完约 0.6 秒恢复。触摸屏幕可打断。耳机和蓝牙通话设备不受此限制，可以直接插话。
- 服务端不下发语音，所以播报在本机合成。

## 改代码前要知道的事

- `platform-application` 会收紧沙盒：用到的每一种 IOKit 客户端都要写进 `entitlements.plist` 的 `iokit-user-client-class`，例如 JPEG 硬件编解码需要 `AppleJPEGDriverUserClient`，Metal 需要 `AGXDeviceUserClient`。模拟器没有这层限制，漏写只会在真机上暴露。
- 模拟器不认私有权限，`Tests/preview.sh` 只好把里面的 App 单独安装，并登记为「用户」类型。所以在那里点小组件会闪过启动画面，隐藏的 App 也有图标；手机上不会。
- 不要改小组件的文件名 `SkydiveWidgets`：`launchd` 会记住一个标识对应的文件名，改了之后小组件在重启手机前可能无法启动（error 111）。
- 小组件按 iOS 16 编写。iOS 17 要求改用 `containerBackground`，否则小组件只显示一行提示；手边没有 iOS 17 可以验证，所以还没有加。
- iOS 无第三方公开 `AXUIElement` 界面树，会话使用纯视觉坐标。
- 部分银行、密码框、DRM 视频等受保护图层可能出现黑帧或拒绝粘贴。
- 要点主页顶部的 UIKit 视图，记得在 SwiftUI 里写 `allowsHitTesting(false)`：铺到安全区外的 `UIViewRepresentable` 会收走屏幕顶部约 100 点以内的模拟触摸，手指却不受影响。
- `MTKView` 加入窗口后会把 `contentScaleFactor` 改回屏幕倍率，画布尺寸要直接指定，否则 GPU 会多画 9 倍的像素。
- 不要在会动的背景上用毛玻璃，它会随背景逐帧重算。
- 不要给 HID 加上锁屏键和音量键，两者同时按下会触发 SOS 紧急联络。
- 改了 `Sky.metal` 或天空的颜色后，用 `Tools/sky.swift` 重画小组件的四张图，命令写在文件开头。
