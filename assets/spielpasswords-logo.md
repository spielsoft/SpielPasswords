# SpielPasswords logo — Key Offered

The logo is flat artwork, like all SpielSoft assets. Outer corner rounding, rather than shading or beveling, is the family treatment.

## Files and authority

- `spielpasswords-logo.svg`: the authoritative, editable vector master; 1024 × 1024 viewBox, filled vector paths, no embedded bitmap, gradients, shadows, or fonts.
- `spielpasswords-logo-1024.png`: 1024 × 1024 RGBA PNG rendered directly from the SVG. Transparent outside the rounded navy tile.
- `spielpasswords-logo-square.svg`: full-square vector variant, with the rounded-corner clip removed and the same artwork on navy extending to every corner. Use for platform-masked app icons.
- `spielpasswords-logo-square-1024.png`: 1024 × 1024 PNG rendered from the full-square SVG. All four corners are opaque navy.
- `spielpasswords-icon-fullbleed.svg` and `spielpasswords-icon-fullbleed-1024.png`: the same artwork with the rounded-corner clip removed, so the navy fills the whole square; the PNG is 1024 × 1024 and opaque (no alpha). These feed the app-icon pipeline, which applies its own platform mask.
- `spielpasswords-document-icon.svg`: the vector master of the document icon, 1024 × 1024, described in the Document icon section.
- `spielpasswords-document-icon-1024.png`: 1024 × 1024 RGBA PNG render of the document icon SVG.
- `spielpasswords-document-icon-small.svg`, with renders `spielpasswords-document-icon-small-32.png` and `spielpasswords-document-icon-small-64.png`: the document icon simplified for 32 and 64 px.
- `spielpasswords-document-icon-tiny.svg`, with its render `spielpasswords-document-icon-tiny-16.png`: the document icon simplified for 16 px.
- This document: visual specification and reusable generation brief.

Use the SVG itself whenever possible. Generation from prose can produce a similar character, but will not reliably reproduce the exact contours. For closer regeneration, also supply the final PNG as the primary image reference.

## Idea and personality

A friendly orange fox/kitten offers the user a gold key with both forepaws. The gesture communicates useful access and personal safekeeping. The character is cheerful and approachable, with an alert face and a generous curled tail. It is an animal holding a key, not a security shield, padlock, or abstract technology emblem.

The face combines a fox's pointed ears and swept cream cheeks with a kitten's round eyes and compact seated body. Keep this hybrid personality rather than introducing realistic anatomy or a different mascot.

## Composition and geometry

Coordinates below refer to the 1024 × 1024 canvas and are approximate unless specified as exact.

- The navy tile covers the entire canvas and is clipped by an exact rounded rectangle at x = 0, y = 0, width = 1024, height = 1024, rx = ry = 184. This is an 18% corner radius, with smooth circular corners and straight sides. The four outer corner regions are transparent. No white border, inset tile, exterior margin, shadow, or bevel.
- The character occupies approximately x = 212–807 and y = 49–958. Preserve the generous navy space on both sides, the small gap above the taller right ear, and the bottom gap below the tail.
- The two large triangular ears have softened tips and periwinkle inner planes. The right ear is taller. The head tilts slightly toward the viewer's right. The cheeks sweep outward into small points.
- The face has two dark navy oval eyes with one small white catchlight each, a navy rounded triangular nose, and a short curved navy smile. No eyelashes, brow detail, whiskers, or fur texture.
- Cream cheek planes join a cream central chest patch. The orange head and body are broad uninterrupted shapes.
- The oversized gold key crosses the chest, running slightly upward toward the right. Its extent is roughly x = 255–807, y = 438–620. A broad circular bow sits on the left with a round navy opening; a thick straight shaft extends right; two blunt rounded teeth point downward at the right. The key must remain clearly gold, distinct from cream and orange.
- Two periwinkle forepaws overlap the key at approximately x = 355–473 and x = 560–675. Both are visible and visibly hold the shaft. Do not cover the bow hole or the two key teeth.
- Two smaller periwinkle hind paws sit at the bottom of the cream chest. A few navy toe separations are allowed as flat shapes, not shaded grooves.
- The large orange tail wraps from the lower right around the feet toward the lower left, forming a stable circular base. Its broad cream tip sweeps across the lower-left foreground, with a few large tufts. Do not add individual hairs.

## Exact palette

| Role | SVG fill |
|---|---|
| Navy tile, facial details, key opening, toe separations | `#012B69` |
| Orange fur | `#F49A25` |
| Cream cheeks, chest, tail tip | `#FDE7C7` |
| Periwinkle inner ears and paws | `#7175C8` |
| Muted gold key | `#E6BE45` |
| Tiny eye catchlights only | `#FFFFFF` |

Every region uses one solid fill. Extra pixel colors along rendered edges are antialiasing, not intentional shading. Gold is a color cue, not a metallic material: no shine, reflections, brushed texture, or volume. Keep the same palette across exports.

## SpielSoft family treatment

