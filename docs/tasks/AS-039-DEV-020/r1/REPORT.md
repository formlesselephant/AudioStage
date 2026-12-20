# AS-039-DEV-020 r1 · LOAD-1 · P05

D `development/v3.9.0` HEAD `56b5d7174ddad049e2f6c029f19ff8ced97cc611`。W `AudioStage-g0d-dev-020` 分支 `rc3/g0d-dev-020`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`。共库、目录、C 的 Sources `76fa75bf7edd29ffeae30fe187e3f29f21f66898`、Tests `d67c2ce2c6d669a0b2dd091592f2363babe94dea`、模板 blob 与合同一致；首次 W 干净，无构建目录。W 仅新增未跟踪 `Tests/AudioStageTests/GainHostScheduleTests.swift`，SHA-256 `954a6f9e83276960e09822f8bd58ba45c33546c27ecc4469520d6808b836d076`。

**仅 E2。** 已预注册后读参考测试开头。SUITE `GainHostScheduleTests`：13 条时间线 × 2 独立初态，实际 0/26；断言负控 0/1。未编译、未运行，无 Swift 退出码、首错或日志。`bind` 显式抛 `missingProductionBinding`，不是可用红测；宏展开、隔离和编译正确性待核。不能把静态反例认作实际发生。

## 顺序和反证

- 初始 A +4、B +2 dB。先确认主 actor 任务登记 3500 ms；3499 仍挂起、无消费；再进 1，等真实任务退出。正常 Δ−2、峰 −12 → +6，峰 −4.5 → +5，空窗 finish(nil) 无写。线性期望为独立常数，绝对容差 0.000002。检查 matching 赋值、begin、arm、wake、finish、偏好原始 set、线性目标、保存 UID 和解码后的 A/B 档案；刷新单列。负控挑战漏写、重复、错误目标、错档、孤立写和旧取消。
- 3499 时换 B 或手调到 +2 后，旧结果若仍按当前值算会到 +4；Guard 先退到 +3 后会反升 +5；换到同值 B 或手调同值 +4 后会到 +6。对照同代正常消费；旧结果不应有任何增益写，不能靠最终值掩盖中间写。当前 C 的 finish 回执是定位条件，不规定未来修复必须继续消费。
- 同档重启 Match：B 开始且挂起后才放 A 的取消异常，等 A 返回再查 B matching 和完整新窗口。`AppController.swift:435–450` catch 无归属地 cancel、置 false；`RealtimeRenderEngine.swift:532–555` 是单共享测量位，旧取消可令 B finish(nil)。替身只模拟单槽开关，不判断归属。可控延迟用于构造一种调度，不证明系统取消一定如此排队。
- Guard：手调或换 B 前/后分别放入 +1，统一在变更后投递。新事件应 +2 → +1；旧事件不得改写。`RealtimeRenderEngine.swift:1406–1410,433–435` 仅合并最大值并交换清零，`RenderEvents.swift` 合并位，`AudioPipelineCoordinator.swift:88,110` 无来源参数。旧/新两条输入到 handler 时可完全相同；posted 仅作测试时间戳，不能给替身据此过滤。这里假设 pending 跨变更保留，真实重置或旁路可能清零，不覆盖完整设备切换、RT 合并或事件归属修复。

## 下一轮待接线清单（建议，非授权）

只替换测试 `bind(_ io: IO, _ preferences: PreferencesStore) throws -> Driver` 函数体。下列均为 `@MainActor`；保留原函数单一实现，不把控制器初始化、真实 pipeline、插件、窗口或设备带进夹具。若无法隔离这些默认构造，先交回，不能用测试重写决策。

1. `Sources/AudioStage/App/AppController.swift:404–410,418–461` 保留 `selectOutputGainDB(_ db: Float)`, `handleAutoClipGuardTriggered()`, `matchDryLevel()`；测试可见转发 `start() -> Task<Void, Never>?` 同步调用后取原 loudnessMatchTask，`manual: (Float) -> Void`、`deliverGuard: () -> Void` 直连前两者；`matching: () -> Bool`、`uid: () -> String?` 读原状态。保留弱捕获，Driver 闭包强持有隔离实例直到 join。初始 A、running、无 bypass/fault/pluginLoadError、Guard 开。若需抽离，仅移动对应增益函数和状态到共享的窄作用域，先由 LEAD 确认，勿另造通用宿主。
2. L442 `sleep: @MainActor (Duration) async throws -> Void` 接 `io.sleep`，默认 `try await Task.sleep(for: duration)`，时长仍由原调用者传。L437/444/449 `begin: () -> Void`, `cancel: () -> Void`, `finish: () -> LoudnessMatchMeasurement?` 接 io 同名方法；L419 `consume: () -> Float` 接 io.consume；L407/600 `target: (Float) -> Void` 接 io.target；L436/445/450 赋值后 `matching: (Bool) -> Void` 接 io.matching，记录同值赋值；L409/438/458 `refresh: () -> Void` 接 io.refresh。默认走现有调用，记录仅限控制侧。不得改 L448 判断、catch 顺序和 L2104–2107 停机路径。
3. L559–566 保存时 UID 解析后、save 前 `save: (String) -> Void` 接 io.save，不能取代真实内存编码写。L569–600 `activate: (String) -> Void` 接原 `applyDeviceProfileIfNeeded(for:)` 的隔离入口，走已启用且已有档案的原分支；插件保存/选择、其他管线设置和后续插件动作只接无副作用依赖，selectedPluginID 为 nil，禁真实 UID 后备。不要用手调冒充换档。`Persistence/PreferencesStore.swift:160–174,219–223,593–639` 可直接复用 `PreferencesStore(values: io)`，键值、初始化、编码均在内存；不使用便利初始化。仅注入 StoreValues 不能隔离 AppController 的其他依赖。
4. L129–133 真实让出为 relay 至主队列、再到主 actor Task；草案只模拟投递前积压，直接进入 handler，不跑监听。Match 从创建任务至登记、睡眠至恢复和前台 join 必须等待；cancel→begin→创建任务、finish→写入、consume→写入、手调及换档同步段不能插 yield。4096 次 yield 仅作登记失败上限，未登记/控制失败/超时/夹具错误均无效；异常时取消、释放 continuation 并 join。后续只可绑定这一个可控等待，不能接入其他后台工作。未验证真实析构、实时线程、实际渲染或 UI。

## 核查与交回

实际命令摘要：`rg '^\|' docs/plans/post-v3.8.0/README.md | tail -1`，`umask 077; mkdir docs/tasks/AS-039-DEV-020/r1`，`ls -ldn` 核 0700/本人。首次核对曾直接 tail 到路线图页脚和使用普通 git branch/rev-parse 只读查询，随后按指定命令重新核对，未据页脚领取。以下 Git 均以 `git --no-optional-locks` 执行：D `diff --name-only e20380ba0af4639cad146b61fefceabc808af235 HEAD -- Sources Tests Scripts Tools Resources Package.swift`、同范围 `status -sb -uall`、`diff --exit-code --cached HEAD` 与 `diff --exit-code` 无差异；W `rev-parse --show-toplevel --git-common-dir HEAD HEAD:Tests HEAD:Sources`、`diff --name-only 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af HEAD -- Sources` 仅两存储、`ls-tree -r HEAD` 核模板；固定 `show d712972:<点名路径>`、`grep` 静查。末次 W `diff --check HEAD`、`status -sb -uall`、`shasum -a 256 Tests/AudioStageTests/GainHostScheduleTests.swift` 均退出 0。diff 不含未跟踪稿，另核文本与摘要。未改 Sources、未暂存、未提交。回退为不接入该单文件；保留 W。无进程、缓存、计算窗或在途资源。018 交回后由 LEAD 审共享差异，另定基线、写集、窗口与轮次。

FROZEN AS-039-DEV-020 r1 d712972e92f5f924293ccf4dd699e929d9fd6b46
