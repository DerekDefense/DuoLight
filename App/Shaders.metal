#include <metal_stdlib>
using namespace metal;

// Mirrors `Look` in GameView.swift. Everything is a float4 so both sides agree on the layout.
struct Look {
    float4 fromY, fromCb, fromCr;   // columns of the colour matrix
    float4 levels;                  // stored-value scale, black, colour middle, an ordinary picture on an HDR layer
    float4 area;                    // the part of the picture shown: x, y, width, height
    float4 taste;                   // brightness, vividness, shadows, edge lift
    float4 luma;                    // brightness plane: width, height; colour plane: width, height
    float4 flags;                   // separate planes, HDR, crisp, imitate (1: 4:2:0, 2: SDR)
    float4 result;                  // what the layer takes (0: an ordinary picture, 1: PQ, 2: light, where 1 is ordinary white, 3: PQ as a video on a display has it, 4: HDR in an ordinary screen's numbers, which go on above 1), the picture's brightest, the screen's room (0: not known)
};

struct Corner { float4 position [[position]]; float2 at; };

vertex Corner cover(uint id [[vertex_id]]) {
    float2 at = float2((id << 1) & 2, id & 2);
    return { float4(at * float2(2, -2) + float2(-1, 1), 0, 1), at };
}

constant float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875;
static float3 fromPQ(float3 v) { float3 p = pow(max(v, 0), 1 / m2); return pow(max(p - c1, 0) / (c2 - c3 * p), 1 / m1); }   // 1 is 10,000 nits
static float3 toPQ(float3 v) { float3 p = pow(max(v, 0), m1); return pow((c1 + c2 * p) / (1 + c3 * p), m2); }

// `Highlights.fit`, by the strongest of the three colours, so that none changes its hue.
static float3 fit(float3 lin, float peak, float room) {
    float value = max(lin.r, max(lin.g, lin.b)), start = room * 0.75;
    if (peak <= room) return value > room ? lin * (room / value) : lin;
    if (value <= start) return lin;
    float t = min((value - start) / (peak - start), 1.0f), steep = (peak - start) / (room - start);
    return lin * ((start + (room - start) * steep * t / (1 + (steep - 1) * t)) / value);
}

constexpr sampler smooth_(filter::linear, address::clamp_to_edge);

// Catmull-Rom in nine taps: keeps edges tight when a smaller picture fills the screen.
static float crispLuma(texture2d<float> t, float2 uv, float2 size) {
    float2 p = uv * size, c = floor(p - 0.5) + 0.5, f = p - c;
    float2 w0 = f * (-0.5 + f * (1 - 0.5 * f)), w1 = 1 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
    float2 w12 = w1 + w2, a = (c - 1) / size, b = (c + w2 / w12) / size, d = (c + 2) / size;
    float s = 0;
    s += t.sample(smooth_, float2(b.x, a.y)).r * w12.x * w0.y;
    s += t.sample(smooth_, float2(a.x, b.y)).r * w0.x * w12.y;
    s += t.sample(smooth_, float2(b.x, b.y)).r * w12.x * w12.y;
    s += t.sample(smooth_, float2(d.x, b.y)).r * w3.x * w12.y;
    s += t.sample(smooth_, float2(b.x, d.y)).r * w12.x * w3.y;
    float total = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return s / total;
}

static float2 colour(texture2d<float> cb, texture2d<float> cr, bool separate, float2 uv) {
    return separate ? float2(cb.sample(smooth_, uv).r, cr.sample(smooth_, uv).r) : cb.sample(smooth_, uv).rg;
}

