//! Exact equality of state that can affect future pre-limiter input or errors.
//! Kept behind seek-research; this is not equality of complete PCM histories.

pub(crate) trait CaptureEq {
    fn capture_eq(&self, other: &Self) -> bool;
}

impl CaptureEq for f32 {
    fn capture_eq(&self, other: &Self) -> bool {
        self.to_bits() == other.to_bits()
    }
}

macro_rules! value_eq {
    ($($t:ty),+ $(,)?) => {$(
        impl CaptureEq for $t {
            fn capture_eq(&self, other: &Self) -> bool { self == other }
        }
    )+};
}
value_eq!(
    bool,
    u8,
    u16,
    u32,
    u64,
    usize,
    i8,
    i16,
    i32,
    crate::AceStreamKind,
    crate::AceFrameInfo,
    crate::AceNoiseSequence,
    crate::StreamParameters,
    crate::LongTermParameters,
    crate::SynthesisWindow,
    crate::FullChannelMixMetadata,
    crate::OutputLayout,
);

impl<T: CaptureEq, const N: usize> CaptureEq for [T; N] {
    fn capture_eq(&self, other: &Self) -> bool {
        self.iter().zip(other).all(|(a, b)| a.capture_eq(b))
    }
}
impl<T: CaptureEq> CaptureEq for Option<T> {
    fn capture_eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Some(a), Some(b)) => a.capture_eq(b),
            (None, None) => true,
            _ => false,
        }
    }
}
impl<T: CaptureEq> CaptureEq for Box<T> {
    fn capture_eq(&self, other: &Self) -> bool {
        (**self).capture_eq(other)
    }
}
impl<A: CaptureEq, B: CaptureEq> CaptureEq for (A, B) {
    fn capture_eq(&self, other: &Self) -> bool {
        self.0.capture_eq(&other.0) && self.1.capture_eq(&other.1)
    }
}

// Exhaustive destructuring makes a new state field a compile error until its
// role is reviewed. Never compare raw struct bytes (padding) or lossy hashes.
macro_rules! fields {
    ($t:ty { $($field:ident),+ $(,)? } $(ignore { $($ignored:ident),+ $(,)? })?) => {
        impl $crate::capture_eq::CaptureEq for $t {
            fn capture_eq(&self, other: &Self) -> bool {
                let Self { $($field,)+ $($($ignored: _,)+)? } = self;
                true $(&& $crate::capture_eq::CaptureEq::capture_eq($field, &other.$field))+
            }
        }
    };
}
pub(crate) use fields;

#[cfg(test)]
mod tests {
    use super::CaptureEq;

    #[test]
    fn nested_state_comparison_preserves_all_float_encodings() {
        for value in [0, 0x8000_0000, 1, 0x3f80_0000, 0x7fc0_0001] {
            let a = Some(Box::new((7_u64, [[f32::from_bits(value); 3]; 2])));
            assert!(a.capture_eq(&a.clone()));
            for delta in [1, 0x8000_0000] {
                let mut b = a.clone();
                b.as_mut().unwrap().1[1][2] = f32::from_bits(value ^ delta);
                assert!(!a.capture_eq(&b));
            }
            let mut b = a.clone();
            b.as_mut().unwrap().0 += 1;
            assert!(!a.capture_eq(&b));
            assert!(!a.capture_eq(&None));
        }
    }
}
