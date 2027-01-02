#!/usr/bin/env python3
"""Makes video clips of a set bitrate. The app has one, to ask a device whether it decodes 4:4:4. Needs numpy and an ffmpeg with libx265.

    python3 make_speed_clips.py FOLDER

Every clip is one keyframe and three ordinary frames of a moving, detailed picture. All frames in
a clip are about the same size, as they are in a game stream, and that size is what one frame gets
at 120 frames a second and the clip's bitrate. The app plays a clip round and round.
"""
import concurrent.futures, json, math, pathlib, subprocess, sys, tempfile
import numpy as np

WIDTH, HEIGHT, FRAMES, FPS = 2752, 2064, 4, 120  # the iPad Pro 13-inch screen; the open Duo is a little smaller
MBPS = [150]
FORMATS = {  # name: (chroma, bits, ffmpeg pixel format, x265 profile)
    "420-8": ("4:2:0", 8, "yuv420p", "main"),
    "420-10": ("4:2:0", 10, "yuv420p10le", "main10"),
    "444-8": ("4:4:4", 8, "yuv444p", "main444-8"),
    "444-10": ("4:4:4", 10, "yuv444p10le", "main444-10"),
}


def texture(rng, height, width):
    """Clouds of colour with detail at every size, values 0 to 1."""
    total, weight, out = 0.0, 1.0, np.zeros((height, width, 3), np.float32)
    for cell in (256, 128, 64, 32, 16, 8, 4, 2):
        h, w = height // cell + 2, width // cell + 2
        grid = rng.random((h, w, 3), np.float32)
        y, x = np.arange(height) / cell, np.arange(width) / cell
        y0, x0 = y.astype(int), x.astype(int)
        fy, fx = (y - y0)[:, None, None].astype(np.float32), (x - x0)[None, :, None].astype(np.float32)
        top = grid[y0][:, x0] * (1 - fx) + grid[y0][:, x0 + 1] * fx
        bottom = grid[y0 + 1][:, x0] * (1 - fx) + grid[y0 + 1][:, x0 + 1] * fx
        out += weight * (top * (1 - fy) + bottom * fy)
        total += weight
        weight *= 0.72
    return np.clip((out / total - 0.5) * 2.2 + 0.5, 0, 1)


def make_source(path):
    """A camera sliding over a landscape, with sharp-edged things crossing it and a little film grain."""
    rng = np.random.default_rng(7)
    ground = texture(rng, HEIGHT + 64, WIDTH + 64)
    things = [(texture(rng, 360, 360), rng.integers(0, HEIGHT - 460), rng.integers(100, WIDTH - 560),
               rng.integers(-24, 25), rng.integers(-24, 25)) for _ in range(14)]
    with open(path, "wb") as f:
        for n in range(FRAMES):
            picture = ground[3 * n:3 * n + HEIGHT, 7 * n:7 * n + WIDTH].copy()
            for pixels, y, x, dy, dx in things:
                y, x = y + 24 * 3 + dy * n - 72, x + dx * n
                y = max(0, y)
                picture[y:y + 360, x:x + 360] = pixels
            picture += rng.normal(0, 0.012, picture.shape).astype(np.float32)
            f.write((np.clip(picture, 0, 1) * 65535).astype("<u2").tobytes())


def convert(source, pixel_format, path):
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb48le", "-s", f"{WIDTH}x{HEIGHT}",
                    "-r", str(FPS), "-i", source, "-vf", "scale=out_color_matrix=bt709:out_range=tv:flags=accurate_rnd+full_chroma_int",
                    "-pix_fmt", pixel_format, "-f", "rawvideo", path], check=True)


def encode(raw, pixel_format, profile, key, rest, count, folder):
    """Encodes a keyframe with one quantiser and the frames after it with another. Returns the parameter sets and the frames, as NAL units."""
    out = folder / "out.hevc"
    # Like a PC's graphics card: no B-frames, one reference, one slice, and nothing that lets a decoder split a frame up.
    options = (f"qp={rest}:ipratio={2 ** ((rest - key) / 6):.4f}:bframes=0:ref=1:slices=1:wpp=0:ctu=32:keyint=-1:scenecut=0:aq-mode=0:"
               "cutree=0:rc-lookahead=0:frame-threads=1:pools=none:info=0:aud=0:hrd=0:"
               "colorprim=bt709:transfer=bt709:colormatrix=bt709:range=limited:log-level=error")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", pixel_format, "-s", f"{WIDTH}x{HEIGHT}", "-r", str(FPS),
                    "-i", raw, "-frames:v", str(count), "-c:v", "libx265", "-preset", "veryfast", "-profile:v", profile,
                    "-x265-params", options, "-f", "hevc", out], check=True)
    sets, frames = [], []
    for unit in out.read_bytes().split(b"\0\0\1")[1:]:
        unit = unit.rstrip(b"\0")
        kind = (unit[0] >> 1) & 63
        if kind in (32, 33, 34):
            sets.append(unit)
        elif kind < 32:
            assert unit[2] & 0x80, "a frame has more than one slice"
            frames.append(unit)
    assert len(sets) == 3 and len(frames) == count, (len(sets), len(frames))
    return sets, frames


