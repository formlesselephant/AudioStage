# A1b.4a · 原生快选与保存控制面隔离验收

2026-12-27 18:39 +08:00 · [范围](BRIEF.md) `d896715` → `4ec485090d205aceaa0e0cb3a502a4e8fcb96b7c`，INT 快进开发树，6 源码、4 测试文件逐字节一致。基线 180 项，INT Release、ASan、TSan 及开发树 Release 各 26 套 199 项通过，两树 arm64 Release 构建通过。T132–141 收口。回退可反向提交工程增量，不重置工作区。

复审追加反例：同 DAC 恢复草稿并再次选择原预设时，保存会令待确认目标停留在旧修订，导致 Apply 失败。只在本次成功提交的 ID 与待确认目标相同时更新目标；另存不改变待确认目标。两条路径确认前均静音。竞争写导致存储句柄失效时，旧会话拒绝操作，须重新打开存储，不宣称自动重载或合并。

## 已验与未验

- T132 控制面、T133 原生快选、T134 选择草稿反例、T135 保存渲染反例、T136 日用隔离边界、T137 保存事务、T138 原生命令判据、T139 保存授权、T140 控制面时序、T141 原生界面独审。主会话封闭只存不放行、旧回调和重入窗口，补故障测试及同名显示断言。主会话执行构建、运行、比对及提交，未由第二人复跑。
- 正式 `StatusBarController` 有互斥的现有日用 Actions 与显式注入 HeadphoneControls 两条构造路径。注入路径仅提供原生 Headphones 入口与 NSPopover，不接旧硬件闭包；日用应用仍走原路径。快选按 ID，只有实际应用才勾选；同名显示另加身份标记。Focus/Wide 只暂存，不声称试听。共享更新核全体 DAC UID 字节集合；另存只改当前关联。候选实际探测、最终重验、预设与绑定一次提交。取消不自动恢复声音，断连后只允许原 UID 取回草稿，重启不恢复授权。
- 反例：模拟待切换保存直接调用原宿主保存后仍能取得 PCM；新增只保存模式不发布活动票据，不再依赖调用方取消。旧回调在同 UID 重连后晚到会撤掉新保存基准，按原票据限制撤权。另存成功、退役旧图时同步重连会重提已保存草稿，改为提交后退役前消耗本次草稿。均在 INT 先红后绿。并验证错误共享范围、写入失败、AU 失败、取消、竞争、重试、重开与两台模拟 DAC 的 PCM。
- 仅用隔离假 AU、合成 PCM 和档案。原生组件编译并验证不加载视图的呈现与命令入口；没有启动应用、挂系统状态栏、展示弹层、实点、试听或验证键盘、读屏、长文本和最终视觉。未统一迁移常开面板、接入实际设备或真实插件编辑器；未读写个人配置、安装、推送或发布。未批准 A1b.4b。

## 证据

INT `.build/run-offline.sh` 与 `.build/evidence/filter`，两树 `.build/a1b-int-009/<模式>/evidence/`。Release 单作业、禁 XCTest、CLT Testing 插件，按名称过滤，ASan、TSan 分开。独立 TMPDIR、CFFIXED_USER_HOME、scratch；沿用上批测试根白名单，在各树 `.build/a1b-int-008/<模式>/fixtures/009-<轮次>` 新建专用目录及 UUID 子目录。不是全量测试。

| 日志 | SHA-256 |
|---|---|
| INT release/save-red | `01cc310527ad85952e405a08393f2954181f077398d10781d0f51b631b9baf26` |
| INT release/late-red | `0c2c6abdf61c5e514ca8c8de0d1e9b02b1a7f35713fdea0bcf08c56e8a6b4353` |
| INT release/reenter-red | `3d241fb9479a88aa4f86cdee57404dc3cda806ee473a9fc4e0805f9f586d41f5` |
| INT release/revision-red | `3baa663a65bb954cff4586500b2b9362c9f7d99b0b657d0607737376b7fd8b8a` |
| INT release/final | `0b44e1c601b91163d2727fc410a889242fffaddd0fef929b4aa807a3d0ce9d2b` |
| INT address/final | `1e57903d5fcab28fe687d7e14257f752d7a732f9c84b58e37331e4acd9e09ca6` |
| INT thread/final | `9c65d2df6285078662f7a12e641b12fb84d650611855219b2cdc46b703ac8957` |
| INT release/final-build | `2164a0d6d8e71130ff8d72121dfa7f6d52a5ff6ba302af90cab5fe842bf2d0d8` |
| 开发 release/final | `5a3a09cbb64ad752957605e2c1d0abc2d1568b3a2891631a774b16e7b3ef3347` |
| 开发 release/final-build | `e842c1d5ce181f2a89a6566763adab7fa7eb8bf4b6502adecf12bba46e47acc2` |
