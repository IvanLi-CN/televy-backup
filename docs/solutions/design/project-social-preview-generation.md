---
title: Project Social Preview Card Generation with a Single Baseline
module: design-assets
problem_type: design-workflow
component:
  - social-preview
  - brand-assets
tags:
  - social-preview
  - image-generation
  - branding
  - design-workflow
status: active
related_specs: []
---

# Project Social Preview Card Generation with a Single Baseline

## Context

TelevyBackup needs GitHub Social Preview / share cards (light/dark × English/Chinese) at 2:1 (1280×640). Each card is a compact horizontal product summary: official mark plus wordmark on the left, one positioning line, one row of four thin-line feature icons, a two-line footer (tech stack and repository URL), and a hero visual on the right. Brand colors come from the project logo: graphite `#263238` and azure `#1677ff`.

The approved baseline is `docs/design/social/out/televybackup-social-light-en.png`. Every other variant aligns to it in wordmark size, left-column alignment, vertical rhythm, icon family, and hero composition. The hero object follows the poster baseline (`docs/design/poster/out/televybackup-poster-light-en.png`): thick rounded aluminum drive plus curved layered azure wing, cubes, and solid azure paper plane.

## Symptoms

Without explicit rules, social cards fail in predictable ways:

- A three-step flow row plus four feature labels makes the card crowded; removing the flow row fixes density.
- Large empty bands appear at the top or left when text blocks are indented under the wordmark or when the plane dictates a tall crop.
- The image model draws a giant headline; the wordmark dwarfs the mark and looks unbalanced.
- The model ignores "title indented, everything else at left margin" hanging-indent instructions and shifts the whole column.
- The model redraws the app logo with a plate, or draws the plane slightly deformed.
- In the dark variant, re-composing white text on a dark gradient by ratio transfer turns text cyan because near-zero background channels are amplified.
- Feature icons rendered by the model look tilted or have mixed colors (blue shield, cyan layers, gray clock), and a Chinese label containing a space (`MTProto 存储`) can be measured as two segments, leaving its icon off-center.
- Plain white backgrounds feel unfinished; light cards need a soft pale-azure gradient and glow identical in spirit to the posters.

## Root Cause

Four concerns get mixed if handled ad hoc:

1. **Art direction belongs to the image model.** Background, hero, and copy must come from one generation so the card reads as a single image, not a web page.
2. **Brand assets belong to the repository.** The mark is a fixed transparent SVG and must not be redrawn or placed on a plate; the wordmark size is a layout decision relative to that mark.
3. **Layout correctness is measurable.** Wordmark width, cap height, logo height, left margins, block gaps, and icon centers can be measured and normalized exactly instead of re-prompting in circles.
4. **Dark background transfer needs additive math.** Ratio-based extraction assumes a non-zero base; dark gradients break it.

## Resolution

### Fixed layout contract

- Card is 1280×640 (2:1). Content is compact with about 5–8% margins; no top band and no left strip.
- Left column shares one left margin: the official mark sits at the left; the wordmark starts to its right; subtitle, feature row, and footer align to the mark's left edge.
- Wordmark is moderate: width about 420–430px with cap height about 45px; the mark is composited at the same 44–45px height so their tops align and the gap is about 16–18px.
- Subtitle sits directly below the wordmark (gap about 25px).
- Four feature icons form one row, each centered over the center of its entire label text (measure the full label run including spaces).
- Footer is two small lines (monospace tech line then repository URL) sharing the left column margin.
- The hero sits on the right, matches the poster baseline, may bleed off the right edge, and keeps the paper plane fully inside the frame with its top near the top margin.

### Generation and normalization workflow

1. Generate the 3:2 base with the image model; keep the badge-free logo area and the four feature icons upright and uniform if possible.
2. Erase all original text blocks in the base by vertical linear interpolation per column between clean anchor rows above and below each block.
3. Crop the cleaned base vertically to 2:1 and scale to 1280×640. Choose the crop top so the paper plane top lands about 34–36px below the top edge.
4. Extract each text block as a difference layer (`base − cleaned background`), resize it to match the baseline metrics (wordmark 424–430px, subtitle 544px wide, labels 538px span, footer 546–555px wide), and paste it with additive difference transfer: `new = bg_new + (base − clean)`. Additive transfer preserves anti-aliased edges and white/blue-gray colors on dark backgrounds; ratio transfer tints near-zero channels cyan.
5. Composite the official transparent SVG mark at the left (light: `televybackup-logo-ui.svg`, dark: `televybackup-logo-dark.svg`), never on a plate.
6. If source icons are tilted or off-color, lift upright icons from an accepted sibling variant in the same family (e.g. dark English) as an alpha mask, recolor uniformly (about `#CAE1F7` for dark), resize to about 46px high, and place each centered on its label center.
7. Regenerate rather than `img2img`-edit a rejected base; multi-round edits blur text.

### Verification

- `magick identify` confirms 1280×640.
- Measure text bands and icon/label centers on the final image; centers should agree within 1–2px and left margins should be consistent across blocks.
- Sample background pixels across pasted regions to confirm no rectangular seams (max row step small, colors smooth).
- Run `tesseract` for English strings; verify Chinese labels by eye at zoom, including `LAUNCHD` spelling.
- Confirm the plane stays inside the frame and clears text, cubes, and edges.

## Guardrails / Reuse Notes

- The baseline is always the light English card; variants copy its structure, not the other way around.
- Do not reintroduce the three-step flow row on social cards.
- Do not build the card as HTML/CSS; the base image is one model generation.
- Never let the model redraw the logo or add a plate; composite the transparent official SVG.
- Do not use ratio transfer on dark backgrounds; use additive difference layers.
- Measure Chinese labels as whole runs, not split by spaces, when centering icons.
- Keep the wordmark moderate (about 45px cap height) and equal to the mark height.
- Verify each card with a fresh immutable snapshot before handing it over.

## References

- [Social preview assets and conventions](../../design/social/README.md)
- [Poster generation solution](./project-poster-generation.md)
- [Design docs index](../../design/README.md)
- [Brand assets README](../../../assets/brand/README.md)
- [Light English baseline social card](../../design/social/out/televybackup-social-light-en.png)
