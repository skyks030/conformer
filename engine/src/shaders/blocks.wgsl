// Mittelwert der Differenz je Bildblock (Raster bw x bh).
struct Params { w: u32, h: u32, bw: u32, bh: u32 };
@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var<storage, read> d: array<f32>;
@group(0) @binding(2) var<storage, read_write> blk: array<f32>;

@compute @workgroup_size(64)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
  let n = P.bw * P.bh;
  if (id.x >= n) { return; }
  let bx = id.x % P.bw;
  let by = id.x / P.bw;
  let x0 = bx * P.w / P.bw;
  let x1 = (bx + 1u) * P.w / P.bw;
  let y0 = by * P.h / P.bh;
  let y1 = (by + 1u) * P.h / P.bh;
  var sum = 0.0;
  for (var y = y0; y < y1; y = y + 1u) {
    for (var x = x0; x < x1; x = x + 1u) { sum = sum + d[y * P.w + x]; }
  }
  blk[id.x] = sum / f32(max(1u, (x1 - x0) * (y1 - y0)));
}
