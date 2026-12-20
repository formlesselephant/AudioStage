# AS-039-DEV-028 r1 · P02 隔离交接

D HEAD b709836de74477df2cb3adb51529093cd129b733；F b2683bf03c01a64ab3cd2acb792545e7b87d0ce4 至 HEAD、索引、工作区限定集无差异。W active/g0e/AS-039-DEV-028-r1，rc3/g0e-dev-028-r1，C 52a04fceac9a03a97fcd689c09006e9fb61286c7。共库、路径、初态、输入指纹均合合同。仅 E2/E3，本轮未修复、未提交、未触实际设备/应用。非真机 R-13 归因。

## 结果与反证

run-3.log:77–242 仅 ReceiverIdentityAndWakeTests，3 项均红，共 6 条断言，18 身份 + 6 时钟 + 12 路由初态，每种两份，102 条路由前后快照。无过滤漏项或正控失败。前两次仅编译失败，未计入。按本任务「只有首选 UID 可信」判据，不外推其他驱动身份政策。

- E2 C VirtualReceiverManager.swift:179–205 名称含 BlackHole 且双向 ≥12 可作 fallback；286–303 与 activate 比较当前 UID 和候选快照，并非独立信任验证。E3 首错新测试:123，日志:83、88、97、102；仅同名 16/16、UID unknown **2/2 选中且 engaged**。每次布局、标量、mute、默认各尝试/受理/落定 1/1/1；假布局标志从无到目标 22，标量 0.75→0.25，mute 0→1，P→unknown，新读与落定相符。布局仅观察假端 setter 目标，无真实布局字节或产品读回。速率独立入口:112–127，实际 find → AtmosClock.negotiate(entry:true,current:恒真) → SampleRateController + 假 transport；同名 2/2 各 1/1/1，48→96 kHz、新读确认，断言:153。不是同一次连续五写，不含控制器 stillCurrent 和图启动。同步假写即受理落定，未模拟四类非默认写拒绝。
- 可信及先枚举同名再枚举可信各 2/2 选可信，四写同上，默认落可信；可信速率 2/2 同步确认。空候选无 prepare 机会，不计防住。选后消失、ID 换 UID 各 2/2 在 prepare 抛错零写；prepare 后换 UID 各已三写，activate 拒绝零默认；时钟换 UID 无写未确认。仅 prepare 速率不齐先写布局后失败，未触发调速。延迟激活 2/2 已受理，读 P 未确认，错误恢复后仍能落 V；不能用未 engaged、返回或清账证明排空。见:82–109。
- 路由 E3 :130–240。清醒默认先到、仅熄屏无通知列表先到各 2/2；持有 V 时默认通知只更新观察目标。P 消失后列表触发断开接点，应用 #2 恢复 P 被假端拒绝，仍 V、监听解绑、账本 restoring。重复通知、ID 先回、+0.25s 枚举可见均未再请求；+0.85s 再发列表，#3 受理落 P、新读 P、清账并重新起冷却。非定时自愈。日志 step 时间为动作后，before 在拨钟前。显式重新进入 V（非自动重连证明），二拔 #5 再拒，累计 5/3/3。无插孔上报且表不变 2/2 两拔仍 V，仅初次请求，不能证明插孔可用。
- 睡眠 2/2 在 P 仍可用时 #2 已落 P，后拔出、外部脚本选 T，唤醒恢复入口不改 T；再插并由脚本选 P、显式接管后二拔累计 4/3/3。直接外选 T 正控 2/2 清租约且应用累计 1/1/1。延迟反控 :178–181、233–236，测试:222 两次红：应用先请求 #2 恢复 P，2/2/1，外选 T 后无新应用请求，假端按指定次序落旧 #2 才 T→P，2/2/2。仅证明在允许迟到的模型中不能保证 T 留存，不是观测到产品再次发写或 HAL 实际如此排队。

## 到达边界与 029 交接

W AppController.swift:1518–1574、1627–1653、1754–1782、1819–1825 同步局部接点 defaultRoute、consumeReceiverListChange、sleepRoute、wakeRoute、releaseReceiver；原默认读取、Date、冷却、监听、profile、待机动作、恢复与物理续段顺序保留，无异步或弱引用变更。VirtualReceiverManager.swift:108–144、200–207、246–291、305–321 DeviceIO 枚举/信息/布局/速率、既有 UID 与 controlIO，默认仍原 HAL 函数。共享依赖 OutputControls/VolumeMirror、ReceiverListenerIO、RouteRecoveryStore/DefaultOutputAccess、AtmosClock、SampleRateController、OutputDeviceInfo；均未改。无 021 协议。

实际测试为上述同步判断及真实管理器与合成账本，不构造 AppController。列表断开回调仅接释放；sleep 的 suspend/stop、wake 的监控启动等用空效果；不含控制器外层 sleeping/switching 守卫、首信号、RouteTransactions worker、设备监听投递、物理续段、AU/管线或真实重连。快照 lease 为真实合成账本 UUID/phase，listener 为假 attach 序号:绑定 ID，monitor 为最后请求目标，不是内部 generation；worker 票号、系统监听代号、未注入来源均未知。完整链需另行授权隔离控制器构造、监控与图生命周期，不复制状态机。速率假等待不测时延。无 E5。

## 执行及证据

用户确认无其他重载，LOAD-2 B 单前台。W 下 umask 077，set -C，按 G0E 排他建隔离目录。实际命令如下，N 依次为 1、2、3（实际重定向为对应字面文件名），均退出 1。首次 run-1:79 测试局部函数缺 MainActor，run-2:6 方法引用转 Sendable；仅标注局部隔离与改显式闭包，未降断言。run-3 构建成功，首错如上。CLT 链接搜索路径警告未阻止执行。

```sh
FILTER=ReceiverIdentityAndWakeTests
W=$(pwd -P)
B="$W/.build/g0e"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

W git --no-optional-locks diff --check HEAD 通过；status -sb -uall 仅下列两改一新；新增另核无行尾空白。SHA-256：

```
b964c4d9d78e229e2e18b3ebf8802664a1291687d48166f5ed88429ba0f3e78a  Sources/AudioStage/App/AppController.swift
e988823164579a068f8bd0cbbeee1e364e0a4fa7157261cb994784e5f41110a2  Sources/AudioStage/Audio/VirtualReceiverManager.swift
25b41f748ed8181abd900aab0bdef0c4dc9685597ff80e443e914557745e445f  Tests/AudioStageTests/ReceiverIdentityAndWakeTests.swift
eaed0feb64e531ccf7cf10e511ad435084cf3d45fb204c25f69fa47010a71202  .build/g0e/evidence/run-1.log
ac5a1f8554319b37a4797974b7985e9aff3c09a179e74d9f3053a82cb51269d9  .build/g0e/evidence/run-2.log
3b9bedbe73e30895a8e3370a128f8c78dc28d879ae348a64f724ee222ef33f33  .build/g0e/evidence/run-3.log
```

回退：D 无源码变更；W 与日志留存，LEAD 可不采纳差异，以 C 为基线。本人不清理、不续写、不签收。

FROZEN AS-039-DEV-028 r1 52a04fceac9a03a97fcd689c09006e9fb61286c7
