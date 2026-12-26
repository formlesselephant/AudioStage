# AS-039-DEV-044 r1 · P04 · T026

**冻结结论：静态修正已交，红绿未运行，待 AS-LEAD-01 集中验证。** D `development/v3.9.0` 与 W `../../active/g2/AS-039-DEV-044-r1`（`rc3/g2-dev-044-r1`，inode 51445541）开工均为 `8cf25ff79e2683e0dd1983d76eda2ba5c393fb28`，W 初始干净。末次 `GIT_OPTIONAL_LOCKS=0 git diff --check` 无输出；W 仅两处指定源码修改和一个新测试。未构建、运行、操作索引、实际 AU、应用、设备或用户数据。

## 先红接点

主会话追加授权 D 本目录新建 `seam.patch`。在 C 的隔离副本仅应用此 `git diff -- Sources` 补丁，另放入 W 最终版 `Tests/AudioStageTests/AURequestRecoveryTests.swift` 即为先红；绿用 W 最终两份源码和完全相同的测试。筛选 `AURequestRecoveryTests`；另回归 `ProfileHandoffTests`、`AUStateOwnershipTests`、`ProfileIntegrityTests`。补丁只接通原生产动作、状态存储、实例工厂、窗口与交换端，保留旧逻辑。补丁冻结后测试又增加拒挂后保存请求的断言、全局失踪首建用例、脏写重试的停机重连（同时重置上一图的限幅延迟）；两边都用下列最终测试，不需要额外测试补丁。

`AppController` 与假宿主共用 `AURequestHost` 扩展：`activateStoppedProfile`、`syncStoppedAU`、`selectPlugin` / `selectNonePlugin`、加载任务、生命周期及保存均走同一实现；生产的物理输出/音量会话确认仍在 AppController，假端只校验内存身份。`AUPluginManager` 共用真实恢复、所有权、分配和保存顺序，隔离构造不发现组件、不装监听器。AppController 文件内适配已有协调器接口；未改协调器、路由行为、房间处理或增益。因拆分 Swift 扩展，将已有 `needsOutputChoice` 存储声明原样归入类体，设备应用的非 AU 设置原样留在生产端。

## 反例与正常判据

- 冷/热 B 指定 Missing、同 UID 重连、保存重建、全局 Missing 首建：旧逻辑可能继承 P 或直通并改写 ID；新逻辑保留原 ID、显示错误、不勾 None，Wet 无调用且静音。明确 None 则可保存、切率、重建并恢复无 AU 输出；未指定 nil 沿用既有继承语义，不得使用 A 的校准替代 B。
- `P→Q→P` 在提交后及实例化中反选都取消 Q，最终调用 P；真实 `RouteTransactions` 在 Q 实例化中或完成后触发 48→96 kHz 的内存重连，仍执行 Q。请求在异步前与旧实例标签分开保存；同 UID 停机即便跳过读档也重新对齐。旧任务检查取消、所有权版本、UID 和实例。
- 拒卸不得释放旧 P；实例化失败或拒挂不能把无块的实例当成功。错误可见、保存仍是 Q、重选 Q 后真实调用恢复，生命周期和重连后保持。G1 脏写锁住旧实例，读坏的校准禁止回写，明确 None 可退出。
- `OfflineSink.measure` 经 `RealtimeRenderEngine.processIO` 输入双声道合成 0.25，逐块核对 20 次回调的实例增量、实际挂载所有者、有限值和最后四块全样本误差 `< 1e-5`。AP 0.125、BP 0.0625、BQ 0.1875；AQ 与 None 同为 0.25，必须由调用轨迹区分。要求 AU 而无块的用例首块至稳态均验零。`AUROW`、`AUSAVE`、`AUROUTE` 为预设证据行，非本轮实测。

## SHA-256

| 对象 | SHA-256 |
| --- | --- |
| D `seam.patch` | `83894374273a43d1ed8bde713964334c7e0fb4cbf1efd07ea8fbdf5fbcabb411` |
| C + seam `AppController.swift` | `9e323e2169321f37232aee9396bf6b87ccbddee218abc869d5f2c76d8a304f4b` |
| C + seam `AUPluginManager.swift` | `7e682b0ceaea80594462b0d667b01ba94283ffdcbb518186fa3ce5b27552119d` |
| W `Sources/AudioStage/App/AppController.swift` | `ef759bd72c027cf77e8223920d369cb0c27f9be516f04442fecd7bb64c5fe760` |
| W `Sources/AudioStage/AU/AUPluginManager.swift` | `81830deb31704e64c16dbf8becf5a2de3afa120bff45e70db6c4fc6167394eab` |
| W `Tests/AudioStageTests/AURequestRecoveryTests.swift` | `44f793e32ae065cac3b39b65c1336b578acb1dbb934296da293169eedb3839a7` |

**边界与风险：** 未验证 Swift 6 编译或运行结果；真实组件总线、参数监听、原生窗口、物理路由和协调器内部挂接时序不在假端证明范围。拒卸时原已校准块仍归旧实例，应用报错并保留新请求，不能将其解释成新 AU 已生效。建议保留 AQ/None 等幅而调用不同的负对照，防止只看实例或只看振幅误判。
