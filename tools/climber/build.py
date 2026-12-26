#!/usr/bin/env python3
"""Build the climber: body, clothes and gear on one skeleton, as a .glb.

Needs Blender's Python module, or Blender itself (5.0 or newer). Each version of
the module wants one version of Python (5.3: Python 3.13):

    pip install bpy
    python3 tools/climber/build.py                       # all of it
    blender --background --python tools/climber/build.py # the same (options after a --)
    godot --headless --path . --import                   # then let Godot see it

writes assets/climber/climber.glb, which can be opened in Blender too, and
src/entities/player/climber/climber_palette.gd and climber_places.gd: the names
of its colours, and where gear hangs on the packs. The three only fit each other.

While working on a part, look at it instead of building everything:

    build.py --list                              the names there are
    build.py --look helmet_light,goggles_up --views front,three --zoom head --out /tmp/a.png
    build.py --look jacket_shell --pose stride
    build.py --look pack_standard,axe_60@axe     a prop hung in its place on the pack
    build.py --look @standard                    everything a loadout puts on

The parts are in parts/*.py; kit.py is the workbench and rig.py the skeleton.
"""

import argparse
import importlib
import math
import re
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path[:0] = [str(HERE)]

import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402
import addon_utils  # noqa: E402,I001  (comes with bpy, so after it)

import kit  # noqa: E402
import look  # noqa: E402
import palette  # noqa: E402
import places  # noqa: E402
import rig  # noqa: E402

GLB = ROOT / "assets" / "climber" / "climber.glb"
CODE = ROOT / "src" / "entities" / "player" / "climber"
PALETTE_GD = CODE / "climber_palette.gd"
PLACES_GD = CODE / "climber_places.gd"

# What climber_outfit.gd puts on, for looking at: name -> parts, and props as
# prop@place. {} stands for the layer of clothes.
_ALWAYS = "head buff jacket_{} trousers_{} straps_{}"
OUTFITS = {
    "standard": ("shell", _ALWAYS + " helmet_light goggles_up gloves_insulated boots crampons_hybrid pack_standard"
                 " harness_{} rack_{} anchor_kit_{} compass_{} altimeter_{} map_pocket_{}"
                 " axe_60@axe rope_coil_long@rope guidebook@guidebook"),
    "light": ("light", _ALWAYS + " hat glasses gloves_light boots crampons_light pack_light altimeter_{} map_pocket_{}"
              " axe_50@axe"),
    "ski": ("shell", _ALWAYS + " helmet_light goggles_on gloves_insulated boots_ski pack_standard harness_{} compass_{}"
            " altimeter_{} map_pocket_{} transceiver_{} axe_50@axe rope_coil_short@rope crampons_stowed@crampons"
            " shovel_stowed@shovel ski@ski_left ski@ski_right pole_short@pole_left pole_short@pole_right"),
    "heavy": ("down", _ALWAYS + " helmet_hard goggles_up mittens boots crampons_steel pack_airbag harness_{} rack_{}"
              " anchor_kit_{} compass_{} altimeter_{} map_pocket_{} transceiver_{} airbag_handle_{} axe_70@axe"
              " rope_coil_long@rope bivy_roll@bivy shovel_stowed@shovel guidebook@guidebook"),
}


def load_parts(forgiving=False):
    """forgiving: while looking at one part, another that is half written is
    no reason to stop"""
    for file in sorted((HERE / "parts").glob("*.py")):
        if file.stem == "mannequin":
            continue
        try:
            importlib.import_module(f"parts.{file.stem}")
        except Exception as error:  # noqa: BLE001
            if not forgiving:
                raise
            print(f"[climber] skipped parts/{file.name}: {error!r}")
    return kit.PARTS


def begin():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    addon_utils.enable("cycles")
    addon_utils.enable("io_scene_gltf2")
    armature = rig.build_armature()
    body = importlib.import_module("parts.mannequin").build(armature)
    return armature, body


_worn = {}


def worn(layer, body):
    """The clothes of a layer as one object, for what goes over them"""
    if layer not in _worn:
        pieces = [kit.PARTS[f"{kind}_{layer}"].build(body) for kind in ("jacket", "trousers")
                  if f"{kind}_{layer}" in kit.PARTS]
        _worn[layer] = kit.join(pieces, f"worn_{layer}") if pieces else kit.copy(body, f"worn_{layer}")
        _worn[layer].hide_render = True
    return _worn[layer]


