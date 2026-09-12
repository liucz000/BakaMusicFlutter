//! Bounded, metadata-free appearance images. The wallpaper ABI also accepts an
//! optional app_icon kind so both features share the same audited import path.
//! The UI stores only an asset name;
//! the current application-support directory is supplied on every operation.

use image::{DynamicImage, ImageDecoder, ImageFormat, ImageReader, Limits};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::ffi::c_char;
use std::fs::{self, File};
use std::io::{Cursor, Read, Write};
use std::path::Path;

const MAX_INPUT_BYTES: u64 = 20 * 1024 * 1024;
const MAX_INPUT_PIXELS: u64 = 32_000_000;
const MAX_INPUT_EDGE: u32 = 16_384;
const MAX_OUTPUT_EDGE: u32 = 2048;
const IO_ERROR: &str = "wallpaper_io";
const SIZE_ERROR: &str = "wallpaper_size";
const FORMAT_ERROR: &str = "wallpaper_format";
const DECODE_ERROR: &str = "wallpaper_decode";
const ASSET_ERROR: &str = "wallpaper_asset";

#[derive(Clone, Copy, Default, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
enum ImageKind {
    #[default]
    Wallpaper,
    AppIcon,
}

impl ImageKind {
    fn prefix(self) -> &'static str {
        match self {
            Self::Wallpaper => "wallpaper-",
            Self::AppIcon => "app-icon-",
        }
    }
}

#[derive(Deserialize)]
struct Request {
    #[serde(default)]
    kind: ImageKind,
    #[serde(flatten)]
    command: Command,
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "snake_case")]
enum Command {
    Import {
        directory: String,
        source: String,
    },
    Resolve {
        directory: String,
        asset: String,
    },
    Prune {
        directory: String,
        keep: Option<String>,
    },
}

fn valid_asset(asset: &str, kind: ImageKind) -> bool {
    asset
        .strip_prefix(kind.prefix())
        .and_then(|s| s.strip_suffix(".png"))
        .is_some_and(|hash| {
            hash.len() == 64
                && hash
                    .bytes()
                    .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
        })
}

fn validate_dimensions(width: u32, height: u32) -> Result<(), String> {
    if width == 0
        || height == 0
        || width > MAX_INPUT_EDGE
        || height > MAX_INPUT_EDGE
        || u64::from(width) * u64::from(height) > MAX_INPUT_PIXELS
    {
        return Err(SIZE_ERROR.into());
    }
    Ok(())
}

fn image_error(error: image::ImageError) -> String {
    match error {
        image::ImageError::Limits(_) => SIZE_ERROR,
        _ => DECODE_ERROR,
    }
    .into()
}

fn normalize(bytes: &[u8], kind: ImageKind) -> Result<(Vec<u8>, u32, u32), String> {
    if bytes.len() as u64 > MAX_INPUT_BYTES {
        return Err(SIZE_ERROR.into());
    }
    let format = image::guess_format(bytes).map_err(|_| FORMAT_ERROR.to_owned())?;
    if !matches!(
        format,
        ImageFormat::Jpeg | ImageFormat::Png | ImageFormat::WebP
    ) {
        return Err(FORMAT_ERROR.into());
    }
    let mut reader = ImageReader::with_format(Cursor::new(bytes), format);
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_INPUT_EDGE);
    limits.max_image_height = Some(MAX_INPUT_EDGE);
    limits.max_alloc = Some(192 * 1024 * 1024);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(image_error)?;
    let (width, height) = decoder.dimensions();
    validate_dimensions(width, height)?;
    if decoder.total_bytes() > 192 * 1024 * 1024 {
        return Err(SIZE_ERROR.into());
    }
    let orientation = decoder.orientation().map_err(image_error)?;
    let mut image = DynamicImage::from_decoder(decoder).map_err(image_error)?;
    image.apply_orientation(orientation);
    if kind == ImageKind::AppIcon {
        // Crop after EXIF orientation; the preview, Flutter splash and system
        // shortcut all use the identical square, without source metadata.
        let edge = image.width().min(image.height());
        image = image.crop_imm(
            (image.width() - edge) / 2,
            (image.height() - edge) / 2,
            edge,
            edge,
        );
        image = image.resize_exact(512, 512, image::imageops::FilterType::Triangle);
    } else if image.width() > MAX_OUTPUT_EDGE || image.height() > MAX_OUTPUT_EDGE {
        image = image.resize(
            MAX_OUTPUT_EDGE,
            MAX_OUTPUT_EDGE,
            image::imageops::FilterType::Triangle,
        );
    }
    // Normalize to 8-bit RGBA, preserving transparency without retaining EXIF,
    // GPS or source filenames. Animated PNG/WebP imports use the first frame.
    let image = image.into_rgba8();
    let (width, height) = image.dimensions();
    let mut output = Cursor::new(Vec::new());
    image
        .write_to(&mut output, ImageFormat::Png)
        .map_err(image_error)?;
    Ok((output.into_inner(), width, height))
}

