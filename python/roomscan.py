#!/usr/bin/env python3
"""
roomscan – analyser en romskanning (fra iPhone-appen, RoomPlan) for høyttalerplassering.

Tåler åpne løsninger: der det er en åpning (eller ingen vegg innen rekkevidde) regnes
retningen som åpen, og det gis ingen veggrefleks/rom-modus i den retningen.

Skanne-JSON (skrives av appen, plan sett ovenfra, meter):
{
  "version": 1, "height": 2.5,
  "walls":    [[x1, z1, x2, z2], ...],     # også vinduer og lukkede dører regnes som vegg
  "openings": [[x1, z1, x2, z2], ...],     # åpninger og åpne dører
  "objects":  [{"category": "sofa", "x": 0, "z": 0, "width": 2, "depth": 0.9, "yaw": 0}, ...],
  "markers":  {"left": [x, z], "right": [x, z], "listener": [x, z]}
}

Bruk:  python3 roomscan.py rom.json [--left X Z --right X Z --listener X Z]
Samme algoritme som Swift-kjernen (RoomGeometry.swift).
"""
from __future__ import annotations

import argparse
import json
import math
import sys

C = 343.0
OPEN_RANGE = 15.0     # ingen vegg innen dette i en retning = åpen
SBIR_RANGE = 4.0      # refleks fra vegger lenger unna enn dette spiller liten rolle (< 21 Hz)
SAME_HIT = 0.05       # åpning innen 5 cm av veggtreff = åpningen gjelder (RoomPlan legger åpninger i veggen)


def _sub(a, b): return (a[0] - b[0], a[1] - b[1])
def _add(a, b): return (a[0] + b[0], a[1] + b[1])
def _mul(a, s): return (a[0] * s, a[1] * s)
def _dot(a, b): return a[0] * b[0] + a[1] * b[1]
def _cross(a, b): return a[0] * b[1] - a[1] * b[0]
def _len(a): return math.hypot(a[0], a[1])
def _norm(a):
    n = _len(a)
    return (a[0] / n, a[1] / n) if n > 1e-9 else (0.0, 0.0)


def normalize(scan: dict) -> dict:
    """Godtar både kompakt format ([x1,z1,x2,z2]) og appens Swift/Codable-format ({"a":{"x","z"},...})."""
    def seg(s):
        return [s["a"]["x"], s["a"]["z"], s["b"]["x"], s["b"]["z"]] if isinstance(s, dict) else list(s)

    def pt(p):
        return [p["x"], p["z"]] if isinstance(p, dict) else list(p)
    out = dict(scan)
    out["walls"] = [seg(s) for s in scan.get("walls", [])]
    out["openings"] = [seg(s) for s in scan.get("openings", [])]
    objs = []
    for o in scan.get("objects", []):
        o = dict(o)
        if "center" in o:
            o["x"], o["z"] = o["center"]["x"], o["center"]["z"]
        objs.append(o)
    out["objects"] = objs
    if scan.get("markers"):
        out["markers"] = {k: pt(v) for k, v in scan["markers"].items()}
    return out


def ray_segment(o, d, seg):
    """Avstand langs strålen o + t·d (d normalisert) til linjestykket, eller None."""
    p, q = (seg[0], seg[1]), (seg[2], seg[3])
    e = _sub(q, p)
    den = _cross(d, e)
    if abs(den) < 1e-12:
        return None
    w = _sub(p, o)
    t = _cross(w, e) / den
    u = _cross(w, d) / den
    if t > 1e-6 and -1e-6 <= u <= 1 + 1e-6:
        return t
    return None


def cast(scan, o, d, max_range=OPEN_RANGE):
    """
    Returnerer (avstand, "wall"|"open") for første treff i retning d.
    "open": åpning truffet først (eller samtidig som veggen), eller ingenting innen max_range.
    """
    d = _norm(d)
    tw = min((t for s in scan.get("walls", []) if (t := ray_segment(o, d, s)) is not None), default=None)
    to = min((t for s in scan.get("openings", []) if (t := ray_segment(o, d, s)) is not None), default=None)
    if tw is None or tw > max_range:
        return (to if to is not None and to <= max_range else max_range), "open"
    if to is not None and to <= tw + SAME_HIT:
        return to, "open"
    return tw, "wall"


def principal_angle(scan) -> float:
    """Rommets hovedretning (radianer, 0..π/2): lengdevektet median av veggvinkler mod 90°."""
    items = []
    for x1, z1, x2, z2 in scan.get("walls", []):
        L = math.hypot(x2 - x1, z2 - z1)
        if L > 0.3:
            items.append((math.atan2(z2 - z1, x2 - x1) % (math.pi / 2), L))
    if not items:
        return 0.0
    # sirkulært middel på 90°-periode (vinkel ×4)
    s = sum(L * math.sin(4 * a) for a, L in items)
    c = sum(L * math.cos(4 * a) for a, L in items)
    return (math.atan2(s, c) / 4) % (math.pi / 2)


