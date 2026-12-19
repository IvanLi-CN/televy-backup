# 社交图（Social Preview）

本目录存放 TelevyBackup 的 GitHub Social Preview / 社交分享卡片成品与生成约定。成品为 2:1 横版（1280×640），用于 GitHub 仓库链接卡片与社区分享。

## 成品

| 文件 | 主题 | 语言 | 尺寸 |
| --- | --- | --- | --- |
| `docs/design/social/out/televybackup-social-light-en.png` | 亮色（基准） | 英文 | 1280×640 |
| `docs/design/social/out/televybackup-social-light-zh.png` | 亮色 | 中文 | 1280×640 |
| `docs/design/social/out/televybackup-social-dark-en.png` | 暗色 | 英文 | 1280×640 |
| `docs/design/social/out/televybackup-social-dark-zh.png` | 暗色 | 中文 | 1280×640 |

`televybackup-social-light-en.png` 是唯一基准：其余三张的字号、左列对齐、模块间距、图标体系与主视觉造型与它逐项对齐；新卡片先对齐该基准，再调整主题与语言。

## 在主 README 中使用

主 `README.md` 顶部用 `<picture>` 直接展示对应语言的社交图，并按 GitHub 主题自动切换亮/暗版本：英文 README 用 `-en` 两张，中文 README 用 `-zh` 两张。

```html
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/design/social/out/televybackup-social-dark-en.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/design/social/out/televybackup-social-light-en.png">
  <img src="docs/design/social/out/televybackup-social-light-en.png" alt="TelevyBackup — Encrypted, deduplicated backup to Telegram" width="1280">
</picture>
```

## 版式

左文右图，内容紧凑、四边留白约 5–8%，没有大块空白带。

1. **顶部品牌行**：官方透明标志在左，`TelevyBackup` 字标在右；字标中等字号（宽约 420–430px，cap 高约 45px），标志高度与字标 cap 高一致并顶线对齐，两者间隔约 16–18px。
2. **定位句**：紧贴字标下方（间距约 25px），左缘与标志左缘对齐，`加密去重，备份到 Telegram` / `Encrypted, deduplicated backup to Telegram`。
3. **功能行**：一行四个细线图标 + 单行短标签，左缘与标志左缘对齐；每列图标在对应标签正上方水平居中。四项为盾牌对勾 `端到端加密` / `End-to-end encrypted`、三层叠片 `块级去重` / `Chunk-level dedup`、圆柱 `MTProto 存储` / `MTProto storage`、圆形箭头时钟 `校验与恢复` / `Verify & restore`。
4. **页脚**：两行小号文字，左缘与左列对齐，先技术行 `RUST · SWIFTUI · SQLITE · APFS SNAPSHOTS · LAUNCHD`（中文版为 `APFS 快照`），再 `github.com/IvanLi-CN/televy-backup`。
5. **右侧主视觉**：与海报基准同一套造型——厚实圆角拉丝铝便携盘（左前方四分之三视角、前缘白色指示灯、反光地面），右缘展开约六层薄弧形半透明蔚蓝玻璃翼并向右上弯起，发光立方体与实心蔚蓝纸飞机向右上漂出；主体可向右缘出血，纸飞机与翼尖完整留在画幅内。
6. **字体层级**：字标 cap 约 45px，副标题与中文标签约 19–24px，页脚约 15–17px；暗色版图标统一用同一种浅蔚蓝白描边色（约 `#CAE1F7`），文字用近白与柔蓝灰。

海报里的三步流程行（笔电 → 盾牌锁 → 纸飞机）在社交卡上因内容拥挤被移除；四项功能保留为单行。

## 生成规则

- **底稿由图像模型生成**：背景、主视觉与全部文案由图像模型一次出图（3:2），再收口为 2:1。禁止 HTML/CSS 排版渲染整图，也不做多轮 `img2img` 改图；收口阶段允许按基准重排文字块、校正或复用同系列图标（见「3:2 → 2:1 收口与重排」），这属于收口而非重绘底稿。
- **一次只做一张**：每次只生成并验收一个语言/主题版本，确认后进入下一张。
- **官方标志合成**：标志不由模型重绘、不带底板或背景色块。亮色用 `assets/brand/televybackup-logo-ui.svg`，暗色用 `assets/brand/televybackup-logo-dark.svg`，离屏渲染为透明 PNG 后按 44–45px 高度合成；底稿中标志位置保持为空。
- **字标克制**：模型容易画出巨型标题；当底稿字标过大时，按基准把字标缩到宽约 420–430px。
- **版式规整**：左列所有文字块共用同一条左边距，副标题紧贴字标；各模块纵向间距保持规整，不留顶部或左侧空条。
- **图标一致**：四个功能图标使用同一细线族、同一描边色、全部正立；每列图标与对应标签的整行中心（不是按空格拆分的片段）水平对齐。

## 3:2 → 2:1 收口与重排

模型只输出 3:2（1536×1024），成品要 2:1（1280×640），并按基准字号重排文案：

1. 在底稿原图上先擦除原始文字块：对每块文字矩形按列做上下干净行的竖向线性插值，重建平滑背景（全部文字块先擦，避免残影）。
2. 由擦除后的干净背景竖向裁出 1536×768（2:1），等比缩放到 1280×640；裁切起点按纸飞机顶到上边距约 34–36px 选取。
3. 提取每块文字的差值层（底稿 − 干净背景），按目标比例缩放后以**加法差值**叠加到新位置：`new = bg_new + (orig − bg_old)`。亮色底也可用比例方式，但暗色底必须用加法差值，避免接近 0 的通道被比例放大而让白字偏青。
4. 标志最后合成，保持矢量清晰度。
5. 图标如底稿画歪或颜色不一致，可从已验收的同系列卡（如暗色英文卡）提取正立、统一颜色的图标，按同高重贴并居中于标签。

## 验证

每次交付前在最后一次编辑后执行：

```bash
magick identify docs/design/social/out/televybackup-social-*.png
tesseract docs/design/social/out/televybackup-social-light-en.png - -l eng --psm 3
```

- 尺寸必须为 1280×640（2:1）。
- 四边留白紧凑且左右列对齐；字标 cap 高与标志高度一致；副标题紧贴字标；不出现顶部或左侧空条。
- 图标中心与对应标签中心逐列重合（误差 ≤1–2px），四个图标同色、正立。
- OCR 逐项核对字标、定位句、四项功能标签、技术行与仓库地址；中文版人工逐字核对并放大检查无接缝。
- 纸飞机完整在画幅内，不压字、不压方块、不贴边。

## 相关文档

- 方案文档：`docs/solutions/design/project-social-preview-generation.md`
- 海报文档：`docs/design/poster/README.md`
- UI 设计索引：`docs/design/ui/README.md`
- 品牌资源：`assets/brand/README.md`
