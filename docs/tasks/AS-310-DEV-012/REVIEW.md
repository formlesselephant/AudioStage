# Alpha 1 · 本地真机体验交付

2026-12-27，AS-LEAD-01 唯一 INT。用户要求真机并重置配置，见[决定](../../plans/post-v3.8.0/decisions.md#alpha-1-真机体验)。工程 `f9cc84a`，T171/172 独审默认启动和个人目录隔离。INT、开发树 Release 定向各 35 套 267 项通过；消毒器仅前一工程检查点有记录。未推送或发布。

- `Scripts/build-app.sh`，arm64 Release，macOS 27.2.1，minos 26.0，SDK 27.2。仅候选包设 3.10.0 / 3100.0.1 和 AudioStageHeadphoneAlpha=true，ad-hoc 重签；压缩解包与安装后严格验签及内容比对通过。标准房间继续可用，Alpha-Imports 单独存放导入，不扫描 Personal。
- `build/candidates/310-01/Alpha1.zip` SHA-256 `b40f88fecef7b4a01c04577bceeb210c040509e1c96648c03c385163b791dc4c`，可执行文件 `b1415a302e0ac4e35c0ec2578341bcecf9d9df70c8cb7b0f783fbfff3802efe9`。
- `build/backups/alpha-310-01/RC4.zip` SHA-256 `d0bd6c7715c17f720dcc948d057204c6115b20fef535310b3f44d1d3176e9ab1`，旧版 390.0.11 解包验签、逐文件比对通过，同目录保存原应用和 preferences.plist。首次导入过滤后偏好未通过读回，已先还原核对，再仅删除清单内 21 个设置并比对通过。保留迁移标记及 AU 原件；回退须先核空闲、保护用户新数据，再正常退出并恢复旧版，偏好单独决定。
- 旧进程未运行，默认物理输出空闲，虚拟设备空闲，无恢复日志。同卷交换后启动 `/Applications/AudioStage.app`，PID 90319，18 秒后路径及单实例复核。新库已创建，启用设备 0，未生成设备档，启动前后输出 ID 未变，无活动播放。真机交付操作仅主会话核实；未点击接管、切设备、写音量、放音或实测插件与听感。等待用户体验，不等于验收。
