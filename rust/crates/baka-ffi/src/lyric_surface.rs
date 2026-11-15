//! Native lyric shaping, glyph rasterization and premultiplied RGBA composition.
//! Layouts and glyph coverage survive frame changes; Android presents directly
//! to a Surface on its render worker, without transferring pixels through Dart.
#[path = "lyric_document.rs"]
mod document;

use cosmic_text::{
    Align, Attrs, Buffer, CacheKey, Family, FontSystem, Metrics, Shaping, SwashCache, SwashContent,
    SwashImage, Weight, Wrap,
};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    ffi::{CStr, CString, c_char},
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicU64, Ordering},
    },
};
use unicode_segmentation::UnicodeSegmentation;

struct Fonts {
    system: FontSystem,
    cache: SwashCache,
    atlas: HashMap<CacheKey, Arc<SwashImage>>,
    glows: HashMap<(CacheKey, u16), Arc<SwashImage>>,
    atlas_bytes: usize,
}
impl Fonts {
    fn image(&mut self, key: CacheKey) -> Option<Arc<SwashImage>> {
        if let Some(image) = self.atlas.get(&key) {
            return Some(image.clone());
        }
        let image = Arc::new(self.cache.get_image_uncached(&mut self.system, key)?);
        if self.atlas.len() >= 4096 || self.atlas_bytes + image.data.len() > 32 * 1024 * 1024 {
            self.atlas.clear();
            self.glows.clear();
            self.atlas_bytes = 0;
        }
        self.atlas_bytes += image.data.len();
        self.atlas.insert(key, image.clone());
        Some(image)
    }

    fn glow(&mut self, key: CacheKey, image: &SwashImage, sigma: f32) -> Arc<SwashImage> {
        let bucket = (sigma * 8.).ceil().max(1.) as u16;
        if let Some(glow) = self.glows.get(&(key, bucket)) {
            return glow.clone();
        }
        let glow = Arc::new(blurred_glyph(image, bucket as f32 / 8.));
        if self.atlas.len() + self.glows.len() >= 4096
            || self.atlas_bytes + glow.data.len() > 32 * 1024 * 1024
        {
            self.atlas.clear();
            self.glows.clear();
            self.atlas_bytes = 0;
        }
        self.atlas_bytes += glow.data.len();
        self.glows.insert((key, bucket), glow.clone());
        glow
    }
}
// cosmic-text 0.14 uses an EMPTY Android fallback list. Without this,
// missing Roboto glyphs depend on font-directory order (including serif faces).
#[cfg(target_os = "android")]
struct AndroidLyricFallback;
#[cfg(target_os = "android")]
impl cosmic_text::Fallback for AndroidLyricFallback {
    fn common_fallback(&self) -> &[&'static str] {
        &[
            "Roboto",
            "Noto Sans CJK SC",
            "Noto Sans CJK JP",
            "Noto Color Emoji",
        ]
    }
    fn forbidden_fallback(&self) -> &[&'static str] {
        &[]
    }
    fn script_fallback(&self, script: unicode_script::Script, _: &str) -> &[&'static str] {
        match script {
            unicode_script::Script::Hiragana | unicode_script::Script::Katakana => {
                &["Noto Sans CJK JP"]
            }
            unicode_script::Script::Han => &["Noto Sans CJK SC", "Noto Sans CJK JP"],
            _ => &[],
        }
    }
}

fn fonts() -> &'static Mutex<Fonts> {
    static FONTS: OnceLock<Mutex<Fonts>> = OnceLock::new();
    FONTS.get_or_init(|| {
        #[cfg(not(target_os = "android"))]
        let mut system = FontSystem::new();
        #[cfg(target_os = "android")]
        let system = {
            let mut db = cosmic_text::fontdb::Database::new();
            db.load_fonts_dir("/system/fonts");
            db.load_fonts_dir("/product/fonts");
            db.set_sans_serif_family("Roboto");
            FontSystem::new_with_locale_and_db_and_fallback(
                "zh-CN".into(),
                db,
                AndroidLyricFallback,
            )
        };
        #[cfg(target_os = "windows")]
        system.db_mut().set_sans_serif_family("Segoe UI");
        Mutex::new(Fonts {
            system,
            cache: SwashCache::new(),
            atlas: HashMap::new(),
            glows: HashMap::new(),
            atlas_bytes: 0,
        })
    })
}

#[derive(Clone, Debug)]
struct Span {
    begin: usize,
    end: usize,
    start: f64,
    duration: f64,
    word: usize,
}
#[derive(Clone)]
struct Sprite {
    image: Arc<SwashImage>,
    cache_key: CacheKey,
    glow: Option<Arc<SwashImage>>,
    glow_strength: f32,
    glow_duration: f64,
    x: f32,
    y: f32,
    left: f32,
    advance: f32,
    rtl: bool,
    spans: Vec<Span>,
    word: Option<usize>,
    row: usize,
}
#[derive(Clone, Copy, Default)]
struct Bounds {
    left: f32,
    top: f32,
    right: f32,
    bottom: f32,
}
// A viewport owns a complete, atomically replaced display list. Arc references
// keep retired row layouts alive until the last submitted frame releases them.
struct ViewportLayer {
    scene: Arc<Mutex<Scene>>,
    values: [f64; 16],
}
struct Scene {
    width: usize,
    height: usize,
    logical_height: f32,
    ink_width: f32,
    padding: f32,
    sprites: Vec<Sprite>,
    words: Vec<(f64, f64)>,
    motion_input: Vec<f64>,
    motion_output: Vec<f64>,
    bounds: HashMap<(usize, usize), Bounds>,
    pixels: Vec<u8>,
    last_frame: Option<[u64; 5]>,
    viewport: Option<Vec<ViewportLayer>>,
    viewport_dirty: bool,
    document: Option<document::Document>,
    fade_pixels: f64,
}
type Scenes = HashMap<u64, Arc<Mutex<Scene>>>;
fn scenes() -> &'static Mutex<Scenes> {
    static SCENES: OnceLock<Mutex<Scenes>> = OnceLock::new();
    SCENES.get_or_init(Default::default)
}
fn scene(id: u64) -> Option<Arc<Mutex<Scene>>> {
    scenes().lock().ok()?.get(&id).cloned()
}
fn number(v: &Value, k: &str, default: f64) -> f64 {
    v[k].as_f64().filter(|x| x.is_finite()).unwrap_or(default)
}
fn spans(text: &str, words: &[Value]) -> (Vec<Span>, Vec<(f64, f64)>) {
    let mut out = Vec::new();
    let mut times = Vec::new();
    let mut cursor = 0;
    for (word, w) in words.iter().enumerate() {
        let source = w["text"].as_str().unwrap_or("");
        let start = number(w, "start", 0.);
        let duration = number(w, "duration", 0.).max(0.);
        times.push((start, duration));
        let Some((at, source)) = text[cursor..]
            .find(source)
            .filter(|_| !source.is_empty())
            .map(|i| (cursor + i, source))
            .or_else(|| {
                text[cursor..]
                    .find(source.trim())
                    .filter(|_| !source.trim().is_empty())
                    .map(|i| (cursor + i, source.trim()))
            })
        else {
            continue;
        };
        let gs: Vec<_> = source.grapheme_indices(true).collect();
        for (i, (offset, g)) in gs.iter().enumerate() {
            out.push(Span {
                begin: at + offset,
                end: at + offset + g.len(),
                start: start + duration * i as f64 / gs.len() as f64,
                duration: duration / gs.len() as f64,
                word,
            });
        }
        cursor = at + source.len();
    }
    (out, times)
}

