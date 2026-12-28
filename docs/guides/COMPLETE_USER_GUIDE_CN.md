# AudioStage v3.8.0 全流程使用与进阶教程

[English](COMPLETE_USER_GUIDE.md) | 简体中文 | [文档总导航](../README.md)

本教程分为**三层**，按从原理到上手再到精通的顺序组织：
- **第一层：渲染架构与应用原理**——讲清 AudioStage 的两层解耦声学模型、双模式零驱动路由、MIMO BRIR 卷积与 `v3.8.0` 核心 DSP 原理。
- **第二层：基础配置与日常操作**——从零完成安装、权限授予、Stereo / Atmos 7.1.4 配置、9 套 BRIR 选型与耳机校准。
- **第三层：进阶操作与全选项详解**——逐项详解菜单栏与 Signal Monitor 的**全部选项与交互细节**，并给出多设备、自定义 BRIR、高动态防削波与排障实战方案。

---

# 第一层：渲染架构与应用原理

## 1.1 Route B 两层解耦声学架构

传统空间音频软件常把“房间声场”与“特定耳机 EQ”混在一起，导致换一副耳机音色就崩坏。AudioStage 采用 **Route B 两层严格解耦架构**：

```mermaid
flowchart LR
    S["音频源: Stereo 捕获 / Atmos 7.1.4 (BlackHole 16ch)"] --> R["实时自动 Stereo / Multichannel 路由器"]
    R --> L1S["Layer 1 (Stereo): Layout + 5:3 Center Focus + UPOLS MIMO BRIR"]
    R --> L1A["Layer 1 (Atmos 7.1.4): 12ch UPOLS MIMO BRIR + 120 Hz LFE + Atmos Gain"]
    L1S --> L2["Layer 2: 后置 Audio Unit 插槽 (None 或 ZL Equalizer 2)"]
    L1A --> L2
    L2 --> OG["Output Gain (0.0 dB 直通 / 线性微调 / Match Dry Level)"]
    OG --> LIM["2.0 ms 前瞻透明峰值限制器 (-1.0 dBFS ISP 上限 + Auto Clip Guard)"]
    LIM --> OUT["物理 DAC / 耳机输出"]
```

- **Layer 1（空间声场层）**：只负责双耳空间定位线索（ITD 双耳时间差、ILD 双耳声级差、耳廓频谱线索）与真实物理房间反射，不掺杂任何针对特定耳机的 EQ 染色。
- **Layer 2（耳机终端校准层）**：位于空间卷积之后，通过标准 macOS `aufx` Audio Unit 插槽加载针对当前耳机的**最小相位**均衡（推荐目标曲线 `B&K 5128 DF + -0.8 dB/oct Tilt`），让不同耳机在 AudioStage 中都能获得准确、自然、一致的脱头声场与音色。
- **独立双通道与按设备隔离**：Stereo 与 Atmos 7.1.4 各自独立保存 `Engine` 与 `Room Tail`；同时 AudioStage 为每台物理输出设备独立记忆整套配置档案（Per-Device Profile）。

## 1.2 双模式无损音频捕获与自动路由原理

- **Stereo Capture（原生 Core Audio Process Tap）**：基于 macOS 14.2+ / 15.0+ 原生 Process Tap 直接在系统混音层截获全系统或指定应用音频，**零虚拟驱动**、无额外设备切换。
- **Atmos 7.1.4（16 声道 Process Tap + 音量镜像）**：
  - 将系统默认输出指向 `BlackHole 16ch`（自动配置为 Apple 16 声道 7.1.4 布局），AudioStage 通过 16 声道 Process Tap 在驱动衰减前直接截获原幅 0 dBFS 12 声道离散信号（`L, R, C, LFE, Ls, Rs, Rls, Rrs, Vhl, Vhr, Ltr, Rtr`）。
  - **零麦克风权限、零橙色麦克风指示灯**；键盘音量键与静音键操作实时镜像到物理 DAC，彻底避免双重衰减。
- **实时 Stereo / Multichannel 自动识别**：混播 Apple Music 立体声与杜比全景声歌单时，引擎实时监测环绕/中置/天空声道能量：`0 ms` 瞬时切入 Atmos 7.1.4、`1.5 s` AutoMix 尾音保持防止曲间误切、`40 ms` S-Curve 平滑交叉淡化回 Stereo 链路。

