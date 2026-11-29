// Bild (RGBA8) auf Analysegröße skalieren (Flächenmittel) und in Luma (Rec.709) umrechnen,
// optional Kalibrierungs-LUT anwenden.
struct Params { sw: u32, sh: u32, w: u32, h: u32, use_lut: u32, p0: u32, p1: u32, p2: u32 };
@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var<storage, read> src: array<u32>;
@group(0) @binding(2) var<storage, read> lut: array<f32>;
@group(0) @binding(3) var<storage, read_write> outl: array<f32>;

fn luma_at(i: u32) -> f32 {
  let v = src[i];
  let r = f32(v & 255u);
  let g = f32((v >> 8u) & 255u);
  let b = f32((v >> 16u) & 255u);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
  if (id.x >= P.w || id.y >= P.h) { return; }
  let x0 = id.x * P.sw / P.w;
  let x1 = max(x0 + 1u, (id.x + 1u) * P.sw / P.w);
  let y0 = id.y * P.sh / P.h;
  let y1 = max(y0 + 1u, (id.y + 1u) * P.sh / P.h);
  var sum = 0.0;
  for (var y = y0; y < y1; y = y + 1u) {
    for (var x = x0; x < x1; x = x + 1u) { sum = sum + luma_at(y * P.sw + x); }
  }
  var v = sum / f32((x1 - x0) * (y1 - y0));
  if (P.use_lut == 1u) {
    // LUT linear interpoliert (kein Rundungsfehler)
    let c = clamp(v, 0.0, 255.0);
    let i0 = u32(floor(c));
    let i1 = min(i0 + 1u, 255u);
    v = mix(lut[i0], lut[i1], c - f32(i0));
  }
  outl[id.y * P.w + id.x] = v;
}
