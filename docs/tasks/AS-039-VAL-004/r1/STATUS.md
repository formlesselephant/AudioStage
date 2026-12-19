# AS-039-VAL-004 r1

Submitted · AS-039-VAL-004 r1 已冻结，待负责人独审。

[REPORT.md](REPORT.md) 已复读，末行标记核实，SHA-256 `49d847c999526f21e4e421446e943f8641bd400bf35f4f28154139109ccb74a2`。

**窗口释放：B 已释放。** 原会话按用户明确空闲、无其他重载、批准双槽及本人交接的委托接续。分支、末行、C、限定差异、目录归属、原件和六源摘要、空状态与输出、工具定位均复核。按合同 requests 后 preview 各一次编译、符号及依赖审核、一次执行；两组退出，无在途任务或持有屏障，36/36 序列末态工作计数归零。R 留存待另行确认，未改生产或索引。

复现淡化反选错位、双链单改遗漏、仅新名展示不符及冷热预览次数和微小数值差；不代表真实 UI、文件系统、设备、完整渲染链、功耗或听感结论。详见报告的对照、分母、原始行号及未覆盖。无重试、无自行修复。以下均为准备阶段历史记录。

已领取。先登记技术核验中，后完成 LOAD-0/1。B 槽未申请占用、无需释放；本人前台命令已收尾，无后台任务或屏障。仅保留本轮目录与 R 至负责人验收后另行确认。未运行探针、测试、构建或工具链查询；无结果、未提交。

## 独立预期冻结 · 未读测试

- 每序列从空初态，正对照至少一次，目标独立两次。逐步对照请求、键、引擎身份、发布与退役顺序、偏好和展示。A→B 须实际到 B；发布前、淡化中、完成后三种回 A 均应最终为 A，旧 B 不得重占或提前释放。取消、超时、重连换代分记；屏障未到、未收尾或对照无效均不判通过。
- 双链 Auto Level 后仅 Music 改尾长，旧批次晚到不得覆盖任链最新键或丢另一链更新；对照先完成再改及反向单链，检查历史独立。缺文件、nil、抛错各不得假成功。异键三次阻塞和同键双目标分记启动、同时在途峰、废弃、实际提交与退出；累计数不证明线程或泄漏。旧/新/双/无名四组连续重连，展示应与实际命中一致，无文件不得伪命中。
- 96k/64 同单位 IR，热挂与冷启分配置和有效阶段，每八回调分别数预览、提交；按各自 D 对齐后逐样本比较非周期双耳全段，预期相同，报告首差、峰值、分母；非有限、哨兵残留或空比较均不能通过。计数不证明功耗。以上不证明真实设备、UI、素材或自然发生率。

## LOAD-1 记录

- 开发树 development/v3.9.0；末行 AS-039 VAL Open 明列本人 r1；先排他创建本人轮次并核本人 0700。C=`0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，cat-file 为 commit，rev-parse 三对象与共同规则逐一吻合，show 源码模板 3.8.0 / 1；限定路径 diff C HEAD 与 --no-optional-locks status 均空，结束复核仍空。command -v 已定位合同工具，未查实际 SDK。未读测试或其他任务成果。
- R=`/private/tmp/AS-039-VAL-004-r1-44316a7`，umask 077，排他逐层创建，实名、无链接、本人 0700。original 仅作只读基线；requests、preview 各自 src 三源，state/home/tmp/cache/out 分组独立、仍空。仅 git show C:Sources/AudioStage/白名单路径导出，二次 show | cmp 一致，shasum -a 256 如下。Python -I -B 仅路径、文本、生成与摘要核对。

```text
App/AppController be8e8b8833130f00b6493930746a7058a967827f3913a876545dacd00cd7f597
Persistence/PreferencesStore 94eec05adf634aa5605b784c5f0edef7e8fd1b4982892cf9f4f4df30e2dfdf90
Audio/AudioPipelineCoordinator b35887bfa6d7ce2db329c1f090764670974a5d0ce1e7e9ebb2d4eeaeb946dedc
Audio/RealtimeRenderEngine 35ccea0ad201c44d66227eca05f7ef0e57badecc8766fce67e6ad017aea85be1
Audio/RenderLifetime 02a9d7ef62bf214863b1da24d76c835d5ec774515ea5ee3176f5c73440f97a9a
Audio/BRIRLibrary bcb0356709e1a072ac28ad0435dff686cb11fba363f278f59ce55cd1ca1d823e
Audio/MIMOConvolverEngine 7ca7eb66f550be5451b7ff9b6d4671192af0485871df58baec83c471817852fd
Audio/PartitionSchedule 5188101638ad3b48c90edd9ac419977664fdc5f815d9125a1d1df3a429cab8c0
```

### 切片顺序及静态边界

- 两组 UnderTest：RenderLifetime 全、PartitionSchedule 全、BRIRLibrary 4–184、MIMOConvolverEngine 全、RealtimeRenderEngine 55/91/198–202/239–253/634–636/638–648/650–684/704–719/805–822。放开切片访问，去除无关 surround 回收，固定 96k、替代空间模式和无关硬件包络。仅原 MIMO 自带 unchecked。preview 在 processExactBlock 入口按 commit 累计；冷启先挂载再配置，热挂反序后 align；直接调用槽内 renderStereo，每种 24 回调含尾部补零，逐耳对齐取 1024 个输入样本，比单位参考及冷热差。仅覆盖调度及卷积，不含整机输出链。
- requests 续接 PreferencesStore 188–193/432–507，BRIRLibrary 213/306–329，AudioPipelineCoordinator 113–114/118–119/36/38/122–134/270–311/358–452，AppController 2291–2292/2300–2303/12–15/38–40/631–747/785–968/2374–2383。仅内存字典、合成设备及库；四种目录用独立内存路径集合替代 exists 和文件检查，无业务文件读写。构造工厂注入 nil，其余使用原卷积器；只取展示字段，跳过真实持久化及 UI。观测 detached 入口退出、槽发布/退役、FIFO。加载屏障有限等待并汇合；原循环时钟替换为同步受控 tick，模拟淡化回执、读者离开及换代，保留取消、版本、串行、判重及退役判据。仅证明给定握手下控制流，不证明淡化波形、HAL 重连、实际目录或线程调度。双目标历史用各自引擎的 stereo 输入检查 FIFO，不外推 Atmos 路由。
- 两组仅固定组名与绝对 state 参数；静态核对入口、依赖和空输出，不以 HOME 作隔离保证。未做类型检查、链接检查或动态验证。接续前须用户明确本人 B 窗口及负载条件，原会话复核身份、基线、路径、三源、工具和状态，再按执行合同逐步操作。

```text
requests/Fakes 939ebd4c47cbbcf9d6b935bf86970305c67457c49b1b835e3d5e63bec6852ba3
requests/Probe a0b9727de385e69c80a6b8c5e7b888d1b552bca792a22618c1eff4706c1dfffb
requests/UnderTest 9c3fd6d4539562cf24f5ea5de4b1738fbfbdc94f1d8cce3f2336e8174b870966
preview/Fakes cdff2f3411bd8a71fed9f1abcede3cd64a64426982c407e7bf796279d1d3da35
preview/Probe 62853d742562169a2bfb9ca736708907094b4512507dabffd25af34cdefe3bdd
preview/UnderTest 34d5baba600a4dfe9f3115b35ea9d3b4563a84b6e3d2916af3b2618b759464ed
```

独立新会话，未参与原实现或对应审查，仅知任务假设。用户授权先登记、本人状态及隔离准备，止于 LOAD-1。
