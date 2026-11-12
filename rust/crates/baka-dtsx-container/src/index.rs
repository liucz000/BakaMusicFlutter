use crate::atoms::{Atoms, be16, be32, be64, required, unique, version};
use crate::tables::{Runs, Sizes, SyncTable, Table};
use crate::{Budget, DtsConfig, Edit, Error, Mp4Index, Result, Sample};
use std::ops::Range;

pub(crate) fn parse(
    data: &[u8],
    mdats: &[Range<u64>],
    selected: Option<u32>,
    budget: &mut Budget,
) -> Result<Mp4Index> {
    let mut mvhd = None;
    let mut tracks = 0;
    let mut track_ids = Vec::new();
    let mut chosen = None;
    let mut ambiguous = false;
    for atom in Atoms::new(data) {
        budget.box_seen()?;
        let atom = atom?;
        match &atom.kind {
            b"mvhd" => unique(&mut mvhd, atom.data)?,
            b"mvex" => return Err(Error::Unsupported("fragmented MP4")),
            b"trak" => {
                tracks += 1;
                if tracks > budget.limits.max_tracks {
                    return Err(Error::Limit("track count"));
                }
                let (id, track) = track_header(atom.data, selected, budget)?;
                budget.push(&mut track_ids, id)?;
                if let Some(track) = track
                    && chosen.replace(track).is_some()
                {
                    ambiguous = true;
                }
            }
            _ => {}
        }
    }
    track_ids.sort_unstable();
    if track_ids.windows(2).any(|pair| pair[0] == pair[1]) {
        return Err(Error::Invalid("duplicate track ID"));
    }
    if ambiguous {
        return Err(Error::AmbiguousTracks);
    }
    let movie_timescale = timescale(required(mvhd, "missing mvhd")?)?.0;
    let track = chosen.ok_or(Error::TrackNotFound)?;
    let edit = track
        .edts
        .map(|data| parse_edit(data, budget))
        .transpose()?
        .flatten();
    let (samples, duration) = sample_index(track.stbl, mdats, edit, budget)?;
    if track.duration.is_some_and(|value| value != duration) {
        return Err(Error::Invalid("mdhd/stts duration mismatch"));
    }
    if edit.is_some_and(|edit| edit.media_time >= duration) {
        return Err(Error::Invalid("edit starts outside media"));
    }
    Ok(Mp4Index {
        track_id: track.id,
        timescale: track.scale,
        movie_timescale,
        sample_rate_hz: track.rate,
        channels: track.channels,
        config: track.config,
        edit,
        media_duration_ticks: duration,
        source_bytes: 0,
        moov_range: 0..0,
        samples,
    })
}

struct Track<'a> {
    id: u32,
    scale: u32,
    duration: Option<u64>,
    rate: u32,
    channels: u16,
    config: DtsConfig,
    stbl: &'a [u8],
    edts: Option<&'a [u8]>,
}

fn timescale(data: &[u8]) -> Result<(u32, Option<u64>)> {
    let (offset, duration) = match version(data)? {
        0 => (12, {
            let n = be32(data, 16)?;
            (n != u32::MAX).then_some(u64::from(n))
        }),
        1 => (20, {
            let n = be64(data, 24)?;
            (n != u64::MAX).then_some(n)
        }),
        _ => return Err(Error::Unsupported("media/movie header version")),
    };
    let scale = be32(data, offset)?;
    if scale == 0 {
        return Err(Error::Invalid("zero timescale"));
    }
    Ok((scale, duration))
}

