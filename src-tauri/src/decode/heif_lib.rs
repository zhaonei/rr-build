//! Minimal binding to a bundled libheif, used where the OS only hands back 8-bit pixels (Android).

use std::ffi::{c_char, c_int, c_void, CStr};
use std::sync::OnceLock;

use anyhow::{anyhow, Result};
use image::Rgb32FImage;

#[repr(C)]
struct HeifError {
    code: c_int,
    subcode: c_int,
    message: *const c_char,
}

type ContextAlloc = unsafe extern "C" fn() -> *mut c_void;
type ContextFree = unsafe extern "C" fn(*mut c_void);
type ReadFromMemory = unsafe extern "C" fn(*mut c_void, *const c_void, usize, *const c_void) -> HeifError;
type GetPrimaryHandle = unsafe extern "C" fn(*mut c_void, *mut *mut c_void) -> HeifError;
type HandleRelease = unsafe extern "C" fn(*mut c_void);
type DecodeImage = unsafe extern "C" fn(
    *const c_void,
    *mut *mut c_void,
    c_int,
    c_int,
    *const c_void,
) -> HeifError;
type ImageWidth = unsafe extern "C" fn(*const c_void, c_int) -> c_int;
type ImageHeight = unsafe extern "C" fn(*const c_void, c_int) -> c_int;
type PlaneReadonly = unsafe extern "C" fn(*const c_void, c_int, *mut usize) -> *const u8;
type BitsPerPixel = unsafe extern "C" fn(*const c_void, c_int) -> c_int;
type ImageRelease = unsafe extern "C" fn(*const c_void);

const COLORSPACE_RGB: c_int = 1;
const CHROMA_INTERLEAVED_RRGGBB_LE: c_int = 14;
const CHANNEL_INTERLEAVED: c_int = 10;

struct Heif {
    context_alloc: ContextAlloc,
    context_free: ContextFree,
    read_from_memory: ReadFromMemory,
    get_primary_handle: GetPrimaryHandle,
    handle_release: HandleRelease,
    decode_image: DecodeImage,
    image_width: ImageWidth,
    image_height: ImageHeight,
    plane_readonly: PlaneReadonly,
    bits_per_pixel_range: BitsPerPixel,
    image_release: ImageRelease,
    _libheif: libloading::Library,
    _libde265: Option<libloading::Library>,
}

static HEIF: OnceLock<Option<Heif>> = OnceLock::new();

fn load() -> Option<Heif> {
    let heif = unsafe { libloading::Library::new("libheif.so") }.ok()?;
    let de265 = unsafe { libloading::Library::new("libde265.so") }.ok();
    unsafe {
        Some(Heif {
            context_alloc: *heif.get(b"heif_context_alloc\0").ok()?,
            context_free: *heif.get(b"heif_context_free\0").ok()?,
            read_from_memory: *heif.get(b"heif_context_read_from_memory_without_copy\0").ok()?,
            get_primary_handle: *heif.get(b"heif_context_get_primary_image_handle\0").ok()?,
            handle_release: *heif.get(b"heif_image_handle_release\0").ok()?,
            decode_image: *heif.get(b"heif_decode_image\0").ok()?,
            image_width: *heif.get(b"heif_image_get_width\0").ok()?,
            image_height: *heif.get(b"heif_image_get_height\0").ok()?,
            plane_readonly: *heif.get(b"heif_image_get_plane_readonly2\0").ok()?,
            bits_per_pixel_range: *heif.get(b"heif_image_get_bits_per_pixel_range\0").ok()?,
            image_release: *heif.get(b"heif_image_release\0").ok()?,
            _libheif: heif,
            _libde265: de265,
        })
    }
}

fn heif() -> Option<&'static Heif> {
    HEIF.get_or_init(load).as_ref()
}

pub fn available() -> bool {
    heif().is_some()
}

fn check(error: HeifError) -> Result<()> {
    if error.code == 0 {
        return Ok(());
    }
    let message = if error.message.is_null() {
        "unknown error".to_string()
    } else {
        unsafe { CStr::from_ptr(error.message) }
            .to_string_lossy()
            .into_owned()
    };
    Err(anyhow!("libheif: {}", message))
}

/// Decodes a HEIF container at its native bit depth (10 or 12 bit) into linear RGB.
pub fn decode(bytes: &[u8]) -> Result<Rgb32FImage> {
    let lib = heif().ok_or_else(|| anyhow!("libheif is not available"))?;
    unsafe {
        let context = (lib.context_alloc)();
        if context.is_null() {
            return Err(anyhow!("libheif could not allocate a context"));
        }
        let result = (|| -> Result<Rgb32FImage> {
            check((lib.read_from_memory)(
                context,
                bytes.as_ptr().cast(),
                bytes.len(),
                std::ptr::null(),
            ))?;
            let mut handle: *mut c_void = std::ptr::null_mut();
            check((lib.get_primary_handle)(context, &mut handle))?;
            if handle.is_null() {
                return Err(anyhow!("the HEIF file has no primary image"));
            }
            let decoded = (|| -> Result<Rgb32FImage> {
                let mut image: *mut c_void = std::ptr::null_mut();
                check((lib.decode_image)(
                    handle,
                    &mut image,
                    COLORSPACE_RGB,
                    CHROMA_INTERLEAVED_RRGGBB_LE,
                    std::ptr::null(),
                ))?;
                if image.is_null() {
                    return Err(anyhow!("libheif returned no image"));
                }
                let width = (lib.image_width)(image, CHANNEL_INTERLEAVED).max(0) as u32;
                let height = (lib.image_height)(image, CHANNEL_INTERLEAVED).max(0) as u32;
                let bits = (lib.bits_per_pixel_range)(image, CHANNEL_INTERLEAVED).clamp(1, 16) as f32;
                let mut stride: usize = 0;
                let plane = (lib.plane_readonly)(image, CHANNEL_INTERLEAVED, &mut stride);
                let outcome = if plane.is_null() || width == 0 || height == 0 {
                    Err(anyhow!("libheif produced an empty image"))
                } else {
                    let scale = 1.0 / ((1u32 << bits as u32) as f32 - 1.0);
                    let mut data = Vec::with_capacity(width as usize * height as usize * 3);
                    for row in 0..height as usize {
                        let line = std::slice::from_raw_parts(
                            plane.add(row * stride),
                            width as usize * 3 * 2,
                        );
                        for pixel in line.chunks_exact(6) {
                            for channel in 0..3 {
                                let raw = u16::from_le_bytes([pixel[channel * 2], pixel[channel * 2 + 1]]);
                                data.push(raw as f32 * scale);
                            }
                        }
                    }
                    Rgb32FImage::from_raw(width, height, data)
                        .ok_or_else(|| anyhow!("invalid HEIF image size"))
                };
                (lib.image_release)(image);
                outcome
            })();
            (lib.handle_release)(handle);
            decoded
        })();
        (lib.context_free)(context);
        result
    }
}
