# AS-039-DEV-010 r1 · P06 空间切换时间轴

Ready，按 [G0B](../RC3_G0B.md) 另需用户委托。LOAD-2 A，SUITE=`SpatialTransitionBoundaryTests`。只读 C 下 Sources/AudioStage/Audio 的 MIMOConvolverEngine、BRIRLibrary、PartitionSchedule 和 Tests/AudioStageTests 的 BRIRBoundaryTests、PartitionTimelineTests、OfflineImpulse 对应 Swift 文件。只用合成 PreparedBRIR、离线引擎和内存缓冲，禁读 WAV。

1. 构造合法 14 路七床单抽头、短延迟独立可见的矩阵。先核前路直通、已开启后路可见、同相零 Side。采样率 48k，同一历史充分暖至普通 Surround 4.0，用完全相同非零反相序列切 Nearfield，8192 对连续 16×512。逐样本独立时域参考须包含低通、恒功率、每帧更新与短延迟，不复用被测代码或把短块当真值。核首差、峰差、非有限与分母，绝对误差门槛 2e−6。不要凭表计判定实际供给。
2. 96k/512，普通 4.0→1 逐帧推断最后仍走转向循环的块，末帧反相标记，40 个全零块后回 4.0，连续对两块双耳取首达、峰值、位置。过期标记应 <1e−6。无标记、显式 reset 和重新送新标记对照，核时钟、房间延迟和自然尾区别。另以普通 6.0→1 同法比较，不能照抄 4.0 的块号。每种两份独立初态。短间隔和 Center 留待扩项，禁止调阈值、改 DSP、断言理论值就是观测。若参考与正控不符只报无效。