fn track_header<'a>(
    data: &'a [u8],
    selected: Option<u32>,
    budget: &mut Budget,
) -> Result<(u32, Option<Track<'a>>)> {
    let (mut tkhd, mut mdia, mut edts) = (None, None, None);
    for atom in Atoms::new(data) {
        budget.box_seen()?;
        let a = atom?;
        match &a.kind {
            b"tkhd" => unique(&mut tkhd, a.data)?,
            b"mdia" => unique(&mut mdia, a.data)?,
            b"edts" => unique(&mut edts, a.data)?,
            _ => {}
        }
    }
    let tkhd = required(tkhd, "missing tkhd")?;
    let id = match tkhd.first() {
        Some(0) => be32(tkhd, 12)?,
        Some(1) => be32(tkhd, 20)?,
        _ => return Err(Error::Unsupported("track header version")),
    };
    if id == 0 {
        return Err(Error::Invalid("zero track ID"));
    }
    if selected.is_some_and(|n| n != id) {
        return Ok((id, None));
    }
    let (mut mdhd, mut hdlr, mut minf) = (None, None, None);
    for atom in Atoms::new(required(mdia, "missing mdia")?) {
        budget.box_seen()?;
        let a = atom?;
        match &a.kind {
            b"mdhd" => unique(&mut mdhd, a.data)?,
            b"hdlr" => unique(&mut hdlr, a.data)?,
            b"minf" => unique(&mut minf, a.data)?,
            _ => {}
        }
    }
    let handler = required(hdlr, "missing hdlr")?;
    if handler.get(8..12) != Some(b"soun".as_slice()) {
        return Ok((id, None));
    }
    let (mut stbl, mut dinf) = (None, None);
    for atom in Atoms::new(required(minf, "missing minf")?) {
        budget.box_seen()?;
        let a = atom?;
        match &a.kind {
            b"stbl" => unique(&mut stbl, a.data)?,
            b"dinf" => unique(&mut dinf, a.data)?,
            _ => {}
        }
    }
    let stbl = required(stbl, "missing stbl")?;
    let mut stsd = None;
    for atom in Atoms::new(stbl) {
        budget.box_seen()?;
        let a = atom?;
        if &a.kind == b"stsd" {
            unique(&mut stsd, a.data)?;
        }
    }
    let Some((rate, channels, config)) =
        sample_description(required(stsd, "missing stsd")?, selected.is_some(), budget)?
    else {
        return Ok((id, None));
    };
    local_data_reference(required(dinf, "missing dinf")?, budget)?;
    let (scale, duration) = timescale(required(mdhd, "missing mdhd")?)?;
    Ok((
        id,
        Some(Track {
            id,
            scale,
            duration,
            rate,
            channels,
            config,
            stbl,
            edts,
        }),
    ))
}

fn sample_description(
    data: &[u8],
    explicit: bool,
    budget: &mut Budget,
) -> Result<Option<(u32, u16, DtsConfig)>> {
    if version(data)? != 0 {
        return Err(Error::Unsupported("stsd version"));
    }
    let count = be32(data, 4)? as usize;
    let mut seen = 0;
    let mut found = None;
    for atom in Atoms::new(data.get(8..).ok_or(Error::Invalid("short stsd"))?) {
        budget.box_seen()?;
        let a = atom?;
        seen += 1;
        if &a.kind == b"dtsy" && explicit {
            return Err(Error::Unsupported("DTS UHD Profile 3"));
        }
        if &a.kind != b"dtsx" {
            continue;
        }
        if count != 1 {
            return Err(Error::Unsupported("multiple sample descriptions"));
        }
        if be16(a.data, 6)? != 1 {
            return Err(Error::Unsupported("sample data reference"));
        }
        if be16(a.data, 8)? != 0 {
            return Err(Error::Unsupported("QuickTime audio sample entry version"));
        }
        let channels = be16(a.data, 16)?;
        let rate = be32(a.data, 24)?;
        if rate & 65535 != 0 {
            return Err(Error::Unsupported("fractional audio sample rate"));
        }
        let rate = rate >> 16;
        let mut udts = None;
        for child in Atoms::new(
            a.data
                .get(28..)
                .ok_or(Error::Invalid("short audio entry"))?,
        ) {
            budget.box_seen()?;
            let c = child?;
            match &c.kind {
                b"udts" => unique(&mut udts, c.data)?,
                b"sinf" => return Err(Error::Unsupported("protected audio")),
                _ => {}
            }
        }
        let config = DtsConfig::parse(required(udts, "missing udts")?)?;
        // The sample-entry rate is the base frequency (Annex B), not necessarily
        // the multiplier-adjusted waveform sample rate.
        if rate != config.base_rate_hz || u32::from(channels) != config.channel_mask.count_ones() {
            return Err(Error::Invalid("sample entry/udts format mismatch"));
        }
        found = Some((config.sample_rate_hz, channels, config));
    }
    if seen != count {
        return Err(Error::Invalid("stsd entry count"));
    }
    Ok(found)
}

