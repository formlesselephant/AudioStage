# AS-039-DEV-038 r1 · T018

Running · AS-LEAD-01 指名，G1-G 已开，仅 W 私有 .build/g1 八目录、前台 Release -j 1 AUStateOwnershipTests。D development/v3.9.0 F=a1d332d719861a64dfe4bd4e1a4f8012d42155e0 四件三方匹配；W rc3/g1-dev-038-r1 C=56706a176a91a5c4a7597b2b9003424bc9cf5a24 inode 51402011 共库、本人 0700、初始干净无链接无构建目录。

独立预期：只接受已知设备、当前实例、明确有效或确实缺失的归属；旧全局不适配任何设备，未决/损坏/读失败明确阻断，重读成功解锁。缺失只接干净初态。失败对照：A 已恢复后 B 缺失不可继承 A；读失败后保存不能覆盖原件；排队保存跨 UID 或实例必须失效；写失败不能报告成功或丢失重试。测试仅用合成内存替身，不启动服务。

红测接点：同文件抽出实际 restore/save 决策，等价用 readState(...).storedValue 代替 loadState，保留 nil → factory、忽略写结果；默认调用路径不变。发现与退出核对：无外部依赖，Swift Testing 参数为常量；旧 AU/偏好初始化位于其他测试体，App 的 main 和惰性静态 delegate 不在本测试路径；无退出钩子。负控为未决全局 + 可写替身，期望不应用且零写入。

Submitted · P03 宿主归属、重读、代号隔离、失败保留与 UI 通知已交；run-1 红 4 项，run-2 5/5，run-3 6/6，退出码 1/0/0。待主会话复核与控制器接入。REPORT.md SHA-256 `b3d9e23d927e58156da4d76aca0f44da78090af6753cf71bbc5ed8162a682aa1`。前台已退出，无后台；释放 G1-G，原件/缓存/日志留 W，D/W 停写。
