# AS-039-DEV-029 r2 · P04 · AU 请求与失败恢复

**结论：最后指定的插件未必处理当前声音。** 两份独立初态均复现：B 指定缺失时可能继续用 P（实际是 B/P，不是 A/P 的旧声），同轮 P→Q→P 最终执行 Q，切率在 Q 实例化期间可回到 P；假端第二步拒挂后，管理器已有 Q 但处理块缺席，重选与普通同步均仍静音。E1 已报 AS-LEAD-01，建议不据此放行 AU 意图保证。仅提交取证；未修复、未验收，不代表真实设备发生率。

## 身份与边界

- 唯一 DEV T006。D `/Users/elephant/Developer/experiments/.worktrees/AudioStage/development/v3.9-dev`，`development/v3.9.0`，F `19731ee17dafe34360abf6e21f9a18a1dd25549b`。本轮自新树起步，r1 未读未复用。RESUME-01 只恢复同一持有者、同一差异，见 STATUS。
- 下文路径均相对 W `/Users/elephant/Developer/experiments/.worktrees/AudioStage/active/g0e/AS-039-DEV-029-r2`，`rc3/g0e-dev-029-r2`，C `d712972e92f5f924293ccf4dd699e929d9fd6b46`，含既有存储隔离接点及夹具，非生产修复基线。Swift 6.4.2，arm64，macOS SDK 27.2。E2 为 C 和本轮接点静态对照；E3 为本轮实测，无历史转引。
- 真实链：`AppController.swift` 提取的共享 `AURequestHost` 方法 → `AUPluginManager` 真实选择、状态、任务取消检查及实例提交 → 假挂接端实际收到的 block/owner → 未改 `RealtimeRenderEngine.setAURenderBlock` 与 `processIO`。`PreferencesStore(values:)` 真实档案 JSON 编解码、读写与设置应用；底层键值、AU 全局 ID 与 fullState 为内存，按 AP/AQ/BP/BQ 显式给定。重建换管理器、偏好对象、引擎和工厂，仅保留同份内存。不是 AUStateStore 文件、迁移、暂读失败或拒写实测，不用 Void 推断写成功；独立回读所保存的设备 ID。
- 假端替代窗口、设备查询、运行可托管条件、非 AU 设置落地、实例化、总线、观察、挂接与路由收尾外壳。不实例化 AppController、默认管理器、真实 AU、协调器或 HAL。默认端仍调用原查询/设置、真实 AU 初始化、总线配置、观察与管线。与 C 对比，弱 self、Task 边界、两个异步挂接的先后和检查、异常处理及先实例/全局后设备保存次序相同；协议转发不引入另一个任务或等待事件。默认分支编译但未实跑；不宣称整机端到端。没有改动 RT、路由、增益、存储实现或协调器。

## 运行与分母

`umask 077` 在 W 排他创建 `.build`、`.build/g0e` 及其 home/tmp/cache/config/security/scratch/modules/evidence，各核真实路径、非链接、uid 501、0700。日志用 `set -C` 新建。R2-AU 仅单前台，下面在 W 分别取 `N=1`、`N=2`，其余相同：

