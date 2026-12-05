"""Builds the Traffic Awareness Radar's Blender assets for Wait It Out.

Run from the CSC131UX folder (Blender 5.3 or newer, no add-ons):

    /Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
        --python scripts/blender/build_radar_assets.py

What it does, in order:
1. Reads the canvas sizes and the lens centres from RadarLightLayout.swift, so the Blender
   model and the SwiftUI traffic light share one source.
2. Models the art as Blender geometry, one collection per asset: the horizontal traffic light
   housing (body, rim and three lens wells), the lens face, the lens gloss, the lens glow, the
   vehicle arrow, the congestion diamond, and the compact vertical housing for the driving map
   (the same body, rim and wells, modeled upright and lit from the same fixed light).
3. Renders each collection through a fixed orthographic top camera with EEVEE, emission-only
   materials and a transparent film, at 24 pixels per point, and box-filters the result to
   1x, 2x and 3x.
4. Writes the PNGs into the package's Radar asset catalog and copies the same files, named in
   snake case, to design/radar/export/react-native/.
5. Reads every PNG back from disk and checks it: sizes, transparent borders, template colour,
   the lens and glow limits, the well centres. Any violation ends the run with an error.
6. Composes previews of the assembled lights with the recipe the apps use, writes the measured
   numbers to design/radar/previews/metrics.txt, and saves the editable scene to
   design/radar/WaitItOutRadar.blend.

Blender is the art tool only: no text, distance, route, arc or state is in any asset. The lamp
colour is a tint the apps apply. Nothing here runs in the app. The apps use only the PNGs.
"""

import json
import math
import re
import shutil
import tempfile
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

ROOT = Path(__file__).resolve().parents[2]
SWIFT_METRICS = ROOT / "Packages/WaitItOutUX/Sources/WaitItOutUX/Design/RadarLightLayout.swift"
CATALOG = ROOT / "Packages/WaitItOutUX/Sources/WaitItOutUX/Resources/Radar.xcassets"
DESIGN = ROOT / "design/radar"
REACT_NATIVE = DESIGN / "export/react-native"
PREVIEWS = DESIGN / "previews"

SUPERSAMPLE = 24  # render pixels per point; 24 divides evenly into 1x, 2x and 3x
SAMPLES = 16  # EEVEE samples per render pixel
SCALES = (1, 2, 3)
LIGHT = Vector((-0.45, 0.45, 0.77)).normalized()  # the tab icons' fixed top-left light

# Colours, as sRGB hex. The housing and arrow colours are in their materials; the lamp tints and
# the background are used only to compose the previews, as the apps apply them in code.
BACKGROUND = 0x0F1722
BODY, BODY_LIT, BODY_SHADED = 0x0A0F18, 0x2A3546, 0x070B12
RIM, RIM_LIT, RIM_SHADED = 0x3A4658, 0x66758B, 0x262F3D
WELL = 0x04070B
ARROW, ARROW_LIT, ARROW_SHADED = 0xFFFFFF, 0xFFFFFF, 0x9DB2D0
LAMPS = (("red", 0xEF4444), ("yellow", 0xEAB308), ("green", 0x22C55E))  # left to right
UNLIT_OPACITY = 0.22
LIT_OPACITY = 1.0
GLOW_OPACITY = 0.55

# Geometry, in points. One Blender unit is one point; each asset is centred on its own origin
# with +y up.
HOUSING_PADDING = 2.0  # transparent space between the capsule and the canvas edge
BODY_THICKNESS = 3.0
BODY_BEVEL = 0.6  # the slope from the body's face down into each well
RIM_WIDTH = 1.5
RIM_HEIGHT = 0.8  # how far the rim stands above the body's face
RIM_BEVEL = 0.3
WELL_DEPTH = 1.6  # the well floor below the body's face
LENS_MARGIN = 1.0  # between the lens face and its canvas edge
LENS_EDGE = 0.8  # the lens's opacity at its rim; 1 at its centre
WELL_GAP = 2.25  # between the lens face and the well floor's edge
GLOSS_RADII = (12.5, 5.5)
GLOSS_RISE = 8.5  # the gloss centre above the lens centre
GLOSS_PEAK = 0.3
GLOW_MARGIN = 2.5  # between the glow's last trace and its canvas edge
GLOW_CORE = 0.5  # the glow's opacity under the middle of the lens; 1 at the lens edge
GLOW_FALLOFF = 1.6  # above 1 pulls the glow in toward the lens edge
ARROW_PATH = ((128, 52), (180, 184), (128, 157), (76, 184))  # in a 256 box, +y down
ARROW_PADDING = 1.0  # between the arrow's tip, before its corner is rounded, and the canvas edge
ARROW_CORNER = 0.6
ARROW_FOLD = 0.5  # how steeply each half falls away from the centre ridge
DIAMOND_PADDING = 2.0
DIAMOND_CORNER = 1.0
RELIEF = 6.0  # mask objects are this much taller in the viewport, so their relief can be seen

# What the script checks in the exported files.
FAINT = 0.02  # the most glow allowed GLOW_FAINT_MARGIN inside the glow canvas's edge
GLOW_FAINT_MARGIN = 2.0
CENTRE_TOLERANCE = 0.5 / 3  # half a pixel at 3x, in points

# The compact vertical light. Its wells are the horizontal wells scaled by
# compactLensSize / lensSize; the bevel, rim and well depth are the horizontal housing's own, so
# the two lights read as one family.
COMPACT_WELL_MARGIN = 1.0  # the least flat body between a well's slope and the rim's inner edge
COMPACT_BODY_BETWEEN = 1.0  # the least flat body between two neighbouring wells' slopes


# ---------------------------------------------------------------------------------------------
# Metrics shared with SwiftUI


def read_layout():
    """Reads RadarLightLayout's constants by name and stops if one is missing or unusable."""
    text = SWIFT_METRICS.read_text()
    found = {name: float(value) for name, value in re.findall(r"public static let (\w+): CGFloat = ([0-9.]+)", text)}
    needed = (
        "housingWidth", "housingHeight", "lensSize", "glowSize", "firstLensCenterX", "lensSpacing",
        "lensCenterY", "arrowSize", "diamondSize", "compactHousingWidth", "compactHousingHeight",
        "compactLensSize", "compactLensSpacing", "compactFirstLensCenterY", "compactLensCenterX",
    )
    missing = [name for name in needed if name not in found]
    if missing:
        raise SystemExit(f"RadarLightLayout.swift no longer declares {', '.join(missing)}")
    sizes = (
        "housingWidth", "housingHeight", "lensSize", "glowSize", "arrowSize", "diamondSize",
        "compactHousingWidth", "compactHousingHeight", "compactLensSize", "compactLensSpacing",
    )
    fractional = [name for name in sizes if found[name] != int(found[name]) or found[name] <= 0]
    if fractional:
        raise SystemExit(f"RadarLightLayout.swift: {', '.join(fractional)} must be whole points, so every scale is whole pixels")
    if found["glowSize"] > found["lensSpacing"]:
        raise SystemExit("RadarLightLayout.swift: glowSize is larger than lensSpacing, so a glow would reach the next lens")
    check_compact_fit(found)
    return found


def well_radius(lens_size):
    """The radius of a lens well's floor for a lens canvas of `lens_size` points: the lens face
    and the dark gap around it."""
    return lens_size / 2 - LENS_MARGIN + WELL_GAP


def compact_well_radius(layout):
    """The compact housing's well radius: the horizontal well scaled to the compact lens."""
    return well_radius(layout["lensSize"]) * layout["compactLensSize"] / layout["lensSize"]


def capsule_clearance(point, width, height):
    """How far a point (from the capsule's centre) is inside a capsule of the given size: the
    capsule's radius less the point's distance from its straight axis. Negative is outside."""
    radius = min(width, height) / 2
    reach = max(width, height) / 2 - radius
    along, across = (point[0], point[1]) if width >= height else (point[1], point[0])
    return radius - math.hypot(max(abs(along) - reach, 0.0), across)