def make(name, armature, body, pack=None):
    """One finished part (and what is wrong with it). A prop given as
    prop@place is hung on the pack."""
    if "@" in name:
        prop, place = name.split("@")
        obj, wrong = make(prop, armature, body)
        at, turn = places.PLACES.get(pack, {}).get(place, ((0, 0, 0), (0, 0, 0)))
        if place not in places.PLACES.get(pack, {}):
            wrong.append(f"{pack} has no place for {place}" if pack else f"{name}: there is no pack to hang it on")
        kit.place(obj, at, turn)
        rig.bind_rigid(obj, "Pack")
        obj.parent = armature
        obj.modifiers.new("Climber", "ARMATURE").object = armature
        return obj, wrong
    spec = kit.PARTS.get(name)
    given = [body]
    if spec is None:
        base, layer = name.rsplit("_", 1)
        spec = kit.PARTS[base]
        given = [body, worn(layer, body), layer]
    before = set(bpy.data.objects)
    obj = spec.build(*given)
    for left in set(bpy.data.objects) - before - {obj}:
        print(f"[climber] {name}: left a stray object behind, {left.name}")
        bpy.data.objects.remove(left, do_unlink=True)
    obj.name = obj.data.name = name
    problems = kit.finish(obj, spec)
    if not spec.prop:
        obj.parent = armature
        obj.modifiers.new("Climber", "ARMATURE").object = armature
    return obj, [f"{name}: {p}" for p in problems]


def names_of(parts):
    """Every object there will be: what goes over the clothes counts thrice"""
    names = []
    for spec in parts.values():
        names += [f"{spec.name}_{layer}" for layer in kit.LAYERS] if spec.over else [spec.name]
    return names


def write_glb(path, armature, objects):
    path.parent.mkdir(parents=True, exist_ok=True)
    rig.pose(armature, {})
    bpy.ops.object.select_all(action="DESELECT")
    for obj in [armature, *objects]:
        obj.hide_set(False)
        obj.select_set(True)
    bpy.context.view_layer.objects.active = armature
    bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_yup=True,
        export_apply=False, export_animations=False, export_skins=True, export_all_influences=False,
        export_def_bones=False, export_rest_position_armature=True, export_morph=False,
        export_texcoords=True, export_normals=True, export_tangents=False, export_materials="EXPORT",
        export_image_format="AUTO", export_vertex_color="NAME", export_vertex_color_name="shade",
        export_attributes=False, export_extras=False, export_cameras=False, export_lights=False)


def write_palette(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "class_name ClimberPalette", "extends RefCounted",
        "## The colours of the climber's model, by name.",
        "##",
        "## Written by tools/climber/build.py from tools/climber/palette.py: change",
        "## them there. The order is that of the texels the model points at.", "",
        "## name -> [colour, roughness, metallic]", "const SLOTS := {",
    ]
    for name, (colour, roughness, metallic) in palette.PALETTE.items():
        lines.append(f'\t&"{name}": [Color("{colour}"), {roughness}, {metallic}],')
    path.write_text("\n".join([*lines, "}", ""]), encoding="utf-8")


def names_in(path):
    """The names in a table that write_palette wrote, in their order"""
    return re.findall(r'^\t&"(\w+)":', path.read_text(encoding="utf-8"), re.MULTILINE)


def write_places(path):
    """The same table in Godot's axes, as Transform3D"""
    to_godot = Matrix(((1, 0, 0), (0, 0, 1), (0, -1, 0)))
    lines = [
        "class_name ClimberPlaces", "extends RefCounted",
        "## Where the things that are not being used hang on each pack.", "##",
        "## Written by tools/climber/build.py from tools/climber/places.py: change them",
        "## there. In the model's space at rest; they move with the pack.", "",
        "## pack -> place -> where a prop goes", "const PLACES := {",
    ]
    for pack, slots in places.PLACES.items():
        lines.append(f'\t&"{pack}": {{')
        for place, (at, turn) in slots.items():
            r = (Matrix.Rotation(math.radians(turn[2]), 3, "Z") @ Matrix.Rotation(math.radians(turn[1]), 3, "Y")
                 @ Matrix.Rotation(math.radians(turn[0]), 3, "X"))
            r = to_godot @ r @ to_godot.inverted()
            o = to_godot @ Vector(at)
            columns = ", ".join("Vector3(%s)" % ", ".join(f"{r[row][c] + 0.0:.5g}" for row in range(3)) for c in range(3))
            lines.append(f'\t\t&"{place}": Transform3D({columns}, Vector3({o.x:.4g}, {o.y:.4g}, {o.z:.4g})),')
        lines.append("\t},")
    spots = sorted({place for slots in places.PLACES.values() for place in slots})
    lines += [
        "}", "", "## Every place there is on any pack",
        "const SPOTS: Array[StringName] = [" + ", ".join(f'&"{spot}"' for spot in spots) + "]", "", "",
        "## Where a prop goes on a pack (in the model's space, at rest)",
        "static func find(pack: StringName, spot: StringName) -> Transform3D:",
        "\tvar places: Dictionary = PLACES.get(pack, {})",
        "\treturn places.get(spot, Transform3D.IDENTITY)",
    ]
    path.write_text("\n".join([*lines, ""]), encoding="utf-8")


