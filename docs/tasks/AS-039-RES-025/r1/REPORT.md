# AS-039-RES-025 r1 · P06 AU pull 边界

**E2 判断**：当前只可靠定位到窗首。128 帧窗请求 256 时，两个有效足量目标会得到前 128 加零；传 nil 走宿主借址扩展则可能读到上窗尾。后者是应防御的旧数据暴露，不是符合公开调用前提的插件复现，也不是堆越界证据。另一个独立问题无需 nil：同轴有效 T+64 请求仍返回前半窗。建议先限定可兑现的输入范围，不能提供就显式失败。

## E1 · 独立合同

本机 macOS SDK 27.2，以下相对 System/Library/Frameworks；A=AudioToolbox.framework/Headers，B=CoreAudioTypes.framework/Headers。先读公开头并在 STATUS 登记，再对照源码与测试。

- A/AUAudioUnit.h:86–110：pull 的时间是输入渲染的 HAL 时间；下游变采样率或时间伸缩时 “sample time will not be valid”。帧数是 “input requested”，另有输入总线索引。B/CoreAudioBaseTypes.h:825–843 标志表示 “sample frame time is valid”；不能只读数值。
- A/AUAudioUnit.h:100–106：调用 pull 的 AU “must supply valid buffers”，mDataByteSize 要与帧数一致（B/CoreAudioBaseTypes.h:156–167 为字节数）。宿主可填入或替换成自有存储，保证到 “next render cycle”；错误则输入视为无效。不能由可替换推导出允许传 nil。
- A/AUAudioUnit.h:119–145：外层输出不同，入参指针 “may be null”，此时 AU 持有至下次 render 或释放资源；非空则写入所给缓冲。外层错误则输出无效。A/AUAudioUnitImplementation.h:185–203 内部 render 其他参数同外层。
- A/AUAudioUnit.h:536–544 “can render at once” 是 AU 单次渲染上限，分配前设置；A/AUComponent.h:759–762,838 的 -10874 对应向 AU 请求超过其上限。不能把超当前窗等同超该上限。所查声明未规定 pull 与外层必等长、必同起点、分拉次数或顺序、重拉禁令、跨时基换算、窗外补零义务、特定 pull 错码或内层错误必原码透传。

## E2 · 固定对象与矩阵

D HEAD `56fcd575e103cd5c53a2516b9541ee4bb47ae4af`；C=F `063e22daaff423bde47648aa4f9fa47ea3e24598`。下列 R、S、M 相对 C:Sources/AudioStage/，分别为 Audio/RealtimeRenderEngine.swift、Audio/AUOutputSafety.swift、AU/AUPluginManager.swift。

M:257–280 在输入输出 bus 0 设置相同采样率的双声道标准格式、上限后分配；M:216–223 取 renderBlock。R:55,290–300,354–391 预分配并初始化每侧 8192 Float，空间输出与 pull 共用。R:778–787,882–889,1090–1108,1127–1142,1162：当前 N=min(输入,输出)，存 N，外层传 bus 0、有效 sampleTime T 和 hostTime，之后计数加 N。R:2184–2251 闭包忽略时间、flags 与 bus；q=min(请求 n,8192)，a=min(q,N)，均从源 0 开始，正常返回路径一律 noErr。