def check_compact_fit(layout):
    """Stops unless the compact housing is upright and each of its wells, with the slope around
    it, sits inside the rim with COMPACT_WELL_MARGIN to spare and COMPACT_BODY_BETWEEN of flat
    body from the next well."""
    width, height = layout["compactHousingWidth"], layout["compactHousingHeight"]
    if height <= width:
        raise SystemExit("RadarLightLayout.swift: the compact housing must be taller than it is wide")
    if layout["compactLensSpacing"] < layout["compactLensSize"]:
        raise SystemExit("RadarLightLayout.swift: compactLensSpacing is smaller than compactLensSize, so the lenses would overlap")
    slope = compact_well_radius(layout) + BODY_BEVEL
    inner = (width - 2 * (HOUSING_PADDING + RIM_WIDTH), height - 2 * (HOUSING_PADDING + RIM_WIDTH))
    for index, (x, y) in enumerate(compact_lens_centres(layout)):
        spare = capsule_clearance((x - width / 2, y - height / 2), *inner) - slope
        if spare < COMPACT_WELL_MARGIN:
            raise SystemExit(
                f"RadarLightLayout.swift: compact well {index + 1} at ({x:g}, {y:g}) leaves {spare:.2f} points to the rim; "
                f"it needs {COMPACT_WELL_MARGIN:g}"
            )
    between = layout["compactLensSpacing"] - 2 * slope
    if between < COMPACT_BODY_BETWEEN:
        raise SystemExit(f"RadarLightLayout.swift: the compact wells leave {between:.2f} points of body between them; they need {COMPACT_BODY_BETWEEN:g}")


def lens_centres(layout):
    """The three lens centres in points from the housing canvas's top-left corner."""
    return [(layout["firstLensCenterX"] + index * layout["lensSpacing"], layout["lensCenterY"]) for index in range(3)]


def compact_lens_centres(layout):
    """The compact light's three lens centres in points from its canvas's top-left corner, red,
    yellow and green from the top."""
    return [(layout["compactLensCenterX"], layout["compactFirstLensCenterY"] + index * layout["compactLensSpacing"]) for index in range(3)]


def asset_table(layout):
    """Every exported asset: its name, canvas in points, kind and where it sits in the scene.
    A `colour` asset keeps the render's colours, a `template` asset is black with the art in
    alpha, and a `gloss` asset is white with the art in alpha."""
    housing = (layout["housingWidth"], layout["housingHeight"])
    lens = (layout["lensSize"], layout["lensSize"])
    glow = (layout["glowSize"], layout["glowSize"])
    arrow = (layout["arrowSize"], layout["arrowSize"])
    diamond = (layout["diamondSize"], layout["diamondSize"])
    compact = (layout["compactHousingWidth"], layout["compactHousingHeight"])
    row = -(housing[1] / 2 + 24 + glow[1] / 2)
    return [
        {"name": "RadarLightHousing", "collection": "RadarLight", "size": housing, "kind": "colour", "origin": (0.0, 0.0)},
        {"name": "RadarLens", "collection": "RadarLens", "size": lens, "kind": "template", "origin": (-96.0, row)},
        {"name": "RadarLensGloss", "collection": "RadarLensGloss", "size": lens, "kind": "gloss", "origin": (-40.0, row)},
        {"name": "RadarLensGlow", "collection": "RadarLensGlow", "size": glow, "kind": "template", "origin": (30.0, row)},
        {"name": "RadarArrow", "collection": "RadarArrow", "size": arrow, "kind": "colour", "origin": (96.0, row)},
        {"name": "RadarDiamond", "collection": "RadarDiamond", "size": diamond, "kind": "template", "origin": (136.0, row)},
        {"name": "RadarLightHousingCompact", "collection": "RadarLightCompact", "size": compact, "kind": "colour", "origin": (housing[0] / 2 + 28 + compact[0] / 2, 0.0)},
    ]


# ---------------------------------------------------------------------------------------------
# Colour


def hex_bytes(value):
    """An sRGB hex colour as three 0-255 numbers."""
    return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)


def hex_linear(value):
    """An sRGB hex colour as the linear RGBA a shader node takes."""
    def decode(channel):
        """One 0-255 sRGB channel as a linear value."""
        channel /= 255.0
        return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4
    red, green, blue = (decode(channel) for channel in hex_bytes(value))
    return (red, green, blue, 1.0)


def linear_to_srgb(values):
    """Encodes linear values (0-1) as sRGB."""
    values = np.clip(values, 0.0, 1.0)
    return np.where(values <= 0.0031308, values * 12.92, 1.055 * np.power(values, 1 / 2.4) - 0.055)


# ---------------------------------------------------------------------------------------------
# 2D outlines (lists of (x, y) tuples, counterclockwise)


def dedupe(points, epsilon=1e-4):
    """Drops points that repeat their neighbour, including a last point that repeats the first."""
    out = []
    for p in points:
        if not out or (abs(out[-1][0] - p[0]) > epsilon or abs(out[-1][1] - p[1]) > epsilon):
            out.append(p)
    if len(out) > 1 and abs(out[0][0] - out[-1][0]) < epsilon and abs(out[0][1] - out[-1][1]) < epsilon:
        out.pop()
    return out


def fillet(points, radii, segments=10):
    """Rounds each corner of a polygon by its radius (0 keeps the corner sharp)."""
    n = len(points)
    out = []
    for i, p in enumerate(points):
        r = radii[i] if isinstance(radii, (list, tuple)) else radii
        if r <= 0:
            out.append(p)
            continue
        corner = Vector(p)
        u = (Vector(points[i - 1]) - corner).normalized()
        v = (Vector(points[(i + 1) % n]) - corner).normalized()
        theta = math.acos(max(-1.0, min(1.0, u.dot(v))))
        distance = r / math.tan(theta / 2)
        t1 = corner + u * distance
        t2 = corner + v * distance
        center = corner + (u + v).normalized() * (r / math.sin(theta / 2))
        a1 = math.atan2(t1.y - center.y, t1.x - center.x)
        a2 = math.atan2(t2.y - center.y, t2.x - center.x)
        sweep = a2 - a1
        while sweep > math.pi:
            sweep -= 2 * math.pi
        while sweep < -math.pi:
            sweep += 2 * math.pi
        for k in range(segments + 1):
            angle = a1 + sweep * k / segments
            out.append((center.x + r * math.cos(angle), center.y + r * math.sin(angle)))
    return dedupe(out)


def circle(cx, cy, r, n=128):
    """A circle as an n-sided polygon."""
    return [(cx + r * math.cos(2 * math.pi * k / n), cy + r * math.sin(2 * math.pi * k / n)) for k in range(n)]


def capsule(cx, cy, w, h, segments=64):
    """A horizontal capsule: a rectangle whose short ends are half circles."""
    r = h / 2
    points = []
    for center_x, start in ((cx + w / 2 - r, -math.pi / 2), (cx - w / 2 + r, math.pi / 2)):
        for k in range(segments + 1):
            angle = start + math.pi * k / segments
            points.append((center_x + r * math.cos(angle), cy + r * math.sin(angle)))
    return dedupe(points)


def vertical_capsule(cx, cy, w, h, segments=64):
    """An upright capsule: a rectangle whose short ends, top and bottom, are half circles. The
    outline itself is turned, not the render, so it is shaded by the same fixed light."""
    return [(cx - y, cy + x) for x, y in capsule(0.0, 0.0, h, w, segments)]


def centroid(outline):
    """The centre of mass of a polygon's area."""
    area = cx = cy = 0.0
    for (x0, y0), (x1, y1) in zip(outline, outline[1:] + outline[:1]):
        cross = x0 * y1 - x1 * y0
        area += cross
        cx += (x0 + x1) * cross
        cy += (y0 + y1) * cross
    return (cx / (3 * area), cy / (3 * area))


