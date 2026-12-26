# AS-039-DEV-046 r1 · P06 IR · 冻结报告

**结论：静态交付完成，待主会话接宿主并做隔离红绿。** AS-LEAD-01 直接委托，执行者 T028；D `development/v3.9.0` 与 W `rc3/g2-dev-046-r1` 均为 `8cf25ff79e2683e0dd1983d76eda2ba5c393fb28`；W inode `51446855`，开工时干净。W 只改两份授权文件，D 只新建本报告。未构建、运行测试、写 Git、操作应用、设备或素材。

## 正常判据与反例

校验与渲染共用重采样、Room Tail 截断及淡出之后的 `activeSpeakers`：同一音箱任一耳有 `abs(sample) > 1e-8` 即有效。沿用原门槛，不要求双耳同时有信号；验证不改变映射、Center 校准、增益或 LFE。显式用途缺失时抛出 `BRIRLibraryError.missingRequiredIRs(usage:speakers:)`，按 canonical 顺序列出缺失音箱。

| 用途 | 关键 IR | 原因 |
| --- | --- | --- |
| Music，任意已支持格式 | L、R | 两个前置输入固定送入卷积。Center 以及两组环绕由实际活动状态决定，允许稀疏；高度不用于 Music。 |
| Atmos 4ch | L、R | 原有立体声折叠由两个前置音箱承接。 |
| Atmos 7ch / 14ch | L、R、C、Ls、Rs、Rls、Rrs | 高度折入现有水平声床；7ch 按原格式镜像，不要求物理文件增加声道。 |
| Atmos 22ch | 上述七路及 Vhl、Vhr、Ltr、Rtr | 逐路送卷积，无缺失高度的二次折叠。LFE 独立处理，无 IR 要求。 |

`RequiredIRTests` 走加载器共用的 `prepareDecodedChannels`，仅用合成 PCM，URL 只作元数据。反例：其他音箱全活跃但缺任一前置；同份 14ch Music 合法稀疏却不可作 Atmos；7ch 缺折叠去向；22ch 仅有声床；精确门槛不算有效、超出所选尾长的脉冲不计；显式用途的全静音会列出缺失。正常例：四种 Atmos 格式均可接纳单耳 IR（7ch 中置按既有镜像）；Music 接纳交叉单耳与不完整环绕；门槛上方最小可表示值有效。旧默认省略 `usage` 时仍仅拒绝无活动音箱，与原行为一致。

## 宿主接点与风险

- `AppController.reloadActiveBRIRsBatchSmooth()`：两个 `loadAndPrepare` 分别传 `usage: .music` / `.atmos`。现有 throw 路径报告错误且不发布该批替换；保留该行为或由主会话明确批次政策。
- `AppController.swapBRIRSmooth(target:updatedSpatialMode:)`：按 `target` 传入对应用途。现有 catch 会 `commitEngine(nil)`，不能直接继承给缺失 IR 的候选；应由宿主报告拒绝且保留仍兼容的旧图，不让无效候选、伴随的布局变更或已预写选择偏好冒充成功发布。用户明确选 `nil` 的旧路径仍保留。
- `AppController.prepareActiveBRIRsWhileStopped(sampleRate:)`：Music 与未命中缓存的 Atmos 加载分别传用途；Atmos 命中同文件/同尾长的 Music `cachedPrepared` 时，须先用 `BRIRLibrary.validateRequiredIRs(format:activeSpeakers:usage: .atmos)` 校验缓存的实测格式和活动掩码，再建独立卷积器。现有 catch 会置 `nil`，主会话应确认保留旧图的前提（相同目标、与当前采样率和路由兼容）；没有可用旧图时保留系统既有无自定义 BRIR 默认链，不盲留旧采样率引擎。
- 接入时核对 `matchesMusicBRIR` / `matchesAtmosBRIR` 的快速返回是否可能复用尚未经同用途验证的图。扫描和导入继续只识别支持格式，不读取样本预判用途，也不改动素材。调用遗漏 `usage` 时不会启用新门槛，这是本轮为宿主集成保留的兼容默认，不是验收后的目标接法。
- 旧加载默认是「任一音箱有活动即可」；宿主旧批量加载 throw 不发布，单路或停止态失败则清自定义卷积器。默认处理不改：Music 走既有空间链，Atmos 无自定义卷积器时走既有离散渲染或最终折叠。以上为静态接点说明，未验证运行结果。

## 文件冻结（SHA-256）

| W 文件 | SHA-256 |
| --- | --- |
| `Sources/AudioStage/Audio/BRIRLibrary.swift` | `0e59d9199007402eb32bd69c70d09593c423470399fc34e10c0a3fc1ac5e9386` |
| `Tests/AudioStageTests/RequiredIRTests.swift` | `3e1fcb9491b2a1ed759c9a5f1a6702cf732accf3d0ff421bcf02904c1a6eeff0` |

静态复核：W 状态只有上述两份变更；diff 空白检查无诊断。建议主会话隔离红测保留测试接缝但绕过 prepare 中的用途校验，确认缺输入/折叠去向/高度的用例确实失败；绿测恢复生产调用后跑 `RequiredIRTests` 与既有 BRIR 边界测试。不在本轮执行。
