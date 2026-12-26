"""The lightest clothes: a close-fitting soft shell with a stand collar and
dark stretch panels down the sides, and slim stretch trousers."""

import math

import numpy as np
from mathutils import Vector

import kit
import rig
from parts import clothes_shell as tailor
from parts.clothes_shell import LABEL, ZIP, band, cut_along, down_arm, down_leg, on_arm, on_body, on_leg, turned


def _width(z, rows):
    """A half-width looked up by height"""
    return float(np.interp(z, [r[0] for r in rows], [r[1] for r in rows]))


def side_panel(p):
    """Above 0 on the stretch panels: from the hem up the side, narrowest under
    the arm, and on down the inside of the sleeve"""
    x = abs(p.x)
    down = (Vector((x, p.y, p.z)) - rig.UPPER_ARM).dot(rig.ARM_DIRECTION)
    under = -1.0
    if down > 0.05 and x > 0.19:
        t = down / rig.UPPER_ARM_LENGTH
        middle = down_arm(min(t, 2.0))
        below = -(Vector((x, p.y, p.z)) - middle).dot(tailor.ARM_OUT)
        under = min(_width(t, [(0.1, 0.040), (0.6, 0.029), (1.1, 0.023), (1.9, 0.018)]) - abs(p.y - middle.y), below)
    body = -1.0
    if x > 0.10 and p.z < 1.37 and x < 0.215:
        body = _width(p.z, [(0.78, 0.060), (1.02, 0.078), (1.18, 0.062), (1.33, 0.040), (1.37, 0.034)]) - abs(p.y + 0.008)
    return max(under, body)