|请求或条件|合同边界与 C 行为|最小防御策略，非 SDK 强制算法|
|---|---|---|
|有效同轴 T，n=N 或更短|可取当前前 n；R:2190–2210 双平面按 q×4 声明|核 bus、格式和容量后交付；同 T 重拉应可重复，不用消费游标|
|有效同轴 T+d；分拉、乱序、重拉|时间指向输入，未承诺任意调度；C 每次重读前缀，等长但 d>0 也不成立|仅在同速同原点且差值有限、整帧、0≤d≤N、n≤N−d 时按 d 取；否则拒绝。不能假定每次前移 n|
|sampleTime 无效或时基不明|C 仍取前缀；没有可据此定位的偏移保证|仅另有明确同步约定才能映射，否则报错；不从无效字段或次数猜位置|
|超窗或 n>8192|拷贝补零至 q；借址无补零；超过上限被截短仍成功|先拒绝，勿以截短成功；若产品明确采用补静音，须完整填足且两路径同义，不直接借旧尾|
|容量、布局、bus 异常|AU 负责有效目标；R:2194–2248 先改长度未核原容量，双平面只管前二，另有单声道、交织分支；空列表或交织 nil 可无交付成功|只接已协商 bus 0 双单声道 Float，写前整组核对非空、通道、字节数及安全乘算；不足拒绝。声明不能证明实际分配，虚报容量仍未知|
|拷贝与借址寿命|R:291–298,369–371,2185–2210,2224–2226 强捕获存储，仅 nil 分支直接给源址；分配存活不等于样本有效|最简只拷贝到合规目标；若替换，须自有、范围足且至下一周期仍有效，不能下次 pull 就复用覆盖；未证跨生命周期和并发安全|
|错误响应|R:1142–1160、S:35–69 只看外层状态、输出形状地址、长度及有限性，处理静音、失败淡出和恢复；不核输入来源|拒绝时返回非零且不交旧址，AU 不应使用无效输入；若宿主要对被吞错误也降级，需逐周期记失败并纳入外层判定|

## 测试能证明什么

仅阅读 `733ffca97d3a409c3c6dac95a02588f21679aa75:Tests/AudioStageTests/AUPullWindowTests.swift`，不假定该提交生产代码等于 C。按该刺激推演 C：18–53 两耳新旧标记不同，copy 提供足量目标且强制原址（比 E1 更严），borrow 给 nil，立即复制，未测地址持续有效。56–120 每次新引擎、96 kHz、先 512 后 128；假 AU 清输出且记录 pull 后返回成功，不能由无输出故障推出输入正确或旧音已播放。

1. 等长正控与反证：75–93,123–148 校核时序、形状和前缀；等长通过不能排除错位。若当前区未写或源标记不符，先排除夹具/上游差异。
2. T=512 请求 256：R:1090–1099,2019,2061 的按帧拷贝路径只更新当前长度；若上窗写满且中间未改尾，借址每耳宣称 1024 字节，索引 128…255 仍是旧标记，位于 8192 内。copy 明确清该段，是反控；首次初始化为零也会遮蔽问题。测试 133–154 接受扩展请求失败，否则要求尾 128 全零，旧标记命中数仅打印；非零本身不证明来源。拒绝或覆盖旧尾即可反证该路径。
3. 分拉实际为 T/64、T+64/64、T/64；80–90 第二次仅保留 sampleTimeValid。两模式在 C 都取 0…63；同轴第二次应为 64…127，第三次回前缀合理。142–148 对第二次只打印两种比较后跳过样本断言，故绿也不能证偏移正确。若时基不同则不能套用该偏移预期；不能据此断言真实 AU 违规。

## 复核与退出

实际命令摘要：`pwd -P`、`id -u`、`ls -ldn`、合同指定路线图末行、`umask 077; mkdir` 本人 r1；`git --no-optional-locks` 下 `rev-parse`、`branch --show-current`、`ls-files --stage`、`diff --name-only F HEAD`、`diff --cached --name-only F`、`diff --name-only F`、`status --short -uall`（后三类限 Sources Tests Scripts Tools Resources Package.swift，均无差异，F 的 Sources、Scripts、Info.plist 标识匹配）；`xcrun --sdk macosx --show-sdk-path` 与 `--show-sdk-version`；公开头 `rg -n`、`nl -ba`，固定对象 `ls-tree -r --name-only`、`show SHA:路径` 配合 `nl`、`rg`、`head` 定位。

静态分母 3 个生产文件指定路径及 1 个测试文件；测试设计 3 计划×2 模式×2 独立初态，实跑 0，首错不适用，无 E3。未测无效时间、异常容量、插件行为、跨周期寿命或听感；不外推发生率。无执行偏差。LOAD-0，无 W、后台或窗口；写集仅 docs/tasks/AS-039-RES-025/r1/{STATUS,REPORT}.md，无产品改动可回退，保留交接由负责人处置。

FROZEN AS-039-RES-025 r1 063e22daaff423bde47648aa4f9fa47ea3e24598
