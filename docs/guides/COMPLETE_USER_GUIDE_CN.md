# AudioStage v3.7.0 全流程使用与调校教程

[English](COMPLETE_USER_GUIDE.md) | 简体中文

本教程面向所有 macOS（Apple Silicon）用户，从零开始完整走通 **AudioStage v3.7.0** 的安装、立体声与杜比全景声 7.1.4 配置、9 套 BRIR 房间预设选型、后置耳机校准 EQ（`ZL Equalizer 2`）以及 Signal Monitor 实时监测与排障。

## 1. 核心理念与信号链路

AudioStage 采用 **Route B 两层解耦声学架构**：空间感与耳机频响校准严格分层，互不干扰。

```mermaid
flowchart LR
    A["音频源: Stereo 或 Atmos 7.1.4"] --> B["Layer 1: 空间卷积层 (Built-in / 9 套 BRIR / Personal)"]
    B --> C["响度与尾音控制 (AutoLevel -3.5 dB / Room Tail / Atmos Gain)"]
    C --> D["Layer 2: 耳机校准 AU 插槽 (ZL Equalizer 2)"]
    D --> E["Post-EQ Output Gain 与 -0.3 dBFS 防削波保护"]
    E --> F["物理 DAC / 耳机"]
```

- **Layer 1（空间声场层）**：只负责双耳空间定位（ITD / ILD / 耳廓线索）与真实房间反射，不掺杂任何针对特定耳机的 EQ 染色。
- **Layer 2（耳机终端校准层）**：通过后置 Audio Unit 插槽加载针对当前耳机的最小相位均衡（推荐目标曲线 `B&K 5128 DF + -0.8 dB/oct Tilt`），让不同耳机在 AudioStage 中都能获得准确、自然、一致的脱头声场与音色。
- **独立双通道管理**：Stereo（立体声音乐/系统音频）与 Atmos 7.1.4（多声道音乐/电影）各自保存独立的 `Engine` 与 `Room Tail`，并按每台物理输出设备独立记忆整套配置。

## 2. 安装与环境准备

### 2.1 安装 AudioStage
1. 前往 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载 `AudioStage-v3.7.0-arm64.zip`，解压后将 `AudioStage.app` 拖入 `/Applications/`。
2. 首次运行前在终端解除开源自签名隔离属性：
   ```bash
   xattr -dr com.apple.quarantine /Applications/AudioStage.app
   ```
3. 从 `/Applications/` 或 Spotlight 启动 **AudioStage**（菜单栏将出现状态圆点图标）。

### 2.2 一键安装推荐依赖（可选）
如果你需要 **原生 12 声道 Dolby Atmos 7.1.4**（依赖 `BlackHole 16ch`）或 **Layer 2 耳机校准**（推荐 `ZL Equalizer 2` AU 插件），可直接运行仓库内置脚本：

```bash
./Scripts/install-deps.sh
```

脚本会自动安装 `BlackHole 16ch` 与仅 AU 组件版 `ZL Equalizer 2`。**安装 `BlackHole 16ch` 后请重启一次 Mac**，以便 macOS Core Audio HAL 加载虚拟驱动。

> 如果只使用立体声模式且不需要后置 EQ，可完全跳过本步骤，AudioStage 零外部依赖即可工作。

### 2.3 首次启用与系统权限
1. 插入耳机或连接外置 DAC，点击菜单栏 AudioStage 图标并勾选 **`Enable`**。
2. 首次启用时，macOS 会弹出 **仅系统音频录制（System Audio Recording Only）** 权限请求，点击允许即可。Stereo 与 Atmos 7.1.4 共用该原生 Process Tap 权限，**全程不需要麦克风权限，菜单栏也不会出现橙色麦克风指示灯**。
3. **护耳安全初始音量**：首次接管一台从未记录过的新物理设备时，AudioStage 会自动将设备音量安全初始化为 **`42%`**，防止默认 100% 音量轰耳；之后该设备会保留你自己的音量习惯。

## 3. 配置音频源：Stereo 与 Dolby Atmos 7.1.4

打开菜单栏 `Source ▸`：

- **立体声捕获（日常听歌 / 浏览器 / 全系统）**：
  - `All System Audio`：接管整个系统的立体声输出。
  - `Selected Apps`：仅处理勾选的指定应用（如 Apple Music、Spotify、Chrome）。
  - `Exclude Calls`：勾选后自动放行通话与会议软件（Zoom、FaceTime、Teams 等），避免语音被空间化。
