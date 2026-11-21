use super::{
    tests::{processor, signal},
    *,
};
use crate::hpx::mbhl::runtime_tests::profile;

#[test]
fn mbhl_updates_preserve_pending_pcm_and_enforce_control_boundaries() {
    let mut p = processor(OutputLayout::Stereo, 1);
    let selected = profile(48000, true, 0.5, 3, 1);
    assert_eq!(p.set_mbhl_profile(selected.clone()), Err(Error::Profile));
    p.limiter = Dynamics::Mbhl(Box::new(MbhlProcessor::new(profile(
        48000, false, 2., 37, 1,
    ))));
    let initial = p.clone();
    let mut r = HeadphoneRenderer::new(p.clone());
    let x = signal(BLOCK_FRAMES, 2);
    let mut expected = [0.; BLOCK_FRAMES * 2];
    let mut actual = expected;
    p.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(
        r.set_mbhl_profile(profile(96000, true, 4., 3, 1)),
        Err(Error::Profile)
    );
    p.set_mbhl_profile(selected.clone()).unwrap();
    r.set_mbhl_profile(selected.clone()).unwrap();
    r.process_into(&x[..34], &mut actual).unwrap();
    assert_eq!(actual[..34], expected[..34]);
    assert_eq!(r.set_mbhl_profile(selected.clone()), Err(Error::Buffer));
    r.process_into(&x[34..], &mut actual).unwrap();
    assert_eq!(actual[..478], expected[34..]);
    p.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
    r.finish();
    assert_eq!(r.set_mbhl_profile(selected.clone()), Err(Error::Finished));
    // Exact drain includes the newly selected extra band lookahead.
    let mut tail = 0;
    loop {
        let n = r.drain_into(&mut actual[..34]).unwrap();
        if n == 0 {
            break;
        }
        tail += n;
    }
    assert_eq!(tail, BLOCK_FRAMES + 64);
    r.reset();
    let mut fresh = initial;
    fresh.set_mbhl_profile(selected).unwrap();
    fresh.process_into(&x, &mut expected).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    r.process_into(&x, &mut actual).unwrap();
    assert_eq!(actual.map(f32::to_bits), expected.map(f32::to_bits));
}
