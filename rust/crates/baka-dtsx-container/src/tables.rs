use crate::atoms::{be16, be32, be64, version};
use crate::{Error, Result};

#[derive(Clone, Copy)]
pub(crate) struct Table<'a> {
    pub bytes: &'a [u8],
    pub count: usize,
    pub stride: usize,
}
impl<'a> Table<'a> {
    pub fn new(data: &'a [u8], stride: usize, versions: &[u8]) -> Result<Self> {
        if !versions.contains(&version(data)?) {
            return Err(Error::Unsupported("sample table version"));
        }
        let count = be32(data, 4)? as usize;
        let size = count
            .checked_mul(stride)
            .and_then(|n| n.checked_add(8))
            .ok_or(Error::Invalid("table size overflow"))?;
        if data.len() != size {
            return Err(Error::Invalid("sample table count/length"));
        }
        Ok(Self {
            bytes: &data[8..],
            count,
            stride,
        })
    }
    pub fn u32(&self, row: usize, column: usize) -> Result<u32> {
        be32(self.bytes, row * self.stride + column * 4)
    }
    pub fn offset(&self, row: usize) -> Result<u64> {
        if self.stride == 8 {
            be64(self.bytes, row * 8)
        } else {
            Ok(u64::from(self.u32(row, 0)?))
        }
    }
}

pub(crate) struct Sizes<'a> {
    bytes: &'a [u8],
    pub count: usize,
    fixed: u32,
    bits: u8,
}
impl<'a> Sizes<'a> {
    pub fn new(data: &'a [u8], compact: bool, max_samples: usize) -> Result<Self> {
        if version(data)? != 0 {
            return Err(Error::Unsupported("size table version"));
        }
        let count = be32(data, 8)? as usize;
        if count == 0 {
            return Err(Error::Invalid("empty audio track"));
        }
        if count > max_samples {
            return Err(Error::Limit("sample count"));
        }
        let (fixed, bits) = if compact {
            let field = be32(data, 4)?;
            if ![4, 8, 16].contains(&field) {
                return Err(Error::Invalid("stz2 field size/reserved bits"));
            }
            (0, field as u8)
        } else {
            (be32(data, 4)?, 32)
        };
        let bytes = if fixed == 0 {
            count
                .checked_mul(bits as usize)
                .ok_or(Error::Invalid("sample size table overflow"))?
                .div_ceil(8)
        } else {
            0
        };
        if data.len() != 12 + bytes {
            return Err(Error::Invalid("sample size count/length"));
        }
        Ok(Self {
            bytes: &data[12..],
            count,
            fixed,
            bits,
        })
    }
    pub fn get(&self, index: usize) -> Result<u32> {
        if self.fixed != 0 {
            return Ok(self.fixed);
        }
        Ok(match self.bits {
            4 => u32::from(
                (self.bytes[index / 2] >> (if index.is_multiple_of(2) { 4 } else { 0 })) & 15,
            ),
            8 => u32::from(self.bytes[index]),
            16 => u32::from(be16(self.bytes, index * 2)?),
            _ => be32(self.bytes, index * 4)?,
        })
    }
}

pub(crate) struct Runs<'a> {
    table: Table<'a>,
    row: usize,
    remaining: u32,
    value: i64,
    signed: bool,
}
impl<'a> Runs<'a> {
    pub fn new(data: &'a [u8], samples: usize, composition: bool) -> Result<Self> {
        let versions = if composition { &[0, 1][..] } else { &[0][..] };
        let table = Table::new(data, 8, versions)?;
        let mut count = 0_usize;
        for row in 0..table.count {
            let n = table.u32(row, 0)?;
            if n == 0 {
                return Err(Error::Invalid("zero time run count"));
            }
            if !composition && table.u32(row, 1)? == 0 {
                return Err(Error::Invalid("zero sample duration"));
            }
            count = count
                .checked_add(n as usize)
                .ok_or(Error::Invalid("time run count overflow"))?;
        }
        if count != samples {
            return Err(Error::Invalid("time run/sample count mismatch"));
        }
        Ok(Self {
            table,
            row: 0,
            remaining: 0,
            value: 0,
            signed: composition && data[0] == 1,
        })
    }
    pub fn next(&mut self) -> Result<i64> {
        if self.remaining == 0 {
            if self.row >= self.table.count {
                return Err(Error::Invalid("time run exhausted"));
            }
            self.remaining = self.table.u32(self.row, 0)?;
            let value = self.table.u32(self.row, 1)?;
            self.value = if self.signed {
                i64::from(value as i32)
            } else {
                i64::from(value)
            };
            self.row += 1;
        }
        self.remaining -= 1;
        Ok(self.value)
    }
}

pub(crate) struct SyncTable<'a> {
    table: Option<Table<'a>>,
    cursor: usize,
}
impl<'a> SyncTable<'a> {
    pub fn new(data: Option<&'a [u8]>, samples: usize) -> Result<Self> {
        let table = data.map(|d| Table::new(d, 4, &[0])).transpose()?;
        if let Some(table) = table {
            let mut previous = 0;
            for i in 0..table.count {
                let n = table.u32(i, 0)?;
                if n <= previous || n as usize > samples {
                    return Err(Error::Invalid("stss ordering/range"));
                }
                previous = n;
            }
        }
        Ok(Self { table, cursor: 0 })
    }
    pub fn at(&mut self, index: usize) -> Result<bool> {
        let Some(table) = self.table else {
            return Ok(true);
        };
        if self.cursor < table.count && table.u32(self.cursor, 0)? as usize == index + 1 {
            self.cursor += 1;
            Ok(true)
        } else {
            Ok(false)
        }
    }
}
