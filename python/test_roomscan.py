#!/usr/bin/env python3
"""Syntetisk åpen stue (rotert 17°) for å teste roomscan."""
import json, math, os, sys, tempfile
sys.path.insert(0, os.path.dirname(__file__))
import roomscan as RS

ROT = math.radians(17)
def r(x, z):
    return (x * math.cos(ROT) - z * math.sin(ROT), x * math.sin(ROT) + z * math.cos(ROT))
def seg(a, b):
    (x1, z1), (x2, z2) = r(*a), r(*b)
    return [x1, z1, x2, z2]

# Stue + kjøkken 9 x 5 m. Frontvegg z=0, venstre vegg x=0, kjøkkenvegg x=9.
# Bakvegg z=5 med 1,6 m bred åpning mot gang fra x=1.4 til 3.0 (rett bak lytteren).
scan = {
    "version": 1, "height": 2.5,
    "walls": [seg((0, 0), (9, 0)), seg((0, 0), (0, 5)), seg((9, 0), (9, 5)),
              seg((0, 5), (9, 5))],              # RoomPlan: veggen går også over åpningen
    "openings": [seg((1.4, 5), (3.0, 5))],
    "objects": [{"category": "sofa", "x": r(2.2, 3.4)[0], "z": r(2.2, 3.4)[1], "width": 2.2, "depth": 0.9, "yaw": ROT},
                {"category": "television", "x": r(2.2, 0.2)[0], "z": r(2.2, 0.2)[1], "width": 1.4, "depth": 0.1, "yaw": ROT}],
}
markers = {"left": list(r(1.2, 0.5)), "right": list(r(3.3, 0.5)), "listener": list(r(2.2, 3.2))}

res = RS.analyze(scan, markers)
ok = lambda c, msg: print(("OK  " if c else "FEIL") + " " + msg) or c
checks = [
    ok(abs(math.degrees(RS.principal_angle(scan)) - 17) < 0.5, f"hovedretning {math.degrees(RS.principal_angle(scan)):.1f}° (17)"),
    ok(res["left_front"]["kind"] == "wall" and abs(res["left_front"]["distance"] - 0.5) < 0.05, f"venstre bak {res['left_front']}"),
    ok(res["left_side"]["kind"] == "wall" and abs(res["left_side"]["distance"] - 1.2) < 0.1, f"venstre side {res['left_side']}"),
    ok(res["right_side"]["kind"] == "far", f"høyre side åpen mot kjøkken {res['right_side']}"),
    ok(res["listener_back"]["kind"] == "open", f"bak lytter er åpning {res['listener_back']}"),
    ok(res["dims"]["length"]["open"], "lengderetning åpen (åpning bak)"),
    ok(res["dims"]["width"]["size"] and abs(res["dims"]["width"]["size"] - 9) < 0.1, f"bredde {res['dims']['width']}"),
    ok(any("Bare venstre" in t for t in res["advice"]), "råd om asymmetri"),
]
# Lukket variant: uten åpning
scan2 = dict(scan, openings=[])
res2 = RS.analyze(scan2, markers)
checks += [
    ok(res2["listener_back"]["kind"] == "wall" and abs(res2["listener_back"]["distance"] - 1.8) < 0.1, f"lukket: bak lytter {res2['listener_back']}"),
    ok(abs(res2["dims"]["length"]["size"] - 5) < 0.1, f"lukket: lengde {res2['dims']['length']}"),
]
# Standardmarkører fra sofa/TV
dm = RS.default_markers(scan)
lis = dm["listener"]
checks.append(ok(math.dist(lis, r(2.2, 3.4)) < 0.01, "lytter-gjetning = sofa"))
checks.append(ok(abs(math.dist(dm["left"], dm["right"]) - 2.2) < 0.05, f"høyttaler-gjetning TV-bredde/2 + 0,4 m til hver side ({math.dist(dm['left'], dm['right']):.2f} m)"))

# Appens format (Swift Codable) skal gi samme svar
P = lambda xz: {"x": xz[0], "z": xz[1]}
swift_fmt = {"version": 1, "height": 2.5,
             "walls": [{"a": P(s[:2]), "b": P(s[2:])} for s in scan["walls"]],
             "openings": [{"a": P(s[:2]), "b": P(s[2:])} for s in scan["openings"]],
             "objects": [{"category": o["category"], "center": P((o["x"], o["z"])), "width": o["width"],
                          "depth": o["depth"], "yaw": o["yaw"]} for o in scan["objects"]],
             "markers": {k: P(v) for k, v in markers.items()}}
res3 = RS.analyze(RS.normalize(swift_fmt))
checks.append(ok(res3["advice"] == res["advice"], "appens JSON-format gir samme råd"))

p = os.path.join(tempfile.mkdtemp(), "rom.json")
json.dump(dict(scan, markers=markers), open(p, "w"))
RS.main([p])
assert all(checks), "noen sjekker feilet"
print("Alle romskanningstester OK")
