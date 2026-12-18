# v3.9.0 Alpha 1 · S3 集成候选

`development/v3.9.0` 以 `a91dc6a` 为集成前回退点。用户批准整合、离线验证、备份安装启动，不包含主动播放、手动切换设备、采集日志、S4 生产 DSP 修改或发布。

## 集成与复现

- `a95a303` 对接 RC2 每连接 66% 保护与首信号复核，保留 S3 事务和恢复记录。两个分支的事件位 4 分别代表布局异常与首信号，合并后使用独立位 4/8，先处理布局异常。输出平面容量修复 `49f2851` 本线已有。
- `c0b96e4`、`6ff84fb`、`833628d` 同步非模态警告、macOS 27 基线及已验收的紧凑玻璃面板。UI、偏好、AU、打包脚本与 RC3.1 一致，固定输出在本次连接显式放行前仍保持应用渲染静音。启动新版本不沿用上次授权。
- `273d8c2`：假 HAL + 实际 renderer，暂不让主线程处理事件。先收到首信号、再遇异长块，修前仍可接受旧确认；已运行的图遇异长后下一正常块也能恢复输出。两用例三处断言先失败。现有 invalidSession 同时拦截后续块、通知和授权，直到图重建。另测同 UID 换会话后旧回调和凭据失效、同连接保留 Tap 重配不重设上限、混合 8+16 布局仅高度声道有信号时才触发核验，物理输入不触发。仅保证应用渲染路径，销毁 Tap 后不能保证系统直通静音。

## 验证记录

- macOS 27.2.1，Apple Swift 6.4.2；Release、独立 ASan、独立 TSan 各 71/71，11 suites。CLT 测试参数沿用 [S3](03-routing.md)，追加 `-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --sdk macosx --show-sdk-path)"`。Surround 故障注入 24/24，BRIR staging 4/4。WMO IR：processIO 见四个 semaphore_signal 调用点、两对 Swift retain/release 和一对 bridge retain/release；processExactBlock 未见相应调用，不等于全链零 ARC。
- 原 RC3.1 离线探针仅增设显式 16 通道 Tap 夹具。九套隔离副本，48/96/192 kHz，正常渲染 13,120,480 字节 PCM 与 RC3.1 `cmp` 相同，SHA-256 `8818e7699a23e5d51024af41ec31fab044d6c24254831cab7e3125fbd9a35d4c`。合成输入，无真实 AU，非系统负载或硬件连续性结论。

| 采样率/帧 | 稳态中位/P95 µs · 120 块 | Monitor 中位/P95 µs · 120 块 | 双链中位/P95 µs · 块数 | 超预算 |
|---|---:|---:|---:|---:|
| 48/256 | 100/101 | 101/102 | 191/197 · 90 | 0 |
| 96/512 | 213/221 | 215/228 | 409/423 · 90 | 0 |
| 192/512 | 386/400 | 388/398 | 754/771 · 170 | 0 |

## 产物和回退

`APP_OUTPUT_DIR` 隔离组装，`bash Scripts/build-app.sh`，仅候选包版本 3.9.0 / 390.0.1，arm64、minos 27.0、SDK 27.2、ad-hoc，未公证。以下 ZIP 在主工作区 `AudioStage/build/`；两包均已解包、验签及比对内容。SHA-256：

- Alpha 1 可执行 `81ea8fe00b6c29124db2cd511e9f2a0398ff4614703064683c99386729569150`。
- `candidates/AudioStage-v3.9.0-alpha1-arm64.zip` `ea734d5aa9fa82a1870a2a70cae99e691f7614cd41e8c9a3091921d744257122`。
- 实际安装 RC3.1 `backups/AudioStage-v3.8.1-381.0.31-before-390alpha1.zip` `03637bc8f42e1b77115d6be5c5e30545584b5fe09d1bcbee6b51519e52642762`；旧可执行 `7dd902874810cfc9b57ed6c556e9c70b4ba396b4722aefdf0b4e068d76530320`。

## 安装快照

初次预检有其他进程输出，等用户确认暂停并复查空闲后再交付。RC3.1 PID 15581 正常退出，默认输出从 BlackHole 16ch 44.1 kHz 回到 External Headphones 44.1 kHz。确认无残留或重复进程后同卷原子交换 `/Applications/AudioStage.app`，按完整路径启动。Alpha 1 唯一 PID 17069，复查路径、签名、摘要、版本、短时存活通过。沿用用户 Atmos 7.1.4 偏好，默认输出重新成为 BlackHole 16ch，系统输出耳机，均 44.1 kHz，恢复记录阶段 `engaged`。这验证了初始接管与路由记录，不代表已听到正确声道，亦非 Alpha 退出恢复测试。未主动放音、手动改设备或采集 Music。

## 真机验收边界

- 内建扬声器、耳机口的物理流配置均观察到输入为空、输出双声道；这不是实际 Aggregate/Tap 映射验证。遇无法确认的同宽组合如 2+2、16+16 仍拒绝建图。未验证真实 AU、待机恢复、热插拔、Orange Dot 或实际变频；不要用麦克风补采。
- 当前已在 Atmos 路由，先在不切换模式、不用 Bypass 的前提下低音量播放一首普通双声道曲目；之后再验证原生 Stereo 路由。确认 AudioStage 运行且处理有效、无异常音量或麦克风指示，再分步测暂停恢复与变频。异常时立即暂停，不靠提高音量排障，不要求反复复现撕裂。192→44.1 是否仍有撕裂未定。Atmos Bypass 最终峰值等 [S4 风险](04-dsp.md) 尚未解决，禁止危险试听；后续 Music 定向采集另行授权。