def find_quantiser(size_at, target, guess):
    """The quantiser whose frames come closest to the target size, starting from a guess."""
    sizes, low, high = {}, -1, 52  # too big at low, too small at high
    while high - low > 1:
        guess = min(high - 1, max(low + 1, guess))
        sizes[guess] = size_at(guess)
        if sizes[guess] > target:
            low = guess
        else:
            high = guess
        if low in sizes and high in sizes:  # a straight line between the two
            share = math.log(sizes[low] / target) / math.log(sizes[low] / sizes[high])
            guess = round(low + share * (high - low))
        else:
            guess += 3 if low == guess else -3
    return min(sizes, key=lambda q: abs(sizes[q] / target - 1))


def plane_sums(sets, frames, pixel_format, chroma):
    """Adds up the pixels of the last frame, plane by plane. HEVC decoding is exact, so every correct decoder gets these numbers."""
    stream = b"".join(b"\0\0\0\1" + unit for unit in sets + frames)
    data = subprocess.run(["ffmpeg", "-v", "error", "-f", "hevc", "-i", "-", "-pix_fmt", pixel_format, "-f", "rawvideo", "-"],
                          input=stream, stdout=subprocess.PIPE, check=True).stdout
    pixels = np.frombuffer(data, "<u2" if pixel_format.endswith("le") else "u1")
    luma = WIDTH * HEIGHT
    colour = luma if chroma == "4:4:4" else luma // 4
    assert pixels.size == len(frames) * (luma + 2 * colour), pixels.size
    last = pixels[-(luma + 2 * colour):]
    return [int(part.sum(dtype=np.int64)) for part in (last[:luma], last[luma:luma + colour], last[luma + colour:])]


def make_format(name, source, out):
    """All the clips of one format."""
    chroma, bits, pixel_format, profile = FORMATS[name]
    clips, key, rest = [], 30, 30
    with tempfile.TemporaryDirectory() as t:
        folder = pathlib.Path(t)
        raw = folder / "source.yuv"
        convert(source, pixel_format, raw)

        def sizes(key, rest, count):
            return [len(f) for f in encode(raw, pixel_format, profile, key, rest, count, folder)[1]]

        for mbps in MBPS:
            target = mbps * 1e6 / 8 / FPS
            key = find_quantiser(lambda q: sizes(q, q, 1)[0], target, key)
            rest = find_quantiser(lambda q: np.mean(sizes(key, q, FRAMES)[1:]), target, rest)
            sets, frames = encode(raw, pixel_format, profile, key, rest, FRAMES, folder)
            file = f"{name}-{mbps}.clip"
            (out / file).write_bytes(b"".join(len(f).to_bytes(4, "big") + f for f in frames))
            clips.append({"file": file, "chroma": chroma, "bits": bits, "mbps": mbps, "parameterSets": [s.hex() for s in sets],
                          "frameSizes": [len(f) + 4 for f in frames], "planeSums": plane_sums(sets, frames, pixel_format, chroma)})
            real = np.mean([len(f) for f in frames]) * 8 * FPS / 1e6
            print(f"{file}: {real:.0f} Mbps, quantisers {key} and {rest}, frames {[len(f) // 1000 for f in frames]} kB", flush=True)
    return clips


def main():
    out = pathlib.Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as t, concurrent.futures.ProcessPoolExecutor() as pool:
        source = pathlib.Path(t) / "source.rgb"
        make_source(source)
        clips = sum(pool.map(make_format, FORMATS, [source] * len(FORMATS), [out] * len(FORMATS)), [])
    (out / "clips.json").write_text(json.dumps({"width": WIDTH, "height": HEIGHT, "clips": clips}, indent=1) + "\n")


if __name__ == "__main__":
    main()
