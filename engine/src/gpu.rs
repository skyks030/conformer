//! GPU-Pipeline (wgpu → Metal/Vulkan/DX12): Skalieren + Luma + LUT, Weichzeichnen +
//! Difference, Blockmittelwerte. Pro Vergleich wird ein Command-Buffer abgeschickt.

use std::borrow::Cow;
use wgpu::util::DeviceExt;

pub struct Gpu {
    device: wgpu::Device,
    queue: wgpu::Queue,
    prep: wgpu::ComputePipeline,
    diff: wgpu::ComputePipeline,
    blocks: wgpu::ComputePipeline,
    pub adapter_name: String,
}

/// Ergebnis eines Vergleichs
pub struct Compared {
    pub blocks: Vec<f32>,
    /// Luma beider Seiten (nur wenn angefordert, für die Kalibrierung)
    pub luma_tl: Option<Vec<f32>>,
    pub luma_ref: Option<Vec<f32>>,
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
        let diff = pipeline(&device, include_str!("shaders/diff.wgsl"), "diff");
        let blocks = pipeline(&device, include_str!("shaders/blocks.wgsl"), "blocks");
        Ok(Gpu { device, queue, prep, diff, blocks, adapter_name })
    }

    fn storage(&self, bytes: &[u8]) -> wgpu::Buffer {
        self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: None,
            contents: bytes,
            usage: wgpu::BufferUsages::STORAGE,
        })
    }

    fn uniform(&self, words: &[u32]) -> wgpu::Buffer {
        self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: None,
            contents: bytemuck::cast_slice(words),
            usage: wgpu::BufferUsages::UNIFORM,
        })
    }

    fn output(&self, floats: usize) -> wgpu::Buffer {
        self.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: (floats * 4) as u64,
            usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
            mapped_at_creation: false,
        })
    }

    fn bind(&self, p: &wgpu::ComputePipeline, bufs: &[&wgpu::Buffer]) -> wgpu::BindGroup {
        let entries: Vec<wgpu::BindGroupEntry> = bufs
            .iter()
            .enumerate()
            .map(|(i, b)| wgpu::BindGroupEntry { binding: i as u32, resource: b.as_entire_binding() })
            .collect();
        self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &p.get_bind_group_layout(0),
            entries: &entries,
        })
    }

    /// Timeline-Bild (RGBA8, beliebige Größe) gegen Referenz (RGBA8, Analysegröße w×h).
    #[allow(clippy::too_many_arguments)]
    pub fn compare(
        &self,
        tl_rgba: &[u8], sw: u32, sh: u32,
        ref_rgba: &[u8], w: u32, h: u32,
        lut: Option<&[f32; 256]>, bw: u32, bh: u32, want_luma: bool,
    ) -> Compared {
        let identity: Vec<f32> = (0..256).map(|v| v as f32).collect();
        let lut_buf = self.storage(bytemuck::cast_slice(match lut { Some(l) => &l[..], None => &identity[..] }));
        let n = (w * h) as usize;
        let tl_src = self.storage(tl_rgba);
        let ref_src = self.storage(ref_rgba);
        let luma_tl = self.output(n);
        let luma_ref = self.output(n);
        let diff = self.output(n);
        let blk = self.output((bw * bh) as usize);

        let p_tl = self.uniform(&[sw, sh, w, h, lut.is_some() as u32, 0, 0, 0]);
        let p_ref = self.uniform(&[w, h, w, h, 0, 0, 0, 0]);
        let p_diff = self.uniform(&[w, h, 0, 0]);
        let p_blk = self.uniform(&[w, h, bw, bh]);

        let g_tl = self.bind(&self.prep, &[&p_tl, &tl_src, &lut_buf, &luma_tl]);
        let g_ref = self.bind(&self.prep, &[&p_ref, &ref_src, &lut_buf, &luma_ref]);
        let g_diff = self.bind(&self.diff, &[&p_diff, &luma_tl, &luma_ref, &diff]);
        let g_blk = self.bind(&self.blocks, &[&p_blk, &diff, &blk]);

        let mut enc = self.device.create_command_encoder(&Default::default());
        {
            let mut pass = enc.begin_compute_pass(&wgpu::ComputePassDescriptor { label: None, timestamp_writes: None });
            let (gx, gy) = (w.div_ceil(8), h.div_ceil(8));
            pass.set_pipeline(&self.prep);
            pass.set_bind_group(0, &g_tl, &[]);
            pass.dispatch_workgroups(gx, gy, 1);
            pass.set_bind_group(0, &g_ref, &[]);
            pass.dispatch_workgroups(gx, gy, 1);
            pass.set_pipeline(&self.diff);
            pass.set_bind_group(0, &g_diff, &[]);
            pass.dispatch_workgroups(gx, gy, 1);
            pass.set_pipeline(&self.blocks);
            pass.set_bind_group(0, &g_blk, &[]);
            pass.dispatch_workgroups((bw * bh).div_ceil(64), 1, 1);
        }
        let read_blk = self.readback_buffer(&mut enc, &blk, (bw * bh) as usize);
        let read_tl = want_luma.then(|| self.readback_buffer(&mut enc, &luma_tl, n));
        let read_ref = want_luma.then(|| self.readback_buffer(&mut enc, &luma_ref, n));
        self.queue.submit(Some(enc.finish()));
        Compared {
            blocks: self.read(&read_blk),
            luma_tl: read_tl.map(|b| self.read(&b)),
            luma_ref: read_ref.map(|b| self.read(&b)),
        }
    }

    fn readback_buffer(&self, enc: &mut wgpu::CommandEncoder, src: &wgpu::Buffer, floats: usize) -> wgpu::Buffer {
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
