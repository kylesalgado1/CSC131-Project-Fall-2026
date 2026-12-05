"""Builds the floating tab bar's Blender assets for Wait It Out.

Run from the CSC131UX folder (Blender 5.3 or newer, no add-ons):

    /Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
        --python scripts/blender/build_navigation_assets.py

What it does, in order:
1. Reads the bar's geometry (width share, height, corner radius, indicator inset, icon size,
   ...) from FloatingTabBar.swift, so the Blender model and the SwiftUI bar share one source.
2. Models the three tab icons (Map, Calendar, Settings) as separate collections of beveled
   slabs with live Boolean cutters, and a proportion study of the bar with its selection
   indicator, laid out side by side.
3. Saves design/navigation/WaitItOutNavigation.blend (editable: the cutters stay live).
4. Renders each icon from an orthographic top camera and writes template PNGs at 1x, 2x and 3x
   into the package's Navigation asset catalog. Alpha is the only channel: 100% for primary
   surfaces, 55% for secondary ones (a folded-back panel, a back page, an inactive track),
   slightly less on bevels facing away from the light, 0% for knockouts. The app tints them.
5. Writes flat SVG versions of the same outlines and preview sheets to design/navigation/.

Nothing here runs in the app. The app uses only the PNGs.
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
SWIFT_METRICS = ROOT / "Packages/WaitItOutUX/Sources/WaitItOutUX/Design/FloatingTabBar.swift"
CATALOG = ROOT / "Packages/WaitItOutUX/Sources/WaitItOutUX/Resources/Navigation.xcassets"
DESIGN = ROOT / "design/navigation"

# Icon geometry is authored on a 26-unit canvas, one unit per point at the 26 pt icon size,
# centered on the origin with +y up. The live area is 22 x 22 (2 pt transparent padding).
CANVAS = 26.0
LIVE = 22.0
PRIMARY = 1.0
SECONDARY = 0.55
SUPERSAMPLE = 24  # render pixels per point; 24 divides evenly into 1x, 2x and 3x
SCALES = (1, 2, 3)
LIGHT = Vector((-0.45, 0.45, 0.77)).normalized()

SLAB = 1.0  # base thickness of a flat part
RAISED = 1.6  # thickness of a part that sits on top (pin, clock, rings, knobs)
BEVEL = 0.32
GAP = 0.9  # knockout between a raised part and what lies under it


# ---------------------------------------------------------------------------------------------
# Metrics shared with SwiftUI


def read_metrics():
    text = SWIFT_METRICS.read_text()
    found = {name: float(value) for name, value in re.findall(r"public static let (\w+): CGFloat = ([0-9.]+)", text)}
    needed = (
        "widthFraction", "maximumWidth", "minimumWidth", "sideMargin", "height", "cornerRadius",
        "indicatorInset", "iconSize", "iconLabelSpacing", "labelFontSize",
    )
    missing = [name for name in needed if name not in found]
    if missing:
        raise SystemExit(f"FloatingTabBar.swift no longer declares {', '.join(missing)}")
    return found


def bar_geometry(metrics, container_width):
    preferred = min(max(container_width * metrics["widthFraction"], metrics["minimumWidth"]), metrics["maximumWidth"])
    width = max(0.0, min(preferred, container_width - 2 * metrics["sideMargin"]))
    inset = metrics["indicatorInset"]
    segment = (width - 2 * inset) / 3
    return {
        "width": width,
        "height": metrics["height"],
        "radius": metrics["cornerRadius"],
        "inset": inset,
        "segment": segment,
        "indicator": (segment, metrics["height"] - 2 * inset),
        "indicatorRadius": metrics["cornerRadius"] - inset,
    }


# ---------------------------------------------------------------------------------------------
# 2D outlines (lists of (x, y) tuples, counterclockwise)


def dedupe(points, epsilon=1e-4):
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


def rounded_rect(cx, cy, w, h, r):
    r = min(r, w / 2, h / 2)
    x0, x1, y0, y1 = cx - w / 2, cx + w / 2, cy - h / 2, cy + h / 2
    return fillet([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], r, segments=12)


def circle(cx, cy, r, n=72):
    return [(cx + r * math.cos(2 * math.pi * k / n), cy + r * math.sin(2 * math.pi * k / n)) for k in range(n)]


def teardrop(cx, cy, r, tip_distance, tip_radius=0.5, n=64):
    """A location pin: a circle drawn down to a rounded point `tip_distance` below its center."""
    beta = math.acos(r / tip_distance)
    start = -math.pi / 2 + beta
    end = -math.pi / 2 - beta + 2 * math.pi
    arc = [(cx + r * math.cos(start + (end - start) * k / n), cy + r * math.sin(start + (end - start) * k / n)) for k in range(n + 1)]
    points = arc + [(cx, cy - tip_distance)]
    radii = [0.0] * len(arc) + [tip_radius]
    return fillet(points, radii, segments=8)


def cubic(p0, p1, p2, p3, n=48):
    points = []
    for k in range(n + 1):
        t = k / n
        a, b, c, d = (1 - t) ** 3, 3 * (1 - t) ** 2 * t, 3 * (1 - t) * t ** 2, t ** 3
        points.append((a * p0[0] + b * p1[0] + c * p2[0] + d * p3[0], a * p0[1] + b * p1[1] + c * p2[1] + d * p3[1]))
    return points


def stroke(path, width, cap_segments=12):
    """Outline of a path drawn with a round-capped pen of the given width."""
    half = width / 2
    pts = [Vector(p) for p in path]
    normals = []
    for i in range(len(pts)):
        if i == 0:
            t = pts[1] - pts[0]
        elif i == len(pts) - 1:
            t = pts[-1] - pts[-2]
        else:
            t = pts[i + 1] - pts[i - 1]
        t.normalize()
        normals.append(Vector((-t.y, t.x)))
    right = [tuple(p - n * half) for p, n in zip(pts, normals)]
    left = [tuple(p + n * half) for p, n in zip(pts, normals)]

    def cap(center, from_normal):
        base = math.atan2(-from_normal.y, -from_normal.x)
        return [(center.x + half * math.cos(base + math.pi * k / cap_segments), center.y + half * math.sin(base + math.pi * k / cap_segments)) for k in range(1, cap_segments)]

    end_cap = cap(pts[-1], normals[-1])
    start_cap = cap(pts[0], -normals[0])
    return dedupe(right + end_cap + list(reversed(left)) + start_cap)


# ---------------------------------------------------------------------------------------------
# Icon designs. Each part: outline, tone, base z, thickness, optional shear (folds), and the
# cutters that knock out of it. Parts are listed bottom to top.


def part(name, outline, tone=PRIMARY, z=0.0, thickness=SLAB, cut=(), shear=None):
    return {"name": name, "outline": outline, "tone": tone, "z": z, "thickness": thickness, "cut": list(cut), "shear": shear}


def fold_shade(slope):
    normal = Vector((-slope, 0.0, 1.0)).normalized()
    return shade(normal)


def map_icon():
    """Folded map: three panels in a zigzag fold, the middle one folded back, with a route
    knocked out across all three that ends at a raised location pin."""
    edges = (-11.0, -11.0 + 22.0 / 3, -11.0 + 44.0 / 3, 11.0)
    high, low, depth = 9.5, 8.0, 17.5
    tops = (low, high, low, high)
    slope = 0.3
    r = 1.7
    panels = []
    for index in range(3):
        x0, x1 = edges[index], edges[index + 1]
        y0, y1 = tops[index], tops[index + 1]
        outline = [(x0, y0 - depth), (x1, y1 - depth), (x1, y1), (x0, y0)]
        # Round only the bar's outer corners; fold corners stay sharp so panels meet cleanly.
        radii = [r if index == 0 else 0, r if index == 2 else 0, r if index == 2 else 0, r if index == 0 else 0]
        rising = index != 1
        panel_slope = slope if rising else -slope
        # The folded-back panel's tone is set so that, after the fold's shading, it shows the
        # shared secondary tone.
        tone = PRIMARY if rising else SECONDARY / fold_shade(panel_slope)
        # Each panel is hinged at its low edge: the rising panels at their left fold, the
        # folded-back panel at its right fold, so it falls from the first panel's high edge to
        # the third panel's low edge and the three meet at both folds. The shear's slope is
        # the one fold_shade() was given, so the tone above is the one that renders.
        panels.append(part(
            f"Panel{index + 1}", fillet(outline, radii), tone=tone, cut=["Route", "PinGap"],
            shear=(x0 if rising else x1, panel_slope),
        ))
    route = cubic((-7.4, -4.6), (-3.6, 3.2), (0.4, -8.4), (5.6, -1.8))
    pin_center, pin_radius, pin_tip = (6.4, 3.5), 3.4, 5.6
    cutters = {
        "Route": stroke(route, 1.6),
        "PinGap": teardrop(*pin_center, pin_radius + GAP, pin_tip + GAP / math.sin(math.acos(pin_radius / pin_tip)), tip_radius=0.9),
        "PinHole": circle(pin_center[0], pin_center[1], 1.3),
    }
    pin = part("Pin", teardrop(*pin_center, pin_radius, pin_tip), z=3.0, thickness=RAISED, cut=["PinHole"])
    return {"name": "TabMap", "title": "Map", "parts": panels + [pin], "cutters": cutters}


def calendar_icon():
    """Layered calendar: a back page behind a solid front page with knocked-out date cells and
    two binder rings, and a raised clock over its lower right corner."""
    front = (-1.6, -1.6, 17.6, 15.6, 3.0)  # cx, cy, w, h, r
    shift = 2.4
    back = (front[0] + shift, front[1] + shift) + front[2:]
    clock = (5.5, -5.5, 5.3)
    rings = [(-6.2, 6.4), (2.2, 6.4)]
    ring_w, ring_h = 2.0, 4.6
    cutters = {
        "FrontGap": rounded_rect(front[0], front[1], front[2] + 2 * GAP, front[3] + 2 * GAP, front[4] + GAP),
        "ClockGap": circle(clock[0], clock[1], clock[2] + GAP),
        "Header": rounded_rect(front[0], 2.9, front[2] - 2 * 2.0, 1.0, 0.5),
    }
    for index, (x, y) in enumerate(rings):
        cutters[f"Ring{index + 1}Gap"] = rounded_rect(x, y, ring_w + 2 * GAP, ring_h + 2 * GAP, ring_w / 2 + GAP)
    cells = [(-7.2, -1.4), (-3.2, -1.4), (0.8, -1.4), (-7.2, -5.4), (-3.2, -5.4)]
    for index, (x, y) in enumerate(cells):
        cutters[f"Cell{index + 1}"] = rounded_rect(x, y, 2.6, 2.6, 0.7)
    hands = [stroke([(clock[0], clock[1]), (clock[0], clock[1] + 3.3)], 1.3), stroke([(clock[0], clock[1]), (clock[0] + 2.5, clock[1])], 1.3)]
    cutters["MinuteHand"], cutters["HourHand"] = hands
    ring_gaps = [f"Ring{index + 1}Gap" for index in range(len(rings))]
    parts = [
        part("BackPage", rounded_rect(*back), tone=SECONDARY, cut=["FrontGap", "ClockGap"] + ring_gaps),
        part("FrontPage", rounded_rect(*front), z=0.4, cut=["ClockGap", "Header"] + ring_gaps + [f"Cell{i + 1}" for i in range(len(cells))]),
    ]
    for index, (x, y) in enumerate(rings):
        parts.append(part(f"Ring{index + 1}", rounded_rect(x, y, ring_w, ring_h, ring_w / 2), z=1.8, thickness=RAISED))
    parts.append(part("Clock", circle(*clock), z=1.8, thickness=RAISED, cut=["MinuteHand", "HourHand"]))
    # The clock reaches lower than the rings reach up; lift the whole icon so its ink is centered.
    return translated({"name": "TabCalendar", "title": "Calendar", "parts": parts, "cutters": cutters}, 0.0, 1.0)


def settings_icon():
    """Three horizontal sliders with offset knobs: each track is solid up to its knob and
    secondary after it, and each knob is a raised rounded rectangle with a knocked-out gap."""
    rows = (6.2, 0.0, -6.2)
    knobs = (-3.6, 4.4, -0.6)
    track_h, knob_w, knob_h, knob_r = 2.8, 5.0, 6.8, 1.8
    left, right = -11.0, 11.0
    parts, cutters = [], {}
    for index, (y, x) in enumerate(zip(rows, knobs)):
        gap_name = f"Knob{index + 1}Gap"
        cutters[gap_name] = rounded_rect(x, y, knob_w + 2 * GAP, knob_h + 2 * GAP, knob_r + GAP)
        full = rounded_rect(0.0, y, right - left, track_h, track_h / 2)
        split = x  # the knob covers the seam between the two tones
        active = [p for p in full if p[0] <= split] + [(split, y + track_h / 2), (split, y - track_h / 2)]
        rest = [p for p in full if p[0] >= split] + [(split, y - track_h / 2), (split, y + track_h / 2)]
        parts.append(part(f"Track{index + 1}Active", order_ccw(active), cut=[gap_name]))
        parts.append(part(f"Track{index + 1}Rest", order_ccw(rest), tone=SECONDARY, cut=[gap_name]))
        parts.append(part(f"Knob{index + 1}", rounded_rect(x, y, knob_w, knob_h, knob_r), z=1.4, thickness=RAISED))
    return {"name": "TabSettings", "title": "Settings", "parts": parts, "cutters": cutters}


def translated(icon, dx, dy):
    move = lambda outline: [(x + dx, y + dy) for x, y in outline]
    for spec in icon["parts"]:
        spec["outline"] = move(spec["outline"])
        if spec["shear"]:
            hinge, slope = spec["shear"]
            spec["shear"] = (hinge + dx, slope)
    icon["cutters"] = {name: move(outline) for name, outline in icon["cutters"].items()}
    return icon


def order_ccw(points):
    cx = sum(p[0] for p in points) / len(points)
    cy = sum(p[1] for p in points) / len(points)
    return dedupe(sorted(points, key=lambda p: math.atan2(p[1] - cy, p[0] - cx)))


# ---------------------------------------------------------------------------------------------
# Blender scene


def shade(normal):
    """Alpha multiplier for a face: 1 on flat tops and faces turned to the light, down to 0.8
    on bevels turned away. This is the only depth cue a template image can carry."""
    falloff = max(0.0, LIGHT.z - normal.dot(LIGHT))
    return max(0.8, min(1.0, 1.0 - 0.9 * falloff))


def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.name = "WaitItOutNavigation"
    scene.unit_settings.system = "NONE"
    return scene


def new_collection(name, parent=None):
    collection = bpy.data.collections.new(name)
    (parent or bpy.context.scene.collection).children.link(collection)
    return collection


def slab(name, outline, z, thickness, bevel, collection, origin):
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "2D"
    curve.fill_mode = "BOTH"
    curve.bevel_depth = bevel
    curve.bevel_resolution = 3
    curve.offset = -bevel
    curve.extrude = max(0.0, thickness / 2 - bevel)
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
    obj = bpy.data.objects.new(name, mesh)
    obj.location = (origin[0], origin[1], z + thickness / 2)
    collection.objects.link(obj)
    return obj


def build_icon(icon, origin, collection_parent):
    collection = new_collection(f"Icon_{icon['title']}", collection_parent)
    cutter_collection = new_collection(f"Cutters_{icon['title']}", collection)
    cutters = {}
    for name, outline in icon["cutters"].items():
        cutter = slab(f"{icon['title']}_{name}", outline, -6.0, 12.0, 0.0, cutter_collection, origin)
        cutter.display_type = "WIRE"
        cutter.hide_render = True
        cutters[name] = cutter
    objects = []
    for spec in icon["parts"]:
        obj = slab(f"{icon['title']}_{spec['name']}", spec["outline"], spec["z"], spec["thickness"], BEVEL, collection, origin)
        if spec["shear"]:
            hinge, slope = spec["shear"]
            for vertex in obj.data.vertices:
                vertex.co.z += slope * (vertex.co.x - hinge)
        for name in spec["cut"]:
            modifier = obj.modifiers.new(f"Cut {name}", "BOOLEAN")
            modifier.operation = "DIFFERENCE"
            modifier.solver = "EXACT"
            modifier.object = cutters[name]
        obj["wio_tone"] = spec["tone"]
        obj.color = (spec["tone"], spec["tone"], spec["tone"], 1.0)
        objects.append(obj)
    return collection, objects


def build_bar_study(metrics, icon_titles, origin, parent):
    """The bar and its selection indicator at the iPhone 17e width, with the icons in their slots
    and Blender's built-in font standing in for the labels."""
    geometry = bar_geometry(metrics, 390.0)
    collection = new_collection("NavigationBar_Proportions", parent)
    w, h = geometry["width"], geometry["height"]
    container = slab("Bar_Container", rounded_rect(0, 0, w, h, geometry["radius"]), 0.0, 1.0, 0.0, collection, origin)
    container["wio_tone"] = 0.22
    seg_w, seg_h = geometry["indicator"]
    x0 = -w / 2 + geometry["inset"] + seg_w / 2
    indicator = slab("Bar_SelectionIndicator", rounded_rect(x0, 0, seg_w, seg_h, geometry["indicatorRadius"]), 1.0, 1.0, 0.0, collection, origin)
    indicator["wio_tone"] = 0.42
    label_line = 13.3  # SF Pro 11 pt semibold line height
    stack = metrics["iconSize"] + metrics["iconLabelSpacing"] + label_line
    icon_center_y = h / 2 - (h - stack) / 2 - metrics["iconSize"] / 2
    label_center_y = icon_center_y - metrics["iconSize"] / 2 - metrics["iconLabelSpacing"] - label_line / 2
    scale = metrics["iconSize"] / CANVAS
    instances = []
    for index, title in enumerate(icon_titles):
        cx = -w / 2 + geometry["inset"] + seg_w * (index + 0.5)
        # A live instance of the icon's collection: editing the icon updates the study.
        source = bpy.data.collections[f"Icon_{title}"]
        source.instance_offset = (ICON_ORIGINS[title][0], ICON_ORIGINS[title][1], 0.0)
        empty = bpy.data.objects.new(f"Bar_Icon_{title}", None)
        empty.instance_type = "COLLECTION"
        empty.instance_collection = source
        empty.location = (origin[0] + cx, origin[1] + icon_center_y, 3.0)
        empty.scale = (scale, scale, scale)
        collection.objects.link(empty)
        instances.append(empty)
        text = bpy.data.curves.new(f"Label_{title}", "FONT")
        text.body = title
        text.size = metrics["labelFontSize"]
        text.align_x = "CENTER"
        text.align_y = "CENTER"
        label = bpy.data.objects.new(f"Bar_Label_{title}", text)
        label.location = (origin[0] + cx, origin[1] + label_center_y, 3.0)
        label["wio_tone"] = 0.9
        collection.objects.link(label)
        instances.append(label)
    return collection, [container, indicator] + instances, geometry