- **原生多声道（`Atmos 7.1.4`）**：
  1. 勾选 `Source ▸ Atmos 7.1.4`（无需手动打开“音频 MIDI 设置”，AudioStage 会自动将 `BlackHole 16ch` 配置为 16 声道 7.1.4 布局并同步采样率）。
  2. 在 **Apple Music** 中打开 `音乐 ▸ 设置 ▸ 播放`，将 **杜比全景声** 设为 **始终打开**（或 **自动**）。在 **Infuse / IINA** 中将音频输出保持系统默认（`BlackHole 16ch`）即可输出真 12 声道。
  3. **混播自动切换**：在 `Atmos 7.1.4` 模式下播放普通立体声曲目时，AudioStage 会在 0 ms 内自动识别并无缝切回 Stereo 链路，切回 Atmos 曲目时自动切回 7.1.4 卷积，全程无断流爆音。
  4. **键盘音量键直接控制**：在 `Atmos 7.1.4` 模式下照常使用键盘音量键与静音键，AudioStage 会在无损截获 0 dBFS 信号的同时将音量实时镜像至你的物理耳机/DAC。

## 4. 9 套 BRIR 预设选型与空间调校

### 4.1 导入 9 套正式 BRIR 预设
1. 从 [GitHub Releases](https://github.com/formlesselephant/AudioStage/releases) 下载并解压 `AudioStage-BRIR-Presets-v3.7.0.zip`。
2. 点击菜单栏 `Stage ▸ Open BRIR Folder`（自动打开 `~/Library/Application Support/AudioStage/BRIRs/`）。
3. 将 9 个 `.wav` 文件放入该目录即可，重新打开 `Stage ▸ Engine` 即可看到三个清晰分区：
   - **`Built-in`**：内置零依赖引擎（Stereo 为 BS2B + Apple `AUSpatialMixer`，Atmos 为 12 声道混合 HRTF）。
   - **`BRIR Presets`**：9 套经过 8 项客观指标验收与跨耳机盲测的正式房间预设。
   - **`BRIR Personal`**：扫描 `BRIRs/Personal/` 目录，用于存放你自己导入或定制的个性化 HRTF / BRIR 文件（菜单中选择 `Import BRIR…` 会自动存入该目录）。

### 4.2 9 套预设按空间开阔度速查表

菜单已按**干声 → 紧致监听 → 开阔听音室 → 影院 → 音乐厅**顺序自动排列：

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

### 4.3 Stereo 空间参数搭配建议
- **`Layout`**：
  - `Off`：仅关闭 Layer 1 空间卷积，**保留 Layer 2 后置 EQ**（非常适合用来单独测试耳机校准 EQ）。
  - `Nearfield`：经典双音箱/三音箱近场监听，结像最锐利，适合绝大多数 Stereo 音乐。
  - `Surround 4.0` / `Surround 6.0`：把立体声中的环境/侧向成分自然延展到环绕虚拟扬声器，增强包围感。
- **`Center Focus`**（支持中置的 7.1 / 7.1.4 BRIR 默认开启）：将 `> 200 Hz` 中置人声核心等响度锚定到真实 `0°` 中置音箱，同时保持 `< 200 Hz` 低频锁在左右主音箱，消除传统双音箱 `1–2.5 kHz` 梳状滤波凹陷。
- **`Room Tail`**（纯时间尺度 5 档，与房间名解耦）：
  - `Min · 32 ms`：只留直达声与极早期反射，最干净。
  - `Short · 100 ms`：紧致早期反射，鼓点凌厉。
  - `Medium · 220 ms`：标准控制室衰减，日常 Stereo 最均衡的默认档位。
  - `Long · 450 ms`：覆盖绝大多数 Studio / Cinema 预设的完整混响主干。
  - `Full · 1.0 s`：完整保留 `Hall - WDR`（800 ms）及长尾个人 BRIR 的全部自然厅堂尾音（短文件不会被强制补零）。

## 5. Layer 2 耳机校准（ZL Equalizer 2）与多设备隔离

1. 打开菜单栏 `Plugin ▸` 选择 **`ZL Audio: ZL Equalizer 2`**，按 **`⌘E`** 弹出插件窗口。
2. 在插件内加载对应耳机的 B&K 5128 最小相位 JSON 预设，并确认以下 3 项关键设置：
   - **Filter Structure = `Minimum Phase`**（零延迟、无预振铃）
   - **Dynamic EQ = Off** 且 **Auto Gain (AGC) = Off**
   - **Preamp 预留至少 `2.0 dB` ISP 防削波余量**
3. **验证校准效果**：保持总 `Bypass` 关闭、将 `Stage ▸ Layout` 临时设为 `Off`，再通过插件右上角电源键开关 EQ，即可纯净对比裸耳与校准后音色。
4. **按设备自动切换**：当你从有线耳机切换到 AirPods Max / AirPods Pro / 外置声卡时，AudioStage 会自动恢复该设备专属的 AU 插件参数、BRIR 房间、`Room Tail`、`Atmos Gain` 与 `Output Gain`。
5. **进阶调校**：
   - 想为自己手头的新耳机生成精准 5128 最小相位预设，请查阅 [耳机校准 EQ AI 制作指南](HEADPHONE_EQ_AI_PROMPT_GUIDE.md)。
   - 如果手头已有参考耳机，想通过双机同步实耳 A/B 精修音色，请使用配套工具并查阅 [Headphone A/B Matcher 使用指南](HEADPHONE_AB_MATCHER_GUIDE.md)。

## 6. Signal Monitor 实时监测与增益管理

按 **`⌘M`** 打开可置顶、可自由缩放的 **Signal Monitor** 浮窗（窗口尺寸支持 `348×216` 至 `820×460`，关闭浮窗时 `0.0%` 空闲开销）：

- **顶部状态行**：显示当前生效的 DSP 完整链路、实时采样率与音频缓冲延迟（ms）。
- **中部空间声场图**：
  - **Atmos 7.1.4 活跃时**：外圈 7 根柱状表（`C / L / R / Ls / Rs / Lb / Rb`）+ 内圈 4 个光学呼吸圆点（`Tfl / Tfr / Trl / Trr`）+ 右侧独立 `120 Hz` 滤波后 `LFE` 柱状表。
  - **Stereo 活跃时（动态虚拟扬声器视图）**：随当前 `Layout` 与 `Center Focus` 实时切换真实虚拟扬声器拓扑——`Off/Bypass` 显示直通 `L/R`；`Nearfield` 显示前弧 `L/R` 或 `L/C/R`；`Surround 4.0 / 6.0` 显示实际激活的 4–7 只环绕虚拟扬声器极坐标环。
- **底部输出与增益区**：
  - 双声道输出峰值表（带 `1.5 s` Peak-Hold）与实时峰值 dBFS。
  - **`Clean / Clip` 指示徽章**：触发过瞬态软限幅时会变为橙色 `Clip · N`，点击可清零计数。若频繁出现 Clip，请适当下调 `Settings ▸ Output Gain` 或检查插件 `Preamp` 余量。
  - **`Gain Delta` 与 `Match Dry Level`**：实时对比当前湿声与 Bypass 干声的响度差；需要快速等响度 A/B 时，可在 `Settings ▸ Output Gain` 中点击一键 **`Match Dry Level`**（内置 `-2.0 dBFS` 防削波上限）。
  - **`Atmos Gain`**：用于独立平衡杜比全景声与立体声曲目之间的整体响度差（默认 `0 dB`），不影响 Bypass 干声参考。

## 7. 快捷键、状态灯与常见问题

### 快捷键与快捷操作
- **`Option + 左键`** 或 **右键** 点击菜单栏图标：瞬时切换 **Bypass** 做干/湿声 A/B 对比
- **`⌘B`**：切换 Bypass
- **`⌘E`**：打开/隐藏 AU 插件界面
- **`⌘M`**：打开/隐藏 Signal Monitor 浮窗
- **`⌘R`**：重新连接音频引擎
- **`⌘Q`**：退出 AudioStage

### 菜单栏状态圆点含义
- **绿色**：Stereo 空间引擎正常运行中
- **青色**：Atmos 7.1.4 原生多声道引擎活跃中
- **橙色**：处于 Bypass 直通对比状态
- **蓝色**：Auto Standby 自动休眠（静音 30 秒后 `0.0% CPU`，有声音瞬时唤醒）
- **灰色**：当前设备未启用（Passthrough）或等待音频流
- **红色**：权限缺失或音频设备初始化异常

### 常见问题（FAQ）
- **切到 `Atmos 7.1.4` 后没有声音或仍是立体声？**
  1. 确认已安装 `BlackHole 16ch` 且安装后**重启过 Mac**。
  2. 确认 Apple Music 中 `设置 ▸ 播放 ▸ 杜比全景声` 已设为**始终打开**（不要仅设为关闭），并重新开始播放一首带 Atmos 标志的曲目。
  3. 确认已授予 AudioStage **系统音频录制**权限（`系统设置 ▸ 隐私与安全性 ▸ 录屏与系统音频录制`）。
- **Apple Music 无损高采样率（96 kHz）没有自动切换？**
  确认勾选了 `Settings ▸ Auto Sample Rate`，且你的外置 DAC 或耳机在“音频 MIDI 设置”中支持对应采样率（不支持时会自动选择最接近的整数分频采样率）。
- **播放高动态曲目时出现橙色 `Clip` 提示怎么办？**
  v3.7.0 已在 `BRIR Auto Level` 内置 `-3.5 dB` 瞬态余量。如叠加大幅低频 EQ 后仍偶发 Clip，请将 AU 插件 `Preamp` 再降低 `1–2 dB` 或微调 `Settings ▸ Output Gain`。

更多底层声学标准与开发资料，请返回 [AudioStage 文档总导航](../README.md)。
