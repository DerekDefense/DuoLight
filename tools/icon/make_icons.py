#!/usr/bin/env python3
"""Writes the icon in each colour, in the format of Apple's Icon Composer:   tools/icon/make_icons.py
The colours are the same as in App/Shade.swift. Xcode makes the light, dark and tinted looks of the Home Screen from these files."""
import json, math, pathlib, shutil

APP = pathlib.Path(__file__).resolve().parents[2] / "App"
FIRST = "Sunset"                # the app's own icon. The others can be chosen in the app
#          light: top, bottom    dark: top, bottom
SHADES = {
    "Sunset":   ("#ffb25e", "#f03a70", "#65233a", "#1d0712"),
    "Blue":     ("#36b0ff", "#1450f0", "#13296a", "#040b26"),
    "Violet":   ("#b796ff", "#6531ee", "#33206f", "#0d0625"),
    "Mint":     ("#5fe3bd", "#07917f", "#0e4a44", "#031718"),
    "Graphite": ("#c9d0db", "#667182", "#343a46", "#0a0c10"),
    "Dusk":     ("#fbf3f4", "#dfe3f6", "#171a30", "#07080f"),
}
WARM, COOL = ("#ff8a4c", "#f0418c"), ("#5cc4ff", "#4a4ef0")      # Dusk has two colours, one for each half

def parts(c): return [int(c[i:i + 2], 16) / 255 for i in (1, 3, 5)]
def mix(a, b, t): return "#" + "".join(f"{round((x * (1 - t) + y * t) * 255):02x}" for x, y in zip(parts(a), parts(b)))
def says(c, alpha=1): return "extended-srgb:" + ",".join(f"{v:.5f}" for v in parts(c) + [alpha])
def fill(top, low=None, alpha=1): return {"solid": says(top, alpha)} if low is None else {"linear-gradient": [says(top, alpha), says(low, alpha)]}

def polygon(points, r):
    """A polygon with round corners, as an SVG path."""
    d = ""
    for i, (x, y) in enumerate(points):
        (ax, ay), (bx, by) = points[i - 1], points[(i + 1) % len(points)]
        la, lb = math.hypot(ax - x, ay - y), math.hypot(bx - x, by - y)
        ua, ub = ((ax - x) / la, (ay - y) / la), ((bx - x) / lb, (by - y) / lb)
        t = r / math.tan(math.acos(ua[0] * ub[0] + ua[1] * ub[1]) / 2)
        d += f"{'L' if d else 'M'}{x + ua[0] * t:.1f} {y + ua[1] * t:.1f}A{r} {r} 0 0 1 {x + ub[0] * t:.1f} {y + ub[1] * t:.1f}"
    return d + "Z"

# The two halves of an unfolded iPhone Duo, meeting at the fold, and a game on it
DRAWING = {
    "back": f'<path d="{polygon([(186, 334), (486, 258), (486, 766), (186, 690)], 40)}" fill="#fff"/>',
    "front": f'<path d="{polygon([(538, 258), (838, 334), (838, 690), (538, 766)], 40)}" fill="#fff"/>',
    "mark": f'<path d="{polygon([(612, 396), (794, 512), (612, 628)], 26)}" fill="#fff"/>',
}


def layer(name, light, dark):
    return {"fill-specializations": [{"value": light}, {"appearance": "dark", "value": dark}], "glass": True, "image-name": f"{name}.svg", "name": name}

def write(folder, shade):
    top, low, dark_top, dark_low = SHADES[shade]
    two = shade == "Dusk"
    back = (fill(*WARM), fill(*WARM)) if two else (fill("#ffffff", alpha=.62), fill(mix(top, low, .2), low, .8))
    front = (fill(*COOL), fill(*COOL)) if two else (fill("#ffffff", mix("#ffffff", top, .14), .96), fill(mix(top, "#ffffff", .65), mix(top, "#ffffff", .2)))
    mark = (fill("#ffffff"), fill("#ffffff")) if two else (fill(low), fill(dark_low))
    looks = {"back": back, "front": front, "mark": mark}
    glass = {"back": (.4, .5), "front": (.5, .3), "mark": (.4, None)}       # shadow, translucency
    groups = [{"layers": [layer(n, *looks[n])], "shadow": {"kind": "neutral", "opacity": glass[n][0]},
               "translucency": {"enabled": glass[n][1] is not None and not two, "value": glass[n][1] or .5}} for n in ("mark", "front", "back") if n in DRAWING]
    shutil.rmtree(folder, ignore_errors=True); (folder / "Assets").mkdir(parents=True)
    for name, body in DRAWING.items(): (folder / "Assets" / f"{name}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">{body}</svg>\n')
    (folder / "icon.json").write_text(json.dumps({
        "fill-specializations": [{"value": fill(top, low)}, {"appearance": "dark", "value": fill(dark_top, dark_low)}],
        "groups": groups, "supported-platforms": {"squares": ["iOS"]}}, indent=2) + "\n")

if __name__ == "__main__":
    for shade in SHADES: write(APP / ("AppIcon.icon" if shade == FIRST else f"Icon-{shade}.icon"), shade)