fn shape(
    fonts: &mut Fonts,
    text: &str,
    size: f32,
    height: f32,
    width: Option<f32>,
    weight: u16,
    align: Align,
    family: &str,
) -> Buffer {
    let mut buffer = Buffer::new(&mut fonts.system, Metrics::new(size, size * height));
    buffer.set_size(&mut fonts.system, width, None);
    buffer.set_wrap(&mut fonts.system, Wrap::WordOrGlyph);
    buffer.set_text(
        &mut fonts.system,
        text,
        &Attrs::new()
            .family(match family {
                "" | "sans-serif" => Family::SansSerif,
                "serif" => Family::Serif,
                "monospace" => Family::Monospace,
                name => Family::Name(name),
            })
            .weight(Weight(weight)),
        Shaping::Advanced,
    );
    for line in &mut buffer.lines {
        line.set_align(Some(align));
    }
    buffer.shape_until_scroll(&mut fonts.system, false);
    buffer
}

impl Scene {
    fn new(v: &Value) -> Option<Self> {
        if v["viewport"] == true {
            return Some(Self {
                width: 1,
                height: 1,
                logical_height: 1.,
                ink_width: 0.,
                padding: 0.,
                sprites: Vec::new(),
                words: Vec::new(),
                motion_input: Vec::new(),
                motion_output: Vec::new(),
                bounds: HashMap::new(),
                pixels: vec![0; 4],
                last_frame: None,
                viewport: Some(Vec::new()),
                viewport_dirty: true,
                document: None,
                fade_pixels: 0.,
            });
        }
        let text = v["text"].as_str()?;
        if text.len() > 64 * 1024 {
            return None;
        }
        let ratio = number(v, "ratio", 1.).clamp(0.5, 5.) as f32;
        let width = number(v, "width", 400.).clamp(1., 8192.) as f32;
        let size = number(v, "size", 28.).clamp(1., 256.) as f32;
        let words = v["words"].as_array().cloned().unwrap_or_default();
        let ruby = words
            .iter()
            .any(|w| w["ruby"].as_array().is_some_and(|r| !r.is_empty()));
        let line_height = number(v, "height", 1.4).clamp(1., 4.) as f32;
        let line_height = if ruby {
            line_height.max(1.95)
        } else {
            line_height
        };
        // Emphasis grows around each wrapped word fragment's center. Reserve
        // its horizontal expansion too, including wide tablet viewports.
        let padding = (size * 0.6 + width * 0.018 + 2.).ceil();
        let align = match v["align"].as_str().unwrap_or("left") {
            "right" => Align::Right,
            "center" => Align::Center,
            _ => Align::Left,
        };
        let family = v["family"].as_str().unwrap_or("sans-serif");
        let weight = number(v, "weight", 700.).clamp(100., 900.) as u16;
        let mut fonts = fonts().lock().ok()?;
        let buffer = shape(
            &mut fonts,
            text,
            size,
            line_height,
            Some(width),
            weight,
            align,
            family,
        );
        let logical_height = buffer
            .layout_runs()
            .map(|r| r.line_top + r.line_height)
            .fold(size * line_height, f32::max);
        let pixel_width = ((width + padding * 2.) * ratio).ceil() as usize;
        let pixel_height = ((logical_height + padding * 2.) * ratio).ceil() as usize;
        if pixel_width.checked_mul(pixel_height)? > 16 * 1024 * 1024 {
            return None;
        }
        let (spans, times) = spans(text, &words);
        let measure_only = v["measureOnly"] == true;
        let mut scene = Self {
            width: pixel_width,
            height: pixel_height,
            logical_height,
            ink_width: 0.,
            padding,
            sprites: Vec::new(),
            motion_input: times.iter().flat_map(|&(s, d)| [s, d]).collect(),
            motion_output: vec![0.; times.len() * 3],
            words: times,
            bounds: HashMap::new(),
            pixels: Vec::new(),
            last_frame: None,
            viewport: None,
            viewport_dirty: false,
            document: None,
            fade_pixels: 0.,
        };
        let mut offset = 0;
        let line_offsets: Vec<_> = buffer
            .lines
            .iter()
            .map(|line| {
                let start = offset;
                offset += line.text().len() + line.ending().as_str().len();
                start
            })
            .collect();
        for (row, run) in buffer.layout_runs().enumerate() {
            scene.logical_height = scene.logical_height.max(run.line_top + run.line_height);
            scene.ink_width = scene.ink_width.max(run.line_w);
            if measure_only {
                continue;
            }
            for g in run.glyphs {
                let offset = line_offsets.get(run.line_i).copied().unwrap_or(0);
                let gs: Vec<_> = spans
                    .iter()
                    .filter(|s| s.begin < offset + g.end && s.end > offset + g.start)
                    .cloned()
                    .collect();
                let word = gs.first().map(|s| s.word);
                if let Some(w) = word {
                    let b = scene.bounds.entry((w, row)).or_insert(Bounds {
                        left: g.x,
                        top: run.line_top,
                        right: g.x + g.w,
                        bottom: run.line_top + run.line_height,
                    });
                    b.left = b.left.min(g.x);
                    b.right = b.right.max(g.x + g.w);
                }
                let physical =
                    g.physical(((padding) * ratio, (run.line_y + padding) * ratio), ratio);
                if let Some(image) = fonts.image(physical.cache_key) {
                    scene.sprites.push(Sprite {
                        image,
                        cache_key: physical.cache_key,
                        glow: None,
                        glow_strength: 0.,
                        glow_duration: 0.,
                        x: physical.x as f32,
                        y: physical.y as f32,
                        left: (g.x + padding) * ratio,
                        advance: g.w * ratio,
                        rtl: g.level.is_rtl(),
                        spans: gs,
                        word,
                        row,
                    });
                }
            }
        }
        // Ruby is laid out separately over each visual fragment of its parent
        // word. Wrapped fragments receive only their share of the annotation.
        for (w, value) in words.iter().enumerate() {
            if measure_only {
                break;
            }
            let Some(ruby) = value["ruby"].as_array().filter(|r| !r.is_empty()) else {
                continue;
            };
            let ruby_text: String = ruby.iter().filter_map(|r| r["text"].as_str()).collect();
            let (ruby_spans, _) = spans_for_ruby(&ruby_text, ruby, w);
            let rb = shape(
                &mut fonts,
                &ruby_text,
                size * 0.42,
                1.,
                None,
                weight,
                Align::Left,
                family,
            );
            let rw = rb.layout_runs().map(|r| r.line_w).fold(0., f32::max);
            let mut fragments: Vec<_> = scene
                .bounds
                .iter()
                .filter(|((word, _), _)| *word == w)
                .map(|((_, row), b)| (*row, *b))
                .collect();
            fragments.sort_by_key(|(row, _)| *row);
            let total: f32 = fragments.iter().map(|(_, b)| b.right - b.left).sum();
            let mut covered = 0.;
            for (row, b) in fragments {
                let start = covered / total.max(1.) * rw;
                covered += b.right - b.left;
                let end = covered / total.max(1.) * rw;
                let x = (b.left + b.right - (end - start)) / 2. - start;
                for run in rb.layout_runs() {
                    for g in run
                        .glyphs
                        .iter()
                        .filter(|g| g.x + g.w / 2. >= start && g.x + g.w / 2. < end + 0.01)
                    {
                        let physical = g.physical(
                            (
                                (padding + x) * ratio,
                                (padding + b.top + run.line_y) * ratio,
                            ),
                            ratio,
                        );
                        if let Some(image) = fonts.image(physical.cache_key) {
                            scene.sprites.push(Sprite {
                                image,
                                cache_key: physical.cache_key,
                                glow: None,
                                glow_strength: 0.,
                                glow_duration: 0.,
                                x: physical.x as f32,
                                y: physical.y as f32,
                                left: (g.x + x + padding) * ratio,
                                advance: g.w * ratio,
                                rtl: g.level.is_rtl(),
                                spans: ruby_spans
                                    .iter()
                                    .filter(|s| s.begin < g.end && s.end > g.start)
                                    .cloned()
                                    .collect(),
                                word: Some(w),
                                row,
                            });
                        }
                    }
                }
            }
        }
        scene.height = ((scene.logical_height + padding * 2.) * ratio).ceil() as usize;
        if scene.width.checked_mul(scene.height)? > 16 * 1024 * 1024 {
            return None;
        }
        if !measure_only {
            scene.pixels = vec![0; scene.width * scene.height * 4];
        }
        for sprite in &mut scene.sprites {
            let Some(w) = sprite.word else { continue };
            let duration = scene.words[w].1;
            if duration < 1_000_000. {
                continue;
            }
            // Desktop emphasis derives blur from word duration and accentuates
            // the final word. Blur is cached, only its envelope changes per frame.
            let du = (duration / 3_000_000.) as f32;
            let blur = (if du > 1. { du.sqrt() } else { du.powi(3) }) * 0.5;
            let last = w + 1 == scene.words.len();
            sprite.glow_strength = (blur * if last { 1.5 } else { 1. }).min(0.8);
            sprite.glow_duration = duration * if last { 1.2 } else { 1. };
            let sigma = size * ratio * sprite.glow_strength * 0.15;
            sprite.glow = Some(fonts.glow(sprite.cache_key, &sprite.image, sigma));
        }
        for b in scene.bounds.values_mut() {
            b.left = (b.left + padding) * ratio;
            b.right = (b.right + padding) * ratio;
            b.top = (b.top + padding) * ratio;
            b.bottom = (b.bottom + padding) * ratio;
        }
        Some(scene)
    }

