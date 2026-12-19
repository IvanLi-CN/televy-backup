# 海报（Posters）

本目录存放 TelevyBackup 的项目海报成品与生成约定。海报用于项目墙与社交分享的快速产品介绍，规格为 4:5 竖版。

## 成品

| 文件 | 主题 | 语言 | 尺寸 |
| --- | --- | --- | --- |
| `docs/design/poster/out/televybackup-poster-light-en.png` | 亮色（基准） | 英文 | 1120×1400 |
| `docs/design/poster/out/televybackup-poster-light-zh.png` | 亮色 | 中文 | 1120×1400 |
| `docs/design/poster/out/televybackup-poster-dark-en.png` | 暗色 | 英文 | 1120×1400 |
| `docs/design/poster/out/televybackup-poster-dark-zh.png` | 暗色 | 中文 | 1120×1400 |

`televybackup-poster-light-en.png` 是唯一基准：其余三张的版式、主体造型、图标体系、文案结构与它逐项对齐；任何新海报都先对齐该基准，再调整主题与语言。

## 生成规则

- **整张由图像模型生成**：背景、主视觉、图标、文字全部由图像模型一次出图；不使用 HTML/CSS 排版叠加，也不对成品做二次修补。标志是唯一例外（见下）。
- **禁止反复改图**：不要对同一张成品做多轮 `img2img` 编辑，累积重编码会让文字和颗粒明显变糊。不满意就按基准描述重新文生图。
- **官方标志合成**：应用标志不得由模型重绘，也不得带白色/彩色底板。亮色用 `assets/brand/televybackup-logo-ui.svg`，暗色用 `assets/brand/televybackup-logo-dark.svg`，离屏渲染成透明 PNG 后叠在标题左侧；图像模型底稿在标志位置保持为空。标志与标题之间保留清晰间隙。
- **一次只做一张**：每次只生成并验收到你指定的那一个语言/主题版本，确认后再做下一张。
- **先说明后实现**：重新生成前先给出内容与版式说明并得到确认，不擅自改版。

## 基准版式（英文亮色）

自上而下：

1. 顶部：官方标志 + `TelevyBackup` 大字标（约海幅宽度的 58–60%，左侧为标志留空）。
2. 副标题一句：产品定位。
3. 中段主视觉：厚实圆角拉丝铝便携盘（左前方四分之三视角，前缘指示灯与接口，反光地面）；机身右缘连接由约六层薄弧形玻璃片组成的半透明蔚蓝翼并向右上弯起；细小立方体从翼面散开；右上方有实心蔚蓝纸飞机。
4. 三步流程（细线图标 + 箭头）：笔电 `Mac disk` / `Mac 磁盘` → 盾牌挂锁 `Encrypt + Chunk` / `加密分块` → 线稿纸飞机 `Telegram`。
5. 四项功能（细线图标，项间细竖线）：盾牌对勾 `End-to-end encrypted` / `端到端加密`、三层叠片 `Chunk-level dedup` / `块级去重`、圆柱 `MTProto storage` / `MTProto 存储`、圆形箭头时钟 `Verify & restore` / `校验与恢复`。
6. 小号等宽技术行：`RUST · SWIFTUI · SQLITE · APFS SNAPSHOTS · LAUNCHD` / `RUST · SWIFTUI · SQLITE · APFS 快照 · LAUNCHD`。
7. 页脚：`github.com/IvanLi-CN/televy-backup`。

版式要求：内容铺满竖向（顶部与底部仅留极窄边距），中文文案由图像模型直接渲染，不叠加排版层。色彩取自品牌：石墨 `#263238`、蔚蓝 `#1677ff`；亮色底为纸白到淡蔚蓝渐变，暗色底为深藏青近黑加蔚蓝辉光。

## 4:5 收口方式

图像模型只输出 2:3（1024×1536）竖图，因此成品统一按以下步骤收口到 1120×1400：

1. 用 ImageMagick 的 `-trim` 量出亮/暗内容的墨迹包围盒，在竖向裁出接近 4:5 的区域（保留规定的上下留白）。
2. 横向不足时用边缘像素延展补齐（`-crop 1xH+edge` 再 `-resize`），暗色海报接缝处实测色差 ≤ 1/255。
3. 等比缩放到 1120×1400（精确 0.8）。
4. 叠入官方透明标志；暗色中文版中纸飞机由模型直接画入主视觉，不再二次合成。

## 验证

每次交付前在最后一次编辑后执行：

```bash
sips -g pixelWidth -g pixelHeight docs/design/poster/out/televybackup-poster-*.png
magick docs/design/poster/out/televybackup-poster-light-en.png -colorspace Gray -threshold 55% -negate -trim -format "ink %wx%h+%X+%Y\n" info:
tesseract docs/design/poster/out/televybackup-poster-light-en.png - -l eng --psm 3
```

- 尺寸必须为 1120×1400。
- 墨迹包围盒四边留白对称且不贴边。
- OCR 逐项核对标题、定位句、三步流程、四项功能、技术行与仓库地址；中文版至少人工目视逐字核对。
- 标志与标题不重叠，纸飞机不压字、不压方块、不贴边。

## 相关文档

- 方案文档：`docs/solutions/design/project-poster-generation.md`
- 社交图文档：`docs/design/social/README.md`
- UI 设计索引：`docs/design/ui/README.md`
- 品牌资源：`assets/brand/README.md`
