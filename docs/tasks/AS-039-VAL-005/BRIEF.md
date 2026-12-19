# AS-039-VAL-005 / r1 · AU 档案至实际 Wet

**Ready，未委托。** [共同规则](../VALIDATION_RULES.md)与[执行合同](../VAL_EXECUTION.md)均必读。B 槽，`R=/private/tmp/AS-039-VAL-005-r1-44316a7`，G=`session`、`selection`。原 V2 场景 2–3。须独立串联，不读其他验证成果。

- 可导出 GRAPH、`AU/{AUStateStore,AUPluginManager}`、`Persistence/PreferencesStore`、`App/AppController`、`Audio/BRIRLibrary`（仅值类型）。测试参考 `FinalOutputTests.swift`、`RenderLifetimeTests.swift`、`SafetyTests.swift`。每组限 state 内合成 plist、JSON 和内存 defaults。去标准目录/defaults 回落，使用假设备、目录、实例工厂、参数观察、受控时钟与 UI 记录器。仅假单元提供 fullState、分配接口和内存 render block。禁真实组件、VC 和格式协商。保留管理器及宿主实际选择、恢复、取消、挂接与保存分支。
- `session`：新建 A/P=.5、B/P=.25、A/Q=1，以独立键与值确认。经原存储、管理器、协调器发布到原 `processIO`，96k/512 双耳各 .25，房间关、单位增益、限幅不动作；A→B→A、A/P→A/Q、重建、旧防抖在换档前后放回。恢复后稳态应 .125/.0625/.25，误差 <1e−5；先对齐独立预计的 191 帧限幅延迟及淡入，逐块核实际调用实例、首个有效 Wet 和全段，旧实例特征与错键写入均 0。对照故意错误的合成状态能否被判据识别。禁止直接给引擎装块来代替管理器；链路不通须明确止点，不能把分段证据相加称全链。
- `selection`：B 指定缺失插件，从 nil、其他插件两入口，与明确 None、正常已安装假目录对照。请求不得静默改写、错用校准或无提示放行。阻塞 A 首次实例化后切 B 明确 None，分别在最终同步前后放回；X→Y→X 摘块前反选；独立触发第二次挂接超时并重选同项，对照首次失败及成功。须核受阻点确为目标操作，记录最终意图、UID、采样率、selected、required、实际 block、Wet、错误及可重试性、持久化与重建；失败不可伪报已生效。仅报告行为，不自定降级策略。
