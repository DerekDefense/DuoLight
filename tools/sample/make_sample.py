#!/usr/bin/env python3
"""Renders the sample scene and encodes it for the app.   make_sample.py OUT_FOLDER [--still FILE.png]
Needs moderngl, Pillow and numpy, an EGL driver (software is fine), and ffmpeg with x265."""
import json, pathlib, re, subprocess, sys, tempfile
import moderngl, numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H, FPS, FRAMES = 2670, 1878, 60, 120
here = pathlib.Path(__file__).parent
gl = moderngl.create_standalone_context(backend="egl", require=330)

def words():
    lines = ["NIGHT HARBOUR", "CINEMA ORION", "OPEN LATE", "thin pink letters 0123456789", "small blue print, every stroke one pixel"]
    image = Image.new("L", (2048, 8 * 256))
    draw = ImageDraw.Draw(image)
    for i, line in enumerate(lines):
        path = "/usr/share/fonts/truetype/dejavu/DejaVuSans%s.ttf" % ("-Bold" if i < 3 else "")
        size = 300
        while draw.textbbox((0, 0), line, font=ImageFont.truetype(path, size))[2] > 2000: size -= 4
        font = ImageFont.truetype(path, size); box = draw.textbbox((0, 0), line, font=font)
        strip = Image.new("L", (box[2] + 4, box[3] - box[1] + 8)); ImageDraw.Draw(strip).text((2, 4 - box[1]), line, 255, font=font)
        image.paste(strip.resize((2048, 256), Image.LANCZOS), (0, i * 256))
    t = gl.texture(image.size, 1, image.tobytes()); t.build_mipmaps(); t.anisotropy = 8
    return t

def overlay():
    """What games lay over their picture: a map with lines of one pixel, and small print. Here full colour shows most."""
    S = 420
    rng = np.random.default_rng(7); image = Image.new("RGBA", (S, S), (4, 6, 14, 235)); draw = ImageDraw.Draw(image); draw.fontmode = "1"
    red, blue, green, pink, amber = (255, 24, 24, 255), (40, 70, 255, 255), (20, 230, 70, 255), (255, 40, 200, 255), (255, 170, 30, 255)
    for i in range(14):      # depths of the harbour
        y = 250 + i * 12; draw.line([(x, y + 9 * np.sin(x / 31 + i * .7) + 4 * np.sin(x / 11 + i)) for x in range(0, S, 3)], blue, 1)
    for x in range(18, S, 26): draw.line([(x, 0), (x + 24, 236)], red if x // 26 % 3 else amber, 1)
    for y in range(16, 236, 22): draw.line([(0, y), (S, y - 10)], red if y // 22 % 3 else amber, 1)
    route = [(60, 400), (92, 330), (150, 300), (170, 236), (182, 180), (260, 172), (268, 96), (352, 88)]
    draw.line(route, pink, 3); draw.ellipse((344, 80, 360, 96), outline=pink); draw.regular_polygon((60, 400, 9), 3, fill=green)
    font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 17)
    for at, text, colour in [((20, 60), "Orion Street", blue), ((196, 128), "Night Harbour 0.4 km", red), ((30, 204), "Pier 7", green), ((196, 268), "depth 12 m, 14 m, 18 m", pink), ((150, 372), "ferry 23:40, 23:55, 00:10", red)]:
        box = draw.textbbox(at, text, font=font); draw.rectangle((box[0] - 4, box[1] - 3, box[2] + 4, box[3] + 3), fill=(4, 6, 14, 255)); draw.text(at, text, colour, font=font)
    draw.rectangle((0, 0, S - 1, S - 1), outline=(150, 160, 190, 255), width=2)
    return gl.texture(image.size, 4, image.transpose(Image.FLIP_TOP_BOTTOM).tobytes())

program = gl.program(vertex_shader="#version 330\nin vec2 p; out vec2 uv; void main(){uv=p*.5+.5;gl_Position=vec4(p,0,1);}", fragment_shader=(here / "scene.glsl").read_text())
quad = gl.simple_vertex_array(program, gl.buffer(np.array([-1, -1, 3, -1, -1, 3], "f4")), "p")
target = gl.framebuffer([gl.texture((W, H), 4, dtype="f2")])
words().use(0); program["words"] = 0; program["R"] = (W, H); chart = overlay(); chart.filter = (gl.NEAREST, gl.NEAREST); chart.use(1); program["chart"] = 1

def frame(t):
    target.use(); program["T"] = t; quad.render()
    data = np.frombuffer(target.read(components=3, dtype="f2"), "f2").reshape(H, W, 3)[::-1]
    return np.clip(data, 0, 1)

if "--still" in sys.argv:
    e = frame(0.1).astype("f4"); p = e ** (1 / 78.84375)
    nits = (np.maximum(p - .8359375, 0) / (18.8515625 - 18.6875 * p)) ** (1 / .1593017578125) * 10000
    lin = np.maximum(nits / 203, 0); grey = lin @ np.array([.2627, .6780, .0593], "f4")
    lin *= (np.where(grey > .7, .7 + .3 * (1 - np.exp(-(grey - .7) / .6)), grey) / np.maximum(grey, 1e-6))[..., None]
    sdr = np.clip(lin @ np.array([[1.6605, -.1246, -.0182], [-.5876, 1.1329, -.1006], [-.0728, -.0083, 1.1187]], "f4"), 0, 1)
    Image.fromarray((sdr ** (1 / 2.2) * 255).astype("u1")).save(sys.argv[sys.argv.index("--still") + 1]); sys.exit()

out = pathlib.Path(sys.argv[1]); out.mkdir(exist_ok=True)
stream = pathlib.Path(tempfile.mkdtemp()) / "sample.hevc"
x265 = "crf=19:vbv-maxrate=60000:vbv-bufsize=30000:bframes=0:ref=1:slices=1:keyint=-1:scenecut=0:info=0:aud=0:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:range=limited:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,200:hdr10=1:repeat-headers=1:log-level=error"
encoder = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "gbrpf32le", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
    "-vf", "scale=out_color_matrix=bt2020:out_range=tv:flags=accurate_rnd+full_chroma_int,format=yuv444p10le",
    "-c:v", "libx265", "-preset", "medium", "-profile:v", "main444-10", "-x265-params", x265, "-f", "hevc", str(stream)], stdin=subprocess.PIPE)
for n in range(FRAMES):
    data = frame(n / FRAMES).astype("<f4")
    for c in (1, 2, 0): encoder.stdin.write(data[:, :, c].tobytes())
encoder.stdin.close(); assert encoder.wait() == 0

data = stream.read_bytes(); sets, frames, body = [], [], bytearray()
for unit in re.split(b"\0\0\0?\1", data)[1:]:
    unit = unit.rstrip(b"\0"); kind = unit[0] >> 1 & 63
    if kind in (32, 33, 34): sets.append(unit.hex()) if len(sets) < 3 else None
    elif kind < 32: body += len(unit).to_bytes(4, "big") + unit; frames.append(4 + len(unit))
assert len(frames) == FRAMES, len(frames)
(out / "sample.clip").write_bytes(body)
index = out / "index.json"; known = json.loads(index.read_text()) if index.exists() else {}
known["sample"] = dict(file="sample.clip", bits=10, fullColour=True, fps=FPS, megabits=round(len(body) * 8 * FPS / FRAMES / 1e6), parameterSets=sets, frameSizes=frames)
index.write_text(json.dumps(known, indent=1)); print(len(body), "bytes,", known["sample"]["megabits"], "Mbps")
