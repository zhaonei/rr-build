//! Minimal binding to a bundled libheif, used where the OS only hands back 8-bit pixels (Android).

use std::ffi::{c_char, c_int, c_void, CStr};
use std::sync::OnceLock;

use anyhow::{anyhow, Result};
use image::Rgb32FImage;
use rayon::prelude::*;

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
static LOAD_ERROR: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());
static LAST_REPORT: std::sync::Mutex<String> = std::sync::Mutex::new(String::new());

pub fn take_last_report() -> Option<String> {
    let mut report = LAST_REPORT.lock().unwrap_or_else(|e| e.into_inner());
    if report.is_empty() {
        None
    } else {
        Some(std::mem::take(&mut *report))
    }
}

fn open(name: &str) -> Option<libloading::Library> {
    // Loaded globally so that a library's DT_NEEDED entries can be satisfied by an already loaded
    // one: the shared objects are packaged under their plain names, while their sonames keep the
    // version suffix.
    unsafe { libloading::os::unix::Library::open(Some(name), libloading::os::unix::RTLD_NOW | libloading::os::unix::RTLD_GLOBAL) }
        .ok()
        .map(Into::into)
}

fn open_any(names: &[&str]) -> Option<libloading::Library> {
    names.iter().find_map(|name| open(name))
}

fn load() -> Option<Heif> {
    // libheif links against libde265; preloading it by hand registers its soname so the HEVC
    // decoder dependency resolves inside the APK's library directory.
    let de265 = open_any(&["libde265.so", "libde265.so.0", "libde265.1.so"]);
    let Some(heif) = open_any(&["libheif.so", "libheif.so.1"]) else {
        *LOAD_ERROR.lock().unwrap_or_else(|e| e.into_inner()) =
            "libheif.so could not be loaded".to_string();
        return None;
    };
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

pub fn unavailable_reason() -> String {
    let message = LOAD_ERROR.lock().unwrap_or_else(|e| e.into_inner()).clone();
    if message.is_empty() {
        "the bundled libheif is missing".to_string()
    } else {
        message
    }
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

fn embedded_jpeg_mean(bytes: &[u8]) -> Option<f32> {
    let start = bytes.windows(2).position(|pair| pair == [0xFF, 0xD8])?;
    let end = bytes[start..]
        .windows(2)
        .position(|pair| pair == [0xFF, 0xD9])?;
    let image = image::load_from_memory(&bytes[start..start + end + 2]).ok()?;
    let rgb = image.to_rgb8();
    let mut sum = 0f64;
    let mut count = 0f64;
    for pixel in rgb.pixels() {
        for channel in pixel.0.iter() {
            sum += *channel as f64 / 255.0;
            count += 1.0;
        }
    }
    (count > 0.0).then(|| (sum / count) as f32)
}

pub fn decode(bytes: &[u8]) -> Result<Rgb32FImage> {
    let lib = heif().ok_or_else(|| anyhow!("{}", unavailable_reason()))?;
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
                let ceiling_seen = std::cell::Cell::new(0u32);
                let plane = (lib.plane_readonly)(image, CHANNEL_INTERLEAVED, &mut stride);
                let outcome = if plane.is_null() || width == 0 || height == 0 {
                    Err(anyhow!("libheif produced an empty image"))
                } else {
                    // libheif reports the sample range of the channel, but some builds hand back
                    // full 16-bit containers whose values still top out at the source bit depth.
                    // Trusting the reported depth then divides by 65535 and the frame arrives far
                    // too dark, so the actual peak decides the ceiling.
                    let reported = (1u32 << bits as u32) - 1;
                    let mut peak: u32 = 0;
                    for row in (0..height as usize).step_by(16) {
                        let line = std::slice::from_raw_parts(
                            plane.add(row * stride),
                            width as usize * 3 * 2,
                        );
                        for pixel in line.chunks_exact(6).step_by(7) {
                            for channel in 0..3 {
                                let raw = u16::from_le_bytes([
                                    pixel[channel * 2],
                                    pixel[channel * 2 + 1],
                                ]);
                                peak = peak.max(raw as u32);
                            }
                        }
                    }
                    let ceiling = if peak == 0 {
                        reported
                    } else if peak <= 1023 {
                        1023
                    } else if peak <= 4095 && reported >= 4095 {
                        4095
                    } else {
                        reported
                    };
                    let scale = 1.0 / ceiling as f32;
                    ceiling_seen.set(ceiling);
                    let row_len = width as usize * 3;
                    let mut data = vec![0f32; row_len * height as usize];
                    // A 26 MP frame is 78 M samples: converting rows in parallel keeps the load
                    // from stalling the UI thread for seconds.
                    let plane_base = plane as usize;
                    data.par_chunks_mut(row_len)
                        .enumerate()
                        .for_each(|(row, out)| {
                            let line = std::slice::from_raw_parts(
                                (plane_base + row * stride) as *const u8,
                                row_len * 2,
                            );
                            for (pixel, target) in line.chunks_exact(6).zip(out.chunks_exact_mut(3)) {
                                for channel in 0..3 {
                                    let raw = u16::from_le_bytes([
                                        pixel[channel * 2],
                                        pixel[channel * 2 + 1],
                                    ]);
                                    target[channel] = raw as f32 * scale;
                                }
                            }
                        });
                    Rgb32FImage::from_raw(width, height, data)
                        .ok_or_else(|| anyhow!("invalid HEIF image size"))
                };
                if let Ok(ref rgb) = outcome {
                    let (w, h) = rgb.dimensions();
                    let mut max_roundtrip = 0f32;
                    let mut sum = 0f64;
                    let mut count = 0f64;
                    let mut peak = 0f32;
                    for pixel in rgb.pixels().step_by(4093).take(4096) {
                        for value in pixel.0[..3].iter() {
                            let encoded = *value;
                            let back = crate::render::color_space::srgb_encode(
                                crate::render::color_space::srgb_decode(encoded),
                            );
                            max_roundtrip = max_roundtrip.max((back - encoded).abs());
                            sum += encoded as f64;
                            count += 1.0;
                            peak = peak.max(encoded);
                        }
                    }
                    let reference = embedded_jpeg_mean(bytes);
                    let mean = if count > 0.0 { (sum / count) as f32 } else { 0.0 };
                    let note = format!(
                        "HEIF {}x{}, {} bit, ceiling {}, delta {:.6}, mean {:.3}, peak {:.3}{}",
                        w,
                        h,
                        bits,
                        ceiling_seen.get(),
                        max_roundtrip,
                        mean,
                        peak,
                        match reference {
                            Some(m) if m > 0.001 =>
                                format!(", cam mean {:.3}, ratio {:.2}", m, mean / m),
                            Some(m) => format!(", cam mean {:.3}", m),
                            None => String::new(),
                        }
                    );
                    log::info!("{}", note);
                    *LAST_REPORT.lock().unwrap_or_else(|e| e.into_inner()) = note;
                }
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