ICON_ORIGINS = {"Map": (0.0, 0.0), "Calendar": (40.0, 0.0), "Settings": (80.0, 0.0)}


# ---------------------------------------------------------------------------------------------
# Rendering


def configure_render(scene):
    scene.render.engine = "BLENDER_WORKBENCH"
    shading = scene.display.shading
    shading.light = "FLAT"
    shading.color_type = "VERTEX"
    shading.show_object_outline = False
    shading.show_cavity = False
    shading.show_shadows = False
    shading.show_specular_highlight = False
    shading.show_backface_culling = False
    scene.display.render_aa = "8"
    world = bpy.data.worlds.new("Black")
    world.color = (0.0, 0.0, 0.0)
    scene.world = world
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0
    scene.view_settings.gamma = 1.0
    scene.render.resolution_percentage = 100
    scene.render.pixel_aspect_x = 1.0
    scene.render.pixel_aspect_y = 1.0
    settings = scene.render.image_settings
    settings.file_format = "OPEN_EXR"
    settings.color_mode = "RGB"
    settings.color_depth = "32"


def shaded_copy(obj, collection):
    """A render-only copy of an object with its modifiers applied and its tone times shading
    written as a color attribute, which the flat Workbench lighting outputs unchanged."""
    depsgraph = bpy.context.evaluated_depsgraph_get()
    mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))
    return shaded_object(obj.name + "_render", mesh, float(obj["wio_tone"]), obj.matrix_world.copy(), collection)