fn local_data_reference(data: &[u8], budget: &mut Budget) -> Result<()> {
    let mut dref = None;
    for atom in Atoms::new(data) {
        budget.box_seen()?;
        let a = atom?;
        if &a.kind == b"dref" {
            unique(&mut dref, a.data)?;
        }
    }
    let data = required(dref, "missing dref")?;
    if version(data)? != 0 || be32(data, 4)? != 1 {
        return Err(Error::Unsupported("data reference list"));
    }
    let mut entries = Atoms::new(data.get(8..).ok_or(Error::Invalid("short dref"))?);
    budget.box_seen()?;
    let entry = entries.next().ok_or(Error::Invalid("empty dref"))??;
    if &entry.kind != b"url " || entry.data != [0, 0, 0, 1] {
        return Err(Error::Unsupported("external data reference"));
    }
    if entries.next().is_some() {
        return Err(Error::Invalid("extra data reference"));
    }
    Ok(())
}

fn parse_edit(data: &[u8], budget: &mut Budget) -> Result<Option<Edit>> {
    let mut elst = None;
    for atom in Atoms::new(data) {
        budget.box_seen()?;
        let a = atom?;
        if &a.kind == b"elst" {
            unique(&mut elst, a.data)?;
        }
    }
    let data = required(elst, "missing elst")?;
    let stride = match version(data)? {
        0 => 12,
        1 => 20,
        _ => return Err(Error::Unsupported("elst version")),
    };
    let table = Table::new(data, stride, &[0, 1])?;
    if table.count == 0 {
        return Ok(None);
    }
    if table.count != 1 {
        return Err(Error::Unsupported("multiple edit segments"));
    }
    let (duration, media_time, rate) = if stride == 12 {
        (
            u64::from(be32(table.bytes, 0)?),
            i64::from(be32(table.bytes, 4)? as i32),
            be32(table.bytes, 8)?,
        )
    } else {
        (
            be64(table.bytes, 0)?,
            be64(table.bytes, 8)? as i64,
            be32(table.bytes, 16)?,
        )
    };
    if media_time < 0 || rate != 0x00010000 {
        return Err(Error::Unsupported("empty/dwell/non-unit-rate edit"));
    }
    if duration == 0 {
        return Err(Error::Invalid("zero edit duration"));
    }
    Ok(Some(Edit {
        media_time: media_time as u64,
        duration_movie_ticks: duration,
    }))
}

