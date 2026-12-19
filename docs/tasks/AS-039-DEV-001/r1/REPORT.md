# AS-039-DEV-001 r1 · P01

E3 本轮隔离复现：新 VolumeMirror 未 seed 时，首条 V 静音和重复通知均未使 P 静音。不是产品验收。

D development/v3.9.0 HEAD fa9fa8af718b00706e61bdc0cebe0b7075e5dd56，W rc3/g0-001 HEAD C d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147。共用仓库，C 三对象与合同及 0a0d070 一致。D 限定代码路径无差异。初核偏差：读合同同时执行了未限定的 git status -sb、worktree list 和路线图 tail -1，看到无关路径名与分支元数据，未读其他成果内容；随后按合同核末表行和限定路径。W 初净，复核无跟踪差异，仅下列未跟踪测试和忽略的构建目录。无暂存、提交或生产修改。

## 复验

W/Tests/AudioStageTests/FirstMirrorMuteTests.swift · SHA-256 `4050199dad37fadae6aaa340207d8794d14a493af6b5ce077b667c931df8ddb2`

B/evidence/run-1.log · SHA-256 `4ca7ea3ea60596d4c786a2231c7a6dda6459844c4fc5bf6c7f39f2c06ffc43d5`

在独立干净 C 加上述测试，按 RC3_G0 隔离建目录与获批窗口，W 为工作树绝对路径。原命令如下，复验不得覆盖原证据。

```sh
umask 077
W=$(pwd -P); B="$W/.build/g0"; SUITE=FirstMirrorMuteTests; SDK=$(xcrun --sdk macosx --show-sdk-path) || exit 1
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

一次前台，退出 1；CLT 链接搜索路径警告但构建完成。仅 FirstMirrorMuteTests.firstVirtualMuteReachesPhysicalOutput()，1 suite / 1 test / 16 issues。LOAD-2 A 已释放，无后台工作。

## 对照与反例

两个私有内存端点分别注入，ID 11/P 与 22/V。P 无标量属性且不调用标量 read，独立 mute=0；V 标量 0.5、mute=0。显式 seed 两种保护位各一份：标量返回 false，静音仍可同步，V→1 后 P 首投读 1，重投仍 1，累计仅一次成功请求。其他前置 require 均通过：保护拒绝解静音和抬高，接受 0.5→0.25，P 再降至 0.125 后重复通知不覆盖；分别替换两侧 UID 不写；P 有 mute 但读失败不写；拒写后仍为 0，恢复后同值重投成功。非缺属性与读错混判。

不 seed：protecting=true/false 各两份新初态。每次 changed 都观察到 V mute 读取，V 保持 1 且无反写。4/4 首投失败，4/4 重投仍未落实。每次 FirstMirrorMuteTests.swift:150:17 实读 0.0 而非 1；151:17 请求 [] 而非累计 [mute=1, accepted=true]。16 条是 8 次投递的双断言，不是 16 个独立样本。

E2 解释：Sources/AudioStage/Audio/OutputControls.swift:145–155 分控件缓存，返回值仅表示标量。160–182 在保护中允许读到的 mute=1 继续，但两种模式都在 178 首次只缓存，重复在 162 返回。既有 SafetyTests.swift:198–215、286–309 先 seed，不能排除此例。

App/AppController.swift:502、2047 与 Audio/VirtualReceiverManager.swift:100–104、260–265、318–346 表明重置、条件 seed 与回调入口分离。假设通知已通过世代和路由检查；未证明真实时序或未保护路径在应用中必然可达。后续最小接缝：在监听注册边界捕获并手动投递新旧代回调，注入默认输出、UID 查询及同一内存 IO；在 AppController.swift:1439–1450、1463 的待机调度与重连边界注入手动时钟和假重连结果，验证旧代无写、新代首静音及降幅保留。未执行管理器、待机、授权、真机、全套或听感验证。解除红线需另授权修复并保持对照通过、目标全部转绿；回退只需不纳入该新测试，W/B 留存。

FROZEN AS-039-DEV-001 r1 d99369f7d1e9c9b4cbe76c8fcbc165f5608b7147
