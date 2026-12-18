# 05 · AU 会话、设备档案与智能增益

[总览](README.md) · 候选 C / v3.10.0 · 40–70 分钟 · **未开始**

前提：[02 退役协议](02-realtime.md)、[03 路由身份](03-routing.md) 可复用。音量感知、切换声音和界面设计均未定案，分别见 [A4–A6](research/audio.md) 与 [U2–U4](research/ui.md)。路径相对 v3.8.0 `Sources/AudioStage/`。

## S5.1 两阶段插件会话 · P1-16 / P1-17 / P1-18

`App/AppController.swift:1774–1845`；`AU/AUPluginManager.swift:176–248,290–350`；`Audio/AudioPipelineCoordinator.swift:188–200`；`UI/PluginWindowController.swift:343–350`。

当前 `instantiate` 异步返回后 Manager 先改实例/选择/状态，调用方才检查取消。A 慢、B 快、A 最后返回时 Manager 可能是 A，RT 仍是 B。当前先卸载再加载，可能做两轮静音切换。

| 步骤 | 目标行为 |
|---|---|
| 请求 | 建立不可变键：插件 ID、物理设备 UID、实际采样率与格式、pipeline session、请求 generation。区分目标与已提交实例 |
| Prepare | 旧插件继续运行。候选实例在 AU 要求的线程上配置、恢复对应 `fullState`、分配资源并取得 block。每个 await 后核对键；不写全局状态或覆盖观察 token |
| Commit | 检查当前键与运行状态，使用统一 RT 安全协议切换一次；确认后才对外发布活动实例、状态上下文和窗口绑定。旧插件最后一次使用结束后再释放 |
| 取消或失败 | 过期结果只销毁自己的候选资源。原会话仍兼容则保留；若输出设备已变不能把旧 EQ 带到新设备。单实例插件准备失败需可恢复的串行兼容路径 |

- [ ] None→A、A→None、A慢/B快、A→B→C、等待时停机/换 DAC/变频/退出、同 ID 不同设备、窗口迟到回调。最终 Manager、RT、参数观察者、窗口与持久化键一致。窗口 VC 缓存不因重构无故丢失。

## S5.2 Render 错误与失联 · P1-18

`Audio/RealtimeRenderEngine.swift:949–990`；`AU/AUPluginManager.swift:290–318`。稳定 0.8 输入 + 返回错误的模拟 AU 得到峰值 0.8，说明回落到插件前信号；不能由此推断真实插件崩溃可完全隔离。

- [ ] RT 只写预分配错误计数/邮箱（会话、状态、连续次数）；控制面去重诊断、有限恢复或保持降级，忽略旧 AU 的迟到 invalidation。不在 RT 日志、重建、读属性或发 Task。
- [ ] 模拟单次、持续、错误后正常、插件负前级、延迟、失联与候选实例失败。验证最终输出安全、无重试风暴；如何平滑、是否自动旁路与何时告知用户分别交 A4/U3。系统进程外能力按插件验证，不承诺隔离所有进程内崩溃。

## S5.3 设备档案与 `fullState` · P2-04

`Persistence/PreferencesStore.swift:130–158,534–580`；`AU/AUStateStore.swift:41–64,73–165`；`AU/AUPluginManager.swift:224–231`。

- [ ] 设备档案引入兼容版本和字段缺省；逐设备解码，损坏的条目保留可恢复原文，不以空字典覆盖全部。升级前后保留未知字段或原始备份，明确降级读取策略。
- [ ] 物理 UID + 不碰撞的插件标识，兼容旧清洗文件名。新文件验证成功才移除可迁移旧键，失败保留。不要因当前默认输出是 BlackHole 就以其 UID 存耳机 EQ。
- [ ] 在受支持上下文取 AU 状态快照，避免把非 Sendable 字典或可变插件对象跨隔离域传递。候选后台串行写入不可变数据，按键与序号防旧写覆盖新写；检查 debounce、切设备、退出前最后一次保存。
- [ ] 使用临时目录及独立 defaults suite 测旧版本、缺字段、单档损坏、非法 plist、写失败、同名碰撞、快速换设备、乱序完成与回退。不得清空真实用户档案。

## S5.4 Match Dry Level 测量事务 · P1-20

`App/AppController.swift:375–429,485–526`；`Audio/RealtimeRenderEngine.swift:460–483,1166–1185,1312–1333`。

- [ ] 捕获 `measurementID / session / deviceUID / sampleRate / pluginID及参数版本 / BRIR与模式 / startGainDB`。增益 ramp 未稳、无足够有效信号或发生配置切换时拒绝提交。任何人工增益、设备、插件、BRIR、采样率、Bypass、停机、Guard 调整都使旧测量失效。
- [ ] 以完成序号一次发布同一窗口的 `dry RMS / wet RMS / wet peak / 样本数`，保证读取期间不可覆写。仅关闭开关后分别 relaxed 读字段不是一致快照。考虑 RT 不再回调时的取消与超时。
- [ ] 只用起始增益及同次有效结果计算，在提交前再次核对当前设备和 generation。测试 A 设备启动 B 设备结束、测量连续重启、结束瞬间 Guard 触发、静音和旁路。无跨设备写入或旧结果覆盖。

## S5.5 Auto Clip Guard 与 Match 互斥 · P1-20

即时保护属于限制器；长期调整属于设备配置。二者分离，Guard 安全处理优先，取消冲突的 Match，不自动增加用户增益。现有 3.5 s、−3.5 dBFS、单峰触发、步进和冷却是对照条件；是否改为累计 GR 或连续窗口、下限及持续时间全部交 [A6](research/audio.md)。

- [ ] 单峰、连续峰、持续过载、安静段→副歌、正增益/零/负增益、用户中途操作与设备切换；分别记录实际 GR、增益变化及写档次数。未确认不得按候选策略永久重写设备增益。

退出：完成 [通用验证](validation.md)，注明模拟 AU 和真机 AU 的覆盖差异、迁移与回滚结果、未确认研究。下一阶段：[06 · 性能与体验](06-performance.md)。
