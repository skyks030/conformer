// Bild (RGBA8) auf Analysegröße skalieren (Flächenmittel) und in Luma (Rec.709) umrechnen.
struct Params { sw: u32, sh: u32, w: u32, h: u32 };
@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var<storage, read> src: array<u32>;
@group(0) @binding(2) var<storage, read_write> outl: array<f32>;

fn luma_at(i: u32) -> f32 {
  let v = src[i];
  return 0.2126 * f32(v & 255u) + 0.7152 * f32((v >> 8u) & 255u) + 0.0722 * f32((v >> 16u) & 255u);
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
  outl[id.y * P.w + id.x] = sum / f32((x1 - x0) * (y1 - y0));
}
