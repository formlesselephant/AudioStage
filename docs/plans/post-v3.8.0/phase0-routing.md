# v3.10 · 能否取消 BlackHole？

**结论：先验证双声道 DAC 上游是否存在可取的离散多声道流，不先写驱动。** 这是静态评估和验证设计。没有运行探针、读取音频或改变路由。双声道 DAC 上拿不到所需 PCM 的假设尚未实测，不能断言 macOS 永远不支持。

## 两个不同的问题

下列代码位置以交付提交 `ab126f7` 为准；核对时开发树 `Sources` 与该提交无差异。相对链接方便浏览，后续行号可能变化。

1. **谁给播放器提供多声道目标？** RC 4 的 Atmos 入口要求指定 BlackHole 16ch 身份、16 入和 16 出，核对 12 个有效布局标签和 4 个未用位置；它在接管期间成为普通默认输出。物理 DAC 负责播放双耳结果。详见 [接收端校验](../../../Sources/AudioStage/Audio/VirtualReceiverManager.swift#L133)和[布局](../../../Sources/AudioStage/Audio/VirtualReceiverManager.swift#L169)。
2. **谁读取声音？** 已经是 Core Audio Process Tap。Stereo 用双声道混合，Atmos 绑定接收端 UID 与流 0，关闭下混；不是去读麦克风或 BlackHole 的回环输入。见 [Tap](../../../Sources/AudioStage/Audio/ProcessTapManager.swift#L33) 和 [物理输出与捕获目标](../../../Sources/AudioStage/Audio/AudioPipelineCoordinator.swift#L299)。

[Apple 的 Tap 示例](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)和 [CATapDescription](https://developer.apple.com/documentation/coreaudio/catapdescription)说明可选择输出设备、流和混合方式；没有承诺普通双声道输出下可取得渲染前的 7.1.4。关闭下混不等于要求播放器生成 12 路。目标是可验证映射的离散 PCM，不是提取 Atmos 对象或编码位流。

| 路线 | 实际收益 | 不解决什么 / 何时停止 |
|---|---|---|
| A 物理输出保持为普通 DAC，直接非下混 Tap | 若目标播放器确实提供所需通道，可同时省去虚拟端和默认路由接管。优先验证 | 同源阳性对照成立而此路只剩双声道、通道错位或为设备最终双耳混音，停止该环境的替代方案；不做上混伪装 |
| B 原生多声道物理端点 | 判断瓶颈在播放器所见布局还是捕获层 | 若仅多声道硬件通过，记作限硬件方案，不能覆盖日常双声道 DAC；HDMI 位流不等于 PCM |
| C 替代虚拟端，包括自研 | 有机会控制布局、错误提示与生存周期，消除特定第三方依赖 | 仍是虚拟输出，进程崩溃、退出恢复、安装升级卸载、签名与兼容都要重新验证。没有证据证明收益前不立项。[Apple 示例](https://developer.apple.com/documentation/coreaudio/building-an-audio-server-plug-in-and-driver-extension)仅说明一种实现路径，不证明可省去接管或必须用 DriverKit |
| D 保持 RC 4，研究备用输出 | 预先显示用户指定的物理候选，减少寻找设备的步骤，不阻塞耳机预设 | 目标缺失、UID 不唯一或所有权不明就停，尊重外部改选。不把备用偏好视作永久放行；自动切扬声器、写音量均不在本轮范围 |

## 最小可证伪实验，另行批准后才做

1. 先用隔离的合成逐声道标记检查 12 个有效位置，特别是四个高度声道、LFE、左右和串位。记录源、布局、采样率、流身份、有效帧和逐通道判据；可控信号通过只证明映射，不代表目标播放器行为。
2. 固定 macOS、播放器版本与设置、合法且可对照的同一多声道来源、输出端与采样率。基线为已验证的 BlackHole 路径，再测 A，必要时测 B。48 与 96 kHz 分列，先做共同支持的档位。不凭徽标、容器通道数、偶然静音或听感下结论。阳性对照不成立、权限不足、受保护源不可观察时记为未判定，不绕过限制。
3. 在 DSP 前比对流归属、格式、各通道的独立活动与位置。通过才评估独占静音是否可靠、原生与处理路径是否双播、反馈环、待机首帧、换端、睡眠和退出。拒绝麦克风路径；未知端点、潜在外放、身份不明立即停。真实播放、设备操作和诊断范围要逐项确认，不默认保存音频或个人信息。
4. 功耗只定方法：同机器、帧长、温度、供电、负载及预热，比较原生、RC 4 和通过的候选；区分应用、系统服务与整机，分列待机、窗口开关、延迟、超预算及恢复。RC 3 的分钟采样不是功耗基线。见 [S6](06-performance.md)。

**依赖**：方案 A 的成败不阻塞 [D2 / D3](phase0-profiles.md)。没有足够证据就保留现有接收端；即便换接收端，也不能让虚拟 UID 成为耳机预设、物理输出或音量授权的身份。
