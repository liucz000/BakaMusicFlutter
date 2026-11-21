//! Stateful rendering of coherent sources and explicit mono waveform routing.
//!
//! This is the rendering stage, not a DTS-UHD object metadata parser. Inputs
//! must carry real object identity, positions and waveforms from the caller.
//! It does not infer objects from a channel bed. See `docs/OBJECT_RENDERING.md`.
mod panner;

use crate::OutputLayout;
use panner::Panner;

pub const MAX_RENDER_OBJECTS: usize = 224;
/// Global waveform capacity, shared by every rendering entry point.
pub const MAX_RENDER_WAVEFORMS: usize = MAX_RENDER_OBJECTS;
pub const MAX_OBJECT_POINTS: usize = 32;
pub const MAX_RENDER_SAMPLES: usize = 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ObjectRenderError {
    InvalidPosition,
    InvalidExtent,
    InvalidGain,
    InvalidSmoothing,
    InvalidSnapTolerance,
    InvalidWaveform,
    InvalidSamples,
    InvalidBuffer,
    Capacity,
    DuplicateObject,
    DuplicateWaveform,
    UncoveredDirection,
}

impl std::fmt::Display for ObjectRenderError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "object rendering: {self:?}")
    }
}
impl std::error::Error for ObjectRenderError {}

/// Normalize the complete folded source vector before clamping to 0..=1.
/// Amplitude uses its signed sum, including any negative integration gains.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum SourceNormalization {
    #[default]
    Power,
    Amplitude,
}

/// Caller-owned waveform identity. SDK objects can have 1..=255 waveforms;
/// valid indices are 0..=254. Indices may be sparse in this bounded interface.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct WaveformId {
    pub object_id: u32,
    pub waveform_index: u8,
}

impl From<u32> for WaveformId {
    fn from(object_id: u32) -> Self {
        Self {
            object_id,
            waveform_index: 0,
        }
    }
}

/// One coherent source position, in degrees. Negative azimuth is left.
/// Elevation is -90..=90; azimuth is -180..=180. Gain is linear, 0..=16.
/// SDK-compatible panning rounds both angles to the nearest millidegree.
#[derive(Debug, Clone, Copy)]
pub struct PointSource {
    pub azimuth: f32,
    pub elevation: f32,
    pub gain: f32,
}

impl PointSource {
    fn validate(self) -> Result<(), ObjectRenderError> {
        if !self.azimuth.is_finite()
            || !self.elevation.is_finite()
            || !(-180. ..=180.).contains(&self.azimuth)
            || !(-90. ..=90.).contains(&self.elevation)
        {
            return Err(ObjectRenderError::InvalidPosition);
        }
        if !self.gain.is_finite() || !(0. ..=16.).contains(&self.gain) {
            return Err(ObjectRenderError::InvalidGain);
        }
        Ok(())
    }
}

/// Optional controls for a point source. Zero snap tolerance disables snapping.
/// The SDK compares squared Cartesian distance to radians(tolerance)^2 / 4,
/// using the unrounded input direction and physical full-range speakers only.
#[derive(Debug, Clone, Copy)]
pub struct PointSourceControl {
    pub point: PointSource,
    pub snap_tolerance_degrees: f32,
    pub normalization: SourceNormalization,
}

impl From<PointSource> for PointSourceControl {
    fn from(point: PointSource) -> Self {
        Self {
            point,
            snap_tolerance_degrees: 0.,
            normalization: SourceNormalization::Power,
        }
    }
}

impl PointSourceControl {
    fn validate(self) -> Result<(), ObjectRenderError> {
        self.point.validate()?;
        if !self.snap_tolerance_degrees.is_finite()
            || !(0. ..=360.).contains(&self.snap_tolerance_degrees)
        {
            return Err(ObjectRenderError::InvalidSnapTolerance);
        }
        Ok(())
    }
}

