# AS-039-VAL-018 r1 · P03 独立验证

D HEAD 56b5d7174ddad049e2f6c029f19ff8ced97cc611，合同限定路径无差异。W AudioStage-g0d-val-018，rc3/g0d-val-018，C 5307383229bbbc3b95c3692e8779bdbce7ad30e3，Sources 76fa75bf7edd29ffeae30fe187e3f29f21f66898，Tests 8ced3767ffc5c81d7c778b6f8bce89b6b751ae51。用户确认释放、未再分配且无其他重载，原会话澄清 X=A 后独占复用 LOAD-2 A。前台已结束并释放，无后台任务。

## E3 结果

建议阻塞数据保全验收，交 LEAD 裁决。首错 IndependentStoreValidationTests.swift:167，future 第 1 份 written 为假。一次构建运行退出 1，1 套 7 方法，4 绿 3 红；17 种情形各两套新初态，34 实例中 12 绿、22 红，60 条断言问题含连带失败，不是 60 个缺陷。无夹具、触发、控制或清理错误，未重试。

预注册见 STATUS.md，先于被审测试与差异。显式内存 StoreValues 记录读、尝试、接收和删除；合成根内独立解析 plist，手造 JSON 排序比较完整字段，另重建对象读取。以不丢最后副本、首次返回旧值的设备独占、损坏目标拒写为验证准则。以下为真实方法与合成输入，不含人工拒收。

| 情形 | 红/总 | 观察 |
|---|---:|---|
| 档案正常及拒写 | 0/2 | 新增和更新均接收、重建一致；空 UID 与 NaN 未尝试写 |
| future | 2/2 | L、R、N 均可读但完整表不符；结合 Codable 整表重编码，符合未知字段丢失，日志未逐字段列差异 |
| bad-neighbor、bad-target、bad-update | 6/6 | R 增益类型错，三种写均被接收，分别只剩 N、R、L；目标均读得，非安全拒写 |
| 成功迁移 | 0/2 | 全局及 Left 文件内容核对，删除旧键，标记成功，Right 空；更新 Left 不改全局 |
| none-left、none-right | 4/4 | 普通文件阻断根，首次 Left 返回旧值却删旧键，无全局副本；解除后两种顺序均无设备文件，标记变真 |
| save-global、save-device | 4/4 | 阻断根后显式保存失败仍删旧键，解除后无法恢复 |
| global-left、global-right | 2/4 | 仅阻断 Devices，全局副本在；Left 先重试两次均恢复，Right 先重试两次均仅 Right 落盘。副本保全不等于归属保全 |
| missing | 0/2 | 返回空、置位、未建根 |
| malformed-global | 2/2 | 坏字节未改，但同缺失一样置位 |
| wrong-device-root | 2/2 | 非字典 plist 读空，原字节起初在；后续主动保存覆盖且更新可读，不是读取自行覆盖 |

人工负控另计入总分母：拒收一次档案写 0/2 红，检测出目标未提交且原表仍在，重试成功；等义不同字节通过、交换归属被识别。拒收一次迁移位置位 0/2 红，检测出两设备均获得旧值。绿指成功抓到注入错误，不是实际 defaults 失败率。

## E2 被审断言边界

预注册后仅静读 C 的 ProfilePreservationTests.swift 与指定单文件差异，未运行原测试。正常新增更新、AU 文件与重建可挡全拒写；坏表允许原样拒写，不证明局部可用。坏 B 分支若 getter 假报成功，仅查两处 opaque 不足以排除其他字段丢失或已知字段串档。未提交时字节或写次数变化、坏目标原字节变化，在只要求语义保全时可能误报，严格拒写标准下另论。健康表未来字段缺单测。AU 失败重试返回与标记不能单证文件归属。结构错不是暂读错，未模拟瞬时 IO；未证明调用方自动回写、真实配置、崩溃持久性或实际用户发生率。首次返回与首次成功落盘的归属选择及损坏后显式保存政策需裁决。

## 复核与回退

W 下 umask 077 排他创建合同私有目录，实际执行如下：

```sh
SUITE=IndependentStoreValidationTests
W=$(pwd -P)
B="$W/.build/g0d"
SDK=$(xcrun --sdk macosx --show-sdk-path)
/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$B/home" TMPDIR="$B/tmp" AUDIOSTAGE_TEST_TMP="$B/tmp" CLANG_MODULE_CACHE_PATH="$B/modules" SDKROOT="$SDK" /usr/bin/swift test -c release -j 1 --scratch-path "$B/scratch" --cache-path "$B/cache" --config-path "$B/config" --security-path "$B/security" --disable-dependency-cache --disable-xctest --enable-swift-testing --filter "$SUITE" -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$SDK" > "$B/evidence/run-1.log" 2>&1
```

git --no-optional-locks diff --check HEAD 通过，跟踪差异空；status -sb -uall 仅下列新测试，未跟踪文件不在 diff 检查内。SHA-256：

- Tests/AudioStageTests/IndependentStoreValidationTests.swift 36dd9b0c27218de7e985e45d6f092bfcd45aee17dcd8f4ab06008dec673addd2
- .build/g0d/evidence/run-1.log 04adba736e9afb37c0375612c6fad076fb1e1d15408f72657c083df594249b93

W 和构建证据保留。未改生产、已有测试、索引或提交；回退即不采纳新测试，归档及后续处置交 LEAD。非第三方认证。

FROZEN AS-039-VAL-018 r1 5307383229bbbc3b95c3692e8779bdbce7ad30e3