@kit.part("jacket_light", budget=4200)
def jacket_light(body):
    """Soft shell with a stand collar"""
    torso = kit.loft([
        kit.ring((0, -0.004, 0.740), 0.188, 0.126, 0.143),
        kit.ring((0, -0.004, 0.830), 0.188, 0.126, 0.144),
        kit.ring((0, -0.003, 0.900), 0.184, 0.118, 0.141),
        # Drawn in where a harness or a pack's belt goes
        kit.ring((0, 0.000, 0.985), 0.169, 0.120, 0.126),
        kit.ring((0, 0.000, 1.045), 0.164, 0.119, 0.121),
        kit.ring((0, 0.000, 1.110), 0.166, 0.123, 0.121),
        kit.ring((0, -0.002, 1.200), 0.173, 0.129, 0.124),
        kit.ring((0, -0.004, 1.290), 0.185, 0.133, 0.131, square=2.1),
        kit.ring((0, -0.008, 1.370), 0.190, 0.123, 0.134, square=2.1),
        kit.ring((0, -0.012, 1.425), 0.172, 0.102, 0.120),
        kit.ring((0, -0.012, 1.460), 0.120, 0.088, 0.098),
        # The collar
        kit.ring((0, -0.007, 1.478), 0.094, 0.0865, 0.089),
        kit.ring((0, -0.004, 1.495), 0.0875, 0.0865, 0.084),
        kit.ring((0, -0.004, 1.535), 0.0860, 0.0870, 0.0825),
        kit.ring((0, -0.004, 1.590), 0.0860, 0.0875, 0.0825),
    ], "torso")
    arm = tailor.sleeve([(-0.10, 0.053, 0.060), (0.12, 0.064, 0.068), (0.45, 0.056, 0.059), (0.80, 0.049, 0.052),
                         (1.00, 0.048, 0.053), (1.25, 0.050, 0.052), (1.60, 0.043, 0.045), (1.85, 0.037, 0.040),
                         (1.95, 0.036, 0.040), (2.03, 0.036, 0.041)])
    shoulder = kit.limb([(Vector((0.060, -0.014, 1.462)), 0.036, 0.062), (Vector((0.125, -0.016, 1.446)), 0.042, 0.070),
                         (Vector((0.190, -0.015, 1.420)), 0.052, 0.068)], 16, "shoulder", up=(0, 1, 0))
    fine = kit.fuse([torso, arm, kit.mirror(arm), shoulder, kit.mirror(shoulder)], "jacket_light", voxel=0.0065, rounds=4)
    side = [
        # Close-fitting: short pulls from the armpit, and soft ones at the waist
        ([on_body(60, 1.335), on_body(44, 1.318), on_body(28, 1.312)], 0.012, 0.005, "end"),
        ([on_body(64, 1.305), on_body(50, 1.262), on_body(36, 1.235)], 0.013, 0.006, "end"),
        ([on_body(118, 1.335), on_body(128, 1.300), on_body(138, 1.262)], 0.013, 0.005, "end"),
        ([on_body(30, 1.135), on_body(52, 1.118), on_body(76, 1.126)], 0.011, 0.005),
        ([on_body(60, 1.165), on_body(84, 1.150), on_body(110, 1.160)], 0.012, 0.005),
        ([on_body(40, 0.970), on_body(44, 0.920), on_body(46, 0.860)], 0.014, 0.005),
        ([on_body(128, 0.970), on_body(130, 0.915), on_body(134, 0.850)], 0.014, 0.006),
        ([on_arm(0.26, 330), on_arm(0.44, 10), on_arm(0.60, 50)], 0.011, 0.005),
        # The crook of the elbow
        ([on_arm(0.98, 350, 0.05), on_arm(0.90, 40, 0.05), on_arm(0.80, 85, 0.05)], 0.009, 0.007),
        ([on_arm(1.02, 10, 0.05), on_arm(0.93, 320, 0.05), on_arm(0.84, 270, 0.05)], 0.009, 0.007),
        ([on_arm(1.05, 345, 0.05), on_arm(1.13, 40, 0.05), on_arm(1.22, 95, 0.05)], 0.009, 0.006),
        ([on_arm(1.07, 15, 0.05), on_arm(1.16, 315, 0.05), on_arm(1.26, 260, 0.05)], 0.009, 0.006),
        # Long sleeves, pushed up a little
        ([on_arm(1.62, 300, 0.04), on_arm(1.68, 0, 0.04), on_arm(1.61, 70, 0.04)], 0.009, 0.005),
        ([on_arm(1.70, 80, 0.04), on_arm(1.77, 150, 0.04), on_arm(1.71, 220, 0.04)], 0.009, 0.005),
    ]
    tailor.draw_folds(fine, side + tailor.other_side(side, wander=0.006, seed=12), tailor.flat_front_and_back(0.012))
    kit.push(fine, lambda p, n: 0.0020 * kit.crumple(p, 0.10, 11))
    jacket = kit.copy(fine, "jacket_light")
    kit.reduce(jacket, 2900, keep_look=False)

    def cuff(p):
        """Drawn out over the back of the hand"""
        if abs(p.x) < 0.3:
            return -0.1
        q = Vector((abs(p.x), p.y, p.z)) - down_arm(1.86)
        return q.dot(rig.ARM_DIRECTION) + 0.20 * q.y

    def shoulder_panel(p):
        """Over the shoulder like a raglan sleeve, down to the middle of the upper arm"""
        x = abs(p.x)
        down = (Vector((x, p.y, p.z)) - rig.UPPER_ARM).dot(rig.ARM_DIRECTION)
        return min(p.z - 1.462 + 0.80 * (x - 0.075), 0.118 - down, math.hypot(x, p.y + 0.006) - 0.104)

    for line in (side_panel, cuff, shoulder_panel):
        cut_along(jacket, line)
    kit.paint(jacket, "jacket_main")
    kit.paint(jacket, "jacket_yoke", lambda c, n: shoulder_panel(c) > 0)
    kit.paint(jacket, "jacket_side", lambda c, n: side_panel(c) > 0)
    kit.paint(jacket, "jacket_trim", lambda c, n: cuff(c) > 0)
    neck = tailor.open_neck(jacket, lambda p: 1.550 - 0.006 * kit.ease(0.02, -0.07, p.y), "jacket_trim", "jacket_lining")
    hem = tailor.trim_hem(jacket, lambda p: 0.808 - 0.012 * kit.ease(0.05, -0.10, p.y), "jacket_trim", "jacket_lining", cord=0.3)
    kit.look_like(jacket, fine)

    under = kit.join([kit.copy(jacket), kit.copy(neck)], "under")
    pieces = [neck, hem]
    front = [(0, 0.2, 0.812), (0, 0.2, 0.90), (0, 0.2, 1.00), (0, 0.2, 1.10), (0, 0.2, 1.22), (0, 0.2, 1.34), (0, 0.15, 1.43),
             (0, 0.12, 1.49), (0, 0.10, 1.548)]
    wide_zip = [(-0.0085, -0.002), (-0.007, 0.0022), (0.007, 0.0022), (0.0085, -0.002)]
    pieces.append(band(front, wide_zip, "jacket_trim", under, steps=16, name="zip"))
    pieces.append(tailor.cord_lock(under, Vector((0, 0.12, 1.515)), hang=0.032))
    pocket = turned([on_body(10, 1.268), on_body(19, 1.256), on_body(28, 1.244)], -1)
    pieces.append(band(pocket, ZIP, "jacket_trim", under, steps=4, name="chest_pocket"))
    pieces.append(band([on_body(9, 1.338), on_body(18, 1.338)], LABEL, "jacket_mark", under, steps=3, name="mark"))
    for sign in (1, -1):
        # The edge of the slit for the thumb
        around = [math.radians(a) for a in range(0, 360, 45)]
        slit = [on_arm(1.950 + 0.060 * math.cos(a), 14 + 10 * math.sin(a), 0.045) for a in around]
        pieces.append(band(turned(slit, sign), [(-0.0025, -0.001), (0.0, 0.0022), (0.0025, -0.001)], "jacket_side", under,
                           closed=True, name="thumb_slit"))
    kit.remove(under)
    whole = tailor.wear(jacket, pieces, body, "jacket_light")
    kit.remove(fine)
    return whole


