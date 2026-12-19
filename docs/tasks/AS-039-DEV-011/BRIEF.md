# AS-039-DEV-011 r1 · P06 分格式关键 IR

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-2 B，SUITE=`RequiredIRPathTests`。只读 C 下 Sources/AudioStage/Audio 的 BRIRLibrary、MIMOConvolverEngine、PartitionSchedule 和 Tests/AudioStageTests 的 SafetyTests、BRIRBoundaryTests、OfflineImpulse 对应 Swift。禁调用 SafetyTests，禁默认目录、扫描、真实素材或导入。业务 IO 仅 IsolatedFixture.withDirectory 内明示路径的新合成 WAV；先核目录、格式、帧、写后复读与索引，不得写入其他路径。显式 BRIRLibrary(directoryURL:)。

- 走真实 loadAndPrepare→MIMO 原方法→PCM，48k、关闭 Auto，4/7/14/22 路分别指定独立原始耳通道、合成脉冲。先证完整及合法单耳非零对照，核原始格式镜像、折叠、前后路和 LFE 区别，另有全静音拒绝。逐例双耳核首达、峰值、独立输入标记，避免只看 active 位。
- 至少 4 缺 FR 双耳、7 缺 C、14 缺 SR、22 缺 C，另含 22 缺一个高度；用相应独激离散输入，目标是不接受吞掉必需输入的图。每种两独立初态；不可用夹具、构造失败或读写异常充当成功拒绝。分开目标用途：音乐可不需高度，中置可选、侧后按完整对；不能把低格式合法折叠、单耳零或暂时静音错误判作无效。没有现成按用途启用 API 时，以应用边界待补为限，保留实际输出反例，不在测试自造生产策略。禁止生产修改。