/// A coherent source with angular width/height (0..=360 degrees) and rotation
/// (-180..=180 degrees) about its center direction. Zero extents form a point;
/// one zero extent forms a great-circle arc. Positive rotation is about +z in
/// the source's local x/y/-z frame. Gain is linear, 0..=16.
#[derive(Debug, Clone, Copy)]
pub struct ExtendedSource {
    pub azimuth: f32,
    pub elevation: f32,
    pub width: f32,
    pub height: f32,
    pub rotation: f32,
    pub gain: f32,
}

impl ExtendedSource {
    fn validate(self) -> Result<(), ObjectRenderError> {
        PointSource {
            azimuth: self.azimuth,
            elevation: self.elevation,
            gain: self.gain,
        }
        .validate()?;
        if !self.width.is_finite()
            || !self.height.is_finite()
            || !self.rotation.is_finite()
            || !(0. ..=360.).contains(&self.width)
            || !(0. ..=360.).contains(&self.height)
            || !(-180. ..=180.).contains(&self.rotation)
        {
            return Err(ObjectRenderError::InvalidExtent);
        }
        Ok(())
    }
}

/// Normalization control for a coherent extended source.
#[derive(Debug, Clone, Copy)]
pub struct ExtendedSourceControl {
    pub source: ExtendedSource,
    pub normalization: SourceNormalization,
}

impl From<ExtendedSource> for ExtendedSourceControl {
    fn from(source: ExtendedSource) -> Self {
        Self {
            source,
            normalization: SourceNormalization::Power,
        }
    }
}

/// One mono waveform with stable identity and one or more coherent points.
/// Gain is linear, applied once after summing the point gains. `smoothing`
/// is the previous-sample weight (TS 103 584 lambda): 0 = immediate, 1 = hold.
/// Samples must be finite with magnitude <=16; all objects have equal lengths.
#[derive(Debug, Clone, Copy)]
pub struct ObjectBlock<'a> {
    pub id: u32,
    pub samples: &'a [f32],
    pub points: &'a [PointSource],
    pub gain: f32,
    pub smoothing: f32,
}

/// A mono waveform rendered by a mixture of coherent point and extended
/// sources. The combined source count is bounded by `MAX_OBJECT_POINTS`.
/// Identity, gain, smoothing and sample constraints match `ObjectBlock`.
#[derive(Debug, Clone, Copy)]
pub struct SpatialObjectBlock<'a> {
    pub id: u32,
    pub samples: &'a [f32],
    pub points: &'a [PointSource],
    pub extended: &'a [ExtendedSource],
    pub gain: f32,
    pub smoothing: f32,
}

impl<'a> From<ObjectBlock<'a>> for SpatialObjectBlock<'a> {
    fn from(value: ObjectBlock<'a>) -> Self {
        Self {
            id: value.id,
            samples: value.samples,
            points: value.points,
            extended: &[],
            gain: value.gain,
            smoothing: value.smoothing,
        }
    }
}

/// A waveform with controlled coherent point/extended sources. Its combined
/// source count, gain and samples obey the same bounds as `SpatialObjectBlock`.
#[derive(Debug, Clone, Copy)]
pub struct ControlledObjectBlock<'a> {
    pub id: WaveformId,
    pub samples: &'a [f32],
    pub points: &'a [PointSourceControl],
    pub extended: &'a [ExtendedSourceControl],
    pub gain: f32,
    pub smoothing: f32,
}

/// Explicit coherent waveform-to-speaker routing without geometric sources.
/// Destination gains are in `OutputLayout::speakers()` order, finite and
/// 0..=8192, including an explicit LFE route. They are not normalized. Samples
/// and smoothing obey `ObjectBlock` bounds; no extra object gain is applied.
#[derive(Debug, Clone, Copy)]
pub struct CoherentWaveformBlock<'a> {
    pub id: WaveformId,
    pub samples: &'a [f32],
    pub destination_gains: &'a [f32],
    pub smoothing: f32,
}