    fn render(&mut self, time: f64, dim: u32, bright: u32, amplitude: f64, activity: f64) {
        if self.viewport.is_some() {
            self.render_viewport();
            return;
        }
        let time = if self.words.is_empty() || (dim == bright && amplitude == 0.) {
            0.
        } else {
            let first = self
                .words
                .iter()
                .map(|&(s, _)| s)
                .fold(f64::INFINITY, f64::min);
            let first = self
                .sprites
                .iter()
                .flat_map(|s| &s.spans)
                .map(|s| s.start)
                .fold(first, f64::min)
                - 1.;
            let end = self
                .words
                .iter()
                .map(|&(s, d)| s + d.max(1_000_000.) * 1.2)
                .fold(f64::NEG_INFINITY, f64::max);
            // Ruby may have its own longer timing than the original word.
            let end = self
                .sprites
                .iter()
                .flat_map(|s| &s.spans)
                .map(|s| s.start + s.duration)
                .fold(end, f64::max);
            time.clamp(first, end)
        };
        let key = [
            time.to_bits(),
            dim as u64,
            bright as u64,
            amplitude.to_bits(),
            activity.to_bits(),
        ];
        if self.last_frame == Some(key) {
            return;
        }
        self.last_frame = Some(key);
        self.pixels.fill(0);
        unsafe {
            super::lyric_render::baka_lyric_word_frames(
                self.motion_input.as_ptr(),
                self.words.len(),
                time,
                amplitude,
                activity,
                self.motion_output.as_mut_ptr(),
            );
        }
        let dim = rgba(dim);
        let bright = rgba(bright);
        // Draw glow behind every glyph, avoiding overpainting neighboring ink.
        for glow_pass in [true, false] {
            for sprite in &self.sprites {
                let glow_alpha = if glow_pass && amplitude > 0. && activity > 0. {
                    sprite.word.map_or(0., |w| {
                        let elapsed = time - self.words[w].0;
                        if elapsed <= 0. || elapsed >= sprite.glow_duration {
                            return 0.;
                        }
                        super::baka_lyric_motion(elapsed, sprite.glow_duration, 1) as f32
                            * sprite.glow_strength
                            * activity as f32
                    })
                } else {
                    0.
                };
                let image = if glow_pass {
                    if glow_alpha <= 0. {
                        continue;
                    }
                    let Some(glow) = &sprite.glow else { continue };
                    glow
                } else {
                    &sprite.image
                };
                let p = image.placement;
                let (lift, scale, cx, cy) = sprite
                    .word
                    .and_then(|w| {
                        self.bounds.get(&(w, sprite.row)).map(|b| {
                            (
                                self.motion_output[w * 3 + 1] as f32,
                                self.motion_output[w * 3 + 2] as f32,
                                (b.left + b.right) / 2.,
                                (b.top + b.bottom) / 2.,
                            )
                        })
                    })
                    .unwrap_or((0., 1., 0., 0.));
                let left = sprite.x + p.left as f32;
                let top = sprite.y - p.top as f32;
                let x0 = ((left - cx) * scale + cx).floor().max(0.) as usize;
                let y0 = ((top - cy) * scale + cy + lift).floor().max(0.) as usize;
                let x1 = (((left + p.width as f32 - cx) * scale + cx).ceil().max(0.) as usize)
                    .min(self.width);
                let y1 = (((top + p.height as f32 - cy) * scale + cy + lift)
                    .ceil()
                    .max(0.) as usize)
                    .min(self.height);
                for y in y0..y1 {
                    for x in x0..x1 {
                        let sx = (x as f32 + 0.5 - cx) / scale + cx - left - 0.5;
                        let sy = (y as f32 + 0.5 - cy - lift) / scale + cy - top - 0.5;
                        let sample = sample(image, sx, sy);
                        if sample[3] <= 0. {
                            continue;
                        }
                        let fraction = if glow_pass || sprite.spans.is_empty() {
                            0.
                        } else {
                            let px = (sx + left - sprite.left) / sprite.advance.max(0.001);
                            let px = if sprite.rtl { 1. - px } else { px };
                            let count = sprite.spans.len() as f32;
                            let index = (px * count).floor().clamp(0., count - 1.) as usize;
                            let span = &sprite.spans[index];
                            let progress =
                                super::lyric_render::progress(time - span.start, span.duration)
                                    as f32;
                            if progress <= 0. {
                                0.
                            } else if progress >= 1. {
                                1.
                            } else {
                                let width = sprite.advance / count;
                                let feather = (width * 0.65).min(p.height as f32 * 0.32).max(0.01);
                                let edge = -feather + (width + 2. * feather) * progress;
                                ((edge - (px * count - index as f32) * width + feather)
                                    / (2. * feather))
                                    .clamp(0., 1.)
                            }
                        };
                        let mut color = [0.; 4];
                        for i in 0..4 {
                            color[i] = dim[i] + (bright[i] - dim[i]) * fraction;
                        }
                        if glow_pass {
                            color = [1., 1., 1., glow_alpha * bright[3]];
                        }
                        let alpha = sample[3] * color[3];
                        let at = (y * self.width + x) * 4;
                        for i in 0..3 {
                            let c = if image.content == SwashContent::Color {
                                sample[i]
                            } else {
                                color[i]
                            };
                            self.pixels[at + i] =
                                (c * alpha * 255. + self.pixels[at + i] as f32 * (1. - alpha))
                                    .round()
                                    .clamp(0., 255.) as u8;
                        }
                        self.pixels[at + 3] = (alpha * 255.
                            + self.pixels[at + 3] as f32 * (1. - alpha))
                            .round()
                            .clamp(0., 255.) as u8;
                    }
                }
            }
        }
    }
}

