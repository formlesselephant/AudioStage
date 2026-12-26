# AS-039-DEV-041 r1 · T021 · G1-J

控制器已接入档案和 AU 存储结果，供非作者核证。最终 Release 离线 1 套 7/7；不代表真实宿主、实机或整线验收。D 签发 F=9bb61f521e54fc833d94972248619a4d0e621670；W `../../active/g1/AS-039-DEV-041-r1`，`rc3/g1-dev-041-r1`，C=8005b729512c1250cb376c9f3a8b3bcf15123fa9。

## 差异和接线交界

- `AppController.swift` 增加主线程 `ProfileHandoff`，区分 readDeviceProfile 各结果。坏读撤销档案写权，锁到显式 Reconnect 后成功重读；None 不绕过坏整档。仅确证 `.missing` 且完成绑定才沿用 C 的当前设置初始化，包含增益和插件选择；这是主会话确认的初始化政策，不复制 AU 状态、未决写或放音授权。普通写要求活动档案、AU 管理器、管线输出 UID、物理路由及音量会话一致，不退回当前设备。迟到增益仍由原票据与属主门控，停图和 requireAU 均使旧意图失效，未改增益算法。
- 保存失败记录原 UID 和档案快照；换目标前重试，不从新设置重建。AU 写错保留原实例和归属，阻止破坏性换档/换插件；停用、睡眠、退出不以写成功为前提。无成功恢复的只读失败不冒充脏写，允许显式选 None。接入管理器 Bool、hasUnsavedState、stateError 和仅刷新状态的 onStateError；异步挂卸核取消、UID、实例，失败回调不再清后继块。
- **主会话串接处**：启动、默认输出、设备列表和接管动作不再抢先套档。`reconnectPipeline` 成功 `stopForConfiguration` 后、准备 BRIR 和重启前只在 `prepareProfileWhileStopped(realDevice)` 交接。保留 `canConfigureWhileStopped`、`ownsVolumeSession` 和 `matchesRoute` 约束；若路由尚未确认，不能借用候选 UID。先 requireAU(true) 并摘旧块，ready 且恢复及采样率配置成功才发布，失败保持需要 AU 且空块以阻止 Wet，不以提前拆 Tap 代替。停用仍按原路由流程释放。集成需复核恢复账本后的实际物理目标、延迟时钟重入和确认失败后的重连，不要把套档移回停图前。未改接收器、时钟、路由恢复、格式、P04 策略或实时路径。

## 对照和执行

先核 Package、测试发现、应用入口与终止路径；唯一过滤命中为新增套件。没有构造 AppController、AUPluginManager、真实 AU 或使用任何真实服务、偏好、硬件。使用生产 ProfileHandoff 与 AUStateOwnership、内存状态和闭包替身。C 的 `deviceProfile(for:)` 为 `readDeviceProfile(...).storedValue`，先等价提取其分支：有值 apply，其他 initialize。run-1 编译通过后 1 测 3 处失败，`.failed/.invalid/.unresolved` 均实际选 initialize 而非 block，`.missing` 负控正确，退出 1。run-2 新夹具嵌套 #expect 编译错，退出 1，不计红测；拆分断言后 run-3 退出 0，6/6。再补初写失败与停用重试、整理错误优先级和实例检查后 run-4 退出 0，7/7，CLT 两条搜索路径类别警告仍在。覆盖坏读显式恢复、拒写快照/重开、首次建档失败、停图和身份、AU 原属重试、迟到修订、未决和损坏校准、有效设备副本、None 条件。

W 内同一前台命令，N 依次 1–4，最终 4，排他日志：

```sh
umask 077; B="$(pwd -P)/.build/g1"; SDK=$(xcrun --sdk macosx --show-sdk-path) || exit; N=4; FILTER=ProfileHandoffTests; set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1; rc=$?; echo "run-$N exit $rc"; exit $rc
```

`GIT_OPTIONAL_LOCKS=0` 核 W `git diff --no-ext-diff --check HEAD` 通过，`git status --short -uall` 仅 M AppController.swift 和 ?? ProfileHandoffTests.swift；另核新增文件无尾空格。D 仅本轮 STATUS 与 REPORT。W SHA-256：

| 文件 | SHA-256 |
|---|---|
| Sources/AudioStage/App/AppController.swift | 6e0f41323e25559acdb4143def4b98548773ccf52eec41293a79408fa3710976 |
| Tests/AudioStageTests/ProfileHandoffTests.swift | c54365e43593a124a8ae146a43e4ebaf844773598fdbbe8b75c91e94a135b2d5 |
| .build/g1/evidence/run-1.log | 31a8e9a82239ab5d69e50a38565ea283830f094d7d8efc53f5e7750100031ff9 |
| .build/g1/evidence/run-2.log | 966e26a4bb87cd3b78b569e249abbc0cb7beba45ddad7e92b1b9391d7c63f3ca |
| .build/g1/evidence/run-3.log | d8b576e768bda0d9fee638ee0700c935c9583c7ceca27cd6e077e013469760bd |
| .build/g1/evidence/run-4.log | e56c2c77c625e7f92a3ebd45566ad833dedf6ebbcec652d879ced0dc8ec517e7 |

未覆盖真实回调时序、窗口、实际设备切换、持久化介质故障、PCM、全量回归；内存重试不能保证持续拒写后退出仍保存本次编辑。建议非作者重点核 A 拒写后 B 不挂旧块、显式 None 仅解除 AU 读错、退场不被写失败阻拦。回退：主会话不取本增量即可保持 C；若已串接，仅反向撤本人两文件差异，保留后续路由接线和本轮原件，不重置偏好。未提交、未清理。

FROZEN AS-039-DEV-041 r1 8005b729512c1250cb376c9f3a8b3bcf15123fa9
