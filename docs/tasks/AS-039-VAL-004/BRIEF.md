# AS-039-VAL-004 / r1 · BRIR 请求与实际提交

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。B 槽，`R=/private/tmp/AS-039-VAL-004-r1-44316a7`，G=`requests`、`preview`。仅原 V4 A，不接触任何脚本、许可或真实素材。

- 可导出 GRAPH、`App/AppController`、`Persistence/PreferencesStore`、`Audio/{BRIRLibrary,MIMOConvolverEngine}`。参考 `RenderLifetimeTests.swift`、`PartitionTimelineTests.swift`、`EnduranceTests.swift`。注入内存 defaults、合成库、假加载器、受控发布/退役屏障，保留原判重、任务取消、序列化和退役逻辑。不得调用真实库初始化、导入、迁移、文件观察、AVAudioFile 或 UI。仅 requests 可在 state 下新建空的合成别名目录与零字节占位文件用于名称查找，禁链接和删除；其余纯内存。每步记录请求、目标键、实际引擎、发布/退役、偏好与展示模型。
- `requests`：A→B→A，在候选发布前、发布后淡化中、已完成三个时点反选。最终应为 A，不能靠提前释放 B 达成。对照 A→B，分开记录取消、超时与重连换代。双链同开，先改 Auto Level，准备中只改 Music 尾长，再释放旧批次；对照先完成再改、反向单链。两链实际键均符合最后有效意图，每链历史独立。缺文件、构造 nil、抛错分测，失败不得伪报成功。
- `requests`：三次异键阻塞准备及同键双目标，计启动、峰值在途、废弃和提交；区分累计任务、线程与泄漏。不增加压力，须确保所有 detached 工作退出。旧名、新名、两者、均无四种独立目录，连续重连核命中和展示模型，不能外推真实 UI。
- `preview`：96k/64 无房启动热挂与带房冷启，同一合成单位 IR，按完整八回调周期计预览与提交，区分配置延迟与有效渲染阶段，补偿各自 D 后比非周期双耳 PCM，报告首差、误差峰和分母。插桩只计数，不改变分支或做计时、功耗推断。