#[derive(Clone, Copy)]
enum Sources<'a> {
    Spatial(&'a [PointSource], &'a [ExtendedSource]),
    Controlled(&'a [PointSourceControl], &'a [ExtendedSourceControl]),
    DestinationGains(&'a [f32]),
}

impl Sources<'_> {
    fn target(self, panner: &Panner, channels: usize) -> Result<[f32; 10], ObjectRenderError> {
        let mut target = [0.; 10];
        let mut add = |gains: [f32; 10], linear: f32| {
            for (dest, gain) in target.iter_mut().zip(gains) {
                *dest += gain * linear;
            }
        };
        match self {
            Self::Spatial(points, extended) => {
                validate_source_count(points.len(), extended.len())?;
                for point in points {
                    add(panner.pan(*point)?, point.gain);
                }
                for source in extended {
                    add(panner.pan_extended(*source)?, source.gain);
                }
            }
            Self::Controlled(points, extended) => {
                validate_source_count(points.len(), extended.len())?;
                for point in points {
                    add(panner.pan_controlled(*point)?, point.point.gain);
                }
                for source in extended {
                    add(panner.pan_extended_controlled(*source)?, source.source.gain);
                }
            }
            Self::DestinationGains(gains) => {
                if gains.len() != channels {
                    return Err(ObjectRenderError::InvalidBuffer);
                }
                if gains
                    .iter()
                    .any(|g| !g.is_finite() || !(0. ..=8192.).contains(g))
                {
                    return Err(ObjectRenderError::InvalidGain);
                }
                target[..channels].copy_from_slice(gains);
            }
        }
        Ok(target)
    }
}

fn validate_source_count(points: usize, extended: usize) -> Result<(), ObjectRenderError> {
    if points.saturating_add(extended) > MAX_OBJECT_POINTS || (points == 0 && extended == 0) {
        return Err(ObjectRenderError::Capacity);
    }
    Ok(())
}

#[derive(Clone, Copy)]
struct RenderInput<'a> {
    id: WaveformId,
    samples: &'a [f32],
    sources: Sources<'a>,
    gain: f32,
    smoothing: f32,
}

impl<'a> From<ObjectBlock<'a>> for RenderInput<'a> {
    fn from(value: ObjectBlock<'a>) -> Self {
        SpatialObjectBlock::from(value).into()
    }
}

impl<'a> From<SpatialObjectBlock<'a>> for RenderInput<'a> {
    fn from(value: SpatialObjectBlock<'a>) -> Self {
        Self {
            id: value.id.into(),
            samples: value.samples,
            sources: Sources::Spatial(value.points, value.extended),
            gain: value.gain,
            smoothing: value.smoothing,
        }
    }
}

impl<'a> From<ControlledObjectBlock<'a>> for RenderInput<'a> {
    fn from(value: ControlledObjectBlock<'a>) -> Self {
        Self {
            id: value.id,
            samples: value.samples,
            sources: Sources::Controlled(value.points, value.extended),
            gain: value.gain,
            smoothing: value.smoothing,
        }
    }
}

impl<'a> From<CoherentWaveformBlock<'a>> for RenderInput<'a> {
    fn from(value: CoherentWaveformBlock<'a>) -> Self {
        Self {
            id: value.id,
            samples: value.samples,
            sources: Sources::DestinationGains(value.destination_gains),
            gain: 1.,
            smoothing: value.smoothing,
        }
    }
}

#[derive(Debug, Clone, Default)]
struct ObjectState {
    id: Option<WaveformId>,
    previous: [f32; 10],
}