def half(outline, side):
    """The part of an outline on one side of the y axis: +1 for x >= 0, -1 for x <= 0."""
    out = []
    for p, q in zip(outline, outline[1:] + outline[:1]):
        sp, sq = side * p[0], side * q[0]
        if sp >= -1e-9:
            out.append((p[0] if sp > 1e-9 else 0.0, p[1]))
        if (sp > 1e-9 and sq < -1e-9) or (sp < -1e-9 and sq > 1e-9):
            t = p[0] / (p[0] - q[0])
            out.append((0.0, p[1] + t * (q[1] - p[1])))
    return dedupe(out)


def arrow_outline(size):
    """The vehicle arrow: the reference arrowhead with its tail notch, pointing up, scaled so
    its tip stays ARROW_PADDING inside the canvas and moved so its centre of mass is the
    canvas centre. That is what "optically centred" means here."""
    sharp = [(x - 128.0, 128.0 - y) for x, y in reversed(ARROW_PATH)]  # +y up, counterclockwise
    _, sharp_cy = centroid(sharp)
    tip = max(y for _, y in sharp)
    scale = (size / 2 - ARROW_PADDING) / (tip - sharp_cy)
    rounded = fillet([(x * scale, y * scale) for x, y in sharp], ARROW_CORNER, segments=8)
    cx, cy = centroid(rounded)
    return [(x - cx, y - cy) for x, y in rounded]


# ---------------------------------------------------------------------------------------------
# Opacity profiles of the mask objects. A mask object is a relief: its height above its own
# origin, from 0 to 1, is its opacity in the exported image.


def lens_profile(fraction):
    """The lens face: full at the centre, easing down to LENS_EDGE at the rim, like a low dome."""
    return 1.0 - (1.0 - LENS_EDGE) * fraction ** 3


def gloss_profile(fraction):
    """The glass highlight: GLOSS_PEAK at its centre, fading to nothing at its edge."""
    return GLOSS_PEAK * (1.0 - fraction ** 2) ** 2


def glow_profile(lens_fraction):
    """The glow by radius: strongest at the lens edge (`lens_fraction` of the glow's radius),
    lighter under the lens, and easing down to exactly nothing at the glow's own edge."""
    def profile(fraction):
        """The glow's opacity at a share of its radius."""
        if fraction <= lens_fraction:
            return GLOW_CORE + (1.0 - GLOW_CORE) * (fraction / lens_fraction) ** 2
        outward = (fraction - lens_fraction) / (1.0 - lens_fraction)
        return (1.0 - outward * outward * (3.0 - 2.0 * outward)) ** GLOW_FALLOFF
    return profile


# ---------------------------------------------------------------------------------------------
# Materials (emission only: what a material says is what the render holds, with no lamps)


def new_material(name, display):
    """An empty node material whose viewport colour is `display`."""
    material = bpy.data.materials.new(name)
    if material.node_tree is None:
        material.use_nodes = True
    material.node_tree.nodes.clear()
    material.diffuse_color = hex_linear(display)
    return material


def place_nodes(nodes):
    """Lays nodes out left to right in the order given, for whoever opens the file."""
    for index, node in enumerate(nodes):
        node.location = (index * 200.0, 0.0)


def surface_material(name, base, lit=None, shaded=None):
    """A surface colour for the housing and the arrow. A face that looks straight up shows
    `base`; a face turned toward the fixed light moves to `lit`, and one turned away to
    `shaded`. With no `lit` colour the surface is one flat colour."""
    material = new_material(name, base)
    nodes, links = material.node_tree.nodes, material.node_tree.links
    emission = nodes.new("ShaderNodeEmission")
    output = nodes.new("ShaderNodeOutputMaterial")
    links.new(emission.outputs["Emission"], output.inputs["Surface"])
    if lit is None:
        emission.inputs["Color"].default_value = hex_linear(base)
        place_nodes([emission, output])
        return material
    geometry = nodes.new("ShaderNodeNewGeometry")
    facing = nodes.new("ShaderNodeVectorMath")
    facing.operation = "DOT_PRODUCT"
    facing.label = "Facing the light"
    facing.inputs[1].default_value = LIGHT
    links.new(geometry.outputs["True Normal"], facing.inputs[0])

    def ramp(label, until):
        """0 for a face that looks straight up, rising to 1 where facing reaches `until`."""
        node = nodes.new("ShaderNodeMapRange")
        node.label = label
        node.clamp = True
        for index, value in ((1, LIGHT.z), (2, until), (3, 0.0), (4, 1.0)):
            node.inputs[index].default_value = value
        links.new(facing.outputs["Value"], node.inputs[0])
        return node

    def mix(label, factor, first, second):
        """Mixes a colour or a node's colour toward `second` by a ramp."""
        node = nodes.new("ShaderNodeMix")
        node.label = label
        node.data_type = "RGBA"
        links.new(factor.outputs[0], node.inputs[0])
        if isinstance(first, int):
            node.inputs[6].default_value = hex_linear(first)
        else:
            links.new(first.outputs[2], node.inputs[6])
        node.inputs[7].default_value = hex_linear(second)
        return node

    away = ramp("Turned away", 0.0)
    toward = ramp("Turned toward", 1.0)
    shaded_mix = mix("Shaded", away, base, shaded)
    lit_mix = mix("Lit", toward, shaded_mix, lit)
    links.new(lit_mix.outputs[2], emission.inputs["Color"])
    place_nodes([geometry, facing, away, toward, shaded_mix, lit_mix, emission, output])
    return material


def mask_material(name):
    """The one material of every mask object: white, as bright as the surface is high above
    the object's own origin (0 to 1). The render's red channel is then opacity x coverage."""
    material = new_material(name, 0xFFFFFF)
    nodes, links = material.node_tree.nodes, material.node_tree.links
    coordinates = nodes.new("ShaderNodeTexCoord")
    separate = nodes.new("ShaderNodeSeparateXYZ")
    height = nodes.new("ShaderNodeClamp")
    height.label = "Height is opacity"
    height.inputs[1].default_value = 0.0
    height.inputs[2].default_value = 1.0
    emission = nodes.new("ShaderNodeEmission")
    emission.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    output = nodes.new("ShaderNodeOutputMaterial")
    links.new(coordinates.outputs["Object"], separate.inputs[0])
    links.new(separate.outputs["Z"], height.inputs[0])
    links.new(height.outputs[0], emission.inputs["Strength"])
    links.new(emission.outputs["Emission"], output.inputs["Surface"])
    place_nodes([coordinates, separate, height, emission, output])
    return material


# ---------------------------------------------------------------------------------------------
# Blender scene


def reset_scene():
    """Starts from Blender's factory settings with an empty scene in plain units."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "WaitItOutRadar"
    scene.unit_settings.system = "NONE"
    return scene


def new_collection(name, parent):
    """A new collection inside `parent`."""
    collection = bpy.data.collections.new(name)
    parent.children.link(collection)
    return collection


def new_object(name, mesh, material, collection, location):
    """Links a mesh into a collection as an object with one material."""
    mesh.materials.append(material)
    obj = bpy.data.objects.new(name, mesh)
    obj.location = location
    collection.objects.link(obj)
    return obj


def slab(name, outlines, z, thickness, bevel, material, collection, origin):
    """A beveled slab whose face is the first outline with the other outlines cut out as
    holes. `z` is its underside. The outlines are the slab's widest extent; the bevel is
    inside them."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    curve.bevel_depth = bevel
    curve.bevel_resolution = 4
    curve.offset = -bevel
    curve.extrude = max(0.0, thickness / 2 - bevel)
    for outline in outlines:
        spline = curve.splines.new("POLY")
        spline.points.add(len(outline) - 1)
        for point, (x, y) in zip(spline.points, outline):
            point.co = (x, y, 0.0, 1.0)
        spline.use_cyclic_u = True
    temporary = bpy.data.objects.new(name, curve)
    collection.objects.link(temporary)
    depsgraph = bpy.context.evaluated_depsgraph_get()
    mesh = bpy.data.meshes.new_from_object(temporary.evaluated_get(depsgraph))
    bpy.data.objects.remove(temporary)
    bpy.data.curves.remove(curve)
    mesh.name = name
    return new_object(name, mesh, material, collection, (origin[0], origin[1], z + thickness / 2))


