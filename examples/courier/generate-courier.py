#!/usr/bin/env python3
"""Regenerate assets/courier.gltf using only Python's standard library."""

import base64
import json
import math
import struct
from collections import defaultdict
from pathlib import Path


def add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def scale(a, factor):
    return tuple(x * factor for x in a)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def unit(v):
    return scale(v, 1 / math.sqrt(dot(v, v)))


def rotation(x=0, y=0, z=0):
    """Quaternion for X then Y then Z Euler angles in degrees."""
    a, b, c = (math.radians(t) / 2 for t in (x, y, z))
    sx, sy, sz = (math.sin(t) for t in (a, b, c))
    cx, cy, cz = (math.cos(t) for t in (a, b, c))
    return (sx * cy * cz - cx * sy * sz, cx * sy * cz + sx * cy * sz,
            cx * cy * sz - sx * sy * cz, cx * cy * cz + sx * sy * sz)


nodes = []
rest = []
joint_ids = {}


def joint(name, parent, translation):
    index = len(rest)
    joint_ids[name] = index
    node = {"name": name, "translation": translation}
    nodes.append(node)
    if parent is None:
        rest.append(translation)
    else:
        parent_index = joint_ids[parent]
        nodes[parent_index].setdefault("children", []).append(index)
        rest.append(add(rest[parent_index], translation))


joint("Root", None, (0, 0, 0))
joint("Hips", "Root", (0, .834, 0))
joint("Chest", "Hips", (0, .30, 0))
joint("Head", "Chest", (0, .36, 0))
for side, s in (("R", 1), ("L", -1)):
    joint("Shoulder." + side, "Chest", (s * .245, .183, 0))
    joint("Elbow." + side, "Shoulder." + side, (s * .063, -.293, 0))
    joint("Hand." + side, "Elbow." + side, (s * .025, -.238, 0))
    joint("Hip." + side, "Hips", (s * .128, -.027, 0))
    joint("Knee." + side, "Hip." + side, (0, -.354, 0))
    joint("Foot." + side, "Knee." + side, (0, -.356, 0))

# Linear glTF base colors; visible painted plates, dark joints, luminous trim.
palette = {
    "Teal enamel": ((.025, .34, .32), .3, .36, None),
    "Deep teal enamel": ((.018, .13, .14), .25, .43, None),
    "Cream enamel": ((.88, .77, .56), .08, .42, None),
    "Warm ochre": ((.9, .32, .055), .15, .47, None),
    "Joint rubber": ((.027, .037, .053), .03, .73, None),
    "Pewter metal": ((.23, .31, .34), .58, .37, None),
    "Visor glass": ((.017, .045, .062), .25, .18, None),
    "Cyan LEDs": ((.055, .80, .73), .02, .35, (.07, .57, .52)),
    "Amber LEDs": ((.9, .475, .07), .02, .35, (.64, .22, .03)),
    "Bag canvas": ((.43, .15, .047), .0, .93, None),
}

# Each piece is assigned by bone; separate overlapping bearings and armor make
# the articulation readable and maintain the mechanical silhouette as it bends.
vertices = defaultdict(list)
indices = defaultdict(list)


def vertex(material, bone, position, normal):
    index = len(vertices[material])
    vertices[material].append((add(rest[joint_ids[bone]], position), normal, joint_ids[bone]))
    return index


def triangle(material, a, b, c):
    indices[material].extend((a, b, c))


