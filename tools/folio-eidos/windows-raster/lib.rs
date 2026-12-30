//! Windows local Folio preview on hosts where D3D12 runs on the CPU.
//! Use the same native Canvas scene builder and Vello drawing operations.
//! Only presentation uses Direct3D, copying the opaque RGBA frame once.
//! This is a build-time alternative to the Eidos device adapter.
mod image;

use std::{collections::HashMap, ffi::c_void, sync::Arc};
use vello_common::pixmap::PixelMetadata;
pub use vello_cpu::{Image, ImageSource, Pixmap, RenderContext as Scene, Resources, kurbo, peniko};
use windows::Win32::{
    Foundation::{HMODULE, HWND},
    Graphics::{
        Direct3D::*,
        Direct3D11::*,
        Dxgi::{Common::*, *},
    },
    System::Threading::GetCurrentThreadId,
    UI::WindowsAndMessaging::{GetPropW, GetWindowThreadProcessId},
};
fn check_size(width: u16, height: u16) -> Result<(), String> {
    // Bound the reusable presentation buffer to 128 MiB.
    if width == 0 || height == 0 || u32::from(width) * u32::from(height) > 32 * 1024 * 1024 {
        return Err("Unsupported canvas dimensions".into());
    }
    Ok(())
}

// A per-paint COLORREF and physical border width supplied by the native
// drop target. Never add this transient feedback to the saved scene.
fn highlight_drop(frame: &mut Pixmap, accent: u32) {
    let [red, green, blue, edge] = accent.to_le_bytes();
    if !(2..=12).contains(&edge) {
        return;
    }
    let (width, height) = (usize::from(frame.width()), usize::from(frame.height()));
    let edge = usize::from(edge);
    for (y, row) in frame
        .data_as_u8_slice_mut()
        .chunks_exact_mut(width * 4)
        .enumerate()
    {
        for (x, pixel) in row.chunks_exact_mut(4).enumerate() {
            if y < edge || x < edge || x + edge >= width || y + edge >= height {
                pixel.copy_from_slice(&[red, green, blue, 255]);
            } else {
                for (c, tint) in pixel.iter_mut().zip([red, green, blue]) {
                    *c = ((u16::from(*c) * 15 + u16::from(tint)) / 16) as u8;
                }
            }
        }
    }
}

struct Target {
    window: HWND,
    chain: IDXGISwapChain,
    context: ID3D11DeviceContext,
    size: [u16; 2],
}
impl Target {
    unsafe fn open(window: HWND, driver: D3D_DRIVER_TYPE) -> windows::core::Result<Self> {
        let desc = DXGI_SWAP_CHAIN_DESC {
            BufferDesc: DXGI_MODE_DESC {
                Width: 1,
                Height: 1,
                Format: DXGI_FORMAT_R8G8B8A8_UNORM,
                ..Default::default()
            },
            SampleDesc: DXGI_SAMPLE_DESC {
                Count: 1,
                Quality: 0,
            },
            BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
            BufferCount: 2,
            OutputWindow: window,
            Windowed: true.into(),
            SwapEffect: DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL,
            ..Default::default()
        };
        let (mut chain, mut context, mut device) = (None, None, None);
        // The descriptor references the retained HWND and all output slots
        // remain live for the duration of the call.
        unsafe {
            D3D11CreateDeviceAndSwapChain(
                None,
                driver,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                None,
                D3D11_SDK_VERSION,
                Some(&desc),
                Some(&mut chain),
                Some(&mut device),
                None,
                Some(&mut context),
            )?;
            let chain = chain.ok_or_else(windows::core::Error::empty)?;
            let context = context.ok_or_else(windows::core::Error::empty)?;
            let factory: IDXGIFactory = chain.GetParent()?;
            factory.MakeWindowAssociation(window, DXGI_MWA_NO_ALT_ENTER)?;
            Ok(Self {
                window,
                chain,
                context,
                size: [1, 1],
            })
        }
    }
    fn present(&mut self, frame: &Pixmap) -> windows::core::Result<()> {
        let size = [frame.width(), frame.height()];
        // The texture uses the pixmap's exact dimensions and RGBA8 format.
        // UpdateSubresource copies synchronously from the packed rows.
        // No back-buffer references survive present or a change of size.
        unsafe {
            if self.size != size {
                self.chain.ResizeBuffers(
                    0,
                    size[0].into(),
                    size[1].into(),
                    DXGI_FORMAT_UNKNOWN,
                    DXGI_SWAP_CHAIN_FLAG(0),
                )?;
                self.size = size;
            }
            let target: ID3D11Texture2D = self.chain.GetBuffer(0)?;
            self.context.UpdateSubresource(
                &target,
                0,
                None,
                frame.data_as_u8_slice().as_ptr().cast(),
                u32::from(size[0]) * 4,
                0,
            );
            self.chain.Present(0, DXGI_PRESENT(0)).ok()
        }
    }
}
// Match the native image ABI. Limit both decoded storage and the number of
// entries so even a page full of tiny pictures has bounded overhead.
const MAX_SIDE: u32 = 4096;
const MAX_IMAGE_BYTES: usize = 128 * 1024 * 1024;
const MAX_IMAGES: usize = 1024;

