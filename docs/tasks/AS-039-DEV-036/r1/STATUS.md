# AS-039-DEV-036 r1 · T016 · Submitted

Running 准入与预登记：

D development/v3.9.0 F=0d6513373907b8dc6952f079af9903c97a805462 四件 F/index/文件一致；W rc3/g1-dev-036-r1 C=df3b0f1c2895e60c702f42e94b25379a6882acf2，inode 51390847，本人 0700，共库、物理路径、无链接、无构建目录、含忽略项干净。LOAD-1 准备，G1-F 未开不构建。

独立预期：仅当前代次已获有效放行、仍无活动且未取消、路由 revision 未变的自动待机可越过不可逆停图点；初次核验前、拒绝或关闭警告及排队后失效均不能释放唯一保护 Tap。失败对照：以离线假 HAL 观察未获授权候选是否实际停图、销毁保护或失去运行态；同路径有效授权应能正常待机。先固定反例再修，不扩大用户明确停用等其他语义。

主会话已另开 G1-F，限 W 独立前台 Release -j 1，FILTER=StandbyProtectionTests。红测接点：离线 dry init 不装 reset relay，生产 init 不动；将待机既有 transition 原样转发，新增参数暂不改变判定。

Submitted：首次 6/9 失败，修后及最终 9/9 通过；W 仅两处生产文件和新增测试，保留缓存与日志。冻结 REPORT.md SHA-256 `a06141976cb1d96ec1450131de6f06af571721be5f175e886123805f9abd6188`。前台已退出，无后台，释放 G1-F。T016 停写，控制器交还 AS-LEAD-01 复核、接入；未提交 Git，未自验收。
