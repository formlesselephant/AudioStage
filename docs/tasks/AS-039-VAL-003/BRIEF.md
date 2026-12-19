# AS-039-VAL-003 / r1 · RT 退役与 AU 回调

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。B 槽，`R=/private/tmp/AS-039-VAL-003-r1-44316a7`，G=`lifetime`、`pull`。原 V3 前两项。全内存，state 无业务 IO。

- 可导出 GRAPH、`Audio/RouteTransactions`、`Persistence/PreferencesStore`（仅类型）。参考 `RenderLifetimeTests.swift`、`EnduranceTests.swift`、`FinalOutputTests.swift`。假硬件、假单元、手动事件投递，原 gate、slot、协调器、processIO 与 AUOutputSafety；不注册系统回调、不创建 AU。96k/512，非主执行器调用。计数屏障是夹具，不声称 RT 合规。
- `lifetime`：在读者确已持有本代时暂停，block 只捕获独立屏障和数值，不能捕获 owner；弱引用与外部析构计数，撤去驱动强引用，核闭包、观察者、defer 和局部变量延寿；另用无宿主持有的独立对象证明计数器灵敏度，不解引用已释放对象。停图失败、超时、拒绝解绑，在途析构 0；放行、排空、成功解绑并释放后恰 1。对照正常退役。另在旧 revision 已捕获后重启，旧提交 0，新块左右特征误差 <1e−5；核门关闭、排空、提交及释放先后。未到屏障无效。
- `pull`：稳定 Wet、单位外部增益、0.625 输入、故障前两路 .25。连续报错逐帧有限，首块绝对值 ≤.25，96 帧下坡加 191 帧前瞻后精确零；恢复换特征核旧尾。查全部中间块，对照正常单元。递增双耳不同序列比较等长单拉、同块两次 256 不同时间戳、上块 512 本块 128 请求 256 的借址和拷贝。只用已分配、容量已知且充足的合法 ABL，越界风险停在返回元数据，绝不越界读；区分支持的合同与假设外请求，核明确拒绝、约定补零、重复或旧样本。记录首差、峰值、分母与未证所有权边界，不推断真实第三方行为。