def default_markers(scan) -> dict:
    """Startgjetning: lytter midt i sofaen, høyttalere TV-bredde/2 + 0,4 m (minst 1 m) til hver side av TV-en, ellers midt i rommet."""
    objs = scan.get("objects", [])
    xs = [v for s in scan.get("walls", []) for v in (s[0], s[2])] or [0.0]
    zs = [v for s in scan.get("walls", []) for v in (s[1], s[3])] or [0.0]
    mid = ((min(xs) + max(xs)) / 2, (min(zs) + max(zs)) / 2)
    sofa = next((o for o in objs if o["category"] == "sofa"), None)
    tv = next((o for o in objs if o["category"] == "television"), None)
    listener = (sofa["x"], sofa["z"]) if sofa else mid
    if tv:
        c = (tv["x"], tv["z"])
        side = (math.cos(tv.get("yaw", 0.0)), math.sin(tv.get("yaw", 0.0)))
        half = max(1.0, tv["width"] / 2 + 0.4)
        left, right = _sub(c, _mul(side, half)), _add(c, _mul(side, half))
        # flytt 0,3 m ut fra veggen mot lytteren
        toward = _norm(_sub(listener, c))
        left, right = _add(left, _mul(toward, 0.3)), _add(right, _mul(toward, 0.3))
    else:
        fwd = (0.0, -2.5)
        left, right = _add(listener, (-1.2, fwd[1])), _add(listener, (1.2, fwd[1]))
    return {"left": list(left), "right": list(right), "listener": list(listener)}


def analyze(scan, markers=None) -> dict:
    m = markers or scan.get("markers") or default_markers(scan)
    L, R, P = tuple(m["left"]), tuple(m["right"]), tuple(m["listener"])
    mid = _mul(_add(L, R), 0.5)
    back = _norm(_sub(mid, P))           # fra lytter mot høyttalerne = "fremover"
    across = _norm(_sub(R, L))           # fra venstre mot høyttaler høyre
    out = {"markers": {"left": list(L), "right": list(R), "listener": list(P)}}

    def wall_info(o, d):
        dist, kind = cast(scan, o, d)
        if kind == "wall" and dist > SBIR_RANGE:
            kind = "far"      # vegg langt unna (typisk i åpen stue): ingen merkbar refleks
        return {"distance": dist, "kind": kind}

    # Veggavstander (bak høyttaler, utenfor høyttaler, bak lytter)
    out["left_front"] = wall_info(L, back)
    out["right_front"] = wall_info(R, back)
    out["left_side"] = wall_info(L, _mul(across, -1))
    out["right_side"] = wall_info(R, across)
    out["listener_back"] = wall_info(P, _mul(back, -1))

    # Rommål langs hovedaksene gjennom lytteplassen
    a = principal_angle(scan)
    ax1 = (math.cos(a), math.sin(a))
    ax2 = (-math.sin(a), math.cos(a))
    # "lengde" = aksen som ligger nærmest lytteretningen
    if abs(_dot(ax1, back)) < abs(_dot(ax2, back)):
        ax1, ax2 = ax2, ax1
    dims = {}
    for name, ax in (("length", ax1), ("width", ax2)):
        d1, k1 = cast(scan, P, ax)
        d2, k2 = cast(scan, P, _mul(ax, -1))
        dims[name] = {"size": d1 + d2 if k1 == k2 == "wall" else None,
                      "open": k1 == "open" or k2 == "open",
                      "position": d2 / (d1 + d2) if k1 == k2 == "wall" else None}
    dims["height"] = {"size": scan.get("height"), "open": False, "position": None}
    out["dims"] = dims

    # Stereotrekant
    dl, dr = _len(_sub(P, L)), _len(_sub(P, R))
    spacing = _len(_sub(R, L))
    cosang = (dl * dl + dr * dr - spacing * spacing) / (2 * dl * dr)
    out["stereo"] = {"spacing": spacing, "dist_left": dl, "dist_right": dr,
                     "angle_deg": math.degrees(math.acos(max(-1, min(1, cosang))))}
    out["advice"] = advice(out)
    return out


def _null(d): return C / (4 * d)


