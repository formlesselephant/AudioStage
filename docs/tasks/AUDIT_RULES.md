# AS-039-AUD · 八项静态审查共同任务条款 v1

本页和本人 `BRIEF.md` 合成完整任务书。适用于 001–008 首轮 `r1`。**准备好不等于已启动。先读路线图最后一行表格核对批次开关；若为 Paused，立即停在委托前，不创建 r1、不读源码、不开始审查。仅在用户明确恢复、主会话更新阶段记录并收到本人具体委托后执行。** 一条独立新会话只接一个完整 ID。用户发出“执行任务 AS-039-AUD-xxx，源码只读，按任务书回传”才授权该项及指定两份文档；仅问询、预览、泛称开始、缺任务号或授权冲突时先澄清。若用户要求严格只读，则不创建任何文件，直接在对话输出并请用户转交，不能假设主会话能读取聊天。

## 开工核对

1. 目标仓库 `/Users/elephant/Developer/experiments/AudioStage-v3.9-dev`、分支 `development/v3.9.0`，源码与测试树固定 `0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，候选 3.9.0/390.0.9。用 `git rev-parse --show-toplevel`、`git branch --show-current`、`git rev-parse HEAD`、`git cat-file -t <目标>` 和限定路径的 `git --no-optional-locks status -sb -- Sources Tests Scripts Tools Resources Package.swift`、`git diff --name-status 0a0d070 HEAD -- Sources Tests Scripts Tools Resources Package.swift` 核对，不刷新共享索引。身份异常、对象缺失或范围内有未说明差异，先停并报告。文档新增不改变审查目标。不得切换分支、恢复文件、拉取或改索引。
2. 核对 [AGENTS](../../AGENTS.md)、本人任务书、[手册](../standards/PROJECT_PLAYBOOK.md)、[工程 SOP](../standards/ENGINEERING_SOP.md)、[发布 SOP](../standards/RELEASE_SOP.md)、[协作](../standards/ai-sop/COLLABORATION_SOP.md)、[审核](../standards/ai-sop/REVIEW_SOP.md)与[资源](../standards/ai-sop/RESOURCE_POLICY.md)。不沿链接扩读历史。里程碑只取路线图最后一行表格 `rg '^\|' docs/plans/post-v3.8.0/README.md | tail -1`。阶段准备记录不是新授权；若已有暂停或取代指令则停止。允许只读核对系统版本、已安装应用版本、PID 和可执行路径，不读取实时路由、偏好或日志。不是本机时注明未核验。
3. 资料分层：任务书和 SOP 取当前开发分支；源码、测试、构建及工具取固定 Git 对象，优先 `git ls-tree -r --name-only <目标> -- Sources Tests Scripts Tools Resources Package.swift` 和 `git show <目标>:<路径>`，按需取片段。001–006、008 先按任务目标列文件覆盖和安全不变量，先读生产或构建入口、独立写出假设，再核测试。不读旧结论、Git 历史差异、研究报告、规划、风险与决策册、他人任务目录及输出。007 是唯一历史核对例外，按本人任务书。所有人禁止读主会话汇合页或兄弟报告。已看到的结论列入暴露范围，影响独立性时先报告。不要复制旧会话摘要。
4. LOAD-0，无跨任务前置依赖。只读静态分析，不编译、运行测试或被审脚本，不联网、操作真实设备、读私人数据或 `.build` 日志、加载 AU、安装工具、修改代码、写共享计划、提交、合并或发布。不可用会影响共享仓库的检查手段。出现高危听觉、内存、数据安全问题立即向用户和主会话报告，禁止危险复现。需动态验证时只提最小验证方案。

## 唯一交接区

- 仅在明确文档回传授权下，目标为当前工作树 `docs/tasks/<本人完整 ID>/r1/`。确保父路径真实、无符号链接，只以排他方式创建本人 `r1`（例如在本人目录执行 `mkdir r1`，不用 `-p`）。若已存在，不覆盖、删除或自行创建其他轮次；请主会话核实重复委托或恢复。纯对话模式跳过所有写入步骤。
- 仅可写该目录下 **STATUS.md** 与 **REPORT.md**。按[进度模板](../standards/ai-sop/templates/STATUS.md)先记 Running、基线、开始时间、职责。里程碑或阻塞时更新，不高频轮询。被暂停、读不到目标、证据不全或上下文不足时记实际覆盖、剩余工作及接续点，不能把半稿标已完成。工作树未跟踪的交接文件是预期产物，不做 git add。
- 报告按[成果模板](../standards/ai-sop/templates/TASK_REPORT.md)，中文。先一屏摘要，再列已审范围、未覆盖与独立性限制。发现编号 `AUD-xxx-Fnn`；对每条写范围、优先级、可达场景、触发时序、固定树路径+符号+行号、事实/推断、证据等级、已有保护和反证、影响、置信度、最小验证方法、是否阻塞及理由。静态证据不可标为本轮实测。无问题不硬凑数量。涉及其他模块记录接口事实，不联系其他审查者交换结论。
- 优先级：P0 涉严重听觉、内存、数据或不可安全恢复的风险；P1 重要正确性、可靠性或可用性；P2/P3 局部改善或低风险维护。严重度与置信度分开。主链 P0 或无法排除的严重危险先报阻塞；历史编号原样保留，另列今天的评级。不得自行判定正式发布。完整报告必须逐条回应该任务书的验收条件，给出具体例子或标明无法证明。
- 下列占位符替换为实际值。REPORT.md 末行固定为 `FROZEN <本人完整 ID> r1 0a0d070de4869ef98b45fc73ee3a8dcd4b5392af`，复读报告，计算 `shasum -a 256 REPORT.md`，将摘要值、相对路径、未覆盖与资源释放情况写入 STATUS，**最后标 Submitted**。不再改稿。回复用户「任务号、已提交或阻塞、两个文件链接、需要转达的紧急事项」。无遗留进程或未交代改动即可结束本会话；不自行接受任务。下一轮由主会话另行委托。