// The affine transform maps source PIXEL centers to viewport pixel centers.
// Clip before sampling; premultiplied source-over avoids dark fringes at fractional
// scroll positions. All rows are composed before ANativeWindow_unlockAndPost.
impl Scene {
    fn render_viewport(&mut self) {
        if !self.viewport_dirty {
            return;
        }
        self.viewport_dirty = false;
        self.pixels.fill(0);
        for layer in self.viewport.as_ref().unwrap() {
            let Ok(mut source) = layer.scene.lock() else {
                continue;
            };
            let v = &layer.values;
            source.render(v[11], v[12] as u32, v[13] as u32, v[14], v[15]);
            let (a, b, c, d, tx, ty) = (v[1], v[2], v[3], v[4], v[5], v[6]);
            let determinant = a * d - b * c;
            if determinant.abs() < 1e-8 {
                continue;
            }
            let corners = [
                (0., 0.),
                (source.width as f64, 0.),
                (0., source.height as f64),
                (source.width as f64, source.height as f64),
            ];
            let mut bounds = [
                f64::INFINITY,
                f64::INFINITY,
                f64::NEG_INFINITY,
                f64::NEG_INFINITY,
            ];
            for (x, y) in corners {
                let px = a * x + c * y + tx;
                let py = b * x + d * y + ty;
                bounds[0] = bounds[0].min(px);
                bounds[1] = bounds[1].min(py);
                bounds[2] = bounds[2].max(px);
                bounds[3] = bounds[3].max(py);
            }
            let left = bounds[0].max(v[7]).floor().max(0.) as usize;
            let top = bounds[1].max(v[8]).floor().max(0.) as usize;
            let right = (bounds[2].min(v[9]).ceil().max(0.) as usize).min(self.width);
            let bottom = (bounds[3].min(v[10]).ceil().max(0.) as usize).min(self.height);
            // Production rows only translate. Integer offsets need neither an
            // inverse affine transform nor four bilinear samples per pixel.
            if a == 1.
                && b == 0.
                && c == 0.
                && d == 1.
                && tx.fract() == 0.
                && ty.fract() == 0.
                && v[7..11].iter().all(|v| v.fract() == 0.)
            {
                for y in top..bottom {
                    let sy = (y as f64 - ty) as usize;
                    for x in left..right {
                        let sx = (x as f64 - tx) as usize;
                        let from = (sy * source.width + sx) * 4;
                        let alpha = source.pixels[from + 3] as u32;
                        if alpha == 0 {
                            continue;
                        }
                        let to = (y * self.width + x) * 4;
                        for k in 0..4 {
                            self.pixels[to + k] = (source.pixels[from + k] as u32
                                + (self.pixels[to + k] as u32 * (255 - alpha) + 127) / 255)
                                .min(255) as u8;
                        }
                    }
                }
                continue;
            }
            for y in top..bottom {
                for x in left..right {
                    let dx = x as f64 + 0.5 - tx;
                    let dy = y as f64 + 0.5 - ty;
                    let sx = (d * dx - c * dy) / determinant - 0.5;
                    let sy = (-b * dx + a * dy) / determinant - 0.5;
                    let ix = sx.floor() as isize;
                    let iy = sy.floor() as isize;
                    let fx = sx - sx.floor();
                    let fy = sy - sy.floor();
                    let mut color = [0.; 4];
                    for (ox, oy, weight) in [
                        (0, 0, (1. - fx) * (1. - fy)),
                        (1, 0, fx * (1. - fy)),
                        (0, 1, (1. - fx) * fy),
                        (1, 1, fx * fy),
                    ] {
                        let px = ix + ox;
                        let py = iy + oy;
                        if px < 0
                            || py < 0
                            || px >= source.width as isize
                            || py >= source.height as isize
                        {
                            continue;
                        }
                        let at = (py as usize * source.width + px as usize) * 4;
                        for k in 0..4 {
                            color[k] += source.pixels[at + k] as f64 * weight;
                        }
                    }
                    // Fractional rectangular clipping preserves edge coverage.
                    let coverage = ((x as f64 + 1.).min(v[9]) - (x as f64).max(v[7])).clamp(0., 1.)
                        * ((y as f64 + 1.).min(v[10]) - (y as f64).max(v[8])).clamp(0., 1.);
                    let alpha = color[3] * coverage / 255.;
                    if alpha <= 0. {
                        continue;
                    }
                    let at = (y * self.width + x) * 4;
                    for k in 0..4 {
                        self.pixels[at + k] = (color[k] * coverage
                            + self.pixels[at + k] as f64 * (1. - alpha))
                            .round()
                            .clamp(0., 255.) as u8;
                    }
                }
            }
        }
        if self.fade_pixels > 0. {
            let edge = self.fade_pixels.min(self.height as f64 / 2.);
            for y in 0..self.height {
                let alpha = ((y as f64 + 0.5) / edge)
                    .min((self.height as f64 - y as f64 - 0.5) / edge)
                    .clamp(0., 1.);
                if alpha >= 1. {
                    continue;
                }
                for byte in &mut self.pixels[y * self.width * 4..(y + 1) * self.width * 4] {
                    *byte = (*byte as f64 * alpha).round() as u8;
                }
            }
        }
    }
}

