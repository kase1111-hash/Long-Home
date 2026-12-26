"""Every colour on the climber, by name.

A part does not carry colours, it carries names: each face points at one
texel of a strip with a texel per name, and the game fills the strip in. That
is how one jacket model comes in any colourway, and how the whole climber
is drawn with a single material. The colours here are the defaults: what the
.glb shows when it is opened in Blender, and what the game starts from.

Other values for the names there are need only `build.py --tables`. A name more
or less moves every colour, because a face points at its texel by the share of
the strip before it: build the .glb again (all of build.py) and have Godot import
it. New names go at the end.
"""

# name: (sRGB hex, roughness, metallic)
PALETTE = {
    # --- the climber
    "skin": ("c98f6d", 0.62, 0.0),
    "skin_flush": ("bf8064", 0.62, 0.0),
    "lips": ("ae7160", 0.55, 0.0),
    "eye_white": ("d9d2c8", 0.3, 0.0),
    "eye_dark": ("2b1d16", 0.2, 0.0),
    "hair": ("453022", 0.8, 0.0),
    "skin_warm": ("c5886a", 0.62, 0.0),
    "eye_iris": ("5f5a48", 0.2, 0.0),
    # --- worn on the head and neck
    "hat_main": ("27405e", 0.95, 0.0),
    "hat_band": ("d9d3c4", 0.95, 0.0),
    "buff_main": ("2b4a63", 0.95, 0.0),
    "buff_print": ("7fa3b5", 0.95, 0.0),
    "helmet_main": ("f2c01c", 0.38, 0.0),
    "helmet_vent": ("26262a", 0.7, 0.0),
    "helmet_strap": ("1d1d20", 0.85, 0.0),
    "goggles_frame": ("1b1c20", 0.5, 0.0),
    "goggles_lens": ("d8621f", 0.08, 0.55),
    "goggles_strap": ("2c2d33", 0.9, 0.0),
    "glasses_lens": ("20282c", 0.1, 0.3),
    "glasses_shield": ("5b3a25", 0.75, 0.0),
    # --- jacket
    "jacket_main": ("dc5418", 0.82, 0.0),
    "jacket_yoke": ("b83d12", 0.82, 0.0),
    "jacket_side": ("34363c", 0.88, 0.0),
    "jacket_trim": ("1c1d21", 0.75, 0.0),
    "jacket_lining": ("3a3c42", 0.95, 0.0),
    "jacket_mark": ("e9e6de", 0.8, 0.0),
    # --- trousers
    "trousers_main": ("31353d", 0.88, 0.0),
    "trousers_panel": ("1b1d22", 0.92, 0.0),
    "trousers_trim": ("c24a17", 0.8, 0.0),
    # --- hands and feet
    "gloves_main": ("23252a", 0.85, 0.0),
    "gloves_palm": ("6a5638", 0.8, 0.0),
    "gloves_cuff": ("3a3d44", 0.9, 0.0),
    "boots_main": ("d9a21b", 0.6, 0.0),
    "boots_panel": ("303238", 0.7, 0.0),
    "boots_sole": ("1e1f22", 0.9, 0.0),
    "boots_lace": ("b8b2a4", 0.9, 0.0),
    "gaiter_main": ("2b2e35", 0.85, 0.0),
    "gaiter_trim": ("d9a21b", 0.8, 0.0),
    "gloves_accent": ("c9541f", 0.85, 0.0),
    "boots_shell": ("dc9c16", 0.36, 0.0),
    # --- packs
    "pack_main": ("234a7a", 0.85, 0.0),
    "pack_panel": ("17304f", 0.88, 0.0),
    "pack_accent": ("e2a51e", 0.8, 0.0),
    "strap": ("1e2025", 0.9, 0.0),
    "buckle": ("101114", 0.45, 0.0),
    "mesh_foam": ("3b3e45", 0.95, 0.0),
    # --- metal, webbing, rope
    "steel": ("8d9199", 0.32, 0.85),
    "steel_dark": ("50545b", 0.4, 0.8),
    "alloy": ("b4b8bf", 0.35, 0.8),
    "anodised_red": ("b3261e", 0.35, 0.7),
    "anodised_blue": ("2561ad", 0.35, 0.7),
    "anodised_green": ("4c8c36", 0.35, 0.7),
    "harness_web": ("2b2e35", 0.9, 0.0),
    "harness_accent": ("4585bd", 0.85, 0.0),
    "sling_a": ("3f8f8a", 0.9, 0.0),
    "sling_b": ("d1c23c", 0.9, 0.0),
    "rope_main": ("2f9e6b", 0.92, 0.0),
    "rope_fleck": ("e4e04a", 0.92, 0.0),
    # --- axe, crampons
    "axe_head": ("7d828a", 0.3, 0.85),
    "axe_shaft": ("3a3e46", 0.4, 0.5),
    "axe_grip": ("c4461b", 0.85, 0.0),
    "crampon_metal": ("8b8f96", 0.35, 0.85),
    "crampon_plate": ("d65a1c", 0.55, 0.0),
    # --- skis, poles, board
    "ski_top": ("1f5fb8", 0.4, 0.0),
    "ski_graphic": ("e9ecef", 0.4, 0.0),
    "ski_base": ("17181b", 0.5, 0.0),
    "ski_edge": ("9a9ea5", 0.3, 0.85),
    "binding": ("c9ccd1", 0.35, 0.7),
    "binding_dark": ("1b1c1f", 0.6, 0.0),
    "board_top": ("dcb521", 0.42, 0.0),
    "board_graphic": ("20262e", 0.42, 0.0),
    "board_base": ("2b2d31", 0.5, 0.0),
    "pole_shaft": ("2f3e57", 0.35, 0.3),
    "pole_grip": ("25272c", 0.9, 0.0),
    # --- avalanche kit
    "airbag_balloon": ("e8541a", 0.55, 0.0),
    "airbag_handle": ("d11f1f", 0.6, 0.0),
    "shovel_blade": ("d4701c", 0.42, 0.3),
    "shovel_shaft": ("a7abb2", 0.35, 0.8),
    "probe_tube": ("b9bdc4", 0.35, 0.8),
    "beacon_body": ("e4b11c", 0.55, 0.0),
    "beacon_face": ("1a1b1f", 0.3, 0.0),
    # --- shelter, and finding the way
    "bivy_sack": ("c8431d", 0.7, 0.0),
    "bivy_mat": ("8b8f3c", 0.92, 0.0),
    "map_paper": ("e8e2cf", 0.95, 0.0),
    "map_print": ("8c7a4e", 0.95, 0.0),
    "map_green": ("8fae7e", 0.95, 0.0),
    "book_cover": ("7c2f22", 0.7, 0.0),
    "book_pages": ("e6dfcb", 0.95, 0.0),
    "compass_base": ("dfe6ea", 0.2, 0.0),
    "compass_dial": ("202226", 0.4, 0.0),
    "compass_needle": ("c92a1c", 0.5, 0.0),
    "watch_case": ("26282c", 0.4, 0.2),
    "watch_face": ("9fb3a0", 0.25, 0.0),
    "map_water": ("7da7c2", 0.95, 0.0),
}

SLOTS = list(PALETTE)
INDEX = {name: i for i, name in enumerate(SLOTS)}


def srgb(name):
    value = PALETTE[name][0]
    return tuple(int(value[i:i + 2], 16) / 255.0 for i in (0, 2, 4))


def texel(name):
    """Where a face of this colour points in the strip"""
    return ((INDEX[name] + 0.5) / len(SLOTS), 0.5)