The family resemblance comes from the bounded rounded tile, one clear useful idea, large friendly shapes, a compact palette, and a readable silhouette. The rendering is strictly flat; outer corner softness is the only dimensional cue. The terminal-dot arc motif is optional across SpielSoft and is not part of this logo.

No gradients, cast shadows, bevels, extrusion, gloss, outlines around every shape, texture, ambient spotlight, or generated lettering. Preserve the silhouette before adding detail. The round key opening, eyes, and gold-versus-cream separation should remain recognizable at 64 px; the subject and key should still read at 32 px.

## Reusable generation prompt

Create a square SpielPasswords app logo in SpielSoft's strictly flat sticker style. Show one friendly orange fox/kitten seated upright, its large curled tail enclosing its feet, offering an oversized muted-gold key horizontally toward the viewer with both periwinkle forepaws. Preserve a compact, cheerful fox-kitten hybrid: two large pointed ears with periwinkle interiors, the right ear taller, swept cream cheeks, a cream chest and broad cream tail tip, two navy oval eyes with tiny white catchlights, a small navy triangular nose and curved smile. The horizontal key has a large circular bow and round navy opening on the left, a thick shaft angled slightly upward to the right, and two rounded teeth pointing downward on the right. The key must be distinctly gold, separate from cream cheeks and chest and from orange fur. Two periwinkle hind paws peek above the curled tail. Center the entire character within a navy rounded-square tile; the subject occupies about 70% of the height and 60% of the width. Use exact flat fills: navy #012B69, orange #F49A25, cream #FDE7C7, periwinkle #7175C8, gold #E6BE45, and white only for tiny eye catchlights. The tile fills a 1024 × 1024 canvas with an outer corner radius of 184 px and transparent pixels outside the curves. Use smooth clean filled silhouettes, large simple color regions, and only a few navy toe-separation details. No shading, beveling, gradients, shadow, gloss, texture, metallic rendering, realistic fur, text, watermark, exterior border, extra motifs, or extra objects. The key, face, and pose must read clearly at thumbnail size. If a final reference PNG is supplied, preserve its character, pose, proportions, layout, and palette rather than redesigning them.

## Export process

Export PNGs from the master SVG, never from another PNG. Rasterize at exactly 1024 × 1024 with alpha preserved. Keep transparent corners; do not composite the artwork onto a black or white rectangle. For an app-icon pipeline that applies its own platform mask, use a full-bleed export rather than changing the rounded presentation master.

The `spielpasswords-logo-square` and `spielpasswords-icon-fullbleed` variants are those full-bleed exports: they keep every character path, position, scale, and palette fill, and remove only the outer corner clip. Generate square variants by removing that clip from the vector master and rendering the resulting SVG; do not regenerate the animal artwork or stretch the rounded PNG.

## Document icon

The document icon is what Finder shows for a `.spielpasswords` database file. It is separate artwork from the logo tile: the fox offering the gold key overlaps the left edge of a navy portrait page (`#012B69`) whose top-right corner is folded. The ears extend above the page and the tail rests just below its bottom edge. The surroundings are transparent and the artwork carries no text.

Fine detail is lost at the smallest sizes, so two simplified versions keep the same page outline and position. The small version (32 and 64 px) shows only the fox's head and an enlarged key with its round hole and two teeth, without body, tail, or paws. The tiny version (16 px) reduces the head to ears and face and the key to a bar with a round hole. Both are drawn on whole pixels at their size.

The app's `SpielPasswords/SpielPasswordsDocument.icns` takes the 16, 32, and 64 px images from the small and tiny renders and the larger sizes from `spielpasswords-document-icon-1024.png`. `Config/Info.plist` names it as `CFBundleTypeIconFile` (`SpielPasswordsDocument`) in the document type and as `UTTypeIconFile` (`SpielPasswordsDocument.icns`) in the exported database type. Rebuild it with:

```sh
mkdir SpielPasswordsDocument.iconset
cp assets/spielpasswords-document-icon-tiny-16.png SpielPasswordsDocument.iconset/icon_16x16.png
cp assets/spielpasswords-document-icon-small-32.png SpielPasswordsDocument.iconset/icon_16x16@2x.png
cp assets/spielpasswords-document-icon-small-32.png SpielPasswordsDocument.iconset/icon_32x32.png
cp assets/spielpasswords-document-icon-small-64.png SpielPasswordsDocument.iconset/icon_32x32@2x.png
for s in 128 256 512; do
  sips -z $s $s assets/spielpasswords-document-icon-1024.png --out SpielPasswordsDocument.iconset/icon_${s}x${s}.png
  sips -z $((s * 2)) $((s * 2)) assets/spielpasswords-document-icon-1024.png --out SpielPasswordsDocument.iconset/icon_${s}x${s}@2x.png
done
iconutil -c icns SpielPasswordsDocument.iconset -o SpielPasswords/SpielPasswordsDocument.icns
rm -r SpielPasswordsDocument.iconset
```
