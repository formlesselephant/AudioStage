# 不用 BlackHole 能否取得独立多声道

2026-12-29 · 只读调研：SDK 头文件、本仓库、公开资料。没有运行程序、读写音频设备或实测。前序结论见 [phase0-routing](../phase0-routing.md)。

## 结论

**在两声道真实输出上，没有查到任何不装虚拟声卡、又能从 Apple Music 拿到 12 路独立 PCM 的公开办法。** 要拿到多声道，播放器必须看见一个多声道输出端；公开 API 里能凭空提供它的只有驱动。去掉 BlackHole 的唯一现实路线是**自带一个 AudioServerPlugIn**，它换掉的是第三方依赖，不是虚拟声卡本身。

**建议：现在保留 BlackHole，本版不写驱动。** 可做一个便宜、不改输出路由的 Tap 实验把“免装”这条路正式关掉。以后若嫌安装、停在 BlackHole 上、命名等问题值得解决，再单独立项做“只收不回环”的自带插件。

## 依据

- **Tap 的格式跟着它绑定的流走**（头文件写明）：`initWithProcesses:andDeviceUID:withStream:` 注明 “The format of the tap will match the format of this stream”。两声道 DAC 的流就是 2 声道。不绑设备的公开便捷初始化方法只有立体声和单声道混合。
- **播放器按输出设备的配置决定解码结果**（别人实测，非 Apple 文档）：[PlayAtmos](https://github.com/mktippett/playatmos) 称未配置成多声道时 Atmos 只出立体声；[APL 指南](https://apl-hud.com/virtuoso-standalone-setup/)要求输出端配成 12 声道。[FluidEQ](https://github.com/StartSWest/FluidEQ/issues/110) 在一个 6 声道默认设备上用 Tap 读到 TV 应用的 6 路，与此一致。
- **聚合设备造不出输出声道**（推断，依据头文件）：组成只有子设备和子 Tap，Tap 只提供输入。仅一个两声道 DAC 时输出仍是 2。拼多个两声道设备需要多个真实端点，且各占一条流，一个按流绑定的 Tap 只能取一条。私有聚合只对创建进程可见（`kAudioAggregateDeviceIsPrivateKey`），不能当系统默认输出；公开聚合可见，但声道数同样受子设备限制。给两声道设备写 12 声道布局能否成功：未知，预期不能增加声道。
- **ScreenCaptureKit** 只支持 1 或 2 声道（[Apple 文档](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/channelcount)写明）。
- **播放端取数**：MusicKit 的 `ApplicationMusicPlayer` 只管播放，没查到公开的 PCM 出口，还有开发者[报告](https://developer.apple.com/forums/thread/797217)它只出立体声（无 Apple 回复）。本地 E-AC-3 JOC 文件，PlayAtmos 实测 `AudioConverter`、`AVAssetReader`、`AVSampleBufferAudioRenderer` 都只有 5.1 底床，只有 `AVPlayer` 渲染对象，而它不直接交出 PCM；给它挂 `MTAudioProcessingTap` 能否拿到 12 路，未知。这条路只对本应用自己播放的无保护文件有效，不能替代 Apple Music，也不涉及绕过 DRM。AC-4 未查清。
- **实体多声道设备**（推断）：直接 Tap 它的流应可免 BlackHole，但要求用户有 12 声道以上硬件，HDMI 常见只到 7.1。不适合耳机日用。

## 方案比较

| 方案 | 独立多声道 | 要装东西 | 管理员 | 许可 | 稳定性风险 | 9.1.6 | 工作量 |
|---|---|---|---|---|---|---|---|
| 现状 BlackHole 16ch | 能，12 路已在用 | 是，第三方 | 是 | GPL-3.0 | 已知：路由停留、依赖他人更新 | 声道够 16；播放器是否输出未知 | 无 |
| 直接 Tap 真实两声道输出 | 预期不能 | 否 | 否 | 无 | 低 | 否 | 实验小 |
| 聚合或堆叠设备 | 预期不能 | 否 | 否 | 无 | 公开聚合会残留在系统里 | 否 | 实验小 |
| 实体多声道硬件直接 Tap | 预期能，限硬件 | 否 | 否 | 无 | 需处理两端时钟 | 看硬件 | 中 |
| **自带 AudioServerPlugIn** | 能（BlackHole 已证明此类型可行） | 是，自家 | 是 | 自写或 MIT 基础 | 插件出错影响系统音频；系统更新需复验 | 可自定声道数 | 中到大 |
| 打包或改造 BlackHole | 能 | 是 | 是 | 须整体 GPL-3.0 或另购授权 | 同上 | 可编译任意声道 | 小到中 |
| AudioDriverKit | 不可用 | — | — | — | Apple 不给纯虚拟设备授权 | — | — |
| 本应用自己播放或解码 | 仅本地文件；系统解码拿不到高度声道 | 否 | 否 | 视解码器 | 成了另一个播放器 | 需第三方解码器 | 大 |
| ScreenCaptureKit | 不能，最多 2 | 否 | 否 | 无 | — | 否 | — |

## 自带插件要付出什么

- **AudioDriverKit 排除**：[WWDC21](https://developer.apple.com/videos/play/wwdc2021/10190/) 写明纯虚拟设备不给授权，应继续用 AudioServerPlugIn，且该接口未弃用。
- **安装**（头文件与文档写明）：`/Library/Audio/Plug-Ins/HAL/*.driver`，写入要管理员；Apple [示例](https://developer.apple.com/documentation/coreaudio/creating-an-audio-server-driver-plug-in)要求重启电脑。14.4 起 `launchctl kickstart` 重启 coreaudiod 被拒（[论坛报告](https://developer.apple.com/forums/thread/748228)）。插件运行在沙盒宿主进程里，不能调用客户端 HAL API。
- **签名**：应用目前 ad-hoc 签名。对外分发插件预计需要 Developer ID 签名与公证（推断）。macOS 27 是否加载本机 ad-hoc 插件：**未知**。
- **升级与卸载**：要自带安装器和卸载器，版本不匹配要能识别；每次升级插件都会中断系统声音。
- **许可**：本项目是 MIT。[BlackHole](https://github.com/ExistentialAudio/BlackHole) 为 GPL-3.0，非 GPL 项目需向 Existential Audio 取得授权。[libASPL](https://github.com/gavv/libASPL) 为 MIT；Apple 示例为宽松示例许可；[BackgroundMusic](https://github.com/kyleneideck/BackgroundMusic) 为 GPL-2.0 或更新，不宜抄。
- **顺带要核的事**：README 写国内离线包内含 BlackHole 16ch。未打开该包；请确认是否附了许可与源码出处，或改为让用户从官方下载。此处不是法律意见。

**可能的收益**（推断，未验证）：应用读的是发往设备的流，不读 BlackHole 的回环输入，所以自带设备可以只收不回环，比 BlackHole 简单；声道布局、名称、声道数由自己定；还可能在应用不在时隐藏设备，缓解停在虚拟输出上的问题。音量镜像、采样率切换、时钟实现都要自己做对，默认输出接管与恢复仍然需要。

## 对架构的影响

保留 BlackHole 或换自带插件，**Tap、聚合、渲染链都不变**。要改的是接收端身份：[VirtualReceiverManager.swift](../../../../Sources/AudioStage/Audio/VirtualReceiverManager.swift) 的固定 UID（208 行）、16 进 16 出校验（134 行）、按名称排除（140 行起）和 12 位布局回读；[OutputHold.swift](../../../../Sources/AudioStage/Audio/OutputHold.swift) 90 行的 UID 判断；[CoreAudioHelpers.swift](../../../../Sources/AudioStage/Audio/CoreAudioHelpers.swift) 206 行起的布局写入；安装脚本与说明。[TapInputLayout.swift](../../../../Sources/AudioStage/Audio/TapInputLayout.swift) 已接受 8、12、16 声道。`AtmosClock`、`RouteRecoveryStore`、音量镜像继续需要。现在不必预先做抽象层。9.1.6 的瓶颈在播放器是否输出，不在载体。

## 值得做的最小实验

均需另行批准，由主会话执行，避开正在进行的测量。

| 顺序 | 验证什么 | 怎样算成功 | 对声音的影响 |
|---|---|---|---|
| 1 | 默认输出为两声道 DAC、Music 放已知 Atmos 曲目时：非混合 Tap 绑 DAC 的流 0；另试只指定进程、`mixdown=false`、不绑设备（行为头文件未说明） | 读到超过 2 声道且高度声道有独立信号。预期两种都只有 2 声道，即关闭免装路线 | Tap 设为不静音，不改默认输出和音量；需用户放歌、可能弹系统录音授权 |
| 2（仅当要立项） | 最小“只收”插件（libASPL，独立 UID，12 或 16 声道），同时回答 ad-hoc 能否加载 | Music 输出与 BlackHole 基线一致的 12 路独立信号，Tap 映射正确 | **影响大**：管理员安装，重启 coreaudiod 或电脑，会切换默认输出 |
| 3（可选） | 公开聚合仅含 DAC，能否写入并读回 12 声道布局、Music 是否改出多声道 | 声道数大于 2。预期失败 | 短暂改默认输出 |
| 4（仅当想做播放器） | 本地 JOC 文件经 `AVPlayer` 加 `MTAudioProcessingTap` 的声道数与高度信号 | 回调给出 12 路且高度非零 | 需播放，先确认能否静音运行 |

## 仍未知

无设备绑定的非混合 Tap 给几声道；macOS 27 对 ad-hoc 或未公证插件的加载规则；自带设备能否让 Music 认出与 BlackHole 相同的布局；Apple Music 是否输出 9.1.6；`MTAudioProcessingTap` 路线。部分 Apple 论坛页面本次返回限流，未能直接核对。

## 参考

- SDK：`CoreAudio.framework` 的 `CATapDescription.h`、`AudioHardwareTapping.h`、`AudioHardware.h`（聚合设备键）、`AudioHardwareBase.h`、`AudioServerPlugIn.h`
- [Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)（沿用前序研究的引用）
- 正文所列链接
