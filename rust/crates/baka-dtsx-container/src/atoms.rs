use crate::{Error, Result};

#[derive(Clone, Copy)]
pub(crate) struct Atom<'a> {
    pub kind: [u8; 4],
    pub data: &'a [u8],
}
pub(crate) struct Atoms<'a> {
    remaining: &'a [u8],
}
impl<'a> Atoms<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { remaining: data }
    }
}
impl<'a> Iterator for Atoms<'a> {
    type Item = Result<Atom<'a>>;
    fn next(&mut self) -> Option<Self::Item> {
        let data = self.remaining;
        if data.is_empty() {
            return None;
        }
        self.remaining = &[];
        let parsed = (|| {
            if data.len() < 8 {
                return Err(Error::Invalid("child box header"));
            }
            let short = be32(data, 0)?;
            let (length, header) = match short {
                0 => (data.len(), 8),
                1 => (
                    usize::try_from(be64(data, 8)?)
                        .map_err(|_| Error::Invalid("child box size"))?,
                    16,
                ),
                value => (value as usize, 8),
            };
            if length < header || length > data.len() {
                return Err(Error::Invalid("child box bounds"));
            }
            self.remaining = &data[length..];
            Ok(Atom {
                kind: data[4..8].try_into().unwrap(),
                data: &data[header..length],
            })
        })();
        Some(parsed)
    }
}

pub(crate) fn be16(data: &[u8], offset: usize) -> Result<u16> {
    Ok(u16::from_be_bytes(
        data.get(offset..offset.checked_add(2).ok_or(Error::Invalid("u16 offset"))?)
            .ok_or(Error::Invalid("short u16"))?
            .try_into()
            .unwrap(),
    ))
}
pub(crate) fn be32(data: &[u8], offset: usize) -> Result<u32> {
    Ok(u32::from_be_bytes(
        data.get(offset..offset.checked_add(4).ok_or(Error::Invalid("u32 offset"))?)
            .ok_or(Error::Invalid("short u32"))?
            .try_into()
            .unwrap(),
    ))
}
pub(crate) fn be64(data: &[u8], offset: usize) -> Result<u64> {
    Ok(u64::from_be_bytes(
        data.get(offset..offset.checked_add(8).ok_or(Error::Invalid("u64 offset"))?)
            .ok_or(Error::Invalid("short u64"))?
            .try_into()
            .unwrap(),
    ))
}
pub(crate) fn version(data: &[u8]) -> Result<u8> {
    if data.len() < 4 {
        return Err(Error::Invalid("full box header"));
    }
    if data[1..4] != [0; 3] {
        return Err(Error::Unsupported("full box flags"));
    }
    Ok(data[0])
}
pub(crate) fn unique<'a>(slot: &mut Option<&'a [u8]>, value: &'a [u8]) -> Result<()> {
    if slot.replace(value).is_some() {
        return Err(Error::Invalid("duplicate required box"));
    }
    Ok(())
}
pub(crate) fn required<'a>(value: Option<&'a [u8]>, name: &'static str) -> Result<&'a [u8]> {
    value.ok_or(Error::Invalid(name))
}
