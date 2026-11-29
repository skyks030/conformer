//! GPU-Pipeline (wgpu → Metal/Vulkan/DX12): beide Bilder skalieren, in Luma umrechnen
//! und weichzeichnen – ein Command-Buffer pro Frame.

use std::borrow::Cow;
use wgpu::util::DeviceExt;

pub struct Gpu {
    device: wgpu::Device,
    queue: wgpu::Queue,
    prep: wgpu::ComputePipeline,
    blur: wgpu::ComputePipeline,
    pub adapter_name: String,
}

fn pipeline(device: &wgpu::Device, src: &str, label: &str) -> wgpu::ComputePipeline {
    let module = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some(label),
        source: wgpu::ShaderSource::Wgsl(Cow::Borrowed(src)),
    });
    device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
        label: Some(label),
        layout: None,
        module: &module,
        entry_point: "main",
        compilation_options: Default::default(),
        cache: None,
    })
}

impl Gpu {
    pub fn new() -> Result<Gpu, String> {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::default());
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
        }))
        .ok_or("Keine GPU gefunden")?;
        let adapter_name = adapter.get_info().name;
        let (device, queue) = pollster::block_on(adapter.request_device(
            &wgpu::DeviceDescriptor {
                label: Some("conformer"),
                required_features: wgpu::Features::empty(),
                required_limits: adapter.limits(),
                memory_hints: wgpu::MemoryHints::Performance,
            },
            None,
        ))
        .map_err(|e| format!("GPU-Gerät: {e}"))?;
        let prep = pipeline(&device, include_str!("shaders/prep.wgsl"), "prep");
        let blur = pipeline(&device, include_str!("shaders/blur.wgsl"), "blur");
        Ok(Gpu { device, queue, prep, blur, adapter_name })
    }

    fn init(&self, bytes: &[u8], usage: wgpu::BufferUsages) -> wgpu::Buffer {
        self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: None, contents: bytes, usage })
    }

    fn output(&self, floats: usize, extra: wgpu::BufferUsages) -> wgpu::Buffer {
        self.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: (floats * 4) as u64,
            usage: wgpu::BufferUsages::STORAGE | extra,
            mapped_at_creation: false,
        })
    }

    fn bind(&self, p: &wgpu::ComputePipeline, bufs: &[&wgpu::Buffer]) -> wgpu::BindGroup {
        let entries: Vec<wgpu::BindGroupEntry> = bufs
            .iter()
            .enumerate()
            .map(|(i, b)| wgpu::BindGroupEntry { binding: i as u32, resource: b.as_entire_binding() })
            .collect();
        self.device.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &p.get_bind_group_layout(0), entries: &entries })
    }

    /// Liefert die weichgezeichneten Luma-Bilder (w×h) von Timeline-Bild (beliebige Größe)
    /// und Referenz (bereits w×h).
    pub fn lumas(&self, tl_rgba: &[u8], sw: u32, sh: u32, ref_rgba: &[u8], w: u32, h: u32) -> (Vec<f32>, Vec<f32>) {
        let n = (w * h) as usize;
        let storage = wgpu::BufferUsages::STORAGE;
        let uniform = wgpu::BufferUsages::UNIFORM;
        let src_tl = self.init(tl_rgba, storage);
        let src_ref = self.init(ref_rgba, storage);
        let p_tl = self.init(bytemuck::cast_slice(&[sw, sh, w, h]), uniform);
        let p_ref = self.init(bytemuck::cast_slice(&[w, h, w, h]), uniform);
        let p_blur = self.init(bytemuck::cast_slice(&[w, h, 0u32, 0u32]), uniform);
        let l_tl = self.output(n, wgpu::BufferUsages::empty());
        let l_ref = self.output(n, wgpu::BufferUsages::empty());
        let b_tl = self.output(n, wgpu::BufferUsages::COPY_SRC);
        let b_ref = self.output(n, wgpu::BufferUsages::COPY_SRC);
        let groups = [
            (&self.prep, self.bind(&self.prep, &[&p_tl, &src_tl, &l_tl])),
            (&self.prep, self.bind(&self.prep, &[&p_ref, &src_ref, &l_ref])),
            (&self.blur, self.bind(&self.blur, &[&p_blur, &l_tl, &b_tl])),
            (&self.blur, self.bind(&self.blur, &[&p_blur, &l_ref, &b_ref])),
        ];
        let mut enc = self.device.create_command_encoder(&Default::default());
        {
            let mut pass = enc.begin_compute_pass(&wgpu::ComputePassDescriptor { label: None, timestamp_writes: None });
            for (p, g) in &groups {
                pass.set_pipeline(p);
                pass.set_bind_group(0, g, &[]);
                pass.dispatch_workgroups(w.div_ceil(8), h.div_ceil(8), 1);
            }
        }
        let r_tl = self.readback(&mut enc, &b_tl, n);
        let r_ref = self.readback(&mut enc, &b_ref, n);
        self.queue.submit(Some(enc.finish()));
        (self.read(&r_tl), self.read(&r_ref))
    }

    fn readback(&self, enc: &mut wgpu::CommandEncoder, src: &wgpu::Buffer, floats: usize) -> wgpu::Buffer {
        let dst = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: (floats * 4) as u64,
            usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        enc.copy_buffer_to_buffer(src, 0, &dst, 0, (floats * 4) as u64);
        dst
    }

    fn read(&self, buf: &wgpu::Buffer) -> Vec<f32> {
        let slice = buf.slice(..);
        slice.map_async(wgpu::MapMode::Read, |_| {});
        self.device.poll(wgpu::Maintain::Wait);
        let data = slice.get_mapped_range();
        let v = bytemuck::cast_slice::<u8, f32>(&data).to_vec();
        drop(data);
        buf.unmap();
        v
    }
}