## 1.3 原生零延迟 MIMO UPOLS 卷积与声学核心机制（`v3.8.0`）

AudioStage 使用 Apple Accelerate `vDSP_DFT_zrop` 实现均匀分块重叠保留（UPOLS）实时多输入多输出卷积，并内置以下核心声学算法：

1. **加载期中置声道 `0°` 对称化与相位/极性对齐（`v3.8.0` 新增）**：
   - 实测物理房间 BRIR 的中置声道（`C→L / C→R`）常因人头微偏、麦克风装配误差或房内不对称边界存在数十微秒 ITD 偏差或高频 ILD 偏置，在 Stereo 开启 `Center Focus` 时会导致人声左偏或右偏。
   - AudioStage 在**加载 BRIR 时**（零实时 CPU 开销、不修改磁盘 `.wav` 文件）自动对 `C` 声道执行三步矫正：在 `200–1500 Hz` 内消除 `C→L/C→R` 残余 ITD、将 `0–10 ms` 直达声对称化并经 `5 ms` 余弦过渡窗平滑衔接（完整保留 `> 15 ms` 后期房间混响的自然立体声去相关）、并与 `FL + FR` 幻象中置直达声做极性校验与亚采样相位对齐。
2. **`Center Focus` 5:3 线性矩阵（`v3.8.0` 升级）**：
   - 保持 `< 200 Hz` 低频 100% 锁在前置 `FL / FR` 确保鼓点与低音紧致；将 `> 200 Hz` 的 Mid 成分按 **`5:3`（`FrontMid = 0.780`, `Center = 0.468`）** 线性分配给 `FL/FR` 与真实 `0°` 中置 `C`。
   - 既彻底消除传统双音箱 `1–2.5 kHz` 虚拟中置梳状滤波凹陷，又将硬左/硬右乐器的对侧串音压低至 `-19.2 dB` 以下，同时 9 套预设的开关响度差均值控制在 **`-0.03 dB`**。
3. **恒功率 Mid/Side 环绕延展（`Surround 4.0 / 6.0`）**：
   - 采用互补 `200 Hz` 分频锁低频，仅对高频 Side 成分做严格恒功率分配（`gFront² + gSide² + gRear² = 1.0`），配合微秒/毫秒级短延迟送入 BRIR 原生 `Ls/Rs/Rls/Rrs` 扬声器，零响度跳变、无人工长延迟浑浊。
4. **全链路零爆破声切换**：
   - 切换 BRIR 房间、调整 `Room Tail` 或开关 `BRIR Auto Level` 时执行 **`45 ms` 无锁双引擎真交叉淡化**（无静音断层、不中断 DAC）；切换 `Built-in` 或 AU 插件采用零停机静音窗原子切换；重建设备前执行 `35 ms` S-Curve 淡出 + `30 ms` 纯零 DMA 排空。
5. **Stage 3 透明峰值限制器与 `Auto Clip Guard`（`v3.8.0` 新增）**：
   - 以 **`2.0 ms` 前瞻、立体声联动、零过冲峰值限制器** 替代传统的非线性 `tanh` 软削波：上限设为 **`-1.0 dBFS`**（预留 1.0 dB DAC 重建帧间峰值 ISP 余量），`-0.1 dBFS` 作为异常尖峰最终兜底；低于上限时 **Bit-Perfect 原样直通（零乘法、零谐波失真）**；压限时采用 `50–180 ms` 自适应释放防止抽吸效应。
   - 配合 **`Auto Clip Guard`**：当用户手动推高 `Output Gain > 0 dB` 且流行乐大动态触发深度压限（GR `> 1.5 dB`）或触底时，以 `600 ms` 冷却温和自适应回退 `0.5–2.0 dB`（最低回退至 `0.0 dB`），在保持大响度的同时避免持续压缩与失真。

---

# 第二层：基础配置与日常操作

## 2.1 安装 AudioStage