def shaded_instances(depsgraph, parents, collection):
    """Shaded copies of the meshes that collection instances (`parents`) place in the scene."""
    found = []
    for instance in depsgraph.object_instances:
        if not instance.is_instance or instance.parent is None or instance.parent.original.name not in parents:
            continue
        source = instance.object.original
        if source.type == "MESH" and not source.hide_render and "wio_tone" in source:
            found.append((source, instance.matrix_world.copy()))
    for source, matrix in found:
        mesh = bpy.data.meshes.new_from_object(source.evaluated_get(depsgraph))
        shaded_object(source.name + "_instance", mesh, float(source["wio_tone"]), matrix, collection)


def shaded_object(name, mesh, tone, matrix, collection):
    attribute = mesh.color_attributes.new("Tone", "FLOAT_COLOR", "CORNER")
    values = np.empty(len(mesh.loops) * 4, dtype=np.float32)
    rotation = matrix.to_3x3().normalized()
    for polygon in mesh.polygons:
        value = tone * shade((rotation @ polygon.normal).normalized())
        for loop_index in polygon.loop_indices:
            values[loop_index * 4: loop_index * 4 + 4] = (value, value, value, 1.0)
    attribute.data.foreach_set("color", values)
    mesh.color_attributes.active_color = attribute
    mesh.attributes.default_color_name = "Tone"
    copy = bpy.data.objects.new(name, mesh)
    copy.matrix_world = matrix
    collection.objects.link(copy)
    return copy