/// One packed display list per Flutter frame. Validation is transactional: stale
/// handles, cycles, invalid transforms or dimensions leave the last frame intact.
/// Each record: id,a,b,c,d,tx,ty,clipLTRB,time,dim,bright,amplitude,activity.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_viewport_update(
    id: u64,
    width: u32,
    height: u32,
    records: *const f64,
    count: usize,
) -> i32 {
    if width == 0
        || height == 0
        || width > 8192
        || height > 8192
        || width as u64 * height as u64 > 16 * 1024 * 1024
        || count > 1024
        || (count > 0 && records.is_null())
    {
        return -1;
    }
    let Some(target) = scene(id) else { return -1 };
    let data = if count == 0 {
        &[][..]
    } else {
        unsafe { std::slice::from_raw_parts(records, count * 16) }
    };
    let mut layers = Vec::with_capacity(count);
    for record in data.as_chunks::<16>().0.iter() {
        if record.iter().any(|v| !v.is_finite())
            || record[0] <= 0.
            || record[0].fract() != 0.
            || record[0] >= 9007199254740992.
            || record[0] as u64 == id
            || record[9] < record[7]
            || record[10] < record[8]
            || record[14] < 0.
            || record[14] > 512.
            || !(0. ..=1.).contains(&record[15])
        {
            return -1;
        }
        let Some(source) = scene(record[0] as u64) else {
            return -1;
        };
        // Forbid nested viewports, including indirect cycles and lock inversion.
        {
            // Submission runs on Flutter's UI isolate. Never wait for glyph
            // composition on the render worker; retry the latest frame instead.
            let source = match source.try_lock() {
                Ok(source) => source,
                Err(std::sync::TryLockError::WouldBlock) => return 2,
                Err(_) => return -1,
            };
            if source.viewport.is_some() || source.pixels.is_empty() {
                return -1;
            }
        }
        layers.push(ViewportLayer {
            scene: source,
            values: record.try_into().unwrap(),
        });
    }
    let mut target = match target.try_lock() {
        Ok(target) => target,
        Err(std::sync::TryLockError::WouldBlock) => return 2,
        Err(_) => return -1,
    };
    if target.viewport.is_none() {
        return -1;
    }
    target.width = width as usize;
    target.height = height as usize;
    target.logical_height = height as f32;
    target
        .pixels
        .resize(width as usize * height as usize * 4, 0);
    target.viewport = Some(layers);
    target.viewport_dirty = true;
    0
}

fn blurred_glyph(image: &SwashImage, sigma: f32) -> SwashImage {
    let radius = (sigma * 3.).ceil() as usize;
    let width = image.placement.width as usize + radius * 2;
    let height = image.placement.height as usize + radius * 2;
    let mut kernel: Vec<f32> = (0..=radius * 2)
        .map(|i| (-0.5 * ((i as f32 - radius as f32) / sigma).powi(2)).exp())
        .collect();
    let sum: f32 = kernel.iter().sum();
    kernel.iter_mut().for_each(|v| *v /= sum);
    let mut horizontal = vec![0.; width * height];
    for y in radius..height - radius {
        for x in 0..width {
            for (i, &weight) in kernel.iter().enumerate() {
                let sx = x as isize + i as isize - radius as isize * 2;
                if sx >= 0 && sx < image.placement.width as isize {
                    horizontal[y * width + x] +=
                        sample(image, sx as f32, (y - radius) as f32)[3] * weight;
                }
            }
        }
    }
    let mut glow = SwashImage::new();
    glow.placement = image.placement;
    glow.placement.left -= radius as i32;
    glow.placement.top += radius as i32;
    glow.placement.width = width as u32;
    glow.placement.height = height as u32;
    glow.data = vec![0; width * height];
    for y in 0..height {
        for x in 0..width {
            let mut alpha = 0.;
            for (i, &weight) in kernel.iter().enumerate() {
                let sy = y as isize + i as isize - radius as isize;
                if sy >= 0 && sy < height as isize {
                    alpha += horizontal[sy as usize * width + x] * weight;
                }
            }
            glow.data[y * width + x] = (alpha * 255.).round() as u8;
        }
    }
    glow
}
fn spans_for_ruby(text: &str, words: &[Value], parent: usize) -> (Vec<Span>, Vec<(f64, f64)>) {
    let (mut s, t) = spans(text, words);
    for span in &mut s {
        span.word = parent;
    }
    (s, t)
}
fn rgba(argb: u32) -> [f32; 4] {
    [
        (argb >> 16 & 255) as f32 / 255.,
        (argb >> 8 & 255) as f32 / 255.,
        (argb & 255) as f32 / 255.,
        (argb >> 24) as f32 / 255.,
    ]
}
fn sample(image: &SwashImage, x: f32, y: f32) -> [f32; 4] {
    let mut out = [0.; 4];
    let ix = x.floor() as i32;
    let iy = y.floor() as i32;
    let fx = x - x.floor();
    let fy = y - y.floor();
    for (dx, dy, w) in [
        (0, 0, (1. - fx) * (1. - fy)),
        (1, 0, fx * (1. - fy)),
        (0, 1, (1. - fx) * fy),
        (1, 1, fx * fy),
    ] {
        let px = ix + dx;
        let py = iy + dy;
        if px < 0
            || py < 0
            || px >= image.placement.width as i32
            || py >= image.placement.height as i32
        {
            continue;
        }
        let at = py as usize * image.placement.width as usize + px as usize;
        match image.content {
            SwashContent::Mask => out[3] += image.data[at] as f32 / 255. * w,
            SwashContent::Color => {
                for i in 0..4 {
                    out[i] += image.data[at * 4 + i] as f32 / 255. * w;
                }
            }
            SwashContent::SubpixelMask => {
                out[3] += image.data[at * 4..at * 4 + 3]
                    .iter()
                    .copied()
                    .max()
                    .unwrap_or(0) as f32
                    / 255.
                    * w
            }
        }
    }
    out
}