static float3 painted(float2 at, constant Look &look, texture2d<float> y, texture2d<float> cb, texture2d<float> cr) {
    float2 uv = look.area.xy + at * look.area.zw;
    bool separate = look.flags.x > 0, hdr = look.flags.y > 0;
    float2 size = look.luma.xy, small = look.luma.zw;

    float light = look.flags.z > 0 ? crispLuma(y, uv, size) : y.sample(smooth_, uv).r;
    if (look.taste.w > 0) {
        float2 px = 1 / size;
        float n = y.sample(smooth_, uv - float2(0, px.y)).r, s = y.sample(smooth_, uv + float2(0, px.y)).r;
        float w = y.sample(smooth_, uv - float2(px.x, 0)).r, e = y.sample(smooth_, uv + float2(px.x, 0)).r;
        float low = min(light, min(min(n, s), min(w, e))), high = max(light, max(max(n, s), max(w, e)));
        // Never brighter or darker than the neighbours by much, which is what keeps outlines away.
        float room = (high - low) * 0.25;
        light = clamp(light + (light - (n + s + w + e) * 0.25) * look.taste.w * 1.5, low - room, high + room);
    }

    float2 c;
    if (look.flags.w == 1) {
        // What 4:2:0 would have left: one colour for every four pixels, blended back up.
        float2 half_ = floor(size * 0.5), p = uv * half_ - 0.5, f = fract(p), base = floor(p);
        float2 a = 0;
        for (int j = 0; j < 2; j++) for (int i = 0; i < 2; i++) {
            float2 cell = clamp(base + float2(i, j), 0, half_ - 1);
            float weight = (i ? f.x : 1 - f.x) * (j ? f.y : 1 - f.y);
            a += weight * colour(cb, cr, separate, (cell * 2 + 1) / size);
        }
        c = a;
    } else {
        // Half-size colour sits over the left of each pair of pixels in HEVC and AV1, and in the middle in PyroWave.
        float2 shift = small.x < size.x && !separate ? float2(0.25 / small.x, 0) : float2(0);
        c = colour(cb, cr, separate, uv + shift);
    }

    float k = look.levels.x;
    float3 rgb = look.fromY.rgb * (light * k - look.levels.y) + look.fromCb.rgb * (c.x * k - look.levels.z) + look.fromCr.rgb * (c.y * k - look.levels.z);

    float4 taste = look.taste;
    bool touched = taste.x != 1 || taste.y != 1 || taste.z != 0, flat = look.flags.w == 2;
    bool lifted = look.levels.w > 0;
    if (touched || lifted || hdr) {
        float3 lin = hdr ? fromPQ(saturate(rgb)) * 10000 / 203 : pow(max(rgb, 0), 2.2);      // 1 is paper white
        float3 weights = hdr ? float3(0.2627, 0.6780, 0.0593) : float3(0.2126, 0.7152, 0.0722);
        if (flat) {
            // An ordinary picture: nothing brighter than paper white, with the usual soft shoulder, and no wide colours.
            float g = dot(lin, weights), t = g > 0.7 ? 0.7 + 0.3 * (1 - exp(-(g - 0.7) / 0.6)) : g;
            lin *= g > 0 ? t / g : 0;
            const float3x3 narrow = float3x3(float3(1.6605, -0.1246, -0.0182), float3(-0.5876, 1.1329, -0.1006), float3(-0.0728, -0.0083, 1.1187));
            const float3x3 wide = float3x3(float3(0.6274, 0.0691, 0.0164), float3(0.3293, 0.9195, 0.0880), float3(0.0433, 0.0114, 0.8956));
            lin = wide * clamp(narrow * lin, 0, 1);
        }
        lin *= taste.x;
        float grey = dot(lin, weights);
        lin = max(mix(float3(grey), lin, taste.y), 0);
        if (taste.z > 0) { float lift = taste.z * 0.12 * exp(-grey * 9); lin += lift * (grey > 0.0001 ? lin / max(grey, 0.02) : float3(0)); }
        if (lifted) {
            // Beside an HDR picture: the same colours, with its white where HDR has paper white.
            const float3x3 wide = float3x3(float3(0.6274, 0.0691, 0.0164), float3(0.3293, 0.9195, 0.0880), float3(0.0433, 0.0114, 0.8956));
            lin = wide * saturate(lin);
        }
        if (look.result.z > 0) lin = fit(lin, look.result.y, look.result.z);
        if (look.result.x == 2) return lin;
        if (look.result.x == 4) return pow(lin, 1 / 2.2);
        // In a layer's PQ, Core Animation takes 100 nits for ordinary white, not 203. A video on a display says how bright it is in nits.
        rgb = look.result.x == 1 ? toPQ(lin * 100 / 10000) : look.result.x == 3 ? toPQ(lin * 203 / 10000) : pow(lin, 1 / 2.2);
    }
    return saturate(rgb);
}

fragment float4 paint(Corner in [[stage_in]], constant Look &look [[buffer(0)]],
                      texture2d<float> y [[texture(0)]], texture2d<float> cb [[texture(1)]], texture2d<float> cr [[texture(2)]]) {
    return float4(painted(in.at, look, y, cb, cr), 1);
}

// Mirrors `VideoColours` in DuoCore: brightness, blue and red, each as a row for red, green, blue and one.
struct VideoColours { float4 brightness, blue, red; };
struct VideoOut { float4 light [[color(0)]]; float4 colour [[color(1)]]; };

// A video's two planes at once. `over`: how opaque it is, already multiplied in.
static VideoOut written(float3 rgb, float over, constant VideoColours &to) {
    float4 v = float4(rgb, 1);
    // Ten bits, at the top of sixteen.
    float3 stored = round(float3(dot(to.brightness, v), dot(to.blue, v), dot(to.red, v)) * 65535 / 64) * 64 / 65535;
    return { float4(stored.x, 0, 0, 1) * over, float4(stored.yz, 0, 1) * over };
}