def advice(r) -> list[str]:
    tips = []
    st = r["stereo"]
    diff = st["dist_left"] - st["dist_right"]
    if abs(diff) > 0.03:
        near = "venstre" if diff < 0 else "høyre"
        tips.append(f"Lytteplassen er {abs(diff)*100:.0f} cm nærmere {near} høyttaler. Flytt deg ca. "
                    f"{abs(diff)*50:.0f} cm mot den andre siden (eller flytt {near} høyttaler bakover) for riktig stereobilde.")
    ang = st["angle_deg"]
    if ang < 45:
        tips.append(f"Vinkelen mellom høyttalerne sett fra lytteplassen er {ang:.0f}°. 50–60° gir bredere stereobilde: "
                    "sett høyttalerne lenger fra hverandre eller sitt nærmere.")
    elif ang > 70:
        tips.append(f"Vinkelen mellom høyttalerne er {ang:.0f}°. Over ca. 65° kan midten bli tynn: "
                    "sett dem nærmere hverandre eller sitt lenger unna.")

    for side in ("left", "right"):
        f = r[f"{side}_front"]
        name = "Venstre" if side == "left" else "Høyre"
        if f["kind"] == "wall" and f["distance"] <= SBIR_RANGE:
            hz = _null(f["distance"])
            line = f"{name} høyttaler står {f['distance']:.2f} m fra veggen bak: hakk rundt {hz:.0f} Hz."
            if 60 < hz < 250:
                line += f" Prøv ≤ 0,3 m (hakket over {_null(0.3):.0f} Hz) eller ≥ 1,2 m (ned til {_null(1.2):.0f} Hz)."
            tips.append(line)
        else:
            tips.append(f"{name} høyttaler har åpent rom bak seg – ingen veggrefleks der, men også mindre bass fra veggen.")

    ls, rs = r["left_side"], r["right_side"]
    if (ls["kind"] == "wall") != (rs["kind"] == "wall"):
        wall_side = "venstre" if ls["kind"] == "wall" else "høyre"
        tips.append(f"Bare {wall_side} høyttaler har vegg ved siden (den andre siden er åpen). Det gir ofte mer bass "
                    f"på {wall_side} side. Kjør balansesjekken, og vurder å flytte oppsettet så begge sider blir like.")
    elif ls["kind"] == rs["kind"] == "wall" and abs(ls["distance"] - rs["distance"]) > 0.3:
        tips.append(f"Avstanden til sideveggene er ulik ({ls['distance']:.2f} / {rs['distance']:.2f} m). "
                    "Mer symmetri gir jevnere bass og stereobilde.")
    for side, s, fr in (("venstre", ls, r["left_front"]), ("høyre", rs, r["right_front"])):
        if s["kind"] == fr["kind"] == "wall" and abs(s["distance"] - fr["distance"]) < 0.15 and s["distance"] < SBIR_RANGE:
            tips.append(f"{side.capitalize()} høyttaler har nesten lik avstand til bak- og sidevegg – hakkene forsterker "
                        "hverandre. Gjør avstandene ulike.")

    lb = r["listener_back"]
    if lb["kind"] == "wall" and lb["distance"] < 1.5:
        tips.append(f"Hodet er {lb['distance']:.2f} m fra veggen bak: hakk rundt {_null(lb['distance']):.0f} Hz"
                    + (" – gjerne ≤ 0,3 m eller ≥ 1,2 m fra veggen." if lb["distance"] > 0.35 else ". Så nær veggen gir det mer bass i stedet."))

    d = r["dims"]
    for key, label in (("length", "lengderetningen"), ("width", "bredderetningen")):
        dd = d[key]
        if dd["open"]:
            tips.append(f"Rommet er åpent i {label}: modiene blir svakere og mer utydelige der – en fordel for jevn bass.")
        elif dd["size"]:
            f1 = C / (2 * dd["size"])
            line = f"Første modus i {label}: {f1:.0f} Hz ({dd['size']:.1f} m)."
            if key == "length" and dd["position"] is not None and 0.42 < dd["position"] < 0.58:
                line += " Du sitter nær midten – der er hakket fra denne modusen dypest. Prøv rundt 38 % fra en vegg."
            tips.append(line)
    return tips


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("scan")
    p.add_argument("--left", nargs=2, type=float)
    p.add_argument("--right", nargs=2, type=float)
    p.add_argument("--listener", nargs=2, type=float)
    a = p.parse_args(argv)
    with open(a.scan, encoding="utf-8") as fh:
        scan = normalize(json.load(fh))
    markers = None
    if a.left or a.right or a.listener:
        base = scan.get("markers") or default_markers(scan)
        markers = {"left": a.left or base["left"], "right": a.right or base["right"],
                   "listener": a.listener or base["listener"]}
    r = analyze(scan, markers)

    def fmt(w):
        return {"open": "åpent", "far": f"{w['distance']:.1f} m (langt unna)"}.get(w["kind"], f"{w['distance']:.2f} m")
    print("Avstander:")
    print(f"  Venstre høyttaler – vegg bak: {fmt(r['left_front'])}, side: {fmt(r['left_side'])}")
    print(f"  Høyre høyttaler   – vegg bak: {fmt(r['right_front'])}, side: {fmt(r['right_side'])}")
    print(f"  Lytter – vegg bak: {fmt(r['listener_back'])}")
    d = r["dims"]
    show = lambda x: "åpent" if x["open"] else (f"{x['size']:.2f} m" if x["size"] else "?")
    print(f"Rom gjennom lytteplassen: lengde {show(d['length'])}, bredde {show(d['width'])}, høyde {show(d['height'])}")
    st = r["stereo"]
    print(f"Stereo: {st['spacing']:.2f} m mellom høyttalerne, {st['dist_left']:.2f}/{st['dist_right']:.2f} m til lytter, {st['angle_deg']:.0f}°")
    print("\nRåd:")
    for t in r["advice"]:
        print("  - " + t)


if __name__ == "__main__":
    main()
