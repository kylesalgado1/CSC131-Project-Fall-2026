# Traffic Awareness Radar: Blender assets

This folder holds the design sources for the radar's art: the horizontal traffic light's
housing, its lens, the lens's gloss and glow, the vehicle arrow, the congestion diamond, and
the compact vertical light's housing for the right edge of the driving map.
They are modeled and rendered in Blender, and only the PNG exports ship in the apps. Blender is
the art tool only: no text, distance, route, arc or state is in any asset. The lamp colour, the
lit lamp, the words, the route and the markers' positions are drawn in code. The contract is
`docs/TRAFFIC_RADAR.md`, section 6.

| File | What it is |
| --- | --- |
| `WaitItOutRadar.blend` | Editable Blender 5.3 source: one collection per asset (`RadarLight`, `RadarLens`, `RadarLensGloss`, `RadarLensGlow`, `RadarArrow`, `RadarDiamond`, `RadarLightCompact`) under `WaitItOutRadar`, five materials, and the `OrthoTop` camera |
| `export/react-native/` | The same PNGs as the Swift asset catalog, byte for byte, named in snake case with `@2x` and `@3x` suffixes for React Native |
| `previews/light-red.png`, `light-yellow.png`, `light-green.png`, `light-unknown.png` | The assembled light at 3x on the dark navy background in each state, composed from the exported PNGs with the layering recipe below |
| `previews/light-compact-red.png`, `light-compact-yellow.png`, `light-compact-green.png`, `light-compact-unknown.png` | The assembled compact vertical light at 3x in each state, with the lens and gloss drawn at 28 points and the glow at 34 points, as the driving map draws them |
| `previews/assets-sheet.png` | Every asset at 3x on the background: the housing; then the lens, gloss, glow, arrow and diamond as exported (templates in white); then the three lit lamps and the diamond in yellow and red |
| `previews/metrics.txt` | Pixel sizes, and what the script measured in the exported files: well centres of both housings, lens and glow radii, gloss peak, the arrow's and diamond's ink bounds |

The build script is `scripts/blender/build_radar_assets.py`. The Swift exports are in
`Packages/WaitItOutUX/Sources/WaitItOutUX/Resources/Radar.xcassets`.

## Rebuild

From the `CSC131UX` folder, with Blender 5.3 or newer (no add-ons; about 2 seconds):

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python scripts/blender/build_radar_assets.py
```

The script rewrites the asset catalog, the React Native copies, the previews, `metrics.txt`
and the `.blend` file. It reads the canvas sizes and the lens centres from
`RadarLightLayout.swift`, so a change there is picked up on the next run, and it stops with an
error if a constant it needs is missing. Two runs produce byte-identical PNGs and
`metrics.txt`. The `.blend` file is not byte-identical between runs (Blender writes a few
run-specific bytes into it), so commit it only when the model changed. End users never need
Blender: the apps ship only the PNGs.

**The exported PNGs are never edited by hand.** Change the art in the script and run it again;
a hand-edited file is overwritten by the next run and would not have passed the checks below.
If a run ends with an error, the files it wrote failed a check: do not commit them.

## Assets

Canvas sizes are points, from `RadarLightLayout`. Every asset is exported at 1x, 2x and 3x,
and its pixel size is exactly points x scale.

| Asset | React Native name | Canvas | Kind | What it is |
| --- | --- | --- | --- | --- |
| `RadarLightHousing` | `radar_light_housing` | 240 x 72 | full colour | The capsule housing: a near-black body (`#0A0F18`), a thin raised slate rim (`#3A4658`) and three empty, darker lens wells (`#04070B`). Transparent outside the capsule, which sits 2 points inside the canvas |
| `RadarLens` | `radar_lens` | 44 x 44 | template | The lens face, a low dome 42 points across: alpha is 100% at the centre and eases down to 80% at the rim. One image serves every lamp |
| `RadarLensGloss` | `radar_lens_gloss` | 44 x 44 | full colour | A soft white glass highlight in the upper part of the lens, 30% at its strongest |
| `RadarLensGlow` | `radar_lens_glow` | 72 x 72 | template | A soft ring of light for the lit lamp: strongest at the lens edge, faded out about 32.5 points from the centre and exactly zero from 33.5 |
| `RadarArrow` | `radar_arrow` | 36 x 36 | full colour | The vehicle arrow, pointing up: a white arrowhead with a notch at its tail, folded along its centre so the right half takes a faint cool shade (`#E1E7EF`) |
| `RadarDiamond` | `radar_diamond` | 20 x 20 | template | The congestion marker: a solid diamond, 16 points corner to corner before its corners are slightly rounded |
| `RadarLightHousingCompact` | `radar_light_housing_compact` | 40 x 112 | full colour | The compact vertical light on the driving map: the same body, rim and well colours and the same top-left light as `RadarLightHousing`, in an upright capsule 36 points wide with three empty wells, red, yellow and green from the top |