def sheet(name, faces, material, collection, location):
    """A mesh of flat faces, each a list of (x, y, z) points, counterclockwise from above."""
    vertices, polygons = [], []
    for face in faces:
        polygons.append(list(range(len(vertices), len(vertices) + len(face))))
        vertices.extend(face)
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], polygons)
    mesh.update()
    return new_object(name, mesh, material, collection, location)


def relief(name, radii, profile, rings, material, collection, origin, center=(0.0, 0.0), segments=128):
    """A mask object: an ellipse of rings whose height at each ring is `profile` of the ring's
    share of the radius. It is stretched RELIEF times in z for the viewport only; the mask
    material reads the unstretched height."""
    vertices = [(center[0], center[1], profile(0.0))]
    for ring in range(1, rings + 1):
        fraction = ring / rings
        for k in range(segments):
            angle = 2 * math.pi * k / segments
            vertices.append((center[0] + radii[0] * fraction * math.cos(angle), center[1] + radii[1] * fraction * math.sin(angle), profile(fraction)))
    faces = [(0, 1 + k, 1 + (k + 1) % segments) for k in range(segments)]
    for ring in range(1, rings):
        inner, outer = 1 + (ring - 1) * segments, 1 + ring * segments
        for k in range(segments):
            faces.append((inner + k, outer + k, outer + (k + 1) % segments, inner + (k + 1) % segments))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = new_object(name, mesh, material, collection, (origin[0], origin[1], 0.0))
    obj.scale = (1.0, 1.0, RELIEF)
    return obj


def build_scene(scene, layout, assets):
    """Models every asset in its own collection and returns the collections by name with the
    numbers the checks need."""
    root = new_collection("WaitItOutRadar", scene.collection)
    origins = {asset["collection"]: asset["origin"] for asset in assets}
    collections = {name: new_collection(name, root) for name in origins}
    body = surface_material("Radar_HousingBody", BODY, BODY_LIT, BODY_SHADED)
    rim = surface_material("Radar_HousingRim", RIM, RIM_LIT, RIM_SHADED)
    well = surface_material("Radar_HousingWell", WELL)
    arrow = surface_material("Radar_Arrow", ARROW, ARROW_LIT, ARROW_SHADED)
    mask = mask_material("Radar_Mask")

    # The housing: a capsule body with three beveled holes, a raised rim around it, and a
    # darker floor under each hole.
    width, height = layout["housingWidth"], layout["housingHeight"]
    lens_radius = layout["lensSize"] / 2 - LENS_MARGIN
    radius = well_radius(layout["lensSize"])
    outer = capsule(0.0, 0.0, width - 2 * HOUSING_PADDING, height - 2 * HOUSING_PADDING)
    inner = capsule(0.0, 0.0, width - 2 * (HOUSING_PADDING + RIM_WIDTH), height - 2 * (HOUSING_PADDING + RIM_WIDTH))
    wells = [(x - width / 2, height / 2 - y) for x, y in lens_centres(layout)]
    light = collections["RadarLight"]
    origin = origins["RadarLight"]
    holes = [circle(x, y, radius) for x, y in wells]
    slab("Housing_Body", [outer] + holes, -BODY_THICKNESS, BODY_THICKNESS, BODY_BEVEL, body, light, origin)
    slab("Housing_Rim", [outer, inner], -0.2, RIM_HEIGHT + 0.2, RIM_BEVEL, rim, light, origin)
    for index, (x, y) in enumerate(wells):
        floor = [(px, py, 0.0) for px, py in circle(x, y, radius + 2 * BODY_BEVEL)]
        sheet(f"Housing_Well{index + 1}", [floor], well, light, (origin[0], origin[1], -WELL_DEPTH))

    # The compact housing: the same body, rim and wells in an upright capsule, with the wells
    # scaled to the compact lens. The materials and the light are the horizontal housing's.
    width, height = layout["compactHousingWidth"], layout["compactHousingHeight"]
    compact_radius = compact_well_radius(layout)
    outer = vertical_capsule(0.0, 0.0, width - 2 * HOUSING_PADDING, height - 2 * HOUSING_PADDING)
    inner = vertical_capsule(0.0, 0.0, width - 2 * (HOUSING_PADDING + RIM_WIDTH), height - 2 * (HOUSING_PADDING + RIM_WIDTH))
    wells = [(x - width / 2, height / 2 - y) for x, y in compact_lens_centres(layout)]
    compact = collections["RadarLightCompact"]
    origin = origins["RadarLightCompact"]
    holes = [circle(x, y, compact_radius) for x, y in wells]
    slab("Compact_Body", [outer] + holes, -BODY_THICKNESS, BODY_THICKNESS, BODY_BEVEL, body, compact, origin)
    slab("Compact_Rim", [outer, inner], -0.2, RIM_HEIGHT + 0.2, RIM_BEVEL, rim, compact, origin)
    for index, (x, y) in enumerate(wells):
        floor = [(px, py, 0.0) for px, py in circle(x, y, compact_radius + 2 * BODY_BEVEL)]
        sheet(f"Compact_Well{index + 1}", [floor], well, compact, (origin[0], origin[1], -WELL_DEPTH))

    # The lens face, its gloss and its glow: reliefs whose height is their opacity.
    relief("RadarLens", (lens_radius, lens_radius), lens_profile, round(lens_radius * 2), mask, collections["RadarLens"], origins["RadarLens"])
    relief("RadarLensGloss", GLOSS_RADII, gloss_profile, 24, mask, collections["RadarLensGloss"], origins["RadarLensGloss"], center=(0.0, GLOSS_RISE))
    glow_radius = layout["glowSize"] / 2 - GLOW_MARGIN
    rings = round(glow_radius * 2)  # a ring every half point, so one ring is the lens edge
    relief("RadarLensGlow", (glow_radius, glow_radius), glow_profile(lens_radius / glow_radius), rings, mask, collections["RadarLensGlow"], origins["RadarLensGlow"])

    # The arrow: two flat halves folded down from a centre ridge, so the fixed light leaves
    # the left half white and gives the right half a faint cool shade.
    outline = arrow_outline(layout["arrowSize"])
    halves = [[(x, y, -ARROW_FOLD * abs(x)) for x, y in half(outline, side)] for side in (-1, 1)]
    origin = origins["RadarArrow"]
    sheet("RadarArrow", halves, arrow, collections["RadarArrow"], (origin[0], origin[1], 0.0))

    # The diamond: a flat mask at full height.
    reach = layout["diamondSize"] / 2 - DIAMOND_PADDING
    diamond = fillet([(reach, 0.0), (0.0, reach), (-reach, 0.0), (0.0, -reach)], DIAMOND_CORNER, segments=8)
    origin = origins["RadarDiamond"]
    marker = sheet("RadarDiamond", [[(x, y, 1.0) for x, y in diamond]], mask, collections["RadarDiamond"], (origin[0], origin[1], 0.0))
    marker.scale = (1.0, 1.0, RELIEF)

    geometry = {"lensRadius": lens_radius, "wellRadius": radius, "compactWellRadius": compact_radius, "glowRadius": glow_radius}
    return root, collections, geometry