def render_alpha(scene, camera, center, extent, pixels_per_unit, path):
    """Renders the scene's visible copies and returns alpha (tone x coverage) as rows, top first."""
    width_units, height_units = extent
    camera.location = (center[0], center[1], 40.0)
    camera.data.ortho_scale = max(width_units, height_units)
    scene.render.resolution_x = round(width_units * pixels_per_unit)
    scene.render.resolution_y = round(height_units * pixels_per_unit)
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
    image = bpy.data.images.load(str(path), check_existing=False)
    w, h = image.size
    buffer = np.empty(w * h * 4, dtype=np.float32)
    image.pixels.foreach_get(buffer)
    bpy.data.images.remove(image)
    alpha = buffer.reshape(h, w, 4)[::-1, :, 0]
    return np.clip(alpha, 0.0, 1.0)


def downsample(alpha, factor):
    h, w = alpha.shape
    h, w = h - h % factor, w - w % factor
    alpha = alpha[:h, :w]
    return alpha.reshape(h // factor, factor, w // factor, factor).mean(axis=(1, 3))


def write_png(rgba, path):
    """Writes an RGBA array (rows top first, values 0-1) as an 8-bit PNG."""
    h, w, _ = rgba.shape
    image = bpy.data.images.new(path.stem, w, h, alpha=True)
    image.alpha_mode = "STRAIGHT"
    image.pixels.foreach_set(np.ascontiguousarray(rgba[::-1]).astype(np.float32).ravel())
    image.filepath_raw = str(path)
    image.file_format = "PNG"
    image.save()
    bpy.data.images.remove(image)


def template_rgba(alpha):
    rgba = np.zeros(alpha.shape + (4,), dtype=np.float32)
    rgba[..., 3] = alpha
    return rgba


def tinted(alpha, background, tint):
    background = np.array(background, dtype=np.float32)
    tint = np.array(tint, dtype=np.float32)
    rgba = np.ones(alpha.shape + (4,), dtype=np.float32)
    rgba[..., :3] = background * (1 - alpha[..., None]) + tint * alpha[..., None]
    return rgba


def write_imageset(icon_name, renders):
    folder = CATALOG / f"{icon_name}.imageset"
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in SCALES:
        suffix = "" if scale == 1 else f"@{scale}x"
        filename = f"{icon_name}{suffix}.png"
        write_png(template_rgba(renders[scale]), folder / filename)
        images.append({"filename": filename, "idiom": "universal", "scale": f"{scale}x"})
    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


# ---------------------------------------------------------------------------------------------
# SVG (flat: the same outlines and tones, knockouts as masks, no bevel shading)


def svg_path(outline):
    points = [(x + CANVAS / 2, CANVAS / 2 - y) for x, y in outline]
    head = f"M{points[0][0]:.2f} {points[0][1]:.2f}"
    return head + "".join(f"L{x:.2f} {y:.2f}" for x, y in points[1:]) + "Z"


def write_svg(icon, path):
    defs, body = [], []
    for index, spec in enumerate(icon["parts"]):
        flat_tone = SECONDARY if spec["tone"] < PRIMARY - 1e-6 else PRIMARY
        attributes = f'd="{svg_path(spec["outline"])}" fill-opacity="{flat_tone:.2f}"'
        if spec["cut"]:
            mask_id = f"m{index}"
            holes = "".join(f'<path d="{svg_path(icon["cutters"][name])}" fill="#000"/>' for name in spec["cut"])
            defs.append(f'<mask id="{mask_id}" maskUnits="userSpaceOnUse" x="0" y="0" width="{CANVAS:g}" height="{CANVAS:g}"><rect width="{CANVAS:g}" height="{CANVAS:g}" fill="#fff"/>{holes}</mask>')
            attributes += f' mask="url(#{mask_id})"'
        body.append(f"<path {attributes}/>")
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS:g}" height="{CANVAS:g}" viewBox="0 0 {CANVAS:g} {CANVAS:g}">'
        f"<title>{icon['title']} tab icon - Wait It Out</title>"
        f"<defs>{''.join(defs)}</defs><g fill=\"#000\">{''.join(body)}</g></svg>\n"
    )
    path.write_text(svg)