The lens wells are centred at x = 48, 120 and 192 and y = 36 from the housing's top-left
corner (`RadarLightLayout.lensCenters`). A well's floor is 46.5 points across, and the slope
around it ends at 47.7 points, so a lens sits in its well with a dark gap around it.

The compact housing's wells are centred at x = 20 and y = 22, 56 and 90
(`RadarLightLayout.compactLensCenters`). They are the horizontal wells scaled by 28/44 for a
28-point lens: a floor 29.6 points across (radius 14.795), with the same 0.6-point slope, which
leaves 1.1 points of flat body to the rim's inner edge and 3.2 points between neighbouring
wells. The bevel, rim and well depth are not scaled, so the two housings read as one family.

A template asset is black with the art in its alpha channel. In the asset catalog it is marked
`"template-rendering-intent": "template"`, so SwiftUI tints it; in React Native, set the
image's `tintColor`. A full-colour asset is drawn as it is.

## Layering recipe

The previews are composed with this recipe, which is the one both apps are to use. All images
are drawn at their natural size with ordinary source-over blending.

1. `RadarLightHousing`.
2. For each lamp, left to right red `#EF4444`, yellow `#EAB308`, green `#22C55E`, centred on
   its lens centre:
   1. On the lit lamp only: `RadarLensGlow` tinted with the lamp's colour at 55% opacity.
   2. `RadarLens` tinted with the lamp's colour, at 100% opacity when lit and 22% when unlit.
   3. `RadarLensGloss`, untinted.

With unknown traffic no lamp is lit: all three lenses are drawn at 22% and no glow is drawn.
The glow's canvas is 72 points and the lens centres are 72 points apart, so a lit lamp's glow
ends before the next lens begins. An app is to fade the glow and the lens opacity, and never
swap images between states.

The compact light uses the same recipe on `RadarLightHousingCompact`, top to bottom red, yellow,
green, centred on `compactLensCenters`, with `RadarLens` and `RadarLensGloss` drawn at
`compactLensSize` (28 points) and `RadarLensGlow` at `compactLensSpacing` (34 points), so a lit
lamp's glow ends before the next lens. There is no separate compact lens art.

The arrow's centre of mass is the centre of its canvas, so it can be placed and turned about
its frame's centre. The diamond is centred on its canvas and takes the severity colour as its
tint.

## How the art is modeled

One Blender unit is one point. Each asset has its own collection, centred on its own origin,
with +y up.

- **Housing (`RadarLight`).** `Housing_Body` is a beveled capsule slab with three round holes;
  the 0.6-point bevel is the slope from its face down into each well. `Housing_Rim` is a
  1.5-point ring that stands 0.8 points above the body's face. `Housing_Well1` to
  `Housing_Well3` are the well floors, 1.6 points below the face.
- **Compact housing (`RadarLightCompact`).** `Compact_Body`, `Compact_Rim` and
  `Compact_Well1` to `Compact_Well3`, built exactly like the horizontal housing with the same
  materials. The capsule outline is drawn upright; nothing is rotated after shading, so the
  light still comes from the top-left.
- **Surface materials.** `Radar_HousingBody`, `Radar_HousingRim` and `Radar_Arrow` are
  emission materials that shade themselves: a face that looks straight up shows the base
  colour, a face turned toward a fixed top-left light moves to a lighter colour and one turned
  away to a darker colour. There are no lamps in the scene, so the bevels' shading is exact
  and the same on every run. `Radar_HousingWell` is one flat colour.
- **Mask objects (`RadarLens`, `RadarLensGloss`, `RadarLensGlow`, `RadarDiamond`).** Each is a
  relief whose height above its own origin, from 0 to 1, is its opacity: the lens is a low
  dome, the gloss a shallow mound, the glow a ridge at the lens edge that falls to nothing,
  the diamond a flat plate at full height. They share one material, `Radar_Mask`, which emits
  white as bright as the surface is high. The objects are stretched six times in z so the
  relief can be seen in the viewport; the material reads the unstretched height. To change how
  soft the glow is, change its profile in the script (`glow_profile`).
- **Arrow.** Two flat halves folded down from a centre ridge, from the reference arrowhead
  (`M128 52 L180 184 L128 157 L76 184 Z` in a 256 box), with 0.6-point rounded corners.