fn import(directory: &Path, source: &Path, kind: ImageKind) -> Result<Value, String> {
    let file = File::open(source).map_err(|_| IO_ERROR.to_owned())?;
    let metadata = file.metadata().map_err(|_| IO_ERROR.to_owned())?;
    if !metadata.is_file() {
        return Err(IO_ERROR.into());
    }
    if metadata.len() > MAX_INPUT_BYTES {
        return Err(SIZE_ERROR.into());
    }
    // The bounded read also protects against a file that grows after metadata().
    let mut input = Vec::new();
    file.take(MAX_INPUT_BYTES + 1)
        .read_to_end(&mut input)
        .map_err(|_| IO_ERROR.to_owned())?;
    let (encoded, width, height) = normalize(&input, kind)?;
    let hash: String = Sha256::digest(&encoded)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    let asset = format!("{}{hash}.png", kind.prefix());
    fs::create_dir_all(directory).map_err(|_| IO_ERROR.to_owned())?;
    let mut staged = tempfile::Builder::new()
        .prefix(".wallpaper-import-")
        .tempfile_in(directory)
        .map_err(|_| IO_ERROR.to_owned())?;
    staged
        .write_all(&encoded)
        .map_err(|_| IO_ERROR.to_owned())?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| IO_ERROR.to_owned())?;
    // Publishing by rename avoids partially decoded/rendered files. Reimport
    // also repairs an existing damaged asset with the same content hash.
    staged
        .persist(directory.join(&asset))
        .map_err(|_| IO_ERROR.to_owned())?;
    Ok(json!({ "asset": asset, "width": width, "height": height }))
}

fn resolve(directory: &Path, asset: &str, kind: ImageKind) -> Result<Value, String> {
    if !valid_asset(asset, kind) {
        return Err(ASSET_ERROR.into());
    }
    let path = directory.join(asset);
    let exists = match fs::symlink_metadata(&path) {
        Ok(metadata) => metadata.file_type().is_file() && metadata.len() > 0,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
        Err(_) => return Err(IO_ERROR.into()),
    };
    Ok(json!({ "path": exists.then(|| path.to_string_lossy().into_owned()) }))
}

fn prune(directory: &Path, keep: Option<&str>, kind: ImageKind) -> Result<Value, String> {
    // Validate *before* deleting anything, including on an absent directory.
    if keep.is_some_and(|asset| !valid_asset(asset, kind)) {
        return Err(ASSET_ERROR.into());
    }
    let entries = match fs::read_dir(directory) {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(json!({})),
        Err(_) => return Err(IO_ERROR.into()),
    };
    for entry in entries {
        let entry = entry.map_err(|_| IO_ERROR.to_owned())?;
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        // No recursion, no symlinks and no original user files. Only exact
        // names emitted by import() inside the dedicated directory are owned.
        if valid_asset(name, kind)
            && Some(name) != keep
            && entry
                .file_type()
                .map_err(|_| IO_ERROR.to_owned())?
                .is_file()
        {
            fs::remove_file(entry.path()).map_err(|_| IO_ERROR.to_owned())?;
        }
    }
    Ok(json!({}))
}

fn execute(Request { kind, command }: Request) -> Result<Value, String> {
    let directory = match &command {
        Command::Import { directory, .. }
        | Command::Resolve { directory, .. }
        | Command::Prune { directory, .. } => Path::new(directory),
    };
    if !directory.is_absolute() {
        return Err(IO_ERROR.into());
    }
    match &command {
        Command::Import { source, .. } => import(directory, Path::new(source), kind),
        Command::Resolve { asset, .. } => resolve(directory, asset, kind),
        Command::Prune { keep, .. } => prune(directory, keep.as_deref(), kind),
    }
}

