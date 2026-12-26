# AS-039-DEV-036 r1 · T016 · P01 自动待机

已在 W `../../active/g1/AS-039-DEV-036-r1` 修复自动待机提前销毁保护 Tap。首轮 9 例中 6 例报错，修后和最终复验均 9/9。W `rc3/g1-dev-036-r1` HEAD 仍为 C `df3b0f1c2895e60c702f42e94b25379a6882acf2`。未提交、未验收。

## 交界与证据

- `AppController.swift`：待核验或阻断时不排期；会话失效取消旧计时器。核验成功、明确允许两条路径重新采样活动并按原 30 秒规则调度。倒计时绑定 revision 和音量代次；`canEnterStandby` 检查唤醒、启用、代次、无待核验/阻断、当前设备归属、`matchesRoute`、无目标活动。拒绝/关窗不产生授权。未改用户停用、睡眠、断开、退出的停图策略。
- `AudioPipelineCoordinator.swift`：`armVolumeCheck` 清除授权记录，`authorizeVolume` 只在实际渲染票据成功后记代次。`transitionToStandby(expectedRevision:volumeSession:ifEligible:finish:)` 复用串行转场，入队执行和淡出结束两次查当前资格、运行态与授权；停图前同步复核 revision 和取消。同一图撤销淡出，替换图不碰；不改停图顺序、gate 排空、失败保留和 finish 清理。普通转场 `ifCurrent` 默认 true，不要求待机授权。主会话后续接入请保留这两处放行回调与停图前复核，不绕过 arm/authorize。
- 先预登记，后核指定历史参考。红测只加 `init(offlineDryRenderer:hardware:)` 和原样转发 `transition(preserveTap:false, expectedRevision:..., finish:...)` 的待机入口，额外形参未参与决策；生产 init 不变。假 HAL 显式设备，真实离线 dry 渲染 96 kHz / 512，未注册事件监听或启动 relay。测试文件三轮不变。
- `run-1` exit 1，编译成功。首次信号前、首块静音后未允许，均实测 `pause → unregister → aggregate → tap → finish`，非单纯 finish 错误。旧代次也错误停图。另三例（重置票据、恢复活动、取消）靠第二次资格探针注入；红测旧转发没有探针，故这三例是复核缺失的对照，不声称旧版已发生空窗内事件。正常放行、过期 revision、pause 失败为对照。
- `run-2` exit 0；随后保留控制器到期时原 IOProc 守卫，避免既有错误态进入待机失败处理；`run-3` exit 0。每次仅 1 suite / 1 参数化测试 / 9 例。阻止时检查无停图事件、revision/运行态/Tap 保留、待核票据仍静音、有效授权后合成 PCM 可恢复；正常放行停图顺序正确；pause 失败不继续销毁。仅 CLT 链接搜索路径警告。

## 复现与摘要

W，G1-F，前台单命令，私有目录按合同预建；N=1、2、3 依次执行，最终 N=3。

```sh
umask 077
B="$(pwd -P)/.build/g1"
SDK=$(xcrun --sdk macosx --show-sdk-path) || exit 1
FILTER=StandbyProtectionTests; N=3
set -C
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$FILTER" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-$N.log" 2>&1
```

`git diff --no-ext-diff --no-textconv --check HEAD` 通过；`git status --short -uall` 仅下列 M、M、?? 三项。新增测试另核无尾空白。SHA-256：

```text
1ba9d346b8311eec8ecfa13a96075489a3d2ebd23e3e09a7cd9ec8c77b90f326  Sources/AudioStage/App/AppController.swift
4ca43fd8f68a358135bb0e8899551e8f29a6e9bd143c3fcffa7faab4cbf4e1fd  Sources/AudioStage/Audio/AudioPipelineCoordinator.swift
f0246f53f99e9e597e553eb4caae51675fa61b533602d388ae443a86f57fd610  Tests/AudioStageTests/StandbyProtectionTests.swift
8d1f65e4fa49a87a305d5dd434c624d64fedaa2731a3ecb62c6d3d5aed412f07  .build/g1/evidence/run-1.log
ff33785200a7387110a2399f4c47ef38ab2448e144d75b9db79affb378ec65d5  .build/g1/evidence/run-2.log
f81a0f7b07005f6ed3fee40150e117d23b7657649af66aafc5de5224362992ad  .build/g1/evidence/run-3.log
```

红测两源码 SHA-256（同序）：`dae147fd0a5532e82ce2fd9b2f51c12a4ffc23132b14c4d0dd65e229cc47140b`、`8093cfef66e1d78afb8c6fd18a23a29d959e7a87fe2eb68379803bd3e167562f`。run-2 控制器 `a8e89fa6929e6c6e2339349ea4eaba94f8d4317207a60d47a79a75426f0fe227`，协调器同最终。

未实例化 AppController，未跑 UI、真实 30 秒计时器、真实路由、偏好、AU、设备、全量回归或消毒器。警告拒绝/关闭按相同的未放行渲染状态覆盖，控制器接线及真实活动与路由查询只静态核对。需主会话独立复核、串行接入与集成回归。回退：不接入本组三项即为 C；若已集成，仅反向撤回本组三项，保留后续交界改动。缓存、日志和原件留树。

FROZEN AS-039-DEV-036 r1 df3b0f1c2895e60c702f42e94b25379a6882acf2
