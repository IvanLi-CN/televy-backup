---
title: Project Poster Generation with a Single Baseline
module: design-assets
problem_type: design-workflow
component:
  - poster
  - brand-assets
tags:
  - poster
  - image-generation
  - branding
  - design-workflow
status: active
related_specs: []
---

# Project Poster Generation with a Single Baseline

## Context

TelevyBackup needs 4:5 project posters (light/dark × English/Chinese) for a project wall and social introduction. A poster is a visual product summary: logo mark plus project name, a one-line positioning statement, concise feature points and technology tags, and a hero visual. Text stays minimal; icons carry most labels. Brand colors come from the project logo: graphite `#263238` and azure `#1677ff`.

The approved baseline is `docs/design/poster/out/televybackup-poster-light-en.png`. Every other variant (light Chinese, dark English, dark Chinese) must match this baseline's layout, hero object, icon family, and copy structure. The baseline is not interchangeable with any other poster.

## Symptoms

Without explicit rules, poster generation fails in predictable ways:

- A text-model HTML/CSS layout masquerading as a poster looks like a webpage, not a poster.
- Repeating `img2img` edits on a finished poster progressively softens text and leaves noise; the result looks muddy and is rejected.
- The image model redraws the app logo as its own icon (often on a white rounded plate), which violates brand ownership.
- The hero object drifts between variants: a box with stacked glass panes, a thin slab with straight card-like blades, or a heavy wedge instead of the baseline's rounded aluminum drive with a curved layered translucent wing.
- The model renders a thick solid circular Telegram icon that clashes with thin line icons in the same row.
- A plain white background feels unfinished; a spacious layout with large empty bands looks off-balance compared with the tight baseline.
- Image models output 2:3 or 3:4, never exact 4:5; naive cropping clips text or leaves asymmetric margins.

## Root Cause

Three separate concerns were mixed into one step:

1. **Art direction belongs to the image model.** Background, hero render, icons, and typography must come from a single generation so the poster is one coherent image, not a composed page.
2. **Brand mark ownership belongs to the repository.** The official logo is a fixed asset; the model cannot be trusted to reproduce it, and it must not add a plate or background plate around it.
3. **Spec completion is mechanical.** Exact 4:5 framing, balanced margins, and seam checks are deterministic post-processing; they must not be delegated to the model or mixed with layout by hand.

Repeated editing fails because each `img2img` round re-encodes the whole raster and sharpens nothing; the poster loses high-frequency text edges with every pass. Reusing an earlier variant as input also inherits whatever was wrong in that variant.

## Resolution

### Workflow order

1. Agree on poster contents and layout before generating; state the hero object, copy, and section order in prose, not coordinates.
2. Generate one poster at a time with the image model. Do not batch languages or themes.
3. When a variant is rejected, regenerate from a fresh text-to-image prompt that restates the baseline's hero object, not by editing the rejected file.

### Image-model prompt contract

Anchor every prompt on the light English baseline:

- Layout description: content fills the full height with narrow top and bottom margins (about 4%), title about 58–60% of poster width with an empty gap on its left for the official mark, then subtitle, hero, three-step flow, four feature icons separated by thin vertical lines, monospace tech line, repository footer.
- Hero description: thick rounded brushed-aluminum portable drive in front-left three-quarter view with a small front LED and a reflective floor; its right edge joins a translucent azure glass wing of about six thin curved layered sheets sweeping upward to the right; small cubes drift up-right; a solid azure paper plane sits among them at upper right.
- Icon contract: thin light line icons only — laptop, shield with padlock, outlined paper plane; shield with check, three stacked layers, database cylinder, circular-arrow clock. Never a solid round Telegram badge.
- Theme: light is paper-white to pale azure gradient; dark is deep navy-black with azure glow and near-white text.
- Chinese copy is rendered directly by the model; keep labels short and verify every glyph afterwards.

### Official brand mark

The mark is never model-drawn. Render the official SVG to a transparent PNG via headless Chrome (`--default-background-color=00000000`), trim, and composite it to the left of the headline:

- Light: `assets/brand/televybackup-logo-ui.svg`
- Dark: `assets/brand/televybackup-logo-dark.svg`

No white plate, no rounded-square background, and keep a visible gap between the mark and the first letter of the wordmark.

### 4:5 framing

Image models do not emit 4:5, so finish mechanically:

1. Trim to the ink bounding box to know real content extents.
2. Crop vertically to a height close to width × 1.25, keeping planned top/bottom margins.
3. If the width is short of the target aspect, extend sideways with edge pixels (`crop 1xH` → resize → append) instead of stretching or blurring the art. Dark backgrounds extend invisibly; verify seam delta ≤ 1/255.
4. Resize once to 1120×1400.
5. Composite the official mark after resizing so it stays crisp.

### Verification

- `sips -g pixelWidth -g pixelHeight` confirms 1120×1400.
- `magick -trim` reports content bounds; margins stay balanced and content fills the vertical frame (approximately 1300px of 1400).
- `tesseract` cross-checks every English string; Chinese is verified glyph by glyph.
- Seam pixels on both padded edges are sampled for continuity.
- Mark clears the headline; the plane clears text, cubes, and edges.

## Guardrails / Reuse Notes

- The approved baseline is always the English light poster; variants copy its structure, never the other way around.
- Do not apply HTML/CSS overlay layouts to posters; the whole picture is one image-model generation.
- Do not iterate `img2img` on a finished poster; regenerate cleanly when rejected.
- Never let the model invent or redraw the app logo; composite the official transparent SVG.
- Keep Telegram iconography line-based to match the other line icons.
- Generate dark variants with the same hero language as the baseline: thick drive plus curved layered wing, not straight fanned cards or a wedge body.
- Avoid large empty vertical bands; the content sits tight to the frame edges with narrow margins.
- When the image provider errors on an edit request, fall back to a fresh text-to-image generation that restates the baseline.

## References

- [Poster assets and conventions](../../design/poster/README.md)
- [Design docs index](../../design/README.md)
- [Brand assets README](../../../assets/brand/README.md)
- [Light English baseline poster](../../design/poster/out/televybackup-poster-light-en.png)
