# Step 2：BRIR 跨耳机单盲对比实验执行指南

本指南用于执行 AudioStage Phase 4（Step 2）受控单盲听音实验。**文档内不包含任何盲测代号与真实版本的对应关系**；完成试听并填写文末反馈模板后，再统一揭盲并确定 Step 3 全量 5 套 BRIR 的重建标准。

---

## 1. 实验范围与对象

- **对比耳机（2 副）**：
  1. **Round 1**：`AirPods Max 2 (ANC)` → `ZL Equalizer 2` 预设 `5128_APM2_ANC`
  2. **Round 2**：`TMA-2 S05 + E08` → `ZL Equalizer 2` 预设 `5128_TMA2_S05_E08_v2_Final`
- **双资料库高效跑法（每副耳机只切一次资料库）**：
  - 每副耳机内，**先用「纯立体声资料库」一口气测完 Group 01 / 02 / 03**（全程只操作 `Stage → Stereo → Engine`）；
  - 再**切一次到「Atmos 优先资料库」一口气测完 Group 01 / 02 / 03**（全程只操作 `Stage → Atmos 7.1.4 → Engine`）。
  - 这样既不会混用立体声/Atmos 版本，也避免在同一组内来回切资料库或点错菜单。
- **盲测分组（共 8 个候选文件，已挂载至 AudioStage `Engine` 列表）**：
  - **Group 01（Dry 干声参考，22ch 7.1.4）**：`01 Dry A`、`01 Dry B`
  - **Group 02（BBC 参考控制室，22ch 7.1.4）**：`02 BBC A`、`02 BBC B`、`02 BBC C`
  - **Group 03（ASH 影院空间，22ch 7.1.4）**：`03 ASH A`、`03 ASH B`、`03 ASH C`

---

## 2. 实验前固定设置（操作前逐项核对）

### 2.1 AudioStage 基础状态
- `Enable on This Device`：**已开启**；`Bypass`：**关闭**。
- `Plugin`：`ZL Equalizer 2` 已加载当前耳机对应的最终 5128 预设（确认插件内为 **Minimum Phase**、**AGC Off**）。
- `Source`：保持 **`Atmos 7.1.4`** 即可（播立体声资料库曲目时会自动走 `Stereo · Active`，播 Atmos 资料库的 Atmos 曲目时会自动走 `Atmos 7.1.4 · Active`）。
- `BRIR Auto Level`：**开启（勾选）**，保证不同候选文件切换时响度对齐。

### 2.2 阶段一（纯立体声资料库）固定选项 — `Stage` 上半区 `Stereo`
- 确认菜单顶部显示 **`Stereo · Active`**。
- `Layout`：**`Nearfield`**（不要选 `Off`，也不要选 `Surround 4.0 / 6.0`）
- `Center Focus`：**关闭（取消勾选）**（避免中置抽离干扰对 `FL/FR` 结像与相位对称性的纯粹判断）
- `Room Tail`：全程固定在 **`Control · 180 ms`**（如果想听完整房间尾音，也可以全程固定在 **`Full · 500 ms`**；**同一组 A/B/C 对比内绝对不要更改**）
- 切换文件位置：**`Stereo → Engine`**

### 2.3 阶段二（Atmos 优先资料库）固定选项 — `Stage` 下半区 `Atmos 7.1.4`
- 确认播放 Atmos 曲目时菜单下半区显示 **`Atmos 7.1.4 · Active`**。
- `Room Tail`：固定在 **`Full · 500 ms`**。
- 切换文件位置：**`Atmos 7.1.4 → Engine`**。

---

## 3. 测试歌单（`Temporary`）与关注维度

### 3.1 纯立体声资料库曲目（阶段一使用）
| # | 曲目 | 艺人 / 专辑 | 主要听音关注点 |
| :--- | :--- | :--- | :--- |
| 1 | **bad guy** | Billie Eilish / *WWAFA, WDWG?* | 超低频鼓点瞬态收放、指响/齿音是否干净无预振铃、人声近场贴耳感 |
| 2 | **Someone Like You** | Adele / *21* | 钢琴泛音自然度、正中人声结像是否居正中不偏斜、副歌高音是否刺耳 |
| 3 | **Giorgio by Moroder** | Daft Punk / *RAM (2013)* | 开场人声定位、中后段真鼓瞬态冲击力与声场层次、高频镲片明暗 |
| 4 | **Hotel California** | Eagles / *Hotel California* | 吉他拨弦定位、左右声道宽度与纵深、房间反射是否自然不空洞 |
| 5 | **Time** | Hans Zimmer / *Inception* | 大动态低频铺底是否浑浊、弦乐/铜管齐奏时声场是否拥挤或发刺 |

