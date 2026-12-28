# A1b · 最小离线整改，r2 离线首关通过

**最终裁决**：`5c7c4b1`，T095 复核两项误绿反例已封住。开发树与隔离树两文件逐字节一致，独立 `.build/a1b-int-003/swift` 和临时数据目录按 r2 相同 filter 复跑 55/55、arm64 Release 构建及差异检查通过（`.build/a1b-int-003/test.log`、`build.log`）。证据树保留。只验收宿主可见故障边界，未做真实插件、全目标或真机验收；S5.2 接入后复验。以下按时序保留旧裁决。

2026-12-27 · AS-LEAD-01，`4fef64f`，`active/v310/AS-310-DEV-003-r1`，分支 `v310/a1b-safety-r1`。用户同意最小离线处置，不改正常听感、不扩通用检测。[原反例与原始证据](../AS-310-DEV-002/REVIEW.md)留原树；两基线 Sources/Tests 无差异，复制原测试差异到新树后加对照。主会话因两条反例共用 Rig、时序和 PCM 判据，串行改测试和守卫；T092 独立核语义边界。隔离候选未合入，未安装，RC 4 不变。

## 定向证据 E3

独立 `.build`、`TMPDIR=$PWD/.build/tmp`、`CFFIXED_USER_HOME=$PWD/.build/home`，LOAD-2 单作业已释放。`swift test -c release -j 1 --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing --filter 'AudioStageTests\.FinalOutputTests'` 退出 1，25 项中 1 项失败，12 条断言全部为 `pullHalfThenGood` 两块的相对峰值。`git diff --check` 通过。无全目标、ASan/TSan、独立构建或真实插件、真机验收。

- `Sources/AudioStage/Audio/AUOutputSafety.swift` SHA-256 `99e22e5ffcae31daf0bc13a1578437dc90e88746c9e84753ae4fe17200eab5d3`。
- `Tests/AudioStageTests/FinalOutputTests.swift` SHA-256 `c4540052ce59b491da34041e448377fd49ac723180c56381ff8ea095b4fca0c6`。
- `.build/evidence/guard.log` SHA-256 `a05ca00b847d3a16ee6b34081e21cc1f08ada01e64d04ae09a7d7c3d74b1475c`。

48/96/192 kHz × Stereo/16 通道，256/512/1024 帧，16 路激励第三路并核 live 标志。异常守卫用严格小于 2²⁴ 的绝对值检查双声道再更新历史，拒绝非有限和达到该数值的块；此处 Float 向外的间隔已是双极满幅跨度 2。只是一条数值损坏防线，不是音量安全界限，低于它的有限峰值仍可能突升。1e12 后报错的 6 组均在首块标错，峰值不超健康对照，紧随块峰值 0。1e20 持续故障和恢复、左右首中末帧及可信淡出对照通过。

半处理：假 AU 同样原位拉取整块，一方只衰减前半，另一方逐帧执行前半 ×1/8、后半 ×1。两者均报成功、长度正常，两块最终 PCM 六组逐位相同且无故障标志。未处理后半为当前输入，不是旧缓冲；故障和后继块均达对照 8 倍。合法动态控制保留同样结果，不能以峰值或尾部相等拒绝一方而放行另一方。未删除或改弱相对峰值断言。

## 非作者复核与裁决

T093 静态复核上述隔离候选，主会话核对 render 顺序及实际日志。资源：只读复核、原证据未覆盖。输出：坏块先校验再写历史，连续错误不重启淡出；2²⁴ 的向零侧相邻值 16_777_215 仍能进入历史，不能声称全面防突升。意图：有意直通与漏处理不可区分；相对峰值红测和逐位等价对照共同阻止误放行。短回调中断淡出再恢复的连续性未验，建议后续补内侧边界、不同历史样本和短回调对照。T090/T093 告警未解除，主会话待用户决定，未批准调整门槛。

## 用户决定后的复测 · r2

`845db17` 后[用户明确插件内部错误范围](../../plans/post-v3.8.0/decisions.md#alpha-1b--au-责任边界)。保留原树 `.build/evidence/pre-decision.patch` 及上述失败日志；同树串行复用，守卫哈希不变。仅测试变更为 `7cc16d7394f7c502599a6ff6bec9f6ca766d8942d44f34df2b7c22103fd390f5`。完整头漏处理和合法直通仍分别验证两块 8 倍对照及逐位一致，不宣称消除。成功 pull 后缩短右缓冲声明长度必须整块拒绝，下一块恢复须清故障，仍逐块核有限性、绝对和相对峰值。另补不同历史与输入、阈值内侧逐位透传、16 帧分段淡出与淡入中断。短块只锁定现有包络行为，不承诺无听感接缝。

与上轮相同隔离和 Release 参数，filter 为 `AudioStageTests\.(FinalOutputTests|AUPullBoundaryTests|GainIntentTests|PresetBoundaryTests|PresetSessionTests)/`，5 套 55 项通过。6 组短头次块低于健康峰值，6 组极值后报错次块全零。`swift build -c release --arch arm64 -j 1` 成功，有 CLT Frameworks 搜索路径警告。`.build/evidence/contract.log` SHA-256 `68fe3174c5f405c72c35d078f98df9b783a17e24013924be40a18470a7a6c8ac`，`arm64.log` SHA-256 `77d20caafc396a6eb647e113edde8d413d39c95c044ded9c0b7e8aeb225579d5`。T090、T093 按实测和用户决定处置，独立审查材料已接收。未更改 limiter、硬件、音量或真实配置。

T095 首审指出仅检查上限会把永久静音当作恢复。最终测试 `75d869934fa3008006200efbee47d1be806410256d2d950286c90c8c26298c6a` 维持 `requireAU(true)` 验证缺失时静音、挂载后恢复，按延迟对齐逐样本检查短头后首个健康块的双声道斜坡，并检查短回调持续恢复到满增益。相同 5 套 55 项复测通过，`final.log` SHA-256 `ddb8b5851ec857a15fd4c532293920a1692ab551dc29a255e32cee6da1369bfc`。

## 纠偏四问

目标是防止校正意外消失，不是检测音乐动态。偏离风险是为通过反例强加压缩。更简单的替代是明确区分宿主可验证错误与插件内部意图。删掉数值守卫会重现极端末样本污染；删掉对照会把合法变化误当异常。建议保留两种对照；用户随后确认仅排除契约合法的插件内部错误。