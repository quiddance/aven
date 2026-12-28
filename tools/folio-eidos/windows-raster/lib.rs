//! Windows local Folio preview on hosts where D3D12 runs on the CPU.
//! Use the same native Canvas scene builder and Vello drawing operations.
//! Only presentation uses Direct3D, copying the opaque RGBA frame once.
//! This is a build-time alternative to the Eidos device adapter.
use std::ffi::c_void;
pub use vello_common::TextureId;
pub use vello_cpu::{
    Image, ImageSource, Pixmap, RenderContext as Scene, Resources, TextureRegion, kurbo, peniko,
};
use windows::Win32::{
    Foundation::{HMODULE, HWND},
    Graphics::{
        Direct3D::*,
        Direct3D11::*,
        Dxgi::{Common::*, *},
    },
    System::Threading::GetCurrentThreadId,
    UI::WindowsAndMessaging::GetWindowThreadProcessId,
};
fn check_size(width: u16, height: u16) -> Result<(), String> {
    // Bound the reusable presentation buffer to 128 MiB.
    if width == 0 || height == 0 || u32::from(width) * u32::from(height) > 32 * 1024 * 1024 {
        return Err("Unsupported canvas dimensions".into());
    }
    Ok(())
}

struct Target {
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
/// Canvas calls its presentation adapter Gpu on every platform.
pub struct Gpu {
    pub resources: Resources,
    target: Option<Target>,
    frame: Pixmap,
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
        check_size(w, h)?;
        Ok(Self {
            resources: Resources::new(),
            target: None,
            frame: Pixmap::new(w, h),
        })
    }
    // Only text and vector editing are enabled. Do not hand a GPU texture
    // handle to a CPU scene. Canvas paints its missing-media placeholder.
    pub fn image_size(&self, _id: u32) -> Option<[u32; 2]> {
        None
    }
    pub fn image(&mut self, _id: u32, _w: u32, _h: u32, _data: &[u8]) -> Result<(), String> {
        Err("No image upload".into())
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
            target.present(&self.frame).map_err(|e| e.to_string())?;
        }
        Ok(())
    }
}