def new_camera(scene):
    """The fixed orthographic camera that looks straight down at every asset."""
    data = bpy.data.cameras.new("OrthoTop")
    data.type = "ORTHO"
    data.clip_start = 0.1
    data.clip_end = 200.0
    camera = bpy.data.objects.new("OrthoTop", data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    return camera


# ---------------------------------------------------------------------------------------------
# Rendering


def configure_render(scene):
    """EEVEE with a transparent film and the Standard view transform, written as linear
    32-bit EXR, so the file holds the materials' own values and coverage and nothing else."""
    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = SAMPLES
    scene.eevee.use_shadows = False
    scene.eevee.use_raytracing = False
    scene.eevee.use_fast_gi = False
    scene.eevee.use_overscan = False
    scene.render.filter_size = 1.0
    scene.render.film_transparent = True
    scene.render.dither_intensity = 0.0
    scene.render.use_motion_blur = False
    world = bpy.data.worlds.new("Black")
    world.color = (0.0, 0.0, 0.0)
    scene.world = world
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0
    scene.view_settings.gamma = 1.0
    scene.render.resolution_percentage = 100
    scene.render.pixel_aspect_x = 1.0
    scene.render.pixel_aspect_y = 1.0
    settings = scene.render.image_settings
    settings.file_format = "OPEN_EXR"
    settings.color_mode = "RGBA"
    settings.color_depth = "32"


def render_asset(scene, camera, collections, asset, path):
    """Renders one asset's collection alone and returns linear premultiplied RGBA, rows top
    first, at SUPERSAMPLE pixels per point."""
    for name, collection in collections.items():
        collection.hide_render = name != asset["collection"]
    width, height = asset["size"]
    camera.location = (asset["origin"][0], asset["origin"][1], 40.0)
    camera.data.ortho_scale = max(width, height)
    scene.render.resolution_x = round(width * SUPERSAMPLE)
    scene.render.resolution_y = round(height * SUPERSAMPLE)
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    image = bpy.data.images.load(str(path), check_existing=False)
    w, h = image.size
    buffer = np.empty(w * h * 4, dtype=np.float32)
    image.pixels.foreach_get(buffer)
    bpy.data.images.remove(image)
    return buffer.reshape(h, w, 4)[::-1].astype(np.float64)


def downsample(pixels, factor):
    """Box-filters rows and columns by a whole factor."""
    h, w = pixels.shape[:2]
    return pixels.reshape(h // factor, factor, w // factor, factor, -1).mean(axis=(1, 3))


def quantise(values):
    """0-1 values as 8-bit numbers."""
    return np.rint(np.clip(values, 0.0, 1.0) * 255.0).astype(np.uint8)


def colour_pixels(render, factor):
    """8-bit straight-alpha sRGB pixels of a full-colour render. Transparent pixels are black."""
    small = downsample(render, factor)
    alpha = small[..., 3:4]
    straight = np.divide(small[..., :3], alpha, out=np.zeros_like(small[..., :3]), where=alpha > 1e-6)
    rgba = quantise(np.concatenate([linear_to_srgb(straight), alpha], axis=2))
    rgba[rgba[..., 3] == 0] = 0
    return rgba


def mask_pixels(render, factor, shade):
    """8-bit pixels of a mask render: one flat colour (`shade`, 0 or 255) with the render's
    red channel, which is opacity x coverage, as alpha."""
    if np.abs(render[..., 0] - render[..., 1]).max() > 1e-3 or np.abs(render[..., 0] - render[..., 2]).max() > 1e-3:
        raise SystemExit("a mask render is not gray: the mask material is no longer white")
    if render[..., 0].max() > 1.001:
        raise SystemExit(f"a mask render is brighter than 1 ({render[..., 0].max():.4f})")
    small = downsample(render[..., :1], factor)[..., 0]
    rgba = np.full(small.shape + (4,), shade, dtype=np.uint8)
    rgba[..., 3] = quantise(small)
    return rgba


def write_png(rgba, path):
    """Writes 8-bit RGBA pixels (rows top first, straight alpha) as a PNG."""
    h, w, _ = rgba.shape
    image = bpy.data.images.new(path.stem, w, h, alpha=True)
    image.alpha_mode = "STRAIGHT"
    image.pixels.foreach_set((rgba[::-1].astype(np.float32) / 255.0).ravel())
    image.filepath_raw = str(path)
    image.file_format = "PNG"
    image.save()
    bpy.data.images.remove(image)


def read_png(path):
    """Reads a PNG back from disk as 8-bit RGBA pixels, rows top first."""
    image = bpy.data.images.load(str(path), check_existing=False)
    w, h = image.size
    buffer = np.empty(w * h * 4, dtype=np.float32)
    image.pixels.foreach_get(buffer)
    bpy.data.images.remove(image)
    return np.rint(buffer.reshape(h, w, 4)[::-1] * 255.0).astype(np.uint8)


def scale_suffix(scale):
    """The file name suffix of a scale: nothing for 1x, then @2x and @3x."""
    return "" if scale == 1 else f"@{scale}x"


def write_imageset(asset, renders):
    """Writes one asset's three PNGs and its Contents.json into the Radar asset catalog. A
    template asset is marked so the app tints it; the others keep their own colours."""
    folder = CATALOG / f"{asset['name']}.imageset"
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in SCALES:
        filename = f"{asset['name']}{scale_suffix(scale)}.png"
        write_png(renders[scale], folder / filename)
        images.append({"filename": filename, "idiom": "universal", "scale": f"{scale}x"})
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    if asset["kind"] == "template":
        contents["properties"] = {"template-rendering-intent": "template"}
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def snake_case(name):
    """RadarLensGlow as radar_lens_glow, the React Native file naming."""
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).lower()


def copy_for_react_native(asset):
    """Copies an asset's catalog PNGs, byte for byte, under their React Native names."""
    for scale in SCALES:
        source = CATALOG / f"{asset['name']}.imageset" / f"{asset['name']}{scale_suffix(scale)}.png"
        shutil.copyfile(source, REACT_NATIVE / f"{snake_case(asset['name'])}{scale_suffix(scale)}.png")


# ---------------------------------------------------------------------------------------------
# Checks on the exported files, and the numbers for metrics.txt


def radii(shape, scale, center=None):
    """Each pixel centre's distance in points from a point (the canvas centre by default)."""
    h, w = shape[:2]
    cx, cy = center or (w / scale / 2, h / scale / 2)
    ys, xs = np.mgrid[0:h, 0:w]
    return np.hypot((xs + 0.5) / scale - cx, (ys + 0.5) / scale - cy)


def ink(alpha, scale):
    """Where an image's opacity is, in points from its top-left corner: its bounds and its
    centre of mass."""
    rows, cols = np.nonzero(alpha)
    weight = alpha.astype(np.float64)
    ys, xs = np.mgrid[0:alpha.shape[0], 0:alpha.shape[1]]
    return {
        "left": cols.min() / scale, "right": (cols.max() + 1) / scale,
        "top": rows.min() / scale, "bottom": (rows.max() + 1) / scale,
        "x": float((weight * (xs + 0.5)).sum() / weight.sum() / scale),
        "y": float((weight * (ys + 0.5)).sum() / weight.sum() / scale),
    }


def well_floors(pixels, scale, centres, reach):
    """Finds each well floor in the housing image by its colour, which is darker than every
    shade of the body, and returns its centre of mass and radius in points. Only pixels that
    are the floor colour within one step per channel count: the slope around a well is lit on
    one side and shaded on the other, so a looser match would pull the centre toward the
    shaded side."""
    total = pixels[..., :3].astype(int).sum(axis=2)
    floor = (total <= sum(hex_bytes(WELL)) + 3) & (pixels[..., 3] == 255)
    found = []
    for centre in centres:
        mask = floor & (radii(pixels.shape, scale, centre) < reach)
        rows, cols = np.nonzero(mask)
        if len(rows) == 0:
            found.append(None)
            continue
        found.append(((cols.mean() + 0.5) / scale, (rows.mean() + 0.5) / scale, math.sqrt(len(rows) / math.pi) / scale))
    return found


def close(colour, expected, tolerance=1):
    """Whether an 8-bit colour is within `tolerance` of an sRGB hex on every channel."""
    return all(abs(int(a) - b) <= tolerance for a, b in zip(colour[:3], hex_bytes(expected)))


def check_housing(pixels, scale, centres, radius, spacing, expect):
    """Checks a housing image, horizontal or compact: each well floor is centred where the
    layout says with the expected radius and colour, the body between the first two wells is
    the body colour, and the rim is lit on its top-left and shaded on its bottom-right, which a
    turned or flipped render would not be. Returns the wells found."""
    reach = min(radius + 4.0, spacing - radius - 1.0)  # never as far as the next well's floor
    floors = well_floors(pixels, scale, centres, reach)
    for index, (centre, floor) in enumerate(zip(centres, floors)):
        if floor is None:
            expect(False, f"well {index + 1} was not found")
            continue
        offset = math.hypot(floor[0] - centre[0], floor[1] - centre[1])
        expect(offset <= CENTRE_TOLERANCE, f"well {index + 1} is centred at ({floor[0]:.3f}, {floor[1]:.3f}), not ({centre[0]:g}, {centre[1]:g})")
        expect(abs(floor[2] - radius) <= 0.5, f"well {index + 1} has radius {floor[2]:.2f}, not {radius:g}")
        sample = pixels[int(centre[1] * scale), int(centre[0] * scale)]
        expect(close(sample, WELL) and sample[3] == 255, f"well {index + 1} is {tuple(int(v) for v in sample)}, not #{WELL:06X}")
    between = pixels[int((centres[0][1] + centres[1][1]) / 2 * scale), int((centres[0][0] + centres[1][0]) / 2 * scale)]
    expect(close(between, BODY) and between[3] == 255, f"the body between the wells is {tuple(int(v) for v in between)}, not #{BODY:06X}")
    # The rim's two bevels: the outer one faces away from the capsule, so its left half is
    # brighter than its right and its top half brighter than its bottom; the inner one faces
    # into the capsule, so both the other way round.
    h, w = pixels.shape[:2]
    ys, xs = np.mgrid[0:h, 0:w]
    px, py = (xs + 0.5) / scale - w / scale / 2, (ys + 0.5) / scale - h / scale / 2
    width, height = w / scale - 2 * HOUSING_PADDING, h / scale - 2 * HOUSING_PADDING
    outer_radius, reach_axis = min(width, height) / 2, max(width, height) / 2 - min(width, height) / 2
    along, across = (px, py) if width >= height else (py, px)
    distance = np.hypot(np.maximum(np.abs(along) - reach_axis, 0.0), across)
    light = pixels[..., :3].astype(int).sum(axis=2)
    for label, low, high, lit_top_left in (
        ("outer", outer_radius - RIM_BEVEL, outer_radius, True),
        ("inner", outer_radius - RIM_WIDTH, outer_radius - RIM_WIDTH + RIM_BEVEL, False),
    ):
        band = (distance > low) & (distance <= high) & (pixels[..., 3] > 0)
        # Left against right and top against bottom, separately, so that a quarter turn or a
        # single flip fails one of the two.
        for axis, first, second in (("left", px < 0, px > 0), ("top", py < 0, py > 0)):
            near, far = light[band & first], light[band & second]
            found = len(near) > 0 and len(far) > 0
            expect(found and (near.mean() > far.mean()) == lit_top_left, f"the rim's {label} bevel is not shaded by a light from the {axis}")
    return floors


def check_asset(asset, scale, pixels, expected, layout, geometry, problems):
    """Checks one exported file as read back from disk, adds every violation to `problems`,
    and returns the measured numbers."""
    label = f"{asset['name']}{scale_suffix(scale)}.png"
    width, height = asset["size"]

    def expect(condition, message):
        """Records a violation for this file when a condition does not hold."""
        if not condition:
            problems.append(f"{label}: {message}")

    expect(pixels.shape == (round(height * scale), round(width * scale), 4), f"is {pixels.shape[1]} x {pixels.shape[0]} pixels, not {round(width * scale)} x {round(height * scale)}")
    if pixels.shape != expected.shape:
        return {}
    expect(np.array_equal(pixels, expected), "the file on disk does not hold the pixels that were rendered")
    alpha = pixels[..., 3]
    expect(all(alpha[y, x] == 0 for y in (0, -1) for x in (0, -1)), "a corner pixel is not fully transparent")
    border = np.concatenate([alpha[0], alpha[-1], alpha[:, 0], alpha[:, -1]])
    expect(border.max() == 0, "the art touches the edge of its canvas")
    if asset["kind"] == "template":
        expect(pixels[..., :3].max() == 0, "a template image has colour; its RGB must be 0 everywhere")
    if asset["kind"] == "gloss":
        expect(pixels[..., :3].min() == 255, "the gloss is not pure white")
    if alpha.max() == 0:
        expect(False, "is empty")
        return {}
    distance = radii(pixels.shape, scale)
    measured = ink(alpha, scale)
    name = asset["name"]

    if name == "RadarLightHousing":
        measured["wells"] = check_housing(pixels, scale, lens_centres(layout), geometry["wellRadius"], layout["lensSpacing"], expect)
    elif name == "RadarLightHousingCompact":
        measured["wells"] = check_housing(pixels, scale, compact_lens_centres(layout), geometry["compactWellRadius"], layout["compactLensSpacing"], expect)
    elif name == "RadarLens":
        limit = layout["lensSize"] / 2
        expect(alpha[distance > limit].max() == 0, f"the lens has opacity outside radius {limit:g}")
        centre_alpha = int(alpha[alpha.shape[0] // 2, alpha.shape[1] // 2])
        expect(centre_alpha >= 250, f"the lens centre has alpha {centre_alpha}, not 255")
        expect(abs(measured["x"] - limit) <= 0.05 and abs(measured["y"] - limit) <= 0.05, "the lens is not centred")
        measured["centreAlpha"] = centre_alpha
        measured["radius"] = float(distance[alpha > 0].max())
    elif name == "RadarLensGloss":
        peak = alpha.max() / 255.0
        expect(0.25 <= peak <= 0.35, f"the gloss peaks at {peak:.3f}, outside 0.25-0.35")
        expect(alpha[distance > geometry["lensRadius"]].max() == 0, "the gloss reaches outside the lens face")
        expect(measured["y"] < layout["lensSize"] / 2 - 2.0, "the gloss is not in the upper part of the lens")
        expect(abs(measured["x"] - layout["lensSize"] / 2) <= 0.05, "the gloss is not centred left to right")
        measured["peak"] = peak
    elif name == "RadarLensGlow":
        zero = layout["glowSize"] / 2
        faint = zero - GLOW_FAINT_MARGIN
        expect(alpha[distance >= zero].max() == 0, f"the glow has opacity at radius {zero:g} or beyond")
        beyond = alpha[distance >= faint].max() / 255.0
        expect(beyond < FAINT, f"the glow has alpha {beyond:.3f} at radius {faint:g} or beyond; the limit is {FAINT}")
        # Mean opacity by one-point bands of radius: the strongest band must be the lens edge.
        bands = np.floor(distance).astype(int)
        means = np.bincount(bands.ravel(), weights=alpha.ravel() / 255.0) / np.maximum(np.bincount(bands.ravel()), 1)
        strongest = int(np.argmax(means))
        expect(abs(strongest + 0.5 - geometry["lensRadius"]) <= 2.0, f"the glow is strongest at radius {strongest + 0.5:g}, not at the lens edge")
        expect(means[strongest] >= 0.85, f"the glow peaks at only {means[strongest]:.3f}")
        expect(abs(measured["x"] - zero) <= 0.05 and abs(measured["y"] - zero) <= 0.05, "the glow is not centred")
        measured["strongest"] = strongest + 0.5
        measured["peak"] = float(means[strongest])
        measured["beyond"] = beyond
        measured["radius"] = float(distance[alpha > 0].max())
    elif name == "RadarArrow":
        centre = layout["arrowSize"] / 2
        expect(abs(measured["x"] - centre) <= 0.25 and abs(measured["y"] - centre) <= 0.25, f"the arrow's centre of mass is ({measured['x']:.2f}, {measured['y']:.2f}), not the canvas centre")
        rows = np.nonzero(alpha.max(axis=1))[0]
        quarter = (rows.max() - rows.min()) // 4
        upper = int((alpha[rows.min() + quarter] > 127).sum())
        lower = int((alpha[rows.max() - quarter] > 127).sum())
        expect(upper < lower, "the arrow does not point up")
        expect(measured["top"] < layout["arrowSize"] - measured["bottom"], "the arrow's tip is not nearer the top edge than its tail is to the bottom edge")
        opaque = pixels[alpha == 255][:, :3].astype(int)
        expect(len(opaque) > 0 and opaque.max() == 255, "the arrow has no pure white")
        expect(len(opaque) > 0 and opaque.min() >= 200, "the arrow's shading is darker than faint")
        left, right = pixels[:, : alpha.shape[1] // 2], pixels[:, alpha.shape[1] // 2:]
        left_light = left[left[..., 3] == 255][:, :3].astype(int).sum(axis=1).mean()
        right_light = right[right[..., 3] == 255][:, :3].astype(int).sum(axis=1).mean()
        expect(left_light > right_light, "the arrow's lit half is not on the left")
    elif name == "RadarDiamond":
        centre = layout["diamondSize"] / 2
        expect(alpha[alpha.shape[0] // 2, alpha.shape[1] // 2] == 255, "the diamond is not solid at its centre")
        expect(abs(measured["x"] - centre) <= 0.05 and abs(measured["y"] - centre) <= 0.05, "the diamond is not centred")
        expect(min(measured["left"], measured["top"], 2 * centre - measured["right"], 2 * centre - measured["bottom"]) >= 1.0, "the diamond has less than one point of padding")
        diagonal = int(alpha[int(centre * scale / 2), int(centre * scale / 2)])
        expect(diagonal == 0, "the diamond is filled toward its canvas corner, so it is a square, not a diamond")
    return measured


# ---------------------------------------------------------------------------------------------
# Previews, composed the way the apps layer the art


def canvas(width, height):
    """An sRGB canvas in the dark navy background colour, sized in pixels."""
    sheet_pixels = np.empty((height, width, 3), dtype=np.float64)
    sheet_pixels[:] = np.array(hex_bytes(BACKGROUND)) / 255.0
    return sheet_pixels


def draw(target, pixels, left, top, tint=None, opacity=1.0):
    """Draws an exported image at a pixel position with ordinary source-over blending. A tint
    replaces the image's colour, as template rendering does."""
    h, w = pixels.shape[:2]
    alpha = pixels[..., 3:4].astype(np.float64) / 255.0 * opacity
    colour = np.array(hex_bytes(tint)) / 255.0 if tint is not None else pixels[..., :3].astype(np.float64) / 255.0
    region = target[top: top + h, left: left + w]
    target[top: top + h, left: left + w] = region * (1.0 - alpha) + colour * alpha


def draw_lamp(target, art, centre, tint, lit, scale):
    """One lamp at a centre given in pixels: the tinted glow under a lit lens only, the lens
    tinted at full or unlit opacity, then the gloss."""
    lens, gloss, glow = art["RadarLens"][scale], art["RadarLensGloss"][scale], art["RadarLensGlow"][scale]
    if lit:
        draw(target, glow, centre[0] - glow.shape[1] // 2, centre[1] - glow.shape[0] // 2, tint=tint, opacity=GLOW_OPACITY)
    draw(target, lens, centre[0] - lens.shape[1] // 2, centre[1] - lens.shape[0] // 2, tint=tint, opacity=LIT_OPACITY if lit else UNLIT_OPACITY)
    draw(target, gloss, centre[0] - gloss.shape[1] // 2, centre[1] - gloss.shape[0] // 2)


def light_preview(art, layout, lit_lamp, scale=3, margin=24):
    """The assembled traffic light on the background with one lamp lit, or none."""
    housing = art["RadarLightHousing"][scale]
    target = canvas(housing.shape[1] + 2 * margin * scale, housing.shape[0] + 2 * margin * scale)
    draw(target, housing, margin * scale, margin * scale)
    for (name, tint), (x, y) in zip(LAMPS, lens_centres(layout)):
        draw_lamp(target, art, (round((margin + x) * scale), round((margin + y) * scale)), tint, name == lit_lamp, scale)
    return target


def resample_matrix(size_in, size_out):
    """The weights that average a row of `size_in` pixels down to `size_out` pixels by the share
    of each input pixel every output pixel covers."""
    ratio = size_in / size_out
    weights = np.zeros((size_out, size_in))
    for i in range(size_out):
        start, end = i * ratio, (i + 1) * ratio
        for j in range(int(math.floor(start)), min(int(math.ceil(end)), size_in)):
            weights[i, j] = (min(end, j + 1) - max(start, j)) / ratio
    return weights


def resample(pixels, size):
    """An exported image area-averaged to a square of `size` pixels, in premultiplied alpha, the
    way the compact light draws the 44- and 72-point lamp art at a smaller size."""
    rows, cols = resample_matrix(pixels.shape[0], size), resample_matrix(pixels.shape[1], size)
    alpha = pixels[..., 3].astype(np.float64) / 255.0
    premultiplied = pixels[..., :3].astype(np.float64) / 255.0 * alpha[..., None]
    small_alpha = rows @ alpha @ cols.T
    small = np.stack([rows @ premultiplied[..., c] @ cols.T for c in range(3)], axis=2)
    straight = np.divide(small, small_alpha[..., None], out=np.zeros_like(small), where=small_alpha[..., None] > 1e-6)
    return quantise(np.concatenate([straight, small_alpha[..., None]], axis=2))


def compact_light_preview(art, layout, lit_lamp, scale=3, margin=24):
    """The assembled compact light on the background with one lamp lit, or none: the lens and
    gloss drawn at compactLensSize and the glow at compactLensSpacing, red on top."""
    housing = art["RadarLightHousingCompact"][scale]
    lens_pixels, glow_pixels = round(layout["compactLensSize"] * scale), round(layout["compactLensSpacing"] * scale)
    small = {
        "RadarLens": {scale: resample(art["RadarLens"][scale], lens_pixels)},
        "RadarLensGloss": {scale: resample(art["RadarLensGloss"][scale], lens_pixels)},
        "RadarLensGlow": {scale: resample(art["RadarLensGlow"][scale], glow_pixels)},
    }
    target = canvas(housing.shape[1] + 2 * margin * scale, housing.shape[0] + 2 * margin * scale)
    draw(target, housing, margin * scale, margin * scale)
    for (name, tint), (x, y) in zip(LAMPS, compact_lens_centres(layout)):
        draw_lamp(target, small, (round((margin + x) * scale), round((margin + y) * scale)), tint, name == lit_lamp, scale)
    return target


def assets_sheet(art, layout, scale=3):
    """Every asset on the background: the housing, then each piece as exported (templates in
    white), then the pieces in use (the three lit lamps on the well colour, the diamond in the
    two congestion colours)."""
    gap, cell = 16, int(layout["glowSize"])
    width = int(layout["housingWidth"]) + 5 * gap
    rows = (gap, 2 * gap + int(layout["housingHeight"]), 3 * gap + int(layout["housingHeight"]) + cell)
    target = canvas(width * scale, (rows[2] + cell + gap) * scale)

    def centred(pixels, x, row, **options):
        """Draws an image centred on a point `x` along a row's middle line, in points."""
        draw(target, pixels, round(x * scale) - pixels.shape[1] // 2, round((rows[row] + cell / 2) * scale) - pixels.shape[0] // 2, **options)

    draw(target, art["RadarLightHousing"][scale], round((width - layout["housingWidth"]) / 2 * scale), rows[0] * scale)
    columns = [gap + 36 + index * (width - 2 * gap - 72) / 4 for index in range(5)]
    centred(art["RadarLens"][scale], columns[0], 1, tint=0xFFFFFF)
    centred(art["RadarLensGloss"][scale], columns[1], 1)
    centred(art["RadarLensGlow"][scale], columns[2], 1, tint=0xFFFFFF)
    centred(art["RadarArrow"][scale], columns[3], 1)
    centred(art["RadarDiamond"][scale], columns[4], 1, tint=0xFFFFFF)
    for (name, tint), x in zip(LAMPS, columns):
        draw_lamp(target, art, (round(x * scale), round((rows[2] + cell / 2) * scale)), tint, True, scale)
    centred(art["RadarDiamond"][scale], columns[3], 2, tint=LAMPS[1][1])
    centred(art["RadarDiamond"][scale], columns[4], 2, tint=LAMPS[0][1])
    return target


def write_preview(target, path):
    """Writes a composed canvas as an opaque PNG."""
    rgba = np.full(target.shape[:2] + (4,), 255, dtype=np.uint8)
    rgba[..., :3] = quantise(target)
    write_png(rgba, path)


# ---------------------------------------------------------------------------------------------


def metrics_text(assets, layout, geometry, measured):
    """The sizes and the measured numbers, for design/radar/previews/metrics.txt."""
    column = max(18, max(len(asset["name"]) for asset in assets) + 1)
    lines = [f"{'asset':<{column}} canvas pt   1x         2x         3x         kind"]
    kinds = {"colour": "full colour", "gloss": "full colour (white, art in alpha)", "template": "template (black, art in alpha)"}
    for asset in assets:
        w, h = (int(v) for v in asset["size"])
        sizes = "  ".join(f"{f'{w * s} x {h * s}':<9}" for s in SCALES)
        lines.append(f"{asset['name']:<{column}} {f'{w} x {h}':<10}  {sizes}  {kinds[asset['kind']]}")
    lines.append("")
    lines.append("Measured from the exported PNGs, in points from each canvas's top-left corner.")
    for scale in SCALES:
        floors = measured[("RadarLightHousing", scale)]["wells"]
        centres = "  ".join(f"({floor[0]:.3f}, {floor[1]:.3f})" for floor in floors)
        lines.append(f"well centres at {scale}x: {centres}  floor radius {floors[0][2]:.2f}")
    expected = "  ".join(f"({x:g}, {y:g})" for x, y in lens_centres(layout))
    lines.append(f"well centres in RadarLightLayout: {expected}  tolerance {CENTRE_TOLERANCE:.3f}")
    for scale in SCALES:
        floors = measured[("RadarLightHousingCompact", scale)]["wells"]
        centres = "  ".join(f"({floor[0]:.3f}, {floor[1]:.3f})" for floor in floors)
        lines.append(f"compact well centres at {scale}x: {centres}  floor radius {floors[0][2]:.2f}")
    expected = "  ".join(f"({x:g}, {y:g})" for x, y in compact_lens_centres(layout))
    lines.append(
        f"compact well centres in RadarLightLayout: {expected}  well radius {geometry['compactWellRadius']:.3f}"
        f" (the horizontal {geometry['wellRadius']:g} x {layout['compactLensSize']:g}/{layout['lensSize']:g})"
    )
    lens = measured[("RadarLens", 3)]
    lines.append(f"lens face at 3x: radius {lens['radius']:.2f} (limit {layout['lensSize'] / 2:g}), centre alpha {lens['centreAlpha']}")
    gloss = measured[("RadarLensGloss", 3)]
    lines.append(f"lens gloss at 3x: peak alpha {gloss['peak']:.3f}, centre of mass ({gloss['x']:.2f}, {gloss['y']:.2f})")
    for scale in SCALES:
        glow = measured[("RadarLensGlow", scale)]
        lines.append(
            f"lens glow at {scale}x: strongest at radius {glow['strongest']:g} (alpha {glow['peak']:.3f}), last trace at radius {glow['radius']:.2f}, "
            f"most alpha at radius {layout['glowSize'] / 2 - GLOW_FAINT_MARGIN:g} or beyond {glow['beyond']:.3f}"
        )
    for name in ("RadarArrow", "RadarDiamond"):
        shape = measured[(name, 3)]
        lines.append(
            f"{name} at 3x: ink x {shape['left']:.2f} to {shape['right']:.2f}, y {shape['top']:.2f} to {shape['bottom']:.2f}, "
            f"centre of mass ({shape['x']:.2f}, {shape['y']:.2f})"
        )
    return "\n".join(lines) + "\n"


def forget_paths(scene):
    """Removes this machine's folders from what the saved file records. Renders from the saved
    file go next to it, not to this run's deleted temporary folder. A path is a fixed-size
    field that keeps old bytes after a shorter path's terminator, so each is filled first."""
    scene.render.filepath = "_" * 1023
    scene.render.filepath = "//render/"
    for image in list(bpy.data.images):
        bpy.data.images.remove(image)  # the last render, which records its temporary path
    # The factory Shading workspace has a file browser that opens in the home folder.
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == "FILE_BROWSER" and space.params is not None:
                    space.params.directory = b"_" * 1023
                    space.params.directory = b"//"


def main():
    """Builds the scene, exports and checks every asset, then writes the previews, the
    metrics and the editable scene."""
    layout = read_layout()
    assets = asset_table(layout)
    for folder in (CATALOG, DESIGN, REACT_NATIVE, PREVIEWS):
        folder.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="wio-radar-"))

    scene = reset_scene()
    configure_render(scene)
    root, collections, geometry = build_scene(scene, layout, assets)
    camera = new_camera(scene)

    # Render, export, then read every file back and check what is really on disk.
    (CATALOG / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    problems, art, measured = [], {}, {}
    for asset in assets:
        render = render_asset(scene, camera, collections, asset, work / f"{asset['name']}.exr")
        if asset["kind"] == "colour":
            renders = {scale: colour_pixels(render, SUPERSAMPLE // scale) for scale in SCALES}
        else:
            renders = {scale: mask_pixels(render, SUPERSAMPLE // scale, 255 if asset["kind"] == "gloss" else 0) for scale in SCALES}
        write_imageset(asset, renders)
        copy_for_react_native(asset)
        art[asset["name"]] = {}
        for scale in SCALES:
            catalog_file = CATALOG / f"{asset['name']}.imageset" / f"{asset['name']}{scale_suffix(scale)}.png"
            react_file = REACT_NATIVE / f"{snake_case(asset['name'])}{scale_suffix(scale)}.png"
            if catalog_file.read_bytes() != react_file.read_bytes():
                problems.append(f"{react_file.name}: is not a copy of {catalog_file.name}")
            pixels = read_png(catalog_file)
            measured[(asset["name"], scale)] = check_asset(asset, scale, pixels, renders[scale], layout, geometry, problems)
            art[asset["name"]][scale] = pixels
    if problems:
        shutil.rmtree(work, ignore_errors=True)
        raise SystemExit("The exported radar art failed its checks:\n" + "\n".join(problems))

    for name in [lamp for lamp, _ in LAMPS] + ["unknown"]:
        write_preview(light_preview(art, layout, name), PREVIEWS / f"light-{name}.png")
    for name in [lamp for lamp, _ in LAMPS] + ["unknown"]:
        write_preview(compact_light_preview(art, layout, name), PREVIEWS / f"light-compact-{name}.png")
    write_preview(assets_sheet(art, layout), PREVIEWS / "assets-sheet.png")
    report = metrics_text(assets, layout, geometry, measured)
    (PREVIEWS / "metrics.txt").write_text(report)

    # Leave the saved file ready to edit: every collection renderable, the camera over all of it.
    for collection in collections.values():
        collection.hide_render = False
    scene.render.image_settings.file_format = "PNG"
    left = min(asset["origin"][0] - asset["size"][0] / 2 for asset in assets)
    right = max(asset["origin"][0] + asset["size"][0] / 2 for asset in assets)
    camera.location = ((left + right) / 2, assets[1]["origin"][1] / 2, 40.0)
    camera.data.ortho_scale = right - left + 60.0
    scene.render.resolution_x, scene.render.resolution_y = 1200, 800
    forget_paths(scene)
    bpy.context.preferences.filepaths.save_version = 0  # no .blend1 backup next to the source
    bpy.ops.wm.save_as_mainfile(filepath=str(DESIGN / "WaitItOutRadar.blend"), compress=True)
    shutil.rmtree(work, ignore_errors=True)

    print(report, end="")
    print(f"Checked {len(measured)} PNGs read back from disk: sizes, transparent borders, template colour, lens and glow limits, well centres, rim lighting. All passed.")


if __name__ == "__main__":
    main()