def ellipsoid(bone, material, center, radii, power=1, rings=8, sides=16, turn=0):
    """Rounded plates and caps; power < 1 produces a rounded box."""
    def signed_power(x):
        return math.copysign(abs(x) ** power, x)

    def rotate(v):
        return (ca * v[0] - sa * v[1], sa * v[0] + ca * v[1], v[2])

    ca = math.cos(math.radians(turn))
    sa = math.sin(math.radians(turn))
    bottom = vertex(material, bone, add(center, rotate((0, -radii[1], 0))), rotate((0, -1, 0)))
    for ring in range(1, rings):
        latitude = math.pi * (ring / rings - .5)
        for side in range(sides):
            longitude = 2 * math.pi * side / sides
            direction = (math.cos(latitude) * math.cos(longitude), math.sin(latitude),
                         math.cos(latitude) * math.sin(longitude))
            p = tuple(r * signed_power(x) for r, x in zip(radii, direction))
            n = unit(tuple(math.copysign(abs(x) ** (2 - power), x) / r for r, x in zip(radii, direction)))
            vertex(material, bone, add(center, rotate(p)), rotate(n))
    top = vertex(material, bone, add(center, rotate((0, radii[1], 0))), rotate((0, 1, 0)))
    for side in range(sides):
        next_side = (side + 1) % sides
        triangle(material, bottom, bottom + 1 + side, bottom + 1 + next_side)
        for ring in range(rings - 2):
            a = bottom + 1 + ring * sides + side
            b = bottom + 1 + ring * sides + next_side
            triangle(material, a, a + sides, b)
            triangle(material, b, a + sides, b + sides)
        triangle(material, top, top - sides + next_side, top - sides + side)


def shaft(bone, material, start, end, r0, r1, sides=12):
    axis = unit(sub(end, start))
    u = unit(cross((0, 0, 1) if abs(axis[2]) < .9 else (0, 1, 0), axis))
    v = cross(axis, u)
    first = len(vertices[material])
    slope = (r0 - r1) / math.sqrt(dot(sub(end, start), sub(end, start)))
    directions = [add(scale(u, math.cos(i * math.tau / sides)), scale(v, math.sin(i * math.tau / sides)))
                  for i in range(sides)]
    for center, radius in ((start, r0), (end, r1)):
        for radial in directions:
            vertex(material, bone, add(center, scale(radial, radius)), unit(add(radial, scale(axis, slope))))
    for i in range(sides):
        a, b = first + i, first + (i + 1) % sides
        triangle(material, a, b, a + sides)
        triangle(material, b, b + sides, a + sides)
    for center, radius, sign in ((start, r0, -1), (end, r1, 1)):
        normal = scale(axis, sign)
        cap = vertex(material, bone, center, normal)
        for radial in directions:
            vertex(material, bone, add(center, scale(radial, radius)), normal)
        for i in range(sides):
            a, b = cap + 1 + i, cap + 1 + (i + 1) % sides
            triangle(material, cap, a if sign > 0 else b, b if sign > 0 else a)


# Torso, chest-flap diagonal, reporter badge, and cargo backpack.
ellipsoid("Hips", "Deep teal enamel", (0, .025, 0), (.203, .116, .123), .56)
ellipsoid("Hips", "Joint rubber", (0, .135, 0), (.117, .10, .090), .5)
ellipsoid("Hips", "Warm ochre", (0, .078, -.116), (.176, .033, .024), .5)
ellipsoid("Hips", "Pewter metal", (0, .073, -.144), (.037, .028, .014), .45)
ellipsoid("Chest", "Teal enamel", (0, .028, .005), (.231, .212, .134), .50)
ellipsoid("Chest", "Cream enamel", (0, .058, -.109), (.170, .129, .040), .45)
ellipsoid("Chest", "Warm ochre", (.014, .046, -.147), (.022, .159, .016), .40, turn=-39)
ellipsoid("Chest", "Deep teal enamel", (-.101, .093, -.145), (.037, .039, .010), .35)
for row in (-.012, 0, .012):
    ellipsoid("Chest", "Cyan LEDs", (-.101, .093 + row, -.154), (.020, .003, .002), .70)
ellipsoid("Chest", "Bag canvas", (0, .019, .171), (.194, .183, .080), .48)
ellipsoid("Chest", "Warm ochre", (0, .109, .184), (.197, .088, .083), .48)
ellipsoid("Chest", "Cream enamel", (0, .083, .260), (.057, .030, .009), .5)
for s in (-1, 1):
    ellipsoid("Chest", "Deep teal enamel", (s * .157, -.062, .225), (.018, .090, .030), .5)
    ellipsoid("Chest", "Amber LEDs", (s * .157, -.103, .252), (.011, .017, .007), .6)
shaft("Chest", "Pewter metal", (0, .198, 0), (0, .36, 0), .067, .047)