def main():
    # (inside Blender only what follows "--" is for this script)
    if "--" in sys.argv:
        given = sys.argv[sys.argv.index("--") + 1:]
    else:
        given = [] if bpy.app.binary_path else sys.argv[1:]
    parser = argparse.ArgumentParser(description="Build the climber model.")
    parser.add_argument("--out", type=Path, help="the .glb to write; with --look the picture"
                        " (without this: one in the folder for temporary files)")
    parser.add_argument("--only", help="leave out all but these parts (comma separated); needs --out")
    parser.add_argument("--look", help="draw these parts instead of writing the model")
    parser.add_argument("--pose", default="rest", help="for --look: " + ", ".join(rig.POSES))
    parser.add_argument("--views", default="front,three,right,back", help="for --look: " + ", ".join(look.VIEWS))
    parser.add_argument("--zoom", default="all", help="for --look: " + ", ".join(look.ZOOMS))
    parser.add_argument("--size", type=int, default=420, help="for --look: width of each view")
    parser.add_argument("--fine", action="store_true", help="for --look: smoother edges, four times slower")
    parser.add_argument("--body", action="store_true", help="for --look: show the mannequin too")
    parser.add_argument("--with-body", action="store_true", help="put the mannequin into the .glb as well"
                        " (for trying out movement); needs --out")
    parser.add_argument("--tables", action="store_true", help="write only the game's tables of colours and places"
                        " (not after adding or removing a colour)")
    parser.add_argument("--list", action="store_true", help="name the parts")
    options = parser.parse_args(given)
    if (options.only or options.with_body) and not (options.out or options.look):
        parser.error("--only and --with-body make a .glb that is not the game's: say where to with --out")

    if options.tables:
        # The model points at colours by their number and by how many there are
        if PALETTE_GD.exists() and names_in(PALETTE_GD) != palette.SLOTS:
            sys.exit("The names in palette.py are not those the model was built with: build all of it, without --tables")
        write_palette(PALETTE_GD)
        write_places(PLACES_GD)
        return
    parts = load_parts(forgiving=bool(options.look or options.list))
    if options.list:
        for spec in parts.values():
            kind = "prop" if spec.prop else "over" if spec.over else "worn"
            for name in names_of({spec.name: spec}):
                print(f"{name:22} {kind:5} {spec.budget:6}  {spec.doc.splitlines()[0] if spec.doc else ''}")
        return
    everything = names_of(parts)
    if options.look and options.look.startswith("@"):
        layer, wanted = OUTFITS[options.look[1:]]
        names = [n.replace("{}", layer) for n in wanted.split()]
        missing = [n for n in names if n.split("@")[0] not in everything]
        if missing:
            print(f"[climber] not made yet: {', '.join(missing)}")
        names = [n for n in names if n not in missing]
    else:
        names = [n for n in (options.look or options.only or ",".join(everything)).split(",") if n]
    unknown = [n for n in names if n.split("@")[0] not in everything]
    if unknown:
        sys.exit(f"No such part: {', '.join(unknown)} (--list names them)")

    started = time.time()
    armature, body = begin()
    objects, problems = [], []
    for name in names:
        obj, wrong = make(name, armature, body, next((n for n in names if n.startswith("pack_")), None))
        objects.append(obj)
        problems += wrong
    if options.look:
        out = options.out or Path(tempfile.gettempdir()) / "climber_look.png"
        rig.pose(armature, rig.POSES[options.pose])
        body.hide_render = not options.body
        look.sheet(out, options.views.split(","), options.zoom, options.size, 2 if options.fine else 1)
        print(f"[climber] {out} after {time.time() - started:.0f} s")
        for problem in problems:
            print(f"[climber] {problem}")
        return
    if options.with_body:
        kit.reduce(body, 5000, keep_look=False)
        kit.paint(body, "skin")
        kit.finish(body, kit.Part("mannequin", None, 5000, False, False, 0.12, 40.0, ""))
        objects.append(body)
    out = options.out or GLB
    write_glb(out, armature, objects)
    if out.resolve() == GLB:
        write_palette(PALETTE_GD)
        write_places(PLACES_GD)
    print(f"[climber] {out}: {len(objects)} parts, {sum(kit.count(o) for o in objects)} triangles, "
          f"{out.stat().st_size / 1e6:.2f} MB, {time.time() - started:.0f} s")
    if problems:
        sys.exit("\n".join(problems))


if __name__ == "__main__":
    main()
