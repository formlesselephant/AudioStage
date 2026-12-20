AS-039-DEV-019 r1 · Submitted · REPORT.md 已冻结，SHA-256 b89d21b225ac4ef1dddadb4f2685aedb69ff096d1fbbe1b13eb9a7bd7046aaf8。
E3 两轮混组 4/4、迟到跨窗 2/2，控制通过，退出 1。未修复业务。LOAD-2 C 已释放，前台已结束，无在途任务，W 与证据保留。

登记历史：Running · 技术核验中，未占计算窗口。用户已授权 LOAD-2 C。

预注册（未读参考测试）：D 56b5d7174ddad049e2f6c029f19ff8ced97cc611；W d712972e92f5f924293ccf4dd699e929d9fd6b46。仅抽出 final 引擎内联 dry/wet/peak 三个 Float.bitPattern relaxed 写，原位置原序，读、门、累计及 reset 不动。以每倍 6.020600 dB 独算：A=(.125,.25,.5) → (+6.020600,-6.020600)，0 dB 宿主未 clamp 取 -6.020600；B=(.5,.125,1) → (-12.041200,0)，受峰限取 -3.5。两轮各新引擎 A+B 前缀 0/3 须 A/B，1/2 只许 nil 或完整 A/B，错组预测 (-6.020600,-6.020600)、(-12.041200,-6.020600)，用双字段负控。记录写次数、实际 finish 数值及二次消费；空窗、取消、非有限拒绝。模拟旧 active 已取真后跨 cancel/begin 迟写 A，新窗无自身样本应拒，另验正常 B。尽可能用合成 processIO 正控；不修改读取，分步不观察真实 active load、不证并发概率、内存序、宿主落盘。
补充：利用已有假 AU render 依赖，在 processIO active 读取之后、累计之前同步 cancel 或 cancel+begin，不增生产回调。稳态 0.125 双声道预期 (0,-18.0618)，无切窗/仅取消/未先 begin 反控；再以 0.25 验新窗 (0,-12.0412)。以假块次数、输出及 gate 收尾核路径。