# Helmet with visor and two pill eyes; asymmetric dispatch antenna.
ellipsoid("Head", "Teal enamel", (0, .097, 0), (.170, .149, .131), .54)
ellipsoid("Head", "Deep teal enamel", (0, .153, -.073), (.174, .028, .089), .52)
ellipsoid("Head", "Visor glass", (0, .087, -.109), (.150, .079, .047), .44)
ellipsoid("Head", "Cream enamel", (0, -.004, -.080), (.109, .026, .039), .55)
for s in (-1, 1):
    ellipsoid("Head", "Cyan LEDs", (s * .061, .095, -.154), (.018, .032, .006), .67)
    ellipsoid("Head", "Warm ochre", (s * .160, .093, .010), (.030, .057, .058), .75)
    ellipsoid("Head", "Pewter metal", (s * .185, .093, .010), (.015, .034, .034), .75)
shaft("Head", "Pewter metal", (-.133, .208, .037), (-.153, .287, .050), .011, .007)
ellipsoid("Head", "Amber LEDs", (-.153, .287, .050), (.017, .017, .017))

for side, s in (("R", 1), ("L", -1)):
    shoulder, elbow, hand = (part + "." + side for part in ("Shoulder", "Elbow", "Hand"))
    hip, knee, foot = (part + "." + side for part in ("Hip", "Knee", "Foot"))
    ellipsoid(shoulder, "Joint rubber", (0, -.008, 0), (.084, .091, .072))
    shaft(shoulder, "Pewter metal", (0, -.046, 0), (s * .060, -.286, 0), .047, .039)
    ellipsoid(shoulder, "Teal enamel", (s * .028, -.101, 0), (.080, .104, .082), .57, turn=12 * s)
    ellipsoid(shoulder, "Cream enamel", (s * .050, -.078, -.061), (.043, .053, .025), .50, turn=12 * s)
    ellipsoid(elbow, "Joint rubber", (0, 0, 0), (.063, .060, .060))
    ellipsoid(elbow, "Warm ochre", (s * .056, 0, 0), (.020, .037, .037), .76)
    shaft(elbow, "Pewter metal", (0, -.028, 0), (s * .022, -.222, 0), .044, .033)
    ellipsoid(elbow, "Teal enamel", (s * .012, -.120, 0), (.060, .091, .065), .56, turn=7 * s)
    ellipsoid(elbow, "Warm ochre", (s * .016, -.144, -.055), (.035, .017, .015), .50)
    ellipsoid(hand, "Joint rubber", (0, -.003, 0), (.038, .041, .041))
    ellipsoid(hand, "Pewter metal", (0, -.052, 0), (.046, .045, .039), .64)
    ellipsoid(hand, "Cream enamel", (0, -.052, -.027), (.038, .036, .019), .55)
    for x in (-.021, 0, .021):
        ellipsoid(hand, "Joint rubber", (x, -.087, 0), (.011, .018, .026), .60)
    ellipsoid(hand, "Pewter metal", (-s * .042, -.041, 0), (.018, .029, .021), .60, turn=-s * 28)

    ellipsoid(hip, "Joint rubber", (0, -.022, 0), (.076, .08, .079))
    shaft(hip, "Pewter metal", (0, -.060, 0), (0, -.345, 0), .058, .046)
    ellipsoid(hip, "Deep teal enamel", (0, -.154, 0), (.084, .132, .087), .56)
    ellipsoid(hip, "Teal enamel", (0, -.151, -.054), (.071, .102, .049), .52)
    ellipsoid(knee, "Joint rubber", (0, 0, 0), (.071, .068, .069))
    ellipsoid(knee, "Cream enamel", (0, -.027, -.055), (.073, .071, .046), .58)
    ellipsoid(knee, "Warm ochre", (0, -.022, -.094), (.035, .014, .008), .54)
    shaft(knee, "Pewter metal", (0, -.041, 0), (0, -.350, 0), .053, .037)
    ellipsoid(knee, "Teal enamel", (0, -.195, 0), (.069, .107, .079), .61)
    ellipsoid(knee, "Deep teal enamel", (0, -.206, -.066), (.038, .083, .021), .53)
    ellipsoid(foot, "Joint rubber", (0, 0, 0), (.049, .050, .050))
    ellipsoid(foot, "Deep teal enamel", (0, -.043, -.044), (.082, .042, .129), .43)
    ellipsoid(foot, "Joint rubber", (0, -.077, -.049), (.088, .020, .134), .43)
    ellipsoid(foot, "Warm ochre", (0, -.046, -.145), (.070, .027, .036), .54)


