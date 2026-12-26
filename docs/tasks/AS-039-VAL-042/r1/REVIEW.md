# AS-039-VAL-042 r1 · 离线准入 · 2026-12-26

AS-LEAD-01 核 T022 静态交付 `bf8bfbb2…`、受审 `ee86d2e`。确认 VolumeWarningTests 会访问 NSApplication，BypassHistoryTests 有真实 Apple Delay 及 Spatial Mixer，八处 UserDefaults suite 构造；排除混合套件、耐久、默认临时目录未经核实及真实服务。禁无过滤运行。已运行 run-8 为 9 套定向，含 RouteRecoveryTests 直接用系统临时目录，未独立验证其实际落点；后续不含该套。临时夹具必须显式指定同一私有 TMPDIR 与 AUDIOSTAGE_TEST_TMP。此预检非运行结果；新增 ProfileHandoffTests 另核内存替身。发现阶段未获动态隔离证明。