@kit.part("trousers_light", budget=2600)
def trousers_light(body):
    """Slim stretch trousers with shaped knees"""
    seat = kit.loft([
        kit.ring((0, 0.000, 0.808), 0.080, 0.066, 0.090),
        kit.ring((0, -0.002, 0.845), 0.154, 0.101, 0.126),
        kit.ring((0, -0.002, 0.910), 0.170, 0.106, 0.130),
        kit.ring((0, 0.000, 0.980), 0.156, 0.103, 0.115),
        kit.ring((0, 0.000, 1.040), 0.146, 0.100, 0.102),
    ], "seat")
    leg = kit.limb([
        (rig.UPPER_LEG + Vector((-0.012, -0.002, 0.030)), 0.081, 0.090, 0.103),
        (down_leg(0.12), 0.085, 0.090, 0.096),
        (down_leg(0.45), 0.074, 0.079, 0.080),
        (down_leg(0.80), 0.062, 0.067, 0.062),
        (down_leg(1.00), 0.060, 0.068, 0.058),
        (down_leg(1.25), 0.060, 0.058, 0.070),
        (down_leg(1.50), 0.066, 0.066, 0.071),
        (down_leg(1.72), 0.069, 0.069, 0.074),
        (down_leg(1.90), 0.070, 0.070, 0.075),
    ], 20, "leg", up=(0, 1, 0))
    inside = tailor.inner_thigh(0.053, 0.042)
    fine = kit.fuse([seat, leg, kit.mirror(leg), inside, kit.mirror(inside)], "trousers_light", voxel=0.0065, rounds=3)
    side = [
        ([(0.022, 0.09, 0.795), (0.080, 0.12, 0.745), (0.150, 0.06, 0.715)], 0.012, 0.006, "end"),
        ([(0.022, -0.08, 0.785), (0.080, -0.12, 0.725), (0.150, -0.06, 0.680)], 0.013, 0.007, "end"),
        # Darts either side of the knee, and the creases behind it
        ([on_leg(0.90, 40), on_leg(0.92, 75), on_leg(0.95, 110)], 0.008, -0.005),
        ([on_leg(1.00, 40), on_leg(1.00, 75), on_leg(1.00, 110)], 0.008, -0.005),
        ([on_leg(1.10, 40), on_leg(1.08, 75), on_leg(1.05, 110)], 0.008, -0.005),
        ([on_leg(0.90, 320), on_leg(0.92, 285), on_leg(0.95, 250)], 0.008, -0.005),
        ([on_leg(1.00, 320), on_leg(1.00, 285), on_leg(1.00, 250)], 0.008, -0.005),
        ([on_leg(1.10, 320), on_leg(1.08, 285), on_leg(1.05, 250)], 0.008, -0.005),
        ([on_leg(0.96, 235), on_leg(0.99, 180), on_leg(0.95, 125)], 0.009, 0.006),
        ([on_leg(1.05, 130), on_leg(1.08, 185), on_leg(1.05, 235)], 0.009, 0.006),
        # A little spare length over the boot
        ([on_leg(1.50, 330), on_leg(1.56, 30), on_leg(1.51, 95)], 0.011, 0.006),
        ([on_leg(1.55, 120), on_leg(1.61, 185), on_leg(1.55, 250)], 0.011, 0.006),
    ]
    tailor.draw_folds(fine, side + tailor.other_side(side, wander=0.005, seed=21))
    kit.push(fine, lambda p, n: 0.0018 * kit.crumple(p, 0.09, 14))
    kit.push(fine, lambda p, n: -0.008 * kit.ease(0.80, 0.85, p.z))
    trousers = kit.copy(fine, "trousers_light")
    kit.reduce(trousers, 1900, keep_look=False)

    def knee(p):
        angle, _ = tailor.off_leg(p)
        return 1.0 - (abs(p.z - 0.500) / 0.095) ** 3 - (abs(angle) / 58.0) ** 3 if p.z < 0.75 else -1.0

    cut_along(trousers, knee)
    kit.paint(trousers, "trousers_main")
    kit.paint(trousers, "trousers_panel", lambda c, n: knee(c) > 0)
    hems = [tailor.trim_hem(trousers, lambda p: 0.200, "trousers_panel", "trousers_panel", n=18, deep=0.05,
                            middle=(0.107 * sign, -0.005), across=0.095, cord=0.3) for sign in (1, -1)]
    kit.look_like(trousers, fine)
    # On the left thigh: the map's pocket is on the right one
    pocket = turned([on_leg(t, 62) for t in (0.34, 0.50, 0.66)], -1)
    pieces = [*hems, band(pocket, ZIP, "trousers_trim", trousers, steps=5, name="pocket")]
    whole = tailor.wear(trousers, pieces, body, "trousers_light", only=tailor.TROUSER_BONES)
    kit.remove(fine)
    return whole
