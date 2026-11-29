// 5x5-Gauß-Weichzeichner (dämpft Kompressionsrauschen und Subpixel-Unterschiede).
struct Params { w: u32, h: u32, p0: u32, p1: u32 };
@group(0) @binding(0) var<uniform> P: Params;
@group(0) @binding(1) var<storage, read> a: array<f32>;
@group(0) @binding(2) var<storage, read_write> o: array<f32>;

@compute @workgroup_size(8, 8)
fn main(@builtin(global_invocation_id) id: vec3<u32>) {
  if (id.x >= P.w || id.y >= P.h) { return; }
  var k = array<f32, 5>(1.0, 4.0, 6.0, 4.0, 1.0);
  var s = 0.0;
  for (var j = 0; j < 5; j = j + 1) {
    let yy = u32(clamp(i32(id.y) + j - 2, 0, i32(P.h) - 1));
    for (var i = 0; i < 5; i = i + 1) {
      let xx = u32(clamp(i32(id.x) + i - 2, 0, i32(P.w) - 1));
      s = s + a[yy * P.w + xx] * k[i] * k[j];
    }
  }
  o[id.y * P.w + id.x] = s / 256.0;
}