/// Returns owned JSON with an opaque registry id and layout/texture dimensions.
/// No Rust allocation address is exposed as a handle.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_scene_create(input: *const c_char) -> *mut c_char {
    if input.is_null() {
        return std::ptr::null_mut();
    }
    let result = std::panic::catch_unwind(|| {
        let raw = unsafe { CStr::from_ptr(input) }.to_str().ok()?;
        if raw.len() > 2 * 1024 * 1024 {
            return None;
        }
        let value: Value = serde_json::from_str(raw).ok()?;
        let scene = Scene::new(&value)?;
        static NEXT: AtomicU64 = AtomicU64::new(1);
        let id = NEXT.fetch_add(1, Ordering::Relaxed);
        let output = json!({"id":id,"width":scene.width,"height":scene.height,"layoutHeight":scene.logical_height,"inkWidth":scene.ink_width,"padding":scene.padding});
        let mut all = scenes().lock().ok()?;
        if all.len() >= 2048 {
            return None;
        }
        all.insert(id, Arc::new(Mutex::new(scene)));
        CString::new(output.to_string()).ok()
    });
    result
        .ok()
        .flatten()
        .map_or(std::ptr::null_mut(), CString::into_raw)
}
#[unsafe(no_mangle)]
pub extern "C" fn baka_lyric_scene_free(id: u64) {
    if let Ok(mut all) = scenes().lock() {
        all.remove(&id);
    }
}
/// Writes premultiplied RGBA into caller-owned memory. Used by host preview/tests.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_lyric_scene_pixels(
    id: u64,
    time: f64,
    dim: u32,
    bright: u32,
    amplitude: f64,
    activity: f64,
    out: *mut u8,
    len: usize,
) -> i32 {
    if out.is_null() || !time.is_finite() || !amplitude.is_finite() || !activity.is_finite() {
        return -1;
    }
    let Some(scene) = scene(id) else {
        return -1;
    };
    let Ok(mut scene) = scene.lock() else {
        return -1;
    };
    if scene.pixels.is_empty() || len < scene.pixels.len() {
        return -1;
    }
    scene.render(
        time,
        dim,
        bright,
        amplitude.clamp(0., 512.),
        activity.clamp(0., 1.),
    );
    unsafe {
        std::ptr::copy_nonoverlapping(scene.pixels.as_ptr(), out, scene.pixels.len());
    }
    0
}