fn sample_index(
    data: &[u8],
    mdats: &[Range<u64>],
    edit: Option<Edit>,
    budget: &mut Budget,
) -> Result<(Vec<Sample>, u64)> {
    let (mut stsz, mut stz2, mut stsc, mut stco, mut co64, mut stts, mut ctts, mut stss) =
        (None, None, None, None, None, None, None, None);
    for atom in Atoms::new(data) {
        budget.box_seen()?;
        let a = atom?;
        match &a.kind {
            b"stsz" => unique(&mut stsz, a.data)?,
            b"stz2" => unique(&mut stz2, a.data)?,
            b"stsc" => unique(&mut stsc, a.data)?,
            b"stco" => unique(&mut stco, a.data)?,
            b"co64" => unique(&mut co64, a.data)?,
            b"stts" => unique(&mut stts, a.data)?,
            b"ctts" => unique(&mut ctts, a.data)?,
            b"stss" => unique(&mut stss, a.data)?,
            b"senc" | b"saiz" | b"saio" => {
                return Err(Error::Unsupported("auxiliary/encrypted samples"));
            }
            _ => {}
        }
    }
    let sizes = match (stsz, stz2) {
        (Some(d), None) => Sizes::new(d, false, budget.limits.max_samples)?,
        (None, Some(d)) => Sizes::new(d, true, budget.limits.max_samples)?,
        _ => return Err(Error::Invalid("missing/duplicate size table")),
    };
    let chunks = match (stco, co64) {
        (Some(d), None) => Table::new(d, 4, &[0])?,
        (None, Some(d)) => Table::new(d, 8, &[0])?,
        _ => return Err(Error::Invalid("missing/duplicate chunk offsets")),
    };
    let mapping = Table::new(required(stsc, "missing stsc")?, 12, &[0])?;
    if mapping.count == 0 || chunks.count == 0 || chunks.count > sizes.count {
        return Err(Error::Invalid("chunk counts"));
    }
    let mut previous = 0;
    let mut expected = 0_usize;
    for i in 0..mapping.count {
        let first = mapping.u32(i, 0)?;
        let per_chunk = mapping.u32(i, 1)?;
        if first <= previous
            || first as usize > chunks.count
            || per_chunk == 0
            || (i == 0 && first != 1)
        {
            return Err(Error::Invalid("stsc ordering/range"));
        }
        if mapping.u32(i, 2)? != 1 {
            return Err(Error::Unsupported("sample description switch"));
        }
        let next = if i + 1 < mapping.count {
            mapping.u32(i + 1, 0)? as usize
        } else {
            chunks.count + 1
        };
        let n = next
            .checked_sub(first as usize)
            .and_then(|n| n.checked_mul(per_chunk as usize))
            .ok_or(Error::Invalid("stsc count overflow"))?;
        expected = expected
            .checked_add(n)
            .ok_or(Error::Invalid("stsc count overflow"))?;
        previous = first;
    }
    if expected != sizes.count {
        return Err(Error::Invalid("chunk/sample count mismatch"));
    }
    let mut durations = Runs::new(required(stts, "missing stts")?, sizes.count, false)?;
    let mut composition = ctts.map(|d| Runs::new(d, sizes.count, true)).transpose()?;
    let mut sync = SyncTable::new(stss, sizes.count)?;
    let mut samples = Vec::new();
    budget.reserve(&mut samples, sizes.count)?;
    let mut ranges = Vec::new();
    budget.reserve(&mut ranges, chunks.count)?;
    let mut mapping_index = 0;
    let mut dts = 0_u64;
    for chunk in 0..chunks.count {
        if mapping_index + 1 < mapping.count
            && mapping.u32(mapping_index + 1, 0)? as usize == chunk + 1
        {
            mapping_index += 1;
        }
        let count = mapping.u32(mapping_index, 1)? as usize;
        let start = chunks.offset(chunk)?;
        let mut offset = start;
        for _ in 0..count {
            let n = samples.len();
            let size = sizes.get(n)?;
            if size == 0 {
                return Err(Error::Invalid("empty compressed sample"));
            }
            if size as usize > budget.limits.max_sample_bytes {
                return Err(Error::Limit("sample size"));
            }
            let end = offset
                .checked_add(u64::from(size))
                .ok_or(Error::Invalid("sample offset overflow"))?;
            let duration = durations.next()? as u32;
            let delta = composition
                .as_mut()
                .map(Runs::next)
                .transpose()?
                .unwrap_or(0);
            let pts = i128::from(dts) + i128::from(delta)
                - i128::from(edit.map(|e| e.media_time).unwrap_or(0));
            let pts = i64::try_from(pts).map_err(|_| Error::Invalid("PTS overflow"))?;
            samples.push(Sample {
                offset,
                size,
                dts,
                pts,
                duration,
                is_sync: sync.at(n)?,
            });
            dts = dts
                .checked_add(u64::from(duration))
                .ok_or(Error::Invalid("DTS overflow"))?;
            offset = end;
        }
        // Top-level payload ranges are disjoint and ordered by file offset.
        let upper = mdats.partition_point(|m| m.start <= start);
        if upper == 0 || offset > mdats[upper - 1].end {
            return Err(Error::Invalid("chunk outside mdat"));
        }
        ranges.push(start..offset);
    }
    ranges.sort_unstable_by_key(|r| r.start);
    if ranges.windows(2).any(|pair| pair[0].end > pair[1].start) {
        return Err(Error::Invalid("overlapping chunks"));
    }
    Ok((samples, dts))
}