### 3.2 Atmos 优先资料库曲目（阶段二使用，仅挑带 Atmos 标的曲目）
| # | 曲目 | 艺人 / 专辑 | 主要听音关注点 |
| :--- | :--- | :--- | :--- |
| 6 | **BIRDS OF A FEATHER** | Billie Eilish / *HMHAS* | 现代 Atmos 空间包裹感、人声中置稳度、高频空气感与耐听度 |
| 7 | **Get Lucky** | Daft Punk / *RAM (10th Anniv.)* | 贝斯与电吉他分离度、人声中置稳度、偏克制 Atmos 混音下的声场自然度 |
| 8 | **Lose Yourself to Dance** | Daft Punk / *RAM (10th Anniv.)* | 强环绕拍手/和声分离度、包围感与方位精准度、高频通透度 |
| (可选) | **bad guy (Atmos)** | Billie Eilish / *WWAFA, WDWG?* | 如 Atmos 库中此曲为 Atmos，可顺手检验干声与影院空间下的低频/指响瞬态 |

---

## 4. 分步执行流程

每一组对比时，建议**选定同一首歌的 20–30 秒代表段落循环播放**，在对应的 `Engine` 菜单里无缝盲切对比（内置 45 ms 平滑淡入淡出）。

### Round 1：`AirPods Max 2 (ANC)`（预设 `5128_APM2_ANC`）

#### 阶段一：切到「纯立体声资料库」（全程只切 `Stereo → Engine`）
1. **Group 01：`01 Dry A` vs `01 Dry B`**
   - 曲目：`Someone Like You`、`bad guy`、`Giorgio by Moroder`
   - 重点：哪个鼓点/指响瞬态更干脆（无发虚或“前冲/预振铃”感）？哪个正中人声更正、左右更对称？
2. **Group 02：`02 BBC A` vs `02 BBC B` vs `02 BBC C`**
   - 曲目：`Someone Like You`、`Hotel California`、`Giorgio by Moroder`、`Time`
   - 重点：高频明暗与耐听度（齿音/镲片是否偏亮刺耳，还是偏暗发闷）？中低频厚度与房间感是否自然不空洞？
3. **Group 03：`03 ASH A` vs `03 ASH B` vs `03 ASH C`**
   - 曲目：`Hotel California`、`Time`、`Someone Like You`
   - 重点：人声中置有没有明显向一侧拉偏？*Time* 高潮段大动态是否浑浊或发刺？

#### 阶段二：切到「Atmos 优先资料库」（全程只切 `Atmos 7.1.4 → Engine`）
4. **Group 01：`01 Dry A` vs `01 Dry B`**
   - 曲目：`BIRDS OF A FEATHER`、`Lose Yourself to Dance`（可选加听 `bad guy` Atmos）
   - 重点：无房间混响遮蔽下，7.1.4 各方位结像与中置人声是否对称干净、无异样相位感？
5. **Group 02：`02 BBC A` vs `02 BBC B` vs `02 BBC C`**
   - 曲目：`BIRDS OF A FEATHER`、`Lose Yourself to Dance`、`Get Lucky`
   - 重点：多声道下高频明暗平衡、环绕分离度，以及最喜欢的代号是否与立体声阶段一致？
6. **Group 03：`03 ASH A` vs `03 ASH B` vs `03 ASH C`**
   - 曲目：`BIRDS OF A FEATHER`、`Get Lucky`、`Lose Yourself to Dance`
   - 重点：影院包裹感、环绕分离度、中置人声是否稳居正中，以及与立体声阶段的排序是否一致？

---

### Round 2：`TMA-2 S05 + E08`（预设 `5128_TMA2_S05_E08_v2_Final`）
- 戴上 TMA-2 E08 后，**第一时间确认 `ZL Equalizer 2` 已切换为 `5128_TMA2_S05_E08_v2_Final`**。
- 同样按 **阶段一（纯立体声资料库：01 → 02 → 03）→ 阶段二（Atmos 优先资料库：01 → 02 → 03）** 跑完并独立记录，尽量不被 APM2 的印象先入为主。

---

## 5. 实验后反馈记录模板（直接复制发给我揭盲）

```markdown
### 测试条件确认
- 立体声 Room Tail 档位：Control 180 ms / Full 500 ms（二选一）
- Center Focus：关

### Round 1：AirPods Max 2 (ANC)
- **Group 01 (Dry)**
  - 立体声排序 `[ > ]`｜Atmos 排序 `[ > ]`
  - 听感要点（瞬态 / 居中度 / 对称性）：
- **Group 02 (BBC)**
  - 立体声排序 `[ > > ]`｜Atmos 排序 `[ > > ]`
  - 听感要点（高频明暗 / 耐听度 / 房间感 / 立体声与 Atmos 是否一致）：
- **Group 03 (ASH)**
  - 立体声排序 `[ > > ]`｜Atmos 排序 `[ > > ]`
  - 听感要点（人声居中度 / 空间包裹感 / 高频平衡 / 立体声与 Atmos 是否一致）：

### Round 2：TMA-2 S05 + E08
- **Group 01 (Dry)**
  - 立体声排序 `[ > ]`｜Atmos 排序 `[ > ]`
  - 听感要点：
- **Group 02 (BBC)**
  - 立体声排序 `[ > > ]`｜Atmos 排序 `[ > > ]`
  - 听感要点：
- **Group 03 (ASH)**
  - 立体声排序 `[ > > ]`｜Atmos 排序 `[ > > ]`
  - 听感要点：

### 跨耳机总结（可选）
- 两副耳机结论一致的地方：
- 两副耳机感受明显不同的地方（例如高频明暗/刺激度）：
```