/// Canvas calls its presentation adapter Gpu on every platform.
pub struct Gpu {
    pub resources: Resources,
    target: Option<Target>,
    frame: Pixmap,
    images: HashMap<u32, Arc<Pixmap>>,
    image_bytes: usize,
}
impl Gpu {
    /// # Safety
    /// The caller owns this child HWND on the current UI thread and must
    /// release the adapter before destroying or reusing that window.
    pub async unsafe fn attach(
        kind: u32,
        display: *mut c_void,
        window: *mut c_void,
    ) -> Result<Self, String> {
        let hwnd = HWND(window);
        if kind != 2
            || display.is_null()
            || window.is_null()
            || unsafe { GetWindowThreadProcessId(hwnd, None) != GetCurrentThreadId() }
        {
            return Err("Invalid window".into());
        }
        let mut gpu = Self::offscreen(1, 1).await?;
        gpu.target = Some(
            unsafe {
                Target::open(hwnd, D3D_DRIVER_TYPE_HARDWARE)
                    .or_else(|_| Target::open(hwnd, D3D_DRIVER_TYPE_WARP))
            }
            .map_err(|e| e.to_string())?,
        );
        Ok(gpu)
    }
    pub async fn offscreen(w: u16, h: u16) -> Result<Self, String> {
        Self::new(w, h)
    }
    fn new(w: u16, h: u16) -> Result<Self, String> {
        check_size(w, h)?;
        Ok(Self {
            resources: Resources::new(),
            target: None,
            frame: Pixmap::new(w, h),
            images: HashMap::new(),
            image_bytes: 0,
        })
    }

    // Keep the pixels and their dimensions together. Canvas still applies
    // its own crop, orientation, bounds, clipping and draw order.
    pub fn image_paint(&self, id: u32) -> Option<([u32; 2], ImageSource)> {
        let pixels = self.images.get(&id)?;
        let size = [pixels.width().into(), pixels.height().into()];
        Some((size, ImageSource::Pixmap(Arc::clone(pixels))))
    }

    pub fn image(&mut self, id: u32, w: u32, h: u32, data: &[u8]) -> Result<(), String> {
        // Replacing the source for an existing ID must not show stale pixels,
        // even when the new image is invalid or exceeds the remaining budget.
        if let Some(old) = self.images.remove(&id) {
            self.image_bytes -= old.data_as_u8_slice().len();
        }
        if (w == 0 || h == 0) && data.is_empty() {
            return Ok(());
        }
        if !(1..=MAX_SIDE).contains(&w)
            || !(1..=MAX_SIDE).contains(&h)
            || data.len() != (w * h * 4) as usize
        {
            return Err("Invalid canvas image dimensions".into());
        }
        if self.images.len() >= MAX_IMAGES || data.len() > MAX_IMAGE_BYTES - self.image_bytes {
            return Err("Canvas image budget exceeded".into());
        }
        if data
            .chunks_exact(4)
            .any(|p| p[0].max(p[1]).max(p[2]) > p[3])
        {
            return Err("Expected premultiplied RGBA pixels".into());
        }
        let mut bytes = Vec::new();
        bytes
            .try_reserve_exact(data.len())
            .map_err(|e| e.to_string())?;
        if !bytes.capacity().is_multiple_of(4) {
            return Err("Invalid canvas pixel buffer capacity".into());
        }
        bytes.extend_from_slice(data);
        let metadata = PixelMetadata::new(peniko::ImageAlphaType::AlphaPremultiplied, true);
        let pixels = Pixmap::from_parts(bytes, w as u16, h as u16, metadata);
        self.images.insert(id, Arc::new(pixels));
        self.image_bytes += data.len();
        Ok(())
    }

