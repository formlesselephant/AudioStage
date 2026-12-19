# AS-039-DEV-013 r1 · P06 AU pull 有效数据边界

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-2 D，SUITE=`AUPullWindowTests`。只读 C 下 Sources/AudioStage/Audio 的 RealtimeRenderEngine、AUOutputSafety、RenderLifetime、TapInputLayout 和 Tests/AudioStageTests 的 FinalOutputTests、BypassHistoryTests 对应 Swift。仅合成内存、原引擎 processIO、同步假 AURenderBlock，不加载、不实例化任何 AU 或 IOProc，不使用真实配置。

- 先核实际预分配、有效帧数、双平面 ABL、时间戳与字节数；严禁短目的缓冲、跨回调借址、越容量请求、空指针读取、异步 pull、私有存储访问。借址在 pull 所在回调内立即做有界读取；若不能证明返回容量足够，停在元数据，不读尾。无活跃回调时再析构。假块输出显式写全，不把最终静音当输入安全证据。
- 给前一 512 帧带唯一哨兵，当前 128 帧不同索引，分别以合法容量的借址/拷贝请求等长及 256。逐耳核有效前缀、状态和字节数，禁止把旧尾作为本块有效数据；明确拒绝或正确补零与错误重放分开。新初态各两份。另测有效 T、T+偏移分拉与重复同一 T，记录请求及实际片段，不把未知的第三方 API 约定直接判作漏洞或要求任意插件时序。不得以修改时间戳或生产路径凑失败。无真实 AU 合同及声压结论。
