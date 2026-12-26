# AS-039-DEV-033 r1 · G1-C 首次静音

**结论：已修复；同一隔离过滤器在 C 上红、修后绿。不代表集成或真机验收。** 未播种时，固定标量但独立可写 mute 的物理端在保护期和正常期都能落实首次 mute=1。未确认则不缓存成功，同值可重试。

## 实际差异与边界

- `Sources/AudioStage/Audio/OutputControls.swift`：只改 `VolumeMirror.changed` 的无缓存分支。无 mute 基线时仅放行 mute=1，经过原 `physical.apply` 的写前身份校验与写后回读，成功才更新缓存；拒写或回读不符继续保留重试资格。无基线 mute=0 不写也不缓存；标量的原初始观察、保护上限、已播种常规镜像均不改。
- `Tests/AudioStageTests/FirstMirrorMuteTests.swift`：独立内存假 IO。历史同类测试仅在预登记后作只读参考；此夹具显式区分只读标量与可写 mute，覆盖拒写和返回成功但未落实两种重试条件。
- 接入沿用 `VolumeMirror.changed(_:from:to:protecting:)`、`seed(from:to:)` 与注入 `OutputControlIO`，无新增 API。未改管理器、控制器、监听或路由；设备换代和待机继续由后续接入负责。

## 红绿证据

- 开窗：AS-LEAD-01 明确打开 G1-C。两次均为单前台 `-c release -j 1`，只运行 `FirstMirrorMuteTests`。`Package.swift` 无外部依赖；静态核查 suite 名唯一、Swift Testing 的参数为字面值、夹具只在所选测试内构造、显式注入假 IO，无默认或 suite 偏好、真实观察器、服务调用、夹具文件或异步退出工作；应用 `@main` 不作为测试入口。并未靠 `HOME` 隔离真实音频或偏好调用。
- `run-1.log`，退出 `1`：C 的生产代码不变，只加回归；构建成功，发现 1 suite / 4 个测试函数、共 7 个执行用例。保护期与正常期首个 mute 都留下 `physical.mute == 0`、`physical.writes == []`，重发未补救；失败链的拒写尝试也始终为空。两项测试函数失败（参数化各 2 个用例，共 16 条断言问题）；首个非静音和已播种正常变更两项对照通过。
- `run-2.log`，退出 `0`：同一套件 4/4 测试函数、7/7 用例通过；物理端拒写、接受但未落实后均重试并最终静音，已落实时重复通知未重复写；身份失配与读错没有写入；标量独立、初次不增益/解静音，已播种常规操作保留。两份原始日志均有 CLT 链接搜索路径警告，未影响构建；不作性能结论。

在 W 使用的命令（`N=1` 红测、`N=2` 复验）：

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(/usr/bin/xcrun --sdk macosx --show-sdk-path)
FILTER=FirstMirrorMuteTests
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

## 写集、回退与保留

`GIT_OPTIONAL_LOCKS=0` 下 W 的 `git diff --no-ext-diff --check HEAD` 通过，未跟踪测试另查空白及冲突标记；`git status --short -uall` 仅一个 M 与一个 ??，含忽略项核对另见 `.build/`。D 只写本轮 `STATUS.md`、`REPORT.md`。日志和隔离缓存留在 W。回退目标 C `df3b0f1c2895e60c702f42e94b25379a6882acf2`：主会话不接纳本轮两文件差异即可；若已集成，按该基线仅撤回本轮生产变更及其配套测试，不动其他任务和原始证据。本轮无 Git 写入。

| W 相对路径 | SHA-256 |
| --- | --- |
| `Sources/AudioStage/Audio/OutputControls.swift` | `b11c7110b9cc749eac30298ddf31ad6086f0fd5109866695bef9c763e0525a64` |
| `Tests/AudioStageTests/FirstMirrorMuteTests.swift` | `235747cdebb0ea473a302407040cf14307fac9250191c90347f070f27a8f8b99` |
| `.build/g1/evidence/run-1.log` | `c554f9ed97f756639ba7b14fd88957f58e921a8686f7db6adab811f93870d5ee` |
| `.build/g1/evidence/run-2.log` | `f3930ece6116b8c23458ad2d163a4258d7121c2b6e16c84df1d514e8d60d31e1` |

未覆盖：真实 HAL/设备、监听换代和待机、I/O 内部身份变化、其余测试及完整集成回归。未安装、启动应用、放音或操作设备、用户状态和全局配置。建议主会话保留两份红绿日志，非作者复核该补丁与后续接入边界后再集成；无额外改动建议。

FROZEN AS-039-DEV-033 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