/// Bounded reusable renderer. Construction allocates; rendering does not.
/// Output order is `OutputLayout::speakers()`. LFE is never synthesized from
/// point sources: supply a bed to preserve an explicit LFE waveform.
///
/// Each successful block declares the complete active waveform set. Missing
/// keys are removed; a later reappearance starts with zero gain history. The
/// original object/spatial APIs use waveform index zero. This is a caller-owned
/// lifecycle, not an inferred compressed metadata registration lifecycle. Cloning
/// captures all histories, allowing caller-owned source-bound checkpoints.
/// Invalid blocks change neither PCM nor renderer histories. Reset on seek
/// unless restoring a checkpoint with the corresponding metadata and waveform.
#[derive(Debug, Clone)]
pub struct ObjectRenderer {
    layout: OutputLayout,
    panner: Panner,
    states: Vec<ObjectState>,
    targets: Vec<[f32; 10]>,
}

impl ObjectRenderer {
    pub fn new(layout: OutputLayout) -> Self {
        Self {
            layout,
            panner: Panner::new(layout),
            states: vec![ObjectState::default(); MAX_RENDER_WAVEFORMS],
            targets: vec![[0.; 10]; MAX_RENDER_WAVEFORMS],
        }
    }

    pub fn output_layout(&self) -> OutputLayout {
        self.layout
    }

    pub fn reset(&mut self) {
        self.states.fill(ObjectState::default());
    }

    /// Constant-power gains before the point's linear gain. Inactive output
    /// planes and LFE are zero. This method does not change smoothing history.
    pub fn point_gains(&self, point: PointSource) -> Result<[f32; 10], ObjectRenderError> {
        self.panner.pan(point)
    }

    /// Controlled point gains before its linear gain, without changing history.
    pub fn controlled_point_gains(
        &self,
        point: PointSourceControl,
    ) -> Result<[f32; 10], ObjectRenderError> {
        self.panner.pan_controlled(point)
    }

    /// Gains before the source's gain, without changing history. The folded
    /// vector is power-normalized before negative gains are clamped to zero;
    /// the returned vector can have power below one, including exact silence.
    pub fn extended_gains(&self, source: ExtendedSource) -> Result<[f32; 10], ObjectRenderError> {
        self.panner.pan_extended(source)
    }

    /// Controlled extended gains before its linear gain, without changing history.
    pub fn controlled_extended_gains(
        &self,
        source: ExtendedSourceControl,
    ) -> Result<[f32; 10], ObjectRenderError> {
        self.panner.pan_extended_controlled(source)
    }