fragment VideoOut paintVideo(Corner in [[stage_in]], constant Look &look [[buffer(0)]], constant VideoColours &to [[buffer(1)]],
                             texture2d<float> y [[texture(0)]], texture2d<float> cb [[texture(1)]], texture2d<float> cr [[texture(2)]]) {
    return written(painted(in.at, look, y, cb, cr), 1, to);
}

// Mirrors `Step` in Corrected.swift. Points and pixels of a period, whether it goes down, and what the layer takes, as in `Look`; -1 for the first
// step, which goes on to the second.
struct Step { int4 how; };

// `Shrink.Correction.drawn`, in one direction. All in numbers, as the system shrinks those.
fragment float4 correct(Corner in [[stage_in]], constant Step &step [[buffer(0)]], constant int *first [[buffer(1)]], constant float4 *weights [[buffer(2)]],
                        texture2d<float> picture [[texture(0)]]) {
    int2 at = int2(in.position.xy);
    bool down = step.how.z > 0;
    int along = down ? at.y : at.x, row = along % step.how.x, from = first[row] + along / step.how.x * step.how.y;
    int last = int(down ? picture.get_height() : picture.get_width()) - 1;
    float4 near = weights[row * 2], far = weights[row * 2 + 1];
    float3 sum = 0;
    for (int i = 0; i < 8; i++) {
        int pixel = clamp(from + i, 0, last);
        sum += (i < 4 ? near[i] : far[i - 4]) * picture.read(uint2(down ? int2(at.x, pixel) : int2(pixel, at.y))).rgb;
    }
    if (step.how.w < 0) return float4(sum, 1);
    if (step.how.w == 0) return float4(saturate(sum), 1);
    float3 light = pow(max(sum, 0), 2.2);
    return float4(step.how.w == 1 ? toPQ(light * 100 / 10000) : light, 1);
}

// Mirrors `PlatePlace` in GameView.swift.
struct PlatePlace { float4 frame; float4 how; };     // where on the target, 0 to 1: x, y, width, height; what the layer takes, as in `Look`

vertex Corner platePlace(uint id [[vertex_id]], constant PlatePlace &place [[buffer(0)]]) {
    float2 at = float2(id & 1, id >> 1), on = place.frame.xy + at * place.frame.zw;
    return { float4(on * float2(2, -2) + float2(-1, 1), 0, 1), at };
}

// The figures, over the game that has just been drawn. The chip adds what is behind them, times one minus the alpha given here.
fragment float4 plate(Corner in [[stage_in]], constant PlatePlace &place [[buffer(0)]], texture2d<float> figures [[texture(0)]]) {
    constexpr sampler exact(filter::nearest, address::clamp_to_edge);
    float4 over = figures.sample(exact, in.at);     // already multiplied with how opaque it is
    if (place.how.x == 0) return over;
    // The system mixes its views in values as an ordinary screen has them. Mixed as light, dark glass would let far more through, so it is
    // made as much more opaque as it takes to look the same.
    const float3x3 wide = float3x3(float3(0.6274, 0.0691, 0.0164), float3(0.3293, 0.9195, 0.0880), float3(0.0433, 0.0114, 0.8956));
    float3 light = wide * pow(saturate(over.rgb), 2.2);
    if (place.how.x == 1) return float4(toPQ(light / 100) * over.a, over.a);
    if (place.how.x == 4) return float4(pow(light, 1 / 2.2) * over.a, over.a);
    return float4(light, 1 - pow(saturate(1 - over.a), 2.2));
}

// The same for a video.
fragment VideoOut plateVideo(Corner in [[stage_in]], constant PlatePlace &place [[buffer(0)]], constant VideoColours &to [[buffer(1)]], texture2d<float> figures [[texture(0)]]) {
    constexpr sampler exact(filter::nearest, address::clamp_to_edge);
    float4 over = figures.sample(exact, in.at);
    if (over.a <= 0) return { float4(0), float4(0) };
    float3 rgb = saturate(over.rgb / over.a);
    if (place.how.x == 0) return written(rgb, over.a, to);
    const float3x3 wide = float3x3(float3(0.6274, 0.0691, 0.0164), float3(0.3293, 0.9195, 0.0880), float3(0.0433, 0.0114, 0.8956));
    // As opaque as it takes for ordinary white behind it to come out as it does on an ordinary screen.
    float white = 203.0 / 10000, left = toPQ(float3(white * pow(1 - over.a, 2.2))).x / toPQ(float3(white)).x;
    return written(toPQ(wide * pow(rgb, 2.2) * white), 1 - saturate(left), to);
}
