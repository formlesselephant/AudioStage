# AS-039-DEV-049 r1 · 回归隔离冻结报告

**结论：静态改动完成，待 AS-LEAD-01 复核、集成和集中运行隔离红绿。** 8 个 UUID `UserDefaults` 用例已注入各自独立的 `MemoryTestValues`；两个直接系统临时目录入口均已迁至现有 `IsolatedFixture.withDirectory`。保留所有原行为断言与重开语义；无保留原入口的例外。没有改生产代码。

## 身份与范围

- T031，AS-LEAD-01 直接派发。开工时 D 为 `development/v3.9.0`，W 为 `../../active/g2/AS-039-DEV-049-r1`，inode `51453082`、分支 `rc3/g2-dev-049-r1`、状态干净。D/W HEAD 均为 `8cf25ff79e2683e0dd1983d76eda2ba5c393fb28`。
- W 只改 5 个指定测试文件并新建 1 个内存替身文件；D 只新建本报告。无 Git 写、构建、测试或应用运行；未接触真实偏好、路由、设备、用户文件、服务或真正的 AU/UI。

## 证据与判据

| 隔离点 | 正常判据 | 应判错的反例 |
| --- | --- | --- |
| 偏好（核心、Atmos、Center Focus 各 1 例，Safety 5 例） | 每个用例从新字典开始；缺失键保持缺失，按原类型读取；沿用原先的布尔值、增益、设备配置和接管断言。Center Focus 两个 `PreferencesStore` 实例复用同一个字典后端，仍分别读回显式 true/false。 | 把后端变成跨用例共享或重新访问偏好域，静态接线检查应拒绝；重开换成空后端、丢失配置 `Data`，原配置读回断言会失败。 |
| BRIR 导入合成夹具 | WAV 和导入目录均从私有夹具根构造；先确认导入返回的目标在预期夹具路径，再验证不会覆盖已有文件或符号链接。闭包内 `defer` 用 `unlink` 清理测试创建的链接，不跟随链接；原夹具清理逻辑不变。 | 普通文件或符号链接被覆盖、链接目标或源字节改变，原断言会失败；链接未能清理也会记为失败。 |
| 路由日志夹具 | 4 个用例各自持有夹具根；重开用原 `route.json` 和同一个 `FakeOutput`，仍检查最终还原、journal 删除以及失败或用户改选时的行为。 | 重开误用新目录、把挂起当成已恢复、重复写路由、误覆盖用户选择，原断言会失败。 |

`git diff --check` 通过。逐文件比对原 201 行行为断言：忽略缩进及 Center Focus 的后端变量改名后全部匹配。移除的 8 个 `#require` 只检查旧 `UserDefaults(suiteName:)` 夹具能否创建，由非可失败的内存夹具构造替代。BRIR 新增目标路径与链接清理检查。6 个改动文件无 `UserDefaults`、`removePersistentDomain`、直接 `.temporaryDirectory` 或 `SystemDefaultOutput` 引用。

## 冻结文件 SHA-256

路径均相对 W 的 `Tests/AudioStageTests/`。

| 文件 | SHA-256 |
| --- | --- |
| `AudioStageTests.swift` | `4418fdbe4bd308d37cd90c8f56b85601964f748466d7be5bedf68c483c514e66` |
| `AtmosRateTests.swift` | `03ac56e611773432f1feb0f2d11ffb4fcf88330d9be28f271a35282b4caf739e` |
| `CenterFocusTests.swift` | `6b5bbec4fb4dda451d6a02cca464bc8b24fada0d56f220e0dc1893fd77335d6d` |
| `SafetyTests.swift` | `4229410839d4070b31a5278be103649f756949a2ce5cf4243c97b505d2c1c28e` |
| `RouteRecoveryTests.swift` | `9f3b3e33601a03249f33119f4561092f6d505af5fdd3ecd442439237d5021a86` |
| `MemoryTestValues.swift` | `40e412e0e37289cecb524a625c4bc75375c5cdd82cf0bc61bb26720368294be5` |

## 风险与接点

内存替身按这些用例实际使用的类型存取，不模拟 Foundation 的类型转换、跨进程持久化或偏好域。编译及实际隔离执行均未验证，留给 AS-LEAD-01；集中运行时，若显式设置 `AUDIOSTAGE_TEST_TMP`，须与私有 `TMPDIR` 完全一致。建议保留 BRIR 测试自己的不跟随链接清理，不放宽通用夹具的类型检查。集成需同时纳入尚未跟踪的 `MemoryTestValues.swift`；本轮无其他待改项。