## Export settings

- **Camera.** `OrthoTop`, orthographic, looking straight down. `ortho_scale` is the asset's
  longer side, so one Blender unit is one point.
- **Renderer.** EEVEE with emission-only materials, a transparent film, 16 samples per pixel
  and the Standard view transform, saved as linear RGBA EXR. No lights, shadows, bloom or
  textures.
- **Sampling.** Rendered at 24 pixels per point, then box-filtered in linear light to 1x, 2x
  and 3x.
- **Full-colour PNGs** (housing, arrow). The filtered render is un-premultiplied, encoded as
  sRGB and written as 8-bit RGBA with straight alpha. Fully transparent pixels are black.
- **Template PNGs** (lens, glow, diamond). The render's red channel is opacity x coverage; it
  becomes the alpha of an all-black 8-bit RGBA image.
- **Gloss PNG.** Made like a template, but white instead of black, so it needs no tint.
  Material transparency is not used anywhere, because EEVEE renders it with noise.
- **Asset catalog.** `Radar.xcassets`, one imageset per asset with `Name.png`, `Name@2x.png`
  and `Name@3x.png`. The three template imagesets carry `"template-rendering-intent":
  "template"`; the full-colour ones have no `properties` key.
- **React Native.** The catalog's files are copied, not rendered again, so the two apps hold
  the same bytes.

## What the script checks

After writing, the script reads every PNG back from disk and stops with an error, listing
every violation, unless all of this holds at 1x, 2x and 3x:

- The file is exactly points x scale pixels, and holds exactly the pixels that were rendered.
- Every corner pixel, and every pixel on the canvas's border, is fully transparent.
- Template images have RGB 0 everywhere. The gloss is pure white everywhere.
- The React Native copy is byte-identical to the catalog file.
- **Housing.** Each well floor, found in the image by its colour, has its centre of mass
  within half a pixel at 3x (0.167 points) of the centre `RadarLightLayout` gives, and the
  expected radius. The floor is `#04070B` and the body between the wells is `#0A0F18`, within
  one step per channel, which also proves the colour handling.
- **Compact housing.** The same well checks at `compactLensCenters`, with radius 14.795 and
  the body sampled between the red and yellow wells. Before rendering, the script also stops
  if the compact housing is not taller than wide, or a well and its slope leave less than 1
  point to the rim or to the next well.
- **Both housings.** The rim's outer bevel is brighter in its left half than its right half,
  and in its top half than its bottom half; its inner bevel is the other way round on both.
  Left against right and top against bottom are checked separately, so a render turned a
  quarter or flipped fails.
- **Lens.** Alpha is 0 at every pixel whose centre is more than 22 points from the canvas
  centre, the centre is opaque, and the lens is centred.
- **Gloss.** Its peak alpha is between 0.25 and 0.35, it stays inside the lens face, and its
  centre of mass is in the upper part of the canvas.
- **Glow.** Alpha is 0 at every pixel 36 points or more from the centre and under 0.02 at 34
  points or more, the strongest one-point band of radius is at the lens edge, and the glow is
  centred.
- **Arrow.** Its centre of mass is within 0.25 points of the canvas centre, it is narrower
  near the top than near the bottom (it points up), it has pure white, its shading stays
  light, and its lit half is the left one.
- **Diamond.** It is solid at its centre, centred, has at least 1 point of padding, and is
  empty toward the canvas corners.

The gloss and arrow checks also catch a render that came out upside down, which the
symmetrical housing could not show.

## Limitations

- In the compact light the glow is drawn at 34 points, so its strongest ring (about 9.9 points
  from the centre) lies under the 13.4-point lens face and only a faint halo, about 2 points
  wide, shows past the lens edge (`previews/light-compact-yellow.png`). The lit lamp reads by
  its full-opacity lens. A larger glow frame, up to 44 points, would still end before the
  next lens.
- The well centres in `metrics.txt` read slightly up and left of the exact values (48 is
  measured as 47.98 at 3x and 47.94 at 1x). The model is exact; the measurement counts only
  pixels of the pure floor colour, and the slope around a well is lit on one side and shaded
  on the other. The offset is well inside the 0.167-point tolerance.
- The previews blend in sRGB. A view that blends in another colour space would show slightly
  different edges on the glow.
- The script was run on one machine (Blender 5.3.0, macOS, Metal). EEVEE renders on the GPU,
  so another GPU or Blender version may round a few pixels differently; the checks would still
  have to pass.