# ---------------------------------------------------------------------------------------------


def main():
    metrics = read_metrics()
    icon_size = metrics["iconSize"]
    for folder in (DESIGN, DESIGN / "svg", DESIGN / "previews"):
        folder.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix="wio-navigation-"))

    scene = reset_scene()
    configure_render(scene)
    root = new_collection("WaitItOutNavigation")
    icons = [map_icon(), calendar_icon(), settings_icon()]
    built = []
    for icon in icons:
        _, objects = build_icon(icon, ICON_ORIGINS[icon["title"]], root)
        built.append((icon["title"], objects))
    bar_origin = (40.0, -70.0)
    bar_collection, bar_objects, geometry = build_bar_study(metrics, [title for title, _ in built], bar_origin, root)

    camera_data = bpy.data.cameras.new("OrthoTop")
    camera_data.type = "ORTHO"
    camera_data.clip_start = 0.1
    camera_data.clip_end = 200.0
    camera = bpy.data.objects.new("OrthoTop", camera_data)
    scene.collection.objects.link(camera)
    scene.camera = camera

    render_collection = new_collection("_render")
    for collection in (root,):
        collection.hide_render = True

    report = []
    sheets = []
    for icon, (title, objects) in zip(icons, built):
        for obj in list(render_collection.objects):
            bpy.data.objects.remove(obj)
        for obj in objects:
            shaded_copy(obj, render_collection)
        origin = ICON_ORIGINS[title]
        alpha = render_alpha(scene, camera, origin, (CANVAS, CANVAS), icon_size / CANVAS * SUPERSAMPLE, work / f"{icon['name']}.exr")
        if alpha.max() > 1.0001 or alpha.max() < 0.99:
            raise SystemExit(f"{title}: unexpected tone range {alpha.min():.3f}-{alpha.max():.3f}")
        renders = {scale: downsample(alpha, SUPERSAMPLE // scale) for scale in SCALES}
        write_imageset(icon["name"], renders)
        write_svg(icon, DESIGN / "svg" / f"{icon['name']}.svg")
        mask = alpha > 0.02
        rows, cols = np.where(mask)
        unit = SUPERSAMPLE * icon_size / CANVAS
        report.append({
            "icon": icon["name"],
            "inkWidth": (cols.max() - cols.min() + 1) / unit,
            "inkHeight": (rows.max() - rows.min() + 1) / unit,
            "inkCenterX": ((cols.max() + cols.min() + 1) / 2) / unit - icon_size / 2,
            "inkCenterY": icon_size / 2 - ((rows.max() + rows.min() + 1) / 2) / unit,
            "coverage": float(alpha.mean()),
        })
        sheets.append((title, renders))

    # Bar proportion study at 3x.
    for obj in list(render_collection.objects):
        bpy.data.objects.remove(obj)
    for obj in bar_objects:
        if obj.type == "FONT":
            depsgraph = bpy.context.evaluated_depsgraph_get()
            mesh = bpy.data.meshes.new_from_object(obj.evaluated_get(depsgraph))
            converted = bpy.data.objects.new(obj.name + "_mesh", mesh)
            converted.matrix_world = obj.matrix_world.copy()
            converted["wio_tone"] = obj["wio_tone"]
            render_collection.objects.link(converted)
            shaded_copy(converted, render_collection)
            bpy.data.objects.remove(converted)
        elif obj.type == "MESH":
            shaded_copy(obj, render_collection)
    shaded_instances(bpy.context.evaluated_depsgraph_get(), {obj.name for obj in bar_objects if obj.instance_type == "COLLECTION"}, render_collection)
    pad = 12.0
    bar_alpha = render_alpha(scene, camera, bar_origin, (geometry["width"] + 2 * pad, geometry["height"] + 2 * pad), 3 * 4, work / "bar.exr")
    bar_alpha = downsample(bar_alpha, 4)
    for obj in list(render_collection.objects):
        bpy.data.objects.remove(obj)
    bpy.data.collections.remove(render_collection)

    write_png(tinted(bar_alpha, (0.12, 0.27, 0.27), (1.0, 1.0, 1.0)), DESIGN / "previews" / "bar-proportions@3x.png")
    write_previews(sheets, icon_size)

    # Leave the saved file ready to edit: object colors in the viewport, camera over the icons.
    root.hide_render = False
    scene.display.shading.color_type = "OBJECT"
    scene.display.shading.light = "STUDIO"
    scene.render.image_settings.file_format = "PNG"
    camera.location = (40.0, -20.0, 40.0)
    camera.data.ortho_scale = 130.0
    scene.render.resolution_x, scene.render.resolution_y = 1300, 1000
    # Renders from the saved file go next to it, not to this run's deleted temporary folder.
    # The output path is a fixed 1024-byte field that keeps old bytes after a shorter path's
    # terminator, so fill it first: the saved file then holds no trace of the temporary path.
    scene.render.filepath = "_" * 1023
    scene.render.filepath = "//render/"
    for image in [image for image in bpy.data.images if image.type == "RENDER_RESULT"]:
        bpy.data.images.remove(image)  # the last render, which records its temporary path
    bpy.context.preferences.filepaths.save_version = 0  # no .blend1 backup next to the source
    bpy.ops.wm.save_as_mainfile(filepath=str(DESIGN / "WaitItOutNavigation.blend"), compress=True)

    lines = ["icon            ink w   ink h   center x  center y  coverage"]
    for row in report:
        lines.append(f"{row['icon']:<15} {row['inkWidth']:6.2f}  {row['inkHeight']:6.2f}  {row['inkCenterX']:+7.2f}   {row['inkCenterY']:+7.2f}   {row['coverage']:.3f}")
    lines.append(f"bar at 390 pt: {geometry['width']:.1f} x {geometry['height']:.0f} pt, radius {geometry['radius']:.0f}, indicator {geometry['indicator'][0]:.1f} x {geometry['indicator'][1]:.0f} pt, radius {geometry['indicatorRadius']:.0f}")
    (DESIGN / "previews" / "metrics.txt").write_text("\n".join(lines) + "\n")
    shutil.rmtree(work, ignore_errors=True)
    print("\n".join(lines))


def write_previews(sheets, icon_size):
    """A sheet of the three icons: 8x on light and dark, then the shipped 1x, 2x and 3x."""
    big = 8
    cell = int(icon_size * big)
    gap = 24
    width = len(sheets) * (cell + gap) + gap
    height = 2 * (cell + gap) + gap + int(icon_size * 3) + gap
    canvas = np.ones((height, width, 4), dtype=np.float32)
    canvas[: cell + 2 * gap - gap // 2, :, :3] = (0.95, 0.95, 0.97)
    canvas[cell + 2 * gap - gap // 2:, :, :3] = (0.11, 0.11, 0.12)
    for column, (title, renders) in enumerate(sheets):
        x = gap + column * (cell + gap)
        large = upscale(renders[3], big / 3)
        place(canvas, large, x, gap, (0.0, 0.48, 1.0))
        place(canvas, large, x, cell + 2 * gap, (1.0, 1.0, 1.0))
        offset = 0
        for scale in SCALES:
            place(canvas, renders[scale], x + offset, 2 * (cell + gap) + gap, (1.0, 1.0, 1.0))
            offset += int(icon_size * scale) + 8
    write_png(canvas, DESIGN / "previews" / "icons.png")


def upscale(alpha, factor):
    h, w = alpha.shape
    out_h, out_w = int(round(h * factor)), int(round(w * factor))
    ys = np.minimum((np.arange(out_h) / factor).astype(int), h - 1)
    xs = np.minimum((np.arange(out_w) / factor).astype(int), w - 1)
    return alpha[ys][:, xs]


def place(canvas, alpha, x, y, tint):
    h, w = alpha.shape
    region = canvas[y: y + h, x: x + w, :3]
    a = alpha[..., None]
    canvas[y: y + h, x: x + w, :3] = region * (1 - a) + np.array(tint, dtype=np.float32) * a


if __name__ == "__main__":
    main()