### 方式 A：国内高速离线完整包（免 GitHub / 零联网，推荐）
内含 `AudioStage.app`、9 套正式 BRIR、离线依赖（官方 `BlackHole 16ch` `.pkg` + `ZL Equalizer 2` AU）与全量离线文档（仅 `16 MB`）：
1. 前往 **[蓝奏云免登下载](https://wwbwb.lanzouc.com/b01jtn2uwd)**（提取码：**`hp5c`**）下载 `AudioStage-v3.8.0-Offline-arm64.zip`。
2. 解压后右键打开 **`安装 AudioStage.command`**（或在终端输入 `bash ` 后拖入回车），按提示完成全部安装后可直接跳至 **2.3 首次启用**。

### 方式 B：从 GitHub Releases 下载预编译版本
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.8.0-arm64.zip`，解压后将 `AudioStage.app` 拖入 `/Applications/`。
2. 首次打开前在终端执行一次解除开源自签名隔离命令：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. 从 `/Applications/` 或 Spotlight 启动 **AudioStage**，菜单栏右侧会出现三竖条均衡器图标。

### 方式 C：从源码构建
仅需安装 Xcode Command Line Tools（`xcode-select --install`）：
```bash
git clone https://github.com/formlesselephant/AudioStage.git
cd AudioStage
./Scripts/build-app.sh
cp -R build/AudioStage.app /Applications/
open /Applications/AudioStage.app
```

## 2.2 一键安装可选依赖（`BlackHole 16ch` + `ZL Equalizer 2`）

如果你需要 **原生 12 声道 Dolby Atmos 7.1.4** 或 **Layer 2 耳机校准 EQ**，运行仓库内置脚本：
```bash
./Scripts/install-deps.sh
```
**安装 `BlackHole 16ch` 后请重启一次 Mac**，让 Core Audio HAL 加载虚拟驱动。若仅使用立体声捕获且不需要后置 EQ，可跳过此步。

## 2.3 首次启用、权限与护耳机制

1. 戴上耳机或连接外置 DAC，点击菜单栏 AudioStage 图标，勾选 **`Enable on This Device`**。
2. 首次启用时，macOS 会弹出 **系统音频录制（System Audio Recording Only）** 权限请求，点击允许即可（若错过弹窗，点击菜单顶部的 `Open Privacy Settings` 直达设置页）。
3. **首次接入 `42%` 安全初始音量**：首次接管从未记录过的新物理设备时，AudioStage 会自动将该设备音量安全设为 **`42%`**，防止默认 100% 满音压轰耳；之后该设备将始终保持你自己的音量习惯。

## 2.4 快速配置 Stereo 与 Dolby Atmos 7.1.4

- **日常立体声（音乐 / 浏览器 / 全系统）**：点击 `Source ▸ All System Audio`（推荐同时勾选 `Exclude Calls`，通话/会议自动放行）。
- **原生多声道（Apple Music / Infuse / IINA）**：
  1. 点击 `Source ▸ Atmos 7.1.4`（AudioStage 会自动配置 `BlackHole 16ch` 的 16 声道 7.1.4 布局，无需打开“音频 MIDI 设置”）。
  2. 在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **自动**。设为“始终打开”时，Music 可能先把 Atmos 混成双声道再输出。
  3. 照常使用键盘音量键调节音量，混播普通立体声曲目时会自动无感切回 Stereo 引擎。

## 2.5 导入 9 套正式 BRIR 预设与快速选型

1. 从 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载并解压 BRIR 预设包。
2. 点击菜单栏 `Stage ▸ Open BRIR Folder`（打开 `~/Library/Application Support/AudioStage/BRIRs/`），将 9 个 `.wav` 文件放入该目录。
3. 在 `Stage ▸ Engine` 的 **`BRIR Presets`** 分区按空间开阔度由干到宽挑选：

| 排序 | 预设名称 | 声道 / 时长 | 物理房间原型 | 听感特点与推荐场景 |
| :---: | :--- | :---: | :--- | :--- |
| 1 | `Reference - Dry · 7.1.4` | `22ch / 32 ms` | SADIE-II `D1_KU100` 消声室 | 零混响极净外化、瞬态标杆；适合混音参考与高密度快节奏曲目 |
| 2 | `Studio - Calypso · 7.1` | `14ch / 500 ms` | TU Berlin Calypso（KEMAR） | 紧致干净的近场录音室；流行、电子、人声 Stereo 主力 |
| 3 | `Studio - BBC · 7.1.4` | `22ch / 336 ms` | BBC R&D ITU-R BS.1116 | 通透干练的真 3D 专业控制室；Atmos 音乐与发烧人声标杆 |
| 4 | `Studio - WDR · 7.1` | `14ch / 500 ms` | WDR Control Room 7 | 空间呼吸感略宽于 Calypso/BBC；适合爵士、室内乐、摇滚 |
| 5 | `Studio - Salford · 7.1` | `14ch / 500 ms` | Univ. of Salford 听音室 | Studio 组最开阔的一档，自然房间氛围感强；适合现场录音与宽松听感 |
| 6 | `Cinema - ASH Focus · 7.1.4` | `22ch / 500 ms` | ASH R32 聚焦影院 | 结像精准聚焦、含实测天空声道；适合 Atmos 音乐与对白清晰的影片 |
| 7 | `Cinema - ASH Hall · 7.1.4` | `22ch / 500 ms` | ASH R32 影院厅堂 | 包裹感与影院沉浸氛围更强；适合大片观影与宏大配乐 |
| 8 | `Cinema - ASH Wide · 7.1.4` | `22ch / 500 ms` | ASH R35 Studio C（4.0 m） | 宽阔银幕声场与纵深感；适合大场面科幻/动作 Atmos 电影 |
| 9 | `Hall - WDR · 7.1` | `14ch / 800 ms` | WDR 小型广播音乐厅 | 真实大型厅堂 800 ms 自然混响；适合交响乐、古典音乐会与歌剧 |

**新手推荐起步组合**：
- **Stereo 听歌**：`Layout: Nearfield` + `Engine: Studio - Calypso` + `Room Tail: Medium (220 ms)` + `Center Focus: 开启`。
- **Atmos 音乐 / 电影**：`Engine: Studio - BBC`（音乐）或 `Cinema - ASH Focus / Hall`（电影）+ `Room Tail: Full (1.0 s)`。

## 2.6 Layer 2 耳机校准快速上手（`ZL Equalizer 2`）

1. 点击 `Plugin ▸ ZL Audio: ZL Equalizer 2`，按 **`⌘E`** 打开插件窗口。
2. 导入对应耳机的最小相位 B&K 5128 JSON 预设，并核对三项关键设置：
   - **Filter Structure = `Minimum Phase`**（零延迟、无预振铃）
   - **Dynamic EQ = Off** 且 **Auto Gain (AGC) = Off**
   - **Preamp 预留至少 `2.0 dB` 余量**
3. **纯净验证 EQ 效果**：保持总 `Bypass` 关闭，将 `Stage ▸ Layout` 临时设为 `Off`（仅关闭空间卷积，保留 EQ），再点插件右上角电源键即可纯净 A/B 对比。

## 2.7 日常快捷键与状态指示

- **`Option + 左键`** 或 **右键** 点击菜单栏图标：瞬时切换 **Bypass** 做干/湿声 A/B 对比
- **`⌘B`** Bypass · **`⌘E`** 打开/隐藏插件窗口 · **`⌘M`** 打开/隐藏 Signal Monitor · **`⌘R`** 重新连接引擎 · **`⌘Q`** 退出

---

# 第三层：进阶操作与全选项详解

本层按菜单栏从上到下的真实顺序，逐一解释 AudioStage 的**每一个选项、子菜单、状态标识与进阶用法**。

## 3.1 菜单栏顶部状态区与快捷交互

- **图标透明度与工具提示**：正常运行为 100% 不透明；Bypass / Standby / Passthrough 为 45%；等待或错误为 35%。鼠标悬停可查看当前设备、状态摘要及右键 Bypass 提示。
- **顶部状态卡片**：
  - 第一行显示当前绑定的物理输出设备名；若发生过兜底硬削波（`-0.1 dBFS` Backstop），右侧会出现橙色 **`Clip`** 按钮，点击即可清零计数。
  - 第二行左侧为**状态圆点**，共 6 种语义颜色：
    - **绿色**：Stereo 空间引擎正常运行中（或 Atmos 仅插件模式）
    - **青色**：Atmos 7.1.4 原生多声道引擎活跃中
    - **橙色**：处于 `Bypass` 干声直通对比状态
    - **蓝色**：`Auto Standby` 自动休眠中（静音 30 秒后 `0.0% CPU`，有声音瞬时唤醒）
    - **灰色**：当前设备未启用（Passthrough）或等待音频流
    - **红色**：缺少系统音频录制权限或设备初始化错误
- **`Open Privacy Settings`**（仅在缺少权限时显示）：一键跳转到 macOS「隐私与安全性 ▸ 录屏与系统音频录制」授权页。

## 3.2 主开关与干湿对比

- **`Enable on This Device`**：决定 AudioStage 是否接管**当前连接的这台物理输出设备**。未勾选时该设备完全直通系统默认音频（零干预）；勾选后自动加载该设备专属的 Per-Device Profile。拔插不同耳机/DAC 时，AudioStage 会记住哪些设备应该接管、哪些设备（如 Mac 内置扬声器）保持直通。
- **`Bypass (⌘B)`**：同时旁路 **Layer 1 空间引擎**、**Layer 2 AU 插件**、**Output Gain** 与 **前瞻限制器**，将捕获到的原始干声直接送到物理 DAC，用于真实的“裸耳 vs. 完整处理链”A/B 对比。
  - *对比 `Stage ▸ Layout ▸ Off`*：`Layout: Off` 只关闭空间卷积、**仍然保留 Layer 2 插件 EQ 与 Output Gain**，适合单独调试耳机 EQ 或对比“纯 EQ vs. EQ + 空间声场”。

## 3.3 `Source ▸`（音频源路由全选项）

| 选项 | 作用与适用场景 |
| :--- | :--- |
| **`All System Audio`** | 捕获 macOS 全部立体声系统输出（Stereo Capture 默认模式）。 |
| **`Exclude Calls`** | 仅在 `All System Audio` 下可用（默认开启）。自动将 Zoom、FaceTime、Teams、Discord、Webex、Slack 等通话/会议进程排除在空间化之外，避免人声回响。 |
| **应用列表（`Selected Apps`）** | 动态列出正在发声或常见音频应用（正在发声的标注 `· Playing`）。勾选任意一个或多个应用后自动切入 `Selected Apps` 模式，仅处理勾选应用；全部取消勾选则自动回到 `All System Audio`。 |
| **`Atmos 7.1.4`** | 仅在系统已安装 `BlackHole 16ch` 时显示在 `Multichannel` 分区。启用后将 `BlackHole 16ch` 设为系统默认 16 声道 7.1.4 输出并启用原生 12 声道离散卷积，同时自动兼容普通立体声曲目混播。 |

## 3.4 `Stage ▸`（空间声场全选项）

当 `Source` 处于 **`Atmos 7.1.4`** 模式时，`Stage ▸` 会清晰分为 **`Stereo`** 与 **`Atmos 7.1.4`** 两个独立分区，并在当前正在实时发声的分区标题后显示 **`· Active`** 标志（两者各自独立保存 `Engine` 与 `Room Tail`）。

### 3.4.1 `Layout ▸`（仅作用于 Stereo 链路）
- **`Off`**：关闭 Stereo Layer 1 空间卷积（保留 Layer 2 AU 插件与 Output Gain）。
- **`Nearfield`**：经典近场立体声监听。关闭 `Center Focus` 时仅驱动 `FL / FR`（2 路 FFT，零染色、最低 CPU）；开启 `Center Focus` 时驱动 `FL / FR / C` 三扬声器前弧。
- **`Surround 4.0`**：`< 200 Hz` 锁在 `FL / FR`，高频 Side 成分恒功率延展至后环绕 `Rls / Rrs`（需 7ch / 14ch / 22ch BRIR；4ch 纯立体声 BRIR 时自动灰显）。
- **`Surround 6.0`**：`< 200 Hz` 锁在 `FL / FR`，高频 Side 成分恒功率延展至侧环绕 `Ls / Rs` 与后环绕 `Rls / Rrs`，提供最完整的音乐厅/影院环绕包围感。
- **`Wide Envelopment`**：仅在 `Surround 4.0 / 6.0` 激活时可选。提高环绕侧/后扬声器的恒功率分配权重（`4.0` 下后置增益由 `0.50` 提升至 `0.65`；`6.0` 下侧/后由 `0.42/0.36` 提升至 `0.52/0.48`），在保持总能量严格 `0.000 dB` 守恒的前提下进一步拉宽环绕沉浸感。

### 3.4.2 `Engine ▸`（Stereo 与 Atmos 各自独立配置）
- **`Built-in`**：零外部文件的内置引擎（Stereo 使用 BS2B 交叉馈送 + Apple `AUSpatialMixer`；Atmos 使用 12 声道混合 HRTF）。
- **`BRIR Presets`**：自动识别 `~/Library/Application Support/AudioStage/BRIRs/` 根目录下的 9 套正式预设，按空间开阔度由干到宽排序。
- **`BRIR Personal`**：扫描 `BRIRs/Personal/` 子目录，展示你通过 `Import BRIR...` 导入或手动放入的个性化 HRTF / BRIR 文件。

### 3.4.3 `Room Tail ▸`（Stereo 与 Atmos 各自独立配置）
仅在选用 BRIR（非 `Built-in`）时生效，提供 5 档纯时间尺度裁剪（配合末端平滑余弦淡出，**绝不对短文件强行补零**）：
- **`Min · 32 ms`**：仅保留直达声与极早期反射，最干净干脆。
- **`Short · 100 ms`**：紧致近场反射，适合节奏密集的电子/摇滚。
- **`Medium · 220 ms`**：标准控制室平衡衰减，Stereo 默认推荐档位。
- **`Long · 450 ms`**：覆盖 Studio 与 Cinema 系列完整主干混响。
- **`Full · 1.0 s`**：Atmos 默认档位，完整保留 `Hall - WDR`（800 ms）及长尾个人 BRIR 的全部自然厅堂衰减。

### 3.4.4 `Center Focus`
- 仅在 Stereo 选用支持中置的 7.1 / 7.1.4 BRIR 且 `Layout != Off` 时可用（支持中置时默认开启）。
- 采用 `v3.8.0` 升级后的 **`5:3` 线性矩阵**（`FrontMid = 0.780`, `Center = 0.468`）+ **加载期中置 `0°` 对称化与相位对齐**，让人声结像稳固居中、消除 `1–2.5 kHz` 虚拟中置凹陷，同时保持开阔的左右声场宽度。

### 3.4.5 `BRIR Auto Level`
- 默认开启。在加载 BRIR 时按双耳宽带响度自动归一到统一参考电平，并内置 **`-3.5 dB` 瞬态防削波余量**，确保切换不同房间预设时音量一致且不爆音。
- 若你使用自己已手动精确配平电平的特殊 BRIR 并希望原幅直通，可临时取消勾选。

### 3.4.6 `Import BRIR...` 与 `Open BRIR Folder`
- **`Import BRIR...`**：弹出文件选择器，将 `.wav / .aiff / .caf` 复制到 `BRIRs/Personal/` 并立即刷新菜单。
- **`Open BRIR Folder`**：在 Finder 中打开 `~/Library/Application Support/AudioStage/BRIRs/`。
- **支持的声道格式**：
  - `4ch`：2.0 立体声（`L→L, L→R, R→L, R→R`）
  - `7ch`：HeSuVi 7 声道对称格式（自动镜像为完整 7.1）
  - `14ch`：标准 HeSuVi 7.1 14 声道（`FL, FR, C, Ls, Rs, Lb, Rb` 双耳对）
  - `22ch`：原生 Atmos 7.1.4 22 声道（含 `Vhl, Vhr, Ltr, Rtr` 实测天空声道双耳对）

## 3.5 `Open Plugin (⌘E)` 与 `Plugin ▸`（Layer 2 音频插件）

- **`Open <Plugin Name> (⌘E)`**：打开或聚焦当前插件的独立浮窗（支持窗口置顶 Pin 按钮）。未选插件时显示为灰显的 `Open Plugin`。
- **`Plugin ▸`**：
  - **`None`**：彻底旁路插件插槽（零 CPU 开销、零延迟）。
  - **已安装 `aufx` 插件列表**：列出系统 `/Library/Audio/Plug-Ins/Components/` 与用户目录下所有兼容的 Audio Unit 效果器。
  - **状态隔离与自愈**：每个物理输出设备独立保存插件选择与完整 `fullState` 预设参数；若第三方插件异常崩溃，AudioStage 会自动热旁路插件以保护音频流不断流。

## 3.6 `Signal Monitor (⌘M)`（实时监测浮窗全详解）

浮窗支持自由拖拽缩放（`348×216` ~ `820×460`）与右上角图钉置顶；**关闭浮窗时实时渲染线程跳过一切统计计算，`0.0%` 空闲开销**。

- **顶部状态栏**：
  - 左侧：完整实时信号链路（如 `7.1.4 Receiver → Cinema - ASH Focus → ZL Equalizer 2 → +2.0 dB → DAC`）。
  - 右侧：当前硬件采样率与实时总延迟（如 `48 kHz · 12.7 ms`，非旁路时自动计入 `2.0 ms` 前瞻限制器延迟）。
- **中部声场实时表**：
  - **Atmos 7.1.4 活跃时**：外圈 7 根 30 Hz VU 阻尼柱状表（`C / L / R / Ls / Rs / Lb / Rb`）+ 内圈 4 个天空声道光学呼吸圆点（`Tfl / Tfr / Trl / Trr`）+ 右侧独立 `120 Hz` 二阶巴特沃斯低通滤波后的 `LFE` 柱状表。
  - **Stereo 活跃时**：根据当前 `Layout` 与 `Center Focus` 动态渲染真实激活的虚拟扬声器拓扑（`Off/Bypass` 显示直通 `L/R`；`Nearfield` 显示 `L/R` 或 `L/C/R`；`Surround 4.0` 显示 `L/R/Lb/Rb`；`Surround 6.0` 显示完整 6–7 只扬声器极坐标环）。
- **底部输出、响度与防削波监测区**：
  - 双声道 `L / R` 峰值表（带 `1.5 s` Peak-Hold 峰值保持线）及数值 `dBFS` 读数。
  - **三态动态安全徽章（`v3.8.0`）**：
    - **绿色 `Clean`**：输出峰值始终低于 `-1.0 dBFS`，限制器处于 Bit-Perfect 零失真直通状态。
    - **青/琥珀色 `Limit · -X.X dB`**：`2.0 ms` 前瞻限制器正在透明接管瞬态峰值并显示当前平滑增益衰减量（GR），无削波失真。
    - **橙色 `Clip · N`**：仅当极端非预期尖峰触发 `-0.1 dBFS` 最终兜底时出现，点击徽章可清零计数。
  - **`Gain Delta`**：实时显示当前湿声输出相对 Bypass 干声的响度差（`±X.X dB`）。
  - **`DSP Load`**：实时回调渲染耗时占当前音频缓冲周期的百分比。

## 3.7 `Settings ▸`（系统设置与增益管理全选项）

### 3.7.1 `Output Gain ▸`（Post-EQ 总输出增益与防削波）
- **`Match Dry Level`（`v3.8.0` 加固）**：一键等响度配平。持续采样 **`3.5 s`** 的干湿声响度差并自动计算补偿增益，同时严格遵守 **`-3.5 dBFS` 峰值安全上限**，避免配平后在副歌高潮频繁撞上限制器。仅在音频活跃播放且未 Bypass 时可用。
- **`Reset · 0.0 dB`**：一键归零；`0.0 dB` 时进入 Bit-Perfect 直通（跳过乘法运算）。
- **`Auto Clip Guard`（`v3.8.0` 新增，默认开启）**：高动态防过载护盾。仅当 `Output Gain > 0.0 dB` 且前瞻限制器衰减超过 `1.5 dB`（或触发兜底）时生效，以 `600 ms` 冷却窗口按超限幅度自动温和回退 `0.5–2.0 dB`，最低回退至 **`0.0 dB`**（绝不会把你手动设置的负增益继续压低）。
- **手动增益档位**：提供 `-6.0 dB` 至 `+6.0 dB` 的预设步进；若当前值是 `Match Dry Level` 自动计算出的非整档数值，菜单底部会以 `Matched · ±X.X dB` 只读勾选展示。

### 3.7.2 其他核心设置项
| 选项 | 作用与机制说明 |
| :--- | :--- |
| **`Auto Sample Rate`** | 自动监听 Apple Music 无损/高解析音频采样率变化（44.1 / 48 / 88.2 / 96 / 192 kHz），动态切换物理 DAC 与 BRIR 重采样率；若 DAC 不支持目标采样率（如 192 kHz），自动回退至最接近的整数分频采样率（如 96 kHz）。 |
| **`Auto Standby`** | 默认开启。检测到连续 30 秒无音频信号时自动释放 Tap 并进入深度休眠（菜单栏蓝点、`0.0% CPU`），音频恢复时瞬时自动唤醒。 |
| **`Atmos in Stereo Mode ▸`** | 仅在**未启用 `Atmos 7.1.4` 源**（即 Stereo Capture 模式）且 Apple Music 播放杜比全景声时生效：`EQ Only`（仅保留 Layer 2 耳机 EQ、自动旁路 Stereo 空间模拟以免与 Apple 双耳 Atmos 叠加）或 `Passthrough`（完全直通）。 |
| **`Atmos Gain ▸`** | 位于 Layer 2 EQ 之前的独立多声道响度补偿（`-6 dB` ~ `+4 dB`，默认 `0 dB`），用于把通常偏轻的杜比全景声混音拉平到与立体声歌单一致的听感响度，不影响 Bypass 干声参考。 |
| **`Launch at Login`** | 基于 macOS 原生 `SMAppService` 注册开机自启，无需旧版 Login Items 辅助进程。 |
| **`Reconnect (⌘R)`** | 在外置声卡休眠唤醒异常或系统音频拓扑变化时，无需退出 App 即可一键重建 Core Audio 聚合设备与 Process Tap。 |
| **`Quit AudioStage (⌘Q)`** | 执行 `35 ms` S-Curve 淡出与 `30 ms` DMA 排空，安全释放 Process Tap 并自动将系统默认输出恢复到你的物理 DAC/耳机，绝不残留 `BlackHole 16ch` 导致无声。 |

## 3.8 进阶实战工作流

### 1. 高动态流行乐的四级增益架构最佳实践
1. 保持 **`Stage ▸ BRIR Auto Level`** 开启（提供 `-3.5 dB` 基础瞬态余量）。
2. 在 **`ZL Equalizer 2`** 中确保 `Preamp` 覆盖最大正增益并额外留出 `2.0 dB` 余量。
3. 播放流行乐副歌高潮段落，点击 `Settings ▸ Output Gain ▸ Match Dry Level`（`3.5 s` 采样 + `-3.5 dBFS` 峰值上限）。
4. 保持 **`Auto Clip Guard`** 开启：日常安静或中等曲目完全直通（Signal Monitor 显示 `Clean`），偶遇极高响度母带瞬态由 `2.0 ms` 前瞻限制器透明接管（显示 `Limit · -X.X dB`），连续大动态过载时自动温和降回安全增益。

### 2. 多耳机与桌面 DAC 的无感切换
为每副耳机（如开放式大耳、封闭式监听、无线耳机）各自启用 `Enable on This Device` 并配置专属 `ZL Equalizer 2` 预设、偏好的 BRIR 房间及 `Output Gain`。拔插切换设备时，AudioStage 自动恢复整套档案，无需任何手动重调。

### 3. 为你的耳机制作精准 B&K 5128 校准预设
- 使用 AI 与公开实测频响一键拟合最小相位 `ZL Equalizer 2` JSON 预设：查阅 [耳机校准 EQ AI 制作指南](HEADPHONE_EQ_AI_PROMPT_GUIDE.md)。
- 若手头有参考耳机，希望通过相位对齐的双机实时 A/B 精修听感：查阅 [Headphone A/B Matcher 使用指南](HEADPHONE_AB_MATCHER_GUIDE.md)。

### 4. 常见问题与排障（FAQ）
- **切到 `Atmos 7.1.4` 后没有声音或仍是立体声？**
  1. 确认已安装 `BlackHole 16ch` 且安装后**重启过 Mac**。
  2. 确认 Apple Music `设置 ▸ 播放 ▸ 杜比全景声` 设为**自动**，重启 Music 后播放一首带 Atmos 标志的曲目。监视器只有 L/R 亮，说明 Music 已先混成双声道。
  3. 确认已在 `系统设置 ▸ 隐私与安全性 ▸ 录屏与系统音频录制` 中允许 AudioStage。
- **Signal Monitor 频繁出现 `Limit · -3 dB` 以上或触发 `Auto Clip Guard` 回退？**
  说明前级（常见于 AU 插件正增益未配平 `Preamp`，或 `Output Gain` 推得过高）余量不足。将 AU 插件 `Preamp` 下调 `2 dB` 或将 `Output Gain` 重置为 `0.0 dB` 再运行 `Match Dry Level`。
- **更换采样率后感觉有瞬间停顿或 DAC 未同步？**
  确认勾选了 `Settings ▸ Auto Sample Rate`；若外置 DAC 固件偶发锁相异常，按 **`⌘R`** 执行 `Reconnect` 即可快速恢复。

更多声学标准、实测盲测报告与开发者工程手册，请参阅 [AudioStage 文档总导航](../README.md)。