binary = bytearray()
views, accessors = [], []


def accessor(kind, component, values, target=None, bounds=False):
    if len(binary) % 4:
        binary.extend(bytes(4 - len(binary) % 4))
    fmt = {5121: "B", 5123: "H", 5126: "f"}[component]
    width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4, "MAT4": 16}[kind]
    # Bounds are derived from exactly the rounded values in the buffer.
    offset = len(binary)
    binary.extend(struct.pack("<" + fmt * len(values) * width, *(x for row in values for x in row)))
    view = {"buffer": 0, "byteOffset": offset, "byteLength": len(binary) - offset}
    if target is not None:
        view["target"] = target
    result = {"bufferView": len(views), "componentType": component, "count": len(values), "type": kind}
    if bounds:
        rounded = tuple(zip(*struct.iter_unpack("<" + fmt * width, memoryview(binary)[offset:])))
        result.update(min=[min(col) for col in rounded], max=[max(col) for col in rounded])
    views.append(view)
    accessors.append(result)
    return len(accessors) - 1


materials, primitives = [], []
for name, (color, metal, rough, emission) in palette.items():
    material = {"name": name, "pbrMetallicRoughness": {
        "baseColorFactor": (*color, 1), "metallicFactor": metal, "roughnessFactor": rough}}
    if emission:
        material["emissiveFactor"] = emission
    surface = vertices[name]
    primitives.append({
        "attributes": {
            "POSITION": accessor("VEC3", 5126, [p for p, _, _ in surface], 34962, bounds=True),
            "NORMAL": accessor("VEC3", 5126, [n for _, n, _ in surface], 34962),
            "JOINTS_0": accessor("VEC4", 5121, [(j, 0, 0, 0) for _, _, j in surface], 34962),
            "WEIGHTS_0": accessor("VEC4", 5126, [(1, 0, 0, 0)] * len(surface), 34962),
        },
        "indices": accessor("SCALAR", 5123, [(i,) for i in indices[name]], 34963),
        "material": len(materials),
    })
    materials.append(material)

inverse_bind = accessor("MAT4", 5126, [(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1)
                                     for x, y, z in rest])
mesh_node = len(nodes)
nodes.append({"name": "CourierMesh", "mesh": 0, "skin": 0})
animations = []


def clip(name, times, tracks):
    time = accessor("SCALAR", 5126, [(t,) for t in times], bounds=True)
    channels, samplers = [], []
    for bone, path, values in tracks:
        channels.append({"sampler": len(samplers), "target": {"node": joint_ids[bone], "path": path}})
        samplers.append({"input": time, "interpolation": "LINEAR",
                         "output": accessor("VEC4" if path == "rotation" else "VEC3", 5126, values)})
    animations.append({"name": name, "channels": channels, "samplers": samplers})


def poses(bone, angles):
    return bone, "rotation", [rotation(*xyz) for xyz in angles]


# Godot strips the -loop suffix on import and enables linear playback looping.
clip("idle-loop", (0, .6, 1.2, 1.8, 2.4), [
    poses("Chest", [(0, 0, 0), (1.5, 1, -.6), (0, 0, 0), (-1, -1, .6), (0, 0, 0)]),
    poses("Head", [(0, 0, 0), (-1, -3, 1), (0, 0, 0), (1, 3, -1), (0, 0, 0)]),
    poses("Shoulder.R", [(0, 0, 0), (1, 0, 1), (2, 0, 0), (1, 0, -1), (0, 0, 0)]),
    poses("Shoulder.L", [(0, 0, 0), (2, 0, 0), (1, 0, -1), (0, 0, 0), (0, 0, 0)]),
])

