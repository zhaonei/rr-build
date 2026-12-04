//! Motion photos: a still image with a short MP4 appended after it.

use std::fs;
use std::path::{Path, PathBuf};

/// Finds an MP4 that was appended to the still (Google/Samsung motion photos) and returns its
/// byte range. The container is validated by walking its boxes up to the end of the file.
fn appended_mp4(bytes: &[u8]) -> Option<(usize, usize)> {
    let mut start = None;
    let mut search = bytes.len();
    while let Some(index) = find(&bytes[..search], b"ftyp") {
        if index >= 4 {
            let box_start = index - 4;
            let size = u32::from_be_bytes(bytes[box_start..box_start + 4].try_into().ok()?) as usize;
            if size >= 8 && box_start + size <= bytes.len() {
                start = Some(box_start);
                break;
            }
        }
        if index == 0 {
            break;
        }
        search = index - 1;
    }
    let start = start?;
    if boxes_cover(&bytes[start..]) {
        Some((start, bytes.len() - start))
    } else {
        None
    }
}

fn find(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    haystack
        .windows(needle.len())
        .rposition(|window| window == needle)
}

fn boxes_cover(data: &[u8]) -> bool {
    let mut offset = 0usize;
    let mut saw_moov = false;
    while offset + 8 <= data.len() {
        let size = u32::from_be_bytes(data[offset..offset + 4].try_into().unwrap()) as usize;
        let kind = &data[offset + 4..offset + 8];
        if kind == b"moov" {
            saw_moov = true;
        }
        let size = match size {
            0 => data.len() - offset,
            1 => {
                if offset + 16 > data.len() {
                    return false;
                }
                u64::from_be_bytes(data[offset + 8..offset + 16].try_into().unwrap()) as usize
            }
            size => size,
        };
        if size < 8 || offset + size > data.len() {
            return false;
        }
        offset += size;
    }
    saw_moov && data.len() - offset < 8
}

pub fn is_motion_photo(path: &Path) -> bool {
    let Ok(bytes) = fs::read(path) else {
        return false;
    };
    appended_mp4(&bytes).is_some()
}

fn cache_dir() -> PathBuf {
    std::env::temp_dir().join("rapidraw-motion")
}

/// Writes the embedded clip next to nothing: returns a plain .mp4 the editor can open.
pub fn extract_video(path: &Path) -> Result<String, String> {
    let bytes = fs::read(path).map_err(|err| format!("Failed to read '{}': {}", path.display(), err))?;
    let (offset, _) = appended_mp4(&bytes).ok_or_else(|| "No embedded video in this file".to_string())?;
    let stem = path
        .file_stem()
        .and_then(|stem| stem.to_str())
        .unwrap_or("motion");
    let dir = cache_dir();
    fs::create_dir_all(&dir).map_err(|err| format!("Failed to create cache: {}", err))?;
    let output = dir.join(format!("{stem}.mp4"));
    fs::write(&output, &bytes[offset..]).map_err(|err| format!("Failed to write clip: {}", err))?;
    Ok(output.to_string_lossy().into_owned())
}

#[tauri::command]
pub fn is_motion_photo_file(path: String) -> bool {
    is_motion_photo(Path::new(&path))
}

#[tauri::command]
pub fn extract_motion_video(path: String) -> Result<String, String> {
    extract_video(Path::new(&path))
}
