use super::{FullChannelMixMetadata, MetadataError, Representation, unsupported};
use crate::{ACE_AUDIO_CHANNELS, AceAudioChannel, AceFrame, AceStreamKind};

/// Discrete speaker identities. No azimuth or virtualizer is inferred.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Speaker {
    C,
    L,
    R,
    Ls,
    Rs,
    Lfe1,
    Cs,
    Lh,
    Rh,
    Lsr,
    Rsr,
    Ch,
    Oh,
    Lc,
    Rc,
    Lw,
    Rw,
    Lss,
    Rss,
    Lfe2,
    Lhs,
    Rhs,
    Chr,
    Lhr,
    Rhr,
    Cbf,
    Lbf,
    Rbf,
    Ltf,
    Rtf,
    Ltr,
    Rtr,
}
use Speaker::*;
const GROUPS: [&[Speaker]; 20] = [
    &[C],
    &[L, R],
    &[Ls, Rs],
    &[Lfe1],
    &[Cs],
    &[Lh, Rh],
    &[Lsr, Rsr],
    &[Ch],
    &[Oh],
    &[Lc, Rc],
    &[Lw, Rw],
    &[Lss, Rss],
    &[Lfe2],
    &[Lhs, Rhs],
    &[Chr],
    &[Lhr, Rhr],
    &[Cbf],
    &[Lbf, Rbf],
    &[Ltf, Rtf],
    &[Ltr, Rtr],
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SpeakerLayout(u32);
impl SpeakerLayout {
    pub fn new(mask: u32) -> Result<Self, MetadataError> {
        if mask == 0 {
            return Err(MetadataError::InvalidField("empty speaker mask"));
        }
        if mask & !0xfffff != 0 {
            return Err(unsupported("reserved speaker mask bits", mask));
        }
        Ok(Self(mask))
    }
    pub fn from_index(index: u8) -> Result<Self, MetadataError> {
        // Layout index 8 is unsupported. Explicit speaker masks remain usable.
        const MASKS: [u32; 14] = [
            1, 2, 6, 15, 31, 0x84b, 47, 0x802f, 0, 0x886b, 0x3fbfb, 3, 7, 0x843,
        ];
        let mask = MASKS.get(usize::from(index)).copied().unwrap_or(0);
        if mask == 0 {
            return Err(unsupported("layout index", index.into()));
        }
        Self::new(mask)
    }
    pub fn mask(self) -> u32 {
        self.0
    }
    pub fn channels(self) -> usize {
        self.groups().map(|(_, speakers)| speakers.len()).sum()
    }
    /// Channel order, including LFE: ascending group bit, left first.
    pub fn speakers(self) -> impl Iterator<Item = Speaker> {
        self.groups()
            .flat_map(|(_, speakers)| speakers.iter().copied())
    }
    fn groups(self) -> impl Iterator<Item = (usize, &'static [Speaker])> {
        GROUPS
            .iter()
            .copied()
            .enumerate()
            .filter(move |(bit, _)| self.0 & (1 << bit) != 0)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SpeakerRoute {
    pub source: AceAudioChannel,
    pub speaker: Speaker,
    /// Destination in SpeakerLayout::speakers(), NOT a platform channel mask.
    pub destination: u8,
}
const EMPTY: SpeakerRoute = SpeakerRoute {
    source: AceAudioChannel {
        stream_index: 0,
        channel_in_stream: 0,
        kind: AceStreamKind::Mono,
    },
    speaker: C,
    destination: 0,
};

/// Metadata-derived routing of ACE planes, with no sample conversion or mixing.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpeakerRouting {
    routes: [SpeakerRoute; ACE_AUDIO_CHANNELS],
    count: usize,
}
impl SpeakerRouting {
    pub fn new(
        metadata: &FullChannelMixMetadata,
        ace: &AceFrame<'_>,
    ) -> Result<Self, MetadataError> {
        if metadata.representation != Representation::Channels {
            return Err(unsupported(
                "speaker routing representation",
                metadata.representation as u32,
            ));
        }
        if ace.info.streamset_id != 0 {
            return Err(unsupported("streamset ID", ace.info.streamset_id));
        }
        let layout = metadata.layout;
        if layout.channels() > ACE_AUDIO_CHANNELS
            || layout.channels() != usize::from(ace.channels())
        {
            return Err(MetadataError::ChannelMismatch);
        }
        let mut result = Self {
            routes: [EMPTY; ACE_AUDIO_CHANNELS],
            count: 0,
        };
        let mut used = 0u32;
        for (stream_index, stream) in ace.streams().iter().enumerate() {
            let mut destination = 0;
            let mut found = false;
            for (group, speakers) in layout.groups() {
                let kind = if group == 3 || group == 12 {
                    AceStreamKind::Lfe
                } else if speakers.len() == 2 {
                    AceStreamKind::Stereo
                } else {
                    AceStreamKind::Mono
                };
                if used & (1 << group) == 0 && kind == stream.kind {
                    for (channel, &speaker) in speakers.iter().enumerate() {
                        result.routes[result.count] = SpeakerRoute {
                            source: AceAudioChannel {
                                stream_index: stream_index as u8,
                                channel_in_stream: channel as u8,
                                kind,
                            },
                            speaker,
                            destination: (destination + channel) as u8,
                        };
                        result.count += 1;
                    }
                    used |= 1 << group;
                    found = true;
                    break;
                }
                destination += speakers.len();
            }
            if !found {
                return Err(MetadataError::ChannelMismatch);
            }
        }
        if used != layout.mask() {
            return Err(MetadataError::ChannelMismatch);
        }
        Ok(result)
    }
    /// Routes in encoded ACE plane order, matching AceAudioFrame::channels().
    pub fn routes(&self) -> &[SpeakerRoute] {
        &self.routes[..self.count]
    }
}
