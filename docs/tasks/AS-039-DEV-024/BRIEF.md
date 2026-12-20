# AS-039-DEV-024 r1 · P06 反向切换的合法自然尾

Ready，D 槽，遵循 [G0E](../RC3_G0E_RULES.md)。W `AS-039-DEV-024-r1`，C `d228d9c5ce2420be557660e07c5517faa9ba9e6b`。FILTER=`shortDelayReturnG0E`，只允许本人新增、名称包含该唯一串的 Swift Testing 方法，禁止过滤整个旧套件。只改已有 `Tests/AudioStageTests/SpatialTransitionBoundaryTests.swift`（原 SHA-256 `4ff1721cbadd7aa9a694f35ebe16ebf6df1aa0daeeede36c9cc4e670ad7260c9`），保留旧方法与断言，禁改 Sources。读 C 的 Audio/{MIMOConvolverEngine,BRIRLibrary,PartitionSchedule}，预注册后读指定测试及 OfflineImpulse.swift。

- 复用合法合成 IR、稳态预热与离线渲染，独立标出输入帧、延迟抽头和反转位置。4.0、6.0 分开，48/96 kHz，短间隔在有效延迟前后及边界各差一帧，至少一组非整分区，另给长空窗。核实际分频、增益衰减、有效激励与输出时轴；模式切换靠真实调用边界，不能假设块内可下命令。独立参考优先，不能用另一种生产分帧当唯一真值。
- 无标、可区分新标与旧标、明确 reset 或参考截断的反证。须同时抓到整链清空破坏自然尾和过期历史重播，长窗残留 <1e−6、参考误差 2e−6，原本短块失配不放宽。若某时点不可达则解释选择，不以不可观察的零当通过。严禁打印数组；先提取布尔、标量与首差再断言，避免宏捕获 PCM。仅测试，不重调音或引入真实文件。