    // A retained CPU scene owns its encoded paint sources. Release those
    // references immediately so a replacement between frames frees the old
    // pixels before allocating new ones, including after a failed present.
    pub fn present(&mut self, scene: &mut Scene) -> Result<(), String> {
        let result = self.submit(scene);
        scene.reset();
        result
    }
    pub fn pixels(&self) -> Result<Vec<u8>, String> {
        Ok(self.frame.data_as_u8_slice().to_vec())
    }
    pub fn submit(&mut self, scene: &Scene) -> Result<(), String> {
        let (w, h) = (scene.width(), scene.height());
        if self.frame.width() != w || self.frame.height() != h {
            check_size(w, h)?;
            self.frame = Pixmap::new(w, h);
        }
        scene.render(&mut self.frame, &mut self.resources);
        if let Some(target) = &mut self.target {
            // The child HWND is scoped to this UI thread by attach(). Its
            // property is a packed integer, never an address to dereference.
            let accent =
                unsafe { GetPropW(target.window, windows::core::w!("Aven.FolioDropAccent")) };
            highlight_drop(&mut self.frame, accent.0 as usize as u32);
            target.present(&self.frame).map_err(|e| e.to_string())?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn drop_feedback_stays_in_the_presented_frame() {
        let mut frame = Pixmap::new(7, 6);
        frame.data_as_u8_slice_mut().fill(255);
        highlight_drop(&mut frame, 0);
        assert!(frame.data_as_u8_slice().iter().all(|byte| *byte == 255));
        highlight_drop(&mut frame, u32::from_le_bytes([0, 64, 128, 2]));
        let bytes = frame.data_as_u8_slice();
        for i in 0..42 {
            let expected = if (2..5).contains(&(i % 7)) && (2..4).contains(&(i / 7)) {
                [239, 243, 247, 255]
            } else {
                [0, 64, 128, 255]
            };
            assert_eq!(&bytes[i * 4..i * 4 + 4], &expected);
        }
    }

    #[test]
    fn image_paint_is_local_to_the_surface_and_retired_after_present() {
        let mut gpu = Gpu::new(8, 8).unwrap();
        let mut other = Gpu::new(8, 8).unwrap();
        let mut scene = Scene::new(8, 8);
        let mut data = [64, 0, 0, 128].repeat(64);
        gpu.image(1, 8, 8, &data).unwrap();
        data.fill(0);
        other.image(1, 8, 8, &data).unwrap();
        let old = Arc::downgrade(&gpu.images[&1]);
        let (size, image) = gpu.image_paint(1).unwrap();
        assert_eq!(size, [8, 8]);
        scene.set_paint(Image {
            image,
            sampler: Default::default(),
        });
        scene.fill_rect(&kurbo::Rect::new(0., 0., 8., 8.));
        gpu.present(&mut scene).unwrap();
        // Input was premultiplied already. A second multiplication halves red.
        assert_eq!(&gpu.pixels().unwrap()[144..148], &[64, 0, 0, 128]);
        gpu.image(1, 1, 1, &[0, 0, 255, 255]).unwrap();
        assert!(old.upgrade().is_none());
        assert_eq!(gpu.image_bytes, 4);
        assert_eq!(gpu.image_paint(1).unwrap().0, [1, 1]);
        gpu.image(1, 0, 0, &[]).unwrap();
        gpu.image(1, 0, 0, &[]).unwrap();
        assert!(gpu.image_paint(1).is_none());
        assert_eq!(gpu.image_bytes, 0);
        assert_eq!(other.image_paint(1).unwrap().0, [8, 8]);
    }

    #[test]
    fn invalid_replacements_and_cache_limits_never_expose_old_pixels() {
        let mut gpu = Gpu::new(1, 1).unwrap();
        let pixel = [0, 0, 0, 255];
        gpu.image(1, 1, 1, &pixel).unwrap();
        assert!(gpu.image(1, 1, 1, &[255, 0, 0, 127]).is_err());
        assert!(gpu.image_paint(1).is_none());
        assert!(gpu.image(1, u32::MAX, u32::MAX, &pixel).is_err());
        assert!(gpu.image(1, 1, 2, &pixel).is_err());
        assert_eq!(gpu.image_bytes, 0);
        // Account for an almost full surface without allocating 128 MiB.
        gpu.image_bytes = MAX_IMAGE_BYTES - pixel.len();
        gpu.image(1, 1, 1, &pixel).unwrap();
        assert!(gpu.image(2, 1, 1, &pixel).is_err());
        assert!(gpu.image(1, 1, 2, &pixel.repeat(2)).is_err());
        assert!(gpu.image_paint(1).is_none());
        assert_eq!(gpu.image_bytes, MAX_IMAGE_BYTES - pixel.len());
        gpu.image_bytes = 0;
        for id in 1..=MAX_IMAGES as u32 {
            gpu.image(id, 1, 1, &pixel).unwrap();
        }
        assert!(gpu.image(u32::MAX, 1, 1, &pixel).is_err());
        gpu.image(1, 1, 1, &pixel).unwrap();
        gpu.image(1, 0, 0, &[]).unwrap();
        gpu.image(u32::MAX, 1, 1, &pixel).unwrap();
    }
}