```sh
umask 077
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
FILTER=AURequestRecoveryTests
N=1  # 第二次为 N=2
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

1. `.build/g0e/evidence/run-1.log`：exit 1，未执行测试。首错本人测试 L175 `Sink` 与协议关联类型同名递归；只将测试类及构造处改名 `OfflineSink`，原测试 SHA-256 `1b6770f2e67ad2280ceca79fbe116b82857f327cbfbaebfa54ce656b92af1f7c`。无判据调整。
2. `.build/g0e/evidence/run-2.log`（下文 L 为此日志行）：exit 1；L82–87 构建完成，仅 `AURequestRecoveryTests.evidence()`，L338–340 为 1 suite / 1 test / 28 issues。两次均有 CLT 搜索路径 ld warning，非断言首错。首个产品反例 L96–97，测试 L298：空初态下 B 指定 Missing 无错误。未再跑。28 是重复和关联断言数，非 28 个独立缺陷。
3. 每轮 1 组对照 + 8 档案 + 2 快选 + 3 失败 + 2 切率，独立重建初态重复两轮。去掉轮号后 36 个 AUROW、8 个 AUSAVE、2 个 AUROUTE 成对逐行相同。总计 72 行快照（8/32/4/24/4），46 行有实际调用，26 行零调用。每行 20 块 × 512 帧，96 kHz 双耳输入 .25，共 1,440 块，逐块核回调返回、有限值和每实例计数；首 16 块非稳态不报精度，末 4 块逐样本双耳，288 块共 294,912 样本。72/72 valid=true、相对最接近的独立参考值 {0,.0625,.125,.1875,.25} 最大绝对误差 0，未触发 AU fault。**这是实测电平识别精度，不是与意图的误差**；另按目标 ID 和电平判定，不能以最邻近值通过产品断言。例如立即重选 P 实为 .25 而非 .125，偏差 .125；拒挂重选 Q 实为 0 而非 .25，偏差 .25。
4. `owner` 为假端提交给引擎的弱引用记录，并核 `hasAURenderBlock`；`calls` 是各实例独立的合成块计数增量，不是通过预期 ID 合成输出。`tasks` 按任务创建顺序记录快照时 isCancelled（X 取消标志、O 未标记，可能是已完成的旧任务被 cancel，不等同于中途被打断）；`swaps` 包含 nil 与非 nil 尝试，`commit` 还包括 stopped 更新。`error` 为 pluginLoadError，`refresh` 为 UI 端口次数和最近传达错误，未观察真实界面。无实例时 manager 可能仍显示初始 48 kHz，不是引擎实测率。

## 可复核结果

**正反控 L88–95**：A/P=.125、A/Q=.25、None=.25、B/P=.0625。每行有效 owner 20 次，否则零；Q 与 None 虽同值，互换判据失败。A/P→A/Q 首样本仍 .125，但 P 增量 0、Q 增量 20，区分旧历史与旧 owner 新调用。A/P 与 B/P 的交叉电平对照也能判错。B/Q 另设 .75 倍，输出 .1875。

### 档案：每格两次新初态，L96–158、217–279

`空` 为无全局 ID、无实例；`A/P` 为已挂 P。B 均有可读已存在档案，nil 仅指 selectedPluginID 无偏好，不是读错或没有档案。`before` 为应用和同步完成后；`saved` 为再显式调用共享 persist 后，非应用本身必然立即改写。

| B 原始请求 | 空：应用 → 保存/重建 | A/P：应用 → 保存/重建 |
|---|---|---|
| Missing | 无错误、无 owner、.25 → nil/无 AU | 无错误、全局及实例仍 P，读 BP、P#1 新调用 20 次、.0625 → P/仍 B/P |
| nil | .25 零调用 → nil/无 AU | B/P .0625 → P/仍 B/P；只记录继承策略，不定性为错误 |
| 明确 None | .25 零调用，但全局仍 nil → nil/零调用，显式标记丢失 | 全局和档案 None，旧 P 零调用 → None/零调用 |
| Q | 全局/档案/实例/owner 均 Q、.1875 → Q/同值 | 写 AP=.5、读 BQ，P 零次 Q 20 次、.1875 → Q/同值 |

E2 对照：C `AppController.swift` 552–626，W 610–679。指定找不到与同 ID 路径均可进入 pending restore，未设置缺失错误；None 仅在有描述符或实例时落全局哨兵。persist 从全局显式 None 或选中描述符推导，未保留未解析 ID。`AUPluginManager.swift` W 173–199、254–264、313 起按实际设备恢复/存储。故 Missing 不等同于无偏好，不能把本例误述为套用 A 的增益。相关断言 14/28（Missing 两种初态各三条，空 None 一条，各两轮）。

### 请求与恢复：每场景 2/2 同结果

- **P→Q→P** L159–171、280–292：同一 MainActor 轮次在 Q 任务执行前再选 P，仍有 P 实例触发早返，Q 未取消，累计 4 次 swap，Q#2 执行 20 次，选择/全局/档案均 Q。反控：在外部实例化 await 已卸 P 时再选 P，Q 有取消标志、零调用，累计 5 次，P#3 执行 20 次且 .125。C `AppController` 1155–1174、1901–1931，W 1214–1233、1971–1997；manager W 202–228。4/28 断言。
- **抛错对照** L172–175、293–296：工厂抛 missingBusses，错误传至刷新端，零执行静音，重选 Q 成功。**首次摘块拒绝** L176–184、297–305：累计第 3 次拒绝 nil，未刷新错误，P#1 仍执行 20 次 .125；重选后累计第 5 次已挂 Q#2，20 次 .25。**第二次挂接拒绝** L185–207、306–328：第 3 次已摘，第 4 次拒绝 Q；全局/实例 Q，设备档案 P，无 owner、required=true、无错误、零调用静音；重选与普通 lifecycle sync 尝试数仍为 4，均未恢复。再走 stopped 同步直接提交 Q#2，20 次 .25，设备档案仍 P。W `AppController` 1934–1949、1981–2014；manager 在第二次挂接前已提交选择；两个 false guard 都早退，非 throw。`RealtimeRenderEngine.swift` 980、1150 起 required 且无块输出零。8/28 断言（两种拒绝的错误不可见共 4，重选和同步各 2）。拒绝由假端注入；未证明 `AudioPipelineCoordinator.swift` 271–326 的 revision、门或超时拒绝在生产发生。
- **切率排队** L208–216、329–337：真实 `RouteTransactions.submit/drain`，实验组在外部工厂 await 内让 route worker 完成；对照组等 Q 加载完成再提交切率。前者切率时旧选择 P、无实例，生命周期同步再次请求 P 并取消 Q，结果 96 kHz P#3、.125、Q#2 零次；后者 Q#2 已就绪，改率后仍 Q#2、.25。均无错误。W `AppController` 1934–1949、1971–2014，C 2022–2035、2087。2/28 断言。48→96 kHz 是管理器与合成路由目标，引擎只渲染最终 96 kHz；未改生产让出点，未用 sleep，未模拟完整路由事务或测真实时钟。

## 交接与限制

`GIT_OPTIONAL_LOCKS=0 git diff --no-ext-diff --check HEAD` 通过；`git status --short -uall` 仅两处 M 和一处 ??，另核忽略项 `.build/`。新测试不在 tracked diff 内，须单查。下列 SHA-256 绑定最终证据：

| W 文件 | SHA-256 |
|---|---|
| Sources/AudioStage/App/AppController.swift | `74a7d6ef586d6fd4fe41fe6959d58637681bd63ff82a023073ed5c26d3692032` |
| Sources/AudioStage/AU/AUPluginManager.swift | `f790a3587e846a5fe4aeeff2855481b1b89e897c194c6c18a29f0ff6f6facd20` |
| Tests/AudioStageTests/AURequestRecoveryTests.swift | `cb3f84c797aabb16293fdd243227cdfc2974a04cc1dc5f094b4fd4c84748f6c0` |
| .build/g0e/evidence/run-1.log | `4829fdaa8a053a91734ada7348a9eaf10ae7e9dabd57aa72821671b75a63296c` |
| .build/g0e/evidence/run-2.log | `42d3874b4e43f5e51df1596d440804ca6026fb855a4379f8ffc5d69154bb5d86` |

仅 D 本轮 STATUS/REPORT、W 上述源码测试和隔离构建产物及日志，工具自动留存另按委托。无 Git 写入、安装、应用启动、真实音频服务、网络、用户数据或清理操作。所有加载及重入任务已 await，路由 worker 已 drain，无未归还 continuation；每次测量后关门排空，结束撤块卸载。两次前台均已结束；未派生后台，未扫描进程。原件和缓存留 W；回退边界为 C，不合入、不删树，D 工程无须回退。

主会话应独立核接点等价性和上述反例。未覆盖真实 UI 事件可达顺序、完整协调器与硬件、实际插件、物理存储暂读失败/拒写与 P03 联调；最小补证为另轮在安全隔离的真实协调器队列上核拒挂/切率时序，另按存储合同核原始请求持久性。无修复或发布授权。

FROZEN AS-039-DEV-029 r2 d712972e92f5f924293ccf4dd699e929d9fd6b46