    /// Render 1..=1024 frames, replacing the active prefix of every output
    /// plane. An optional bed is in the same output layout and is added without
    /// smoothing. There is no limiter, quantization or algorithmic sample delay
    /// here; the caller owns downstream mastering/output processing.
    pub fn render(
        &mut self,
        objects: &[ObjectBlock<'_>],
        bed: Option<&[&[f32]]>,
        frames: usize,
        output: &mut [&mut [f32]],
    ) -> Result<(), ObjectRenderError> {
        self.render_inner(
            objects,
            bed,
            frames,
            output,
            ObjectRenderError::DuplicateObject,
        )
    }

    /// Render mixed point/extended sources with the same bounded buffers,
    /// per-object history and atomic failure semantics as `render`.
    pub fn render_spatial(
        &mut self,
        objects: &[SpatialObjectBlock<'_>],
        bed: Option<&[&[f32]]>,
        frames: usize,
        output: &mut [&mut [f32]],
    ) -> Result<(), ObjectRenderError> {
        self.render_inner(
            objects,
            bed,
            frames,
            output,
            ObjectRenderError::DuplicateObject,
        )
    }

    /// Render controlled geometric sources, sharing waveform histories and
    /// fixed workspaces with the original APIs.
    pub fn render_controlled(
        &mut self,
        objects: &[ControlledObjectBlock<'_>],
        bed: Option<&[&[f32]]>,
        frames: usize,
        output: &mut [&mut [f32]],
    ) -> Result<(), ObjectRenderError> {
        self.render_inner(
            objects,
            bed,
            frames,
            output,
            ObjectRenderError::DuplicateWaveform,
        )
    }

    /// Render explicit coherent waveform routes with independent per-key EMA.
    /// This entry point does not decode or bind compressed object waveforms.
    pub fn render_waveforms(
        &mut self,
        waveforms: &[CoherentWaveformBlock<'_>],
        bed: Option<&[&[f32]]>,
        frames: usize,
        output: &mut [&mut [f32]],
    ) -> Result<(), ObjectRenderError> {
        self.render_inner(
            waveforms,
            bed,
            frames,
            output,
            ObjectRenderError::DuplicateWaveform,
        )
    }

    fn render_inner<'a, O: Copy + Into<RenderInput<'a>>>(
        &mut self,
        objects: &[O],
        bed: Option<&[&[f32]]>,
        frames: usize,
        output: &mut [&mut [f32]],
        duplicate: ObjectRenderError,
    ) -> Result<(), ObjectRenderError> {
        let channels = self.layout.channels();
        if frames == 0
            || frames > MAX_RENDER_SAMPLES
            || output.len() != channels
            || output.iter().any(|p| p.len() < frames)
        {
            return Err(ObjectRenderError::InvalidBuffer);
        }
        if objects.len() > MAX_RENDER_WAVEFORMS {
            return Err(ObjectRenderError::Capacity);
        }
        if let Some(bed) = bed {
            if bed.len() != channels || bed.iter().any(|p| p.len() != frames) {
                return Err(ObjectRenderError::InvalidBuffer);
            }
            if bed.iter().any(|p| !valid_samples(p)) {
                return Err(ObjectRenderError::InvalidSamples);
            }
        }
        // Validate and calculate every target before committing history or PCM.
        for (i, object) in objects.iter().enumerate() {
            let object = (*object).into();
            if objects[..i].iter().any(|o| (*o).into().id == object.id) {
                return Err(duplicate);
            }
            if object.id.waveform_index == u8::MAX {
                return Err(ObjectRenderError::InvalidWaveform);
            }
            if object.samples.len() != frames || !valid_samples(object.samples) {
                return Err(ObjectRenderError::InvalidSamples);
            }
            if !object.gain.is_finite() || !(0. ..=16.).contains(&object.gain) {
                return Err(ObjectRenderError::InvalidGain);
            }
            if !object.smoothing.is_finite() || !(0. ..=1.).contains(&object.smoothing) {
                return Err(ObjectRenderError::InvalidSmoothing);
            }
            let target = object.sources.target(&self.panner, channels)?;
            self.targets[i] = target.map(|g| g * object.gain);
        }
        for state in &mut self.states {
            if !objects.iter().any(|o| Some((*o).into().id) == state.id) {
                *state = ObjectState::default();
            }
        }
        for (channel, plane) in output.iter_mut().enumerate() {
            if let Some(bed) = bed {
                plane[..frames].copy_from_slice(bed[channel]);
            } else {
                plane[..frames].fill(0.);
            }
        }
        for (i, object) in objects.iter().enumerate() {
            let object = (*object).into();
            let slot = self
                .states
                .iter()
                .position(|s| s.id == Some(object.id))
                .or_else(|| self.states.iter().position(|s| s.id.is_none()))
                .expect("validated active set fits allocated slots");
            let state = &mut self.states[slot];
            state.id = Some(object.id);
            for (channel, plane) in output.iter_mut().enumerate() {
                let target = self.targets[i][channel];
                let mut gain = state.previous[channel];
                for (sample, dest) in object.samples.iter().zip(plane[..frames].iter_mut()) {
                    gain = target * (1. - object.smoothing) + gain * object.smoothing;
                    *dest += sample * gain;
                }
                state.previous[channel] = gain;
            }
        }
        Ok(())
    }
}

fn valid_samples(samples: &[f32]) -> bool {
    samples.iter().all(|s| s.is_finite() && s.abs() <= 16.)
}

#[cfg(test)]
mod tests;
