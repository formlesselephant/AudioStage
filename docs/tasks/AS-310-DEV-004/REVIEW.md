# A1b · AU 候选离线准备验收

2026-12-27 · `236d635` → `4433947`。仅验收注入内存工厂时的 prepare-only 接口；真实 AU 会被拒绝。未接 UI、真实设备、配置、房间或发布路径。RC 4 日用不变。T094 定位旧加载会先卸载现役；T096 实施，主会话独立写验收及补工厂契约，T097 复核测试、T098 复核实现和最终契约。均已交回，未留计算作业。

## 正确性与证据

- 资源和原件：尚未交接的别名、预分配对象由工厂负责；分配已置位后抛错，候选清理一次。持有已丢弃外壳时弱引用仍应归零。假 AU getter 须无副作用、稳定，不保证真实插件符合此条件。未测自动析构兜底调度时延。
- 输出：A 的单元、选择、渲染调用、合成 PCM、停机换块事件和退役次数不变，检查点字节不变。B 不发布。显式 None 与缺插件、坏快照分开；分配后读回按 plist 层级和类型核对，嵌套布尔与整数不可混同。
- 最后意图：旧工厂挂起后同 ID 新请求先建立，旧结果不写状态、不分配、不消费新票据。另验同 UID 重连、取消、分配重入撤销，以及票据仍有效时独立的采样率或通道数不符。发布时仍须重新核验身份；已返回的候选不会自动随取消退役。
- 首审修正：T097 指出只看最终选择会漏短暂摘链，强持有夹具也证明不了释放；补事件、次数、延迟返回、弱引用和错误分类。T098 指出 getter 重入和工厂所有权未定义，已明确隔离工厂契约并补预分配反例。两者均复核通过；不外推给真实插件。

隔离树 `active/v310/AS-310-DEV-004-r1`，保留现场和 `.build/evidence/accepted-scope.log`、`accepted-build.log`；开发树 `.build/a1b-int-004/{test,build}.log`，四文件逐字节比对一致。独立临时目录与 CFFIXED_USER_HOME；`swift test -c release -j 1 --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing --filter 'AudioStageTests\.(AURequestRecoveryTests|FinalOutputTests|AUPullBoundaryTests|GainIntentTests|PresetBoundaryTests|PresetSessionTests)/'`，开发树另加独立 `--scratch-path`。两树各 6 套 61 项通过，内含候选 16 场景；`swift build -c release --arch arm64 -j 1` 及差异检查通过。CLT 搜索路径有警告。非全目标、无真机及性能结论。

## 纠偏与后续

原目标是失败不打断当前音乐，不是后台装载越多越好。没有把准备等同生效；比提前换图再回滚简单。去掉身份复查会让旧请求覆盖新意图，去掉只读假工厂边界会过度宣称实机兼容。保留最小准备接口，不扩成通用插件异常识别。下一批先核房间、整链交接、保护和检查点回退；不能复用假工厂假设放行真实 AU。