/// Import/resolve/prune wallpaper assets, without creating a plugin engine.
/// All image and filesystem work must be invoked from a worker isolate.
///
/// # Safety
/// `input` is a NUL-terminated UTF-8 JSON string. Free the returned string with
/// `baka_string_free`; null reports a code through `baka_last_error`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_wallpaper(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { super::read_str(input, "input")? };
        let command = serde_json::from_str(&raw).map_err(|_| "wallpaper_request".to_owned())?;
        super::to_c_string(execute(command)?.to_string())
    });
    match result {
        Ok(Ok(pointer)) => pointer,
        other => {
            super::set_last_error(match other {
                Ok(Err(error)) => error,
                _ => "wallpaper_panic".into(),
            });
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageBuffer, Rgba};

    // Keep the original wallpaper regression cases exercising the default kind.
    fn valid_asset(asset: &str) -> bool {
        super::valid_asset(asset, ImageKind::Wallpaper)
    }
    fn normalize(bytes: &[u8]) -> Result<(Vec<u8>, u32, u32), String> {
        super::normalize(bytes, ImageKind::Wallpaper)
    }
    fn import(directory: &Path, source: &Path) -> Result<Value, String> {
        super::import(directory, source, ImageKind::Wallpaper)
    }
    fn resolve(directory: &Path, asset: &str) -> Result<Value, String> {
        super::resolve(directory, asset, ImageKind::Wallpaper)
    }
    fn prune(directory: &Path, keep: Option<&str>) -> Result<Value, String> {
        super::prune(directory, keep, ImageKind::Wallpaper)
    }

    #[test]
    fn icon_crops_the_center_to_a_bounded_square_and_preserves_alpha() {
        let mut image = ImageBuffer::from_pixel(16, 8, Rgba([255_u8, 0, 0, 255]));
        for x in 4..12 {
            for y in 0..8 {
                image.put_pixel(x, y, Rgba([20, 90, 180, 150]));
            }
        }
        let mut input = Cursor::new(Vec::new());
        image.write_to(&mut input, ImageFormat::Png).unwrap();
        let (output, width, height) =
            super::normalize(input.get_ref(), ImageKind::AppIcon).unwrap();
        assert_eq!((width, height), (512, 512));
        let decoded = image::load_from_memory(&output).unwrap().into_rgba8();
        assert!(decoded.pixels().all(|pixel| pixel.0 == [20, 90, 180, 150]));
        assert!(!output.windows(4).any(|chunk| chunk == b"eXIf"));
    }

    #[test]
    fn icon_assets_are_independent_and_cleanup_never_removes_wallpapers() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.png");
        fixture(&source, 40);
        let original = fs::read(&source).unwrap();
        let root = temp.path().join("images");
        let wallpaper = import(&root, &source).unwrap();
        let icon = super::import(&root, &source, ImageKind::AppIcon).unwrap();
        let asset = icon["asset"].as_str().unwrap();
        assert!(super::valid_asset(asset, ImageKind::AppIcon));
        assert!(!valid_asset(asset));
        assert_eq!(icon["width"], 512);
        assert_eq!(icon["height"], 512);
        assert_eq!(
            super::import(&root, &source, ImageKind::AppIcon).unwrap(),
            icon
        );
        assert_eq!(resolve(&root, asset).unwrap_err(), ASSET_ERROR);
        assert_eq!(prune(&root, Some(asset)).unwrap_err(), ASSET_ERROR);
        super::prune(&root, None, ImageKind::AppIcon).unwrap();
        assert!(!root.join(asset).exists());
        assert!(root.join(wallpaper["asset"].as_str().unwrap()).is_file());
        assert_eq!(fs::read(source).unwrap(), original);
    }

    #[test]
    fn legacy_requests_default_to_wallpaper_and_unknown_kinds_are_rejected() {
        let temp = tempfile::tempdir().unwrap();
        for (kind, prefix) in [(None, "wallpaper-"), (Some("app_icon"), "app-icon-")] {
            let source = temp.path().join("source.png");
            fixture(&source, 40);
            let mut request = json!({
                "operation": "import", "source": source,
                "directory": temp.path().join("output"),
            });
            if let Some(kind) = kind {
                request["kind"] = json!(kind);
            }
            let result = execute(serde_json::from_value(request).unwrap()).unwrap();
            assert!(result["asset"].as_str().unwrap().starts_with(prefix));
        }
        assert!(
            serde_json::from_value::<Request>(json!({
                "operation": "prune", "directory": temp.path(), "kind": "unknown"
            }))
            .is_err()
        );
        assert_eq!(
            super::normalize(b"invalid", ImageKind::AppIcon).unwrap_err(),
            FORMAT_ERROR
        );
    }

    fn fixture(path: &Path, color: u8) {
        ImageBuffer::from_pixel(32, 20, Rgba([color, 90, 180, 150]))
            .save_with_format(path, ImageFormat::Png)
            .unwrap();
    }

    #[test]
    fn imports_normalized_copy_and_repairs_reimport_without_touching_source() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.any-extension");
        fixture(&source, 40);
        let original = fs::read(&source).unwrap();
        let root = temp.path().join("wallpapers");
        let imported = import(&root, &source).unwrap();
        let asset = imported["asset"].as_str().unwrap();
        assert!(valid_asset(asset));
        assert_eq!(imported["width"], 32);
        assert_eq!(imported["height"], 20);
        let output = image::open(root.join(asset)).unwrap().into_rgba8();
        assert_eq!(output.get_pixel(0, 0)[3], 150);
        fs::write(root.join(asset), b"damaged").unwrap();
        assert_eq!(import(&root, &source).unwrap(), imported);
        assert!(image::open(root.join(asset)).is_ok());
        assert_eq!(fs::read(source).unwrap(), original);
        assert_eq!(fs::read_dir(root).unwrap().count(), 1);
    }

    #[test]
    fn scales_down_with_aspect_ratio_and_keeps_small_images_small() {
        let image = ImageBuffer::from_pixel(2400, 1200, Rgba([10_u8, 20, 30, 255]));
        let mut bytes = Cursor::new(Vec::new());
        image.write_to(&mut bytes, ImageFormat::Png).unwrap();
        let (output, width, height) = normalize(bytes.get_ref()).unwrap();
        assert_eq!((width, height), (2048, 1024));
        assert_eq!(image::load_from_memory(&output).unwrap().width(), 2048);
    }

    #[test]
    fn jpeg_exif_orientation_is_applied_and_metadata_is_removed() {
        let image = image::RgbImage::from_pixel(12, 8, image::Rgb([90, 160, 30]));
        let mut bytes = Cursor::new(Vec::new());
        image.write_to(&mut bytes, ImageFormat::Jpeg).unwrap();
        // APP1 EXIF: little-endian TIFF with orientation = 6 (90 degrees CW).
        let exif = b"Exif\0\0II\x2a\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0";
        let mut oriented = vec![0xff, 0xd8, 0xff, 0xe1];
        oriented.extend_from_slice(&((exif.len() + 2) as u16).to_be_bytes());
        oriented.extend_from_slice(exif);
        oriented.extend_from_slice(&bytes.get_ref()[2..]);
        let (output, width, height) = normalize(&oriented).unwrap();
        assert_eq!((width, height), (8, 12));
        assert!(!output.windows(4).any(|chunk| chunk == b"eXIf"));
    }

    #[test]
    fn webp_is_decoded_natively_with_alpha_preserved() {
        let image = ImageBuffer::from_pixel(18, 24, Rgba([90_u8, 160, 30, 128]));
        let mut bytes = Cursor::new(Vec::new());
        image.write_to(&mut bytes, ImageFormat::WebP).unwrap();
        let (output, width, height) = normalize(bytes.get_ref()).unwrap();
        assert_eq!((width, height), (18, 24));
        assert_eq!(
            image::load_from_memory(&output)
                .unwrap()
                .into_rgba8()
                .get_pixel(0, 0)[3],
            128
        );
    }

    #[test]
    fn oversized_png_header_is_rejected_before_pixel_allocation() {
        let image = ImageBuffer::from_pixel(1, 1, Rgba([1_u8, 2, 3, 255]));
        let mut encoded = Cursor::new(Vec::new());
        image.write_to(&mut encoded, ImageFormat::Png).unwrap();
        let mut bytes = encoded.into_inner();
        // Alter only IHDR dimensions and its CRC. There is still just one
        // pixel of compressed data, so accepting the header cannot be masked
        // by a successful allocation/decode of a large fixture.
        bytes[16..20].copy_from_slice(&8000_u32.to_be_bytes());
        bytes[20..24].copy_from_slice(&8000_u32.to_be_bytes());
        let mut crc = !0_u32;
        for byte in &bytes[12..29] {
            crc ^= u32::from(*byte);
            for _ in 0..8 {
                crc = (crc >> 1) ^ (0xedb8_8320_u32 & 0_u32.wrapping_sub(crc & 1));
            }
        }
        bytes[29..33].copy_from_slice(&(!crc).to_be_bytes());
        assert_eq!(normalize(&bytes).unwrap_err(), SIZE_ERROR);
    }

    #[test]
    fn validates_format_size_pixels_and_corrupt_input_before_publication() {
        assert_eq!(normalize(b"not an image").unwrap_err(), FORMAT_ERROR);
        assert_eq!(normalize(b"GIF89a...").unwrap_err(), FORMAT_ERROR);
        for (width, height) in [(0, 10), (20_000, 1), (8000, 8000), (u32::MAX, u32::MAX)] {
            assert_eq!(validate_dimensions(width, height).unwrap_err(), SIZE_ERROR);
        }
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("wallpapers");
        let source = temp.path().join("large.png");
        File::create(&source)
            .unwrap()
            .set_len(MAX_INPUT_BYTES + 1)
            .unwrap();
        assert_eq!(import(&root, &source).unwrap_err(), SIZE_ERROR);
        fs::write(&source, b"\x89PNG\r\n\x1a\ntruncated").unwrap();
        assert_eq!(import(&root, &source).unwrap_err(), DECODE_ERROR);
        assert!(!root.exists());
    }

    #[test]
    fn resolves_relative_assets_after_container_move_and_handles_missing_files() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.png");
        fixture(&source, 40);
        let old = temp.path().join("old");
        let asset = import(&old, &source).unwrap()["asset"]
            .as_str()
            .unwrap()
            .to_owned();
        let new = temp.path().join("new");
        fs::rename(old, &new).unwrap();
        assert_eq!(
            resolve(&new, &asset).unwrap()["path"],
            new.join(&asset).to_str().unwrap()
        );
        fs::remove_file(new.join(&asset)).unwrap();
        assert!(resolve(&new, &asset).unwrap()["path"].is_null());
    }

    #[test]
    fn cleanup_removes_only_owned_unreferenced_files_without_recursion() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().join("wallpapers");
        let source = temp.path().join("original.png");
        fixture(&source, 40);
        let a = import(&root, &source).unwrap()["asset"]
            .as_str()
            .unwrap()
            .to_owned();
        fixture(&source, 50);
        let b = import(&root, &source).unwrap()["asset"]
            .as_str()
            .unwrap()
            .to_owned();
        fs::write(root.join("notes.png"), b"user content").unwrap();
        fs::create_dir(root.join(format!("wallpaper-{}.png", "c".repeat(64)))).unwrap();
        for invalid in [
            "../original.png",
            "/original.png",
            "C:\\original.png",
            "wallpaper-short.png",
        ] {
            assert_eq!(prune(&root, Some(invalid)).unwrap_err(), ASSET_ERROR);
            assert_eq!(resolve(&root, invalid).unwrap_err(), ASSET_ERROR);
            assert!(root.join(&a).exists());
        }
        prune(&root, Some(&b)).unwrap();
        assert!(!root.join(&a).exists());
        assert!(root.join(&b).is_file());
        prune(&root, None).unwrap();
        assert!(!root.join(&b).exists());
        assert_eq!(fs::read_dir(root).unwrap().count(), 2);
        assert!(source.is_file());
    }

    #[test]
    fn output_failure_preserves_the_selected_source() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.png");
        fixture(&source, 40);
        let original = fs::read(&source).unwrap();
        assert_eq!(import(&source, &source).unwrap_err(), IO_ERROR);
        assert_eq!(fs::read(source).unwrap(), original);
    }
}