#[cfg(target_os = "android")]
mod android {
    use super::*;
    use jni::{
        EnvUnowned,
        objects::{JClass, JObject},
        sys::{jdouble, jint, jlong},
    };
    #[repr(C)]
    struct WindowBuffer {
        width: i32,
        height: i32,
        stride: i32,
        format: i32,
        bits: *mut std::ffi::c_void,
        reserved: [u32; 6],
    }
    #[link(name = "android")]
    unsafe extern "C" {
        fn ANativeWindow_fromSurface(
            env: *mut jni::sys::JNIEnv,
            surface: jni::sys::jobject,
        ) -> *mut std::ffi::c_void;
        fn ANativeWindow_release(window: *mut std::ffi::c_void);
        fn ANativeWindow_setBuffersGeometry(
            window: *mut std::ffi::c_void,
            width: i32,
            height: i32,
            format: i32,
        ) -> i32;
        fn ANativeWindow_lock(
            window: *mut std::ffi::c_void,
            buffer: *mut WindowBuffer,
            rect: *mut std::ffi::c_void,
        ) -> i32;
        fn ANativeWindow_unlockAndPost(window: *mut std::ffi::c_void) -> i32;
    }
    #[unsafe(no_mangle)]
    pub extern "system" fn Java_cc_baka_music_NativeLyricsPlugin_nativeDraw(
        env: EnvUnowned,
        _class: JClass,
        id: jlong,
        surface: JObject,
        time: jdouble,
        dim: jlong,
        bright: jlong,
        amplitude: jdouble,
        activity: jdouble,
    ) -> jint {
        let Some(scene) = scene(id as u64) else {
            return -1;
        };
        let Ok(mut scene) = scene.lock() else {
            return -1;
        };
        if scene.pixels.is_empty() {
            return -1;
        }
        if !time.is_finite() || !amplitude.is_finite() || !activity.is_finite() {
            return -1;
        }
        scene.render(
            time,
            dim as u32,
            bright as u32,
            amplitude.clamp(0., 512.),
            activity.clamp(0., 1.),
        );
        unsafe {
            let window = ANativeWindow_fromSurface(env.as_raw(), surface.as_raw());
            if window.is_null() {
                return -2;
            }
            let mut result = ANativeWindow_setBuffersGeometry(
                window,
                scene.width as i32,
                scene.height as i32,
                1,
            );
            if result == 0 {
                let mut buffer: WindowBuffer = std::mem::zeroed();
                result = ANativeWindow_lock(window, &mut buffer, std::ptr::null_mut());
                if result == 0 {
                    if !buffer.bits.is_null()
                        && buffer.width >= scene.width as i32
                        && buffer.height >= scene.height as i32
                        && buffer.stride >= buffer.width
                    {
                        for row in 0..scene.height {
                            std::ptr::copy_nonoverlapping(
                                scene.pixels.as_ptr().add(row * scene.width * 4),
                                (buffer.bits as *mut u8).add(row * buffer.stride as usize * 4),
                                scene.width * 4,
                            );
                        }
                    } else {
                        result = -3;
                    }
                    let posted = ANativeWindow_unlockAndPost(window);
                    if result == 0 {
                        result = posted;
                    }
                }
            }
            ANativeWindow_release(window);
            result
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn viewport_submission_never_waits_for_renderer() {
        let root = viewport_test_handle(json!({"viewport":true}));
        let row = viewport_test_pixel();
        let records = viewport_test_layer(row);
        let held_root = scene(root).unwrap();
        let guard = held_root.lock().unwrap();
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, records.as_ptr(), 1) },
            2
        );
        drop(guard);
        let held_row = scene(row).unwrap();
        let guard = held_row.lock().unwrap();
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, records.as_ptr(), 1) },
            2
        );
        drop(guard);
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, records.as_ptr(), 1) },
            0
        );
        baka_lyric_scene_free(row);
        baka_lyric_scene_free(root);
    }
    fn viewport_test_handle(value: Value) -> u64 {
        let input = CString::new(value.to_string()).unwrap();
        let output = unsafe { baka_lyric_scene_create(input.as_ptr()) };
        assert!(!output.is_null());
        let text = unsafe { CString::from_raw(output) };
        serde_json::from_slice::<Value>(text.as_bytes()).unwrap()["id"]
            .as_u64()
            .unwrap()
    }
    fn viewport_test_layer(id: u64) -> [f64; 16] {
        [
            id as f64, 1., 0., 0., 1., 0., 0., 0., 0., 8192., 8192., 0., 0., 0., 0., 0.,
        ]
    }
    fn viewport_test_pixel() -> u64 {
        let id = viewport_test_handle(json!({"text":"x","width":10}));
        let source = scene(id).unwrap();
        let mut s = source.lock().unwrap();
        s.width = 1;
        s.height = 1;
        s.pixels = vec![128, 0, 0, 128];
        s.last_frame = Some([0; 5]);
        id
    }
    fn viewport_test_read(id: u64, length: usize) -> Vec<u8> {
        let mut pixels = vec![0; length];
        assert_eq!(
            unsafe { baka_lyric_scene_pixels(id, 0., 0, 0, 0., 0., pixels.as_mut_ptr(), length) },
            0
        );
        pixels
    }
    #[test]
    fn viewport_atomic_swap_keeps_retired_rows_and_rejects_invalid_lists() {
        let root = viewport_test_handle(json!({"viewport":true}));
        let row = viewport_test_pixel();
        let v = viewport_test_layer(row);
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, v.as_ptr(), 1) },
            0
        );
        baka_lyric_scene_free(row);
        // The display list owns the row even after Flutter disposes the widget.
        assert_eq!(&viewport_test_read(root, 16)[..4], &[128, 0, 0, 128]);
        let mut invalid = v;
        invalid[0] = root as f64;
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, invalid.as_ptr(), 1) },
            -1
        );
        assert_eq!(&viewport_test_read(root, 16)[..4], &[128, 0, 0, 128]);
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, v.as_ptr(), 1) },
            -1
        );
        assert_eq!(&viewport_test_read(root, 16)[..4], &[128, 0, 0, 128]);
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 2, 2, std::ptr::null(), 0) },
            0
        );
        assert!(viewport_test_read(root, 16).iter().all(|&v| v == 0));
        baka_lyric_scene_free(root);
    }
    #[test]
    fn viewport_affine_subpixel_clip_and_premultiplied_overlap() {
        let root = viewport_test_handle(json!({"viewport":true}));
        let row = viewport_test_pixel();
        let v = viewport_test_layer(row);
        let overlap = [v, v].concat();
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 3, 3, overlap.as_ptr(), 2) },
            0
        );
        assert_eq!(&viewport_test_read(root, 36)[..4], &[192, 0, 0, 192]);
        let mut shifted = v;
        shifted[5] = 0.5;
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 3, 3, shifted.as_ptr(), 1) },
            0
        );
        assert_eq!(
            &viewport_test_read(root, 36)[..8],
            &[64, 0, 0, 64, 64, 0, 0, 64]
        );
        shifted[7] = 1.;
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 3, 3, shifted.as_ptr(), 1) },
            0
        );
        assert_eq!(
            &viewport_test_read(root, 36)[..8],
            &[0, 0, 0, 0, 64, 0, 0, 64]
        );
        let mut rotated = v;
        rotated[1] = 0.;
        rotated[2] = 1.;
        rotated[3] = -1.;
        rotated[4] = 0.;
        rotated[5] = 2.;
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 3, 3, rotated.as_ptr(), 1) },
            0
        );
        assert_eq!(&viewport_test_read(root, 36)[4..8], &[128, 0, 0, 128]);
        baka_lyric_scene_free(row);
        baka_lyric_scene_free(root);
    }
    #[test]
    fn viewport_handle_survives_repeated_line_and_size_changes() {
        let root = viewport_test_handle(json!({"viewport":true}));
        let root_ref = scene(root).unwrap();
        for i in 0..128 {
            let row = viewport_test_pixel();
            let v = viewport_test_layer(row);
            let width = 2 + i % 4;
            assert_eq!(
                unsafe { baka_lyric_viewport_update(root, width, 4, v.as_ptr(), 1) },
                0
            );
            baka_lyric_scene_free(row);
            assert!(Arc::ptr_eq(&root_ref, &scene(root).unwrap()));
            assert_eq!(
                &viewport_test_read(root, width as usize * 16)[..4],
                &[128, 0, 0, 128]
            );
        }
        let mut invalid = viewport_test_layer(root);
        invalid[1] = f64::NAN;
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, 1, 1, invalid.as_ptr(), 1) },
            -1
        );
        assert_eq!(
            unsafe { baka_lyric_viewport_update(root, u32::MAX, 2, std::ptr::null(), 0) },
            -1
        );
        baka_lyric_scene_free(root);
    }

    #[test]
    fn emphasis_glow_is_visible_cached_and_released() {
        let mut s = Scene::new(&json!({"text":"Glow","width":160,"size":36,
            "words":[{"text":"Glow","start":0,"duration":4000000}]}))
        .unwrap();
        let cached = s.sprites[0].glow.as_ref().unwrap().as_ref() as *const _;
        s.render(2000000., 0x60ffffff, 0xffffffff, 1.8, 1.);
        let with_glow = s.pixels.clone();
        let glows: Vec<_> = s.sprites.iter_mut().map(|s| s.glow.take()).collect();
        s.last_frame = None;
        s.render(2000000., 0x60ffffff, 0xffffffff, 1.8, 1.);
        assert!(
            with_glow
                .as_chunks::<4>()
                .0
                .iter()
                .zip(s.pixels.as_chunks::<4>().0.iter())
                .any(|(glow, ink)| ink[3] == 0 && glow[3] > 0)
        );
        for (sprite, glow) in s.sprites.iter_mut().zip(glows) {
            sprite.glow = glow;
        }
        s.render(2000000., 0x60ffffff, 0x60ffffff, 0., 0.);
        let released = s.pixels.clone();
        s.render(-1., 0x60ffffff, 0x60ffffff, 0., 0.);
        assert_eq!(released, s.pixels);
        s.render(2000000., 0x60ffffff, 0xffffffff, 1.8, 1.);
        assert_eq!(with_glow, s.pixels);
        assert_eq!(
            cached,
            s.sprites[0].glow.as_ref().unwrap().as_ref() as *const _
        );
        for x in 0..s.width {
            assert_eq!(s.pixels[x * 4 + 3], 0);
            assert_eq!(s.pixels[((s.height - 1) * s.width + x) * 4 + 3], 0);
        }
    }

    #[test]
    fn graphemes_and_paragraph_endings_keep_word_clocks() {
        let text = "A👩‍🎤e\u{301}\r字\nB";
        let (spans, _) = spans(text, &[json!({"text":text,"start":1000,"duration":7000})]);
        assert_eq!(spans.len(), 7);
        assert_eq!(&text[spans[1].begin..spans[1].end], "👩‍🎤");
        assert_eq!(spans[2].duration, 1000.);
        let s = Scene::new(&json!({"text":"A\r字\nB","words":[
            {"text":"A","start":0,"duration":100},
            {"text":"字","start":200,"duration":100},
            {"text":"B","start":400,"duration":0}
        ]}))
        .unwrap();
        for word in 0..3 {
            assert!(s.sprites.iter().any(|g| g.word == Some(word)));
        }
    }
    #[test]
    fn measurement_matches_raster_layout_without_pixel_allocation() {
        let mut input = json!({"text":"a narrow 日本語 paragraph","size":28,"width":80});
        let rendered = Scene::new(&input).unwrap();
        input["measureOnly"] = json!(true);
        let measured = Scene::new(&input).unwrap();
        assert_eq!(rendered.logical_height, measured.logical_height);
        assert_eq!(rendered.ink_width, measured.ink_width);
        assert!(measured.pixels.is_empty());
        assert!(measured.sprites.is_empty());
    }
    #[test]
    fn tablet_emphasis_has_transparent_texture_edges() {
        let text = "W".repeat(40);
        let mut s = Scene::new(&json!({"text":text,"width":1200,"size":32,
            "words":[{"text":text,"start":0,"duration":2000000}]}))
        .unwrap();
        s.render(1000000., 0x60ffffff, 0xffffffff, 3., 1.);
        for y in 0..s.height {
            assert_eq!(s.pixels[(y * s.width) * 4 + 3], 0);
            assert_eq!(s.pixels[(y * s.width + s.width - 1) * 4 + 3], 0);
        }
    }
    #[test]
    fn word_gaps_zero_duration_and_cache_are_seekable() {
        let mut s = Scene::new(&json!({"text":"A B","words":[
            {"text":"A","start":0,"duration":500000},
            {"text":"B","start":2000000,"duration":0}
        ]}))
        .unwrap();
        s.render(1500000., 0x40ffffff, 0xffffffff, 0., 1.);
        let gap = s.pixels.clone();
        s.render(1999999., 0x40ffffff, 0xffffffff, 0., 1.);
        assert_eq!(gap, s.pixels);
        s.render(2000000., 0x40ffffff, 0xffffffff, 0., 1.);
        assert_ne!(gap, s.pixels);
        s.render(1500000., 0x40ffffff, 0xffffffff, 0., 1.);
        assert_eq!(gap, s.pixels);
        let buffer = s.pixels.as_ptr();
        s.render(1500000., 0x40ffffff, 0xffffffff, 0., 1.);
        assert_eq!(buffer, s.pixels.as_ptr());
    }
    #[test]
    fn released_handles_and_short_buffers_are_rejected() {
        let raw = CString::new(r#"{"text":"ABC"}"#).unwrap();
        let output = unsafe { baka_lyric_scene_create(raw.as_ptr()) };
        assert!(!output.is_null());
        let value: Value =
            serde_json::from_str(unsafe { CStr::from_ptr(output) }.to_str().unwrap()).unwrap();
        let id = value["id"].as_u64().unwrap();
        unsafe {
            drop(CString::from_raw(output));
        }
        let mut byte = 0u8;
        assert_eq!(
            unsafe { baka_lyric_scene_pixels(id, 0., 0, 0, 0., 0., &mut byte, 1) },
            -1
        );
        baka_lyric_scene_free(id);
        baka_lyric_scene_free(id);
        assert_eq!(
            unsafe { baka_lyric_scene_pixels(id, 0., 0, 0, 0., 0., &mut byte, 1) },
            -1
        );
    }
    #[test]
    fn native_pixels_wrap_highlight_seek_and_release() {
        let mut s=Scene::new(&json!({"text":"ABCDE 中文","width":90,"size":28,"words":[{"text":"ABCDE 中文","start":1000000,"duration":8000000}]})).unwrap();
        assert!(s.logical_height > 40.);
        s.render(0., 0x40404040, 0xffffffff, 0., 1.);
        let pending = s.pixels.clone();
        assert!(pending.iter().skip(3).step_by(4).any(|&a| a > 0));
        s.render(9000000., 0x40404040, 0xffffffff, 0., 1.);
        let sung = s.pixels.clone();
        assert!(
            sung.iter().map(|&a| a as u64).sum::<u64>()
                > pending.iter().map(|&a| a as u64).sum::<u64>()
        );
        s.render(0., 0x40404040, 0xffffffff, 0., 1.);
        assert_eq!(pending, s.pixels);
        s.render(9000000., 0x40404040, 0x40404040, 0., 0.);
        assert_eq!(pending, s.pixels);
    }
    #[test]
    fn ruby_and_bidi_produce_native_coverage() {
        let mut s=Scene::new(&json!({"text":"日本 العربية","width":240,"words":[{"text":"日本","start":0,"duration":1000,"ruby":[{"text":"にほん","start":0,"duration":1000}]}]})).unwrap();
        assert!(s.sprites.iter().any(|s| s.rtl));
        assert!(s.logical_height >= 28. * 1.95);
        s.render(500., 0x60ffffff, 0xffffffff, 0., 1.);
        assert!(s.pixels.iter().any(|&a| a > 0));
        let mut early = Scene::new(&json!({"text":"日本","words":[
            {"text":"日本","start":3000,"duration":1000,"ruby":[
                {"text":"にほん","start":1000,"duration":1000}
            ]}
        ]}))
        .unwrap();
        early.render(0., 0x40ffffff, 0xffffffff, 0., 1.);
        let pending = early.pixels.clone();
        early.render(1500., 0x40ffffff, 0xffffffff, 0., 1.);
        assert_ne!(pending, early.pixels);
    }
}