# Planar two-link walk: the foot is level and stays at sole height through
# the stance portion; during swing it rises and returns to its start point.
walk_times = tuple(i / 40 for i in range(33))
walk_pelvis = [(.834 - .023 - .010 * math.cos(4 * math.pi * t / .8)) for t in walk_times]
walk = [("Hips", "translation", [(0, y, 0) for y in walk_pelvis])]
walk.append(poses("Chest", [(1.6, 4 * math.cos(math.tau * t / .8), -2 * math.sin(math.tau * t / .8))
                            for t in walk_times]))
for side, phase in (("R", 0), ("L", .5)):
    thigh_angles, shin_angles, foot_angles = [], [], []
    for t, pelvis in zip(walk_times, walk_pelvis):
        cycle = (t / .8 + phase) % 1
        if cycle < .5:
            foot_z = -.176 + .704 * cycle
            foot_y = .097
        else:
            progress = 2 * (cycle - .5)
            foot_z = .176 * math.cos(math.pi * progress)
            foot_y = .097 + .096 * math.sin(math.pi * progress) ** 2
        down = pelvis - .027 - foot_y
        upper, lower = .354, .356
        bend = -math.acos((down ** 2 + foot_z ** 2 - upper ** 2 - lower ** 2) / (2 * upper * lower))
        thigh = math.atan2(-foot_z, down) - math.atan2(lower * math.sin(bend), upper + lower * math.cos(bend))
        thigh_angles.append((math.degrees(thigh), 0, 0))
        shin_angles.append((math.degrees(bend), 0, 0))
        foot_angles.append((-math.degrees(thigh + bend), 0, 0))
    walk.extend(poses(part + "." + side, angles) for part, angles in
                (("Hip", thigh_angles), ("Knee", shin_angles), ("Foot", foot_angles)))
    swing = [-23 * math.cos(math.tau * (t / .8 + phase)) for t in walk_times]
    walk.extend((poses("Shoulder." + side, [(x, 0, 0) for x in swing]),
                 poses("Elbow." + side, [(12 + x * .25, 0, 0) for x in swing])))
clip("walk-loop", walk_times, walk)

# Hold through the .75 s transfer, then ease the arm back down instead of
# leaving the wrist extended until the one-shot's short fade-out.
def reach_pose(bone, angles):
    end = angles[-1]
    return poses(bone, [*angles, end, *(tuple(a * w for a in end) for w in (.85, .5, .15, 0))])


reach_times = (0, .15, .32, .48, .65, .80, .90, 1.0, 1.10, 1.2)
clip("reach", reach_times, [
    reach_pose("Chest", [(0, 0, 0), (-2, 4, 0), (0, 8, 0), (4, 10, 0), (5, 10, 0)]),
    reach_pose("Head", [(0, 0, 0), (-1, -3, 0), (-3, -7, 0), (-5, -9, 0), (-5, -9, 0)]),
    reach_pose("Shoulder.R", [(0, 0, 0), (-8, 0, 1), (24, 2, -1), (50, 4, -3), (61, 6, -4)]),
    reach_pose("Elbow.R", [(0, 0, 0), (14, 0, 0), (57, 0, 2), (46, 0, 2), (40, 0, 2)]),
    reach_pose("Hand.R", [(0, 0, 0), (0, 0, 0), (3, 0, 0), (0, 0, 0), (-6, 0, 0)]),
    reach_pose("Shoulder.L", [(0, 0, 0), (3, 0, 0), (-4, 0, 2), (-9, 0, 4), (-11, 0, 5)]),
])

asset = {
    "asset": {"version": "2.0", "generator": "Terrane courier generator"},
    "scene": 0,
    "scenes": [{"name": "Courier", "nodes": [0, mesh_node]}],
    "nodes": nodes,
    "meshes": [{"name": "CourierMesh", "primitives": primitives}],
    "skins": [{"name": "CourierRig", "inverseBindMatrices": inverse_bind, "joints": list(range(len(rest)))}],
    "materials": materials,
    "animations": animations,
    "accessors": accessors,
    "bufferViews": views,
    "buffers": [{"byteLength": len(binary), "uri": "data:application/octet-stream;base64," +
                 base64.b64encode(binary).decode("ascii")}],
}
output = Path(__file__).with_name("assets") / "courier.gltf"
output.parent.mkdir(exist_ok=True)
output.write_text(json.dumps(asset, separators=(",", ":"), allow_nan=False) + "\n", encoding="utf-8")
