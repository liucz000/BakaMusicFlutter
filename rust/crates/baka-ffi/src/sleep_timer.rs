use std::sync::Mutex;
use std::time::{Duration, Instant, SystemTime};

struct SleepTimer {
    duration: Duration,
    monotonic_start: Instant,
    wall_start: SystemTime,
}

impl SleepTimer {
    fn remaining(&self, monotonic_now: Instant, wall_now: SystemTime) -> i64 {
        let elapsed = monotonic_now
            .saturating_duration_since(self.monotonic_start)
            .max(wall_now.duration_since(self.wall_start).unwrap_or_default());
        self.duration.saturating_sub(elapsed).as_millis() as i64
    }
}

static TIMER: Mutex<Option<SleepTimer>> = Mutex::new(None);

fn command(timer: &mut Option<SleepTimer>, minutes: i32) -> i64 {
    match minutes {
        -1 => *timer = None,
        0 => {}
        1..=180 => {
            *timer = Some(SleepTimer {
                duration: Duration::from_secs(minutes as u64 * 60),
                monotonic_start: Instant::now(),
                wall_start: SystemTime::now(),
            });
        }
        _ => return -2,
    }
    timer.as_ref().map_or(-1, |timer| {
        timer.remaining(Instant::now(), SystemTime::now())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn baka_sleep_timer(minutes: i32) -> i64 {
    TIMER
        .lock()
        .map_or(-2, |mut timer| command(&mut timer, minutes))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn start_replace_cancel_and_invalid_duration() {
        let mut timer = None;
        assert_eq!(command(&mut timer, 0), -1);
        assert!(command(&mut timer, 30) > 1_799_000);
        assert_eq!(command(&mut timer, 181), -2);
        assert!(command(&mut timer, 0) > 1_799_000);
        assert!(command(&mut timer, 1) <= 60_000);
        assert_eq!(command(&mut timer, -1), -1);
        assert_eq!(command(&mut timer, 0), -1);
    }

    #[test]
    fn deadline_survives_sleep_and_clock_rollback() {
        let monotonic_start = Instant::now();
        let wall_start = SystemTime::now();
        let timer = SleepTimer {
            duration: Duration::from_secs(60),
            monotonic_start,
            wall_start,
        };
        assert_eq!(timer.remaining(monotonic_start, wall_start), 60_000);
        assert_eq!(
            timer.remaining(monotonic_start, wall_start + Duration::from_secs(61)),
            0
        );
        assert_eq!(
            timer.remaining(
                monotonic_start + Duration::from_secs(60),
                wall_start - Duration::from_secs(3600)
            ),
            0
        );
    }
}
