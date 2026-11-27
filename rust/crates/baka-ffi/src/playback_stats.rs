//! Listening time counts normal forward playback, never seeks or long jumps.
use serde_json::{Value, json};

#[derive(Default)]
pub struct Listening {
    track: Option<Value>,
    last: i64,
    pending: i64,
    playing: bool,
    skip: bool,
}
impl Listening {
    fn sample(&mut self, position: i64) {
        if self.skip {
            self.skip = false;
        } else if self.playing && self.track.is_some() {
            let delta = position.saturating_sub(self.last);
            if (1..=15000).contains(&delta) {
                self.pending += delta;
            }
        }
        self.last = position;
    }
    fn flush(&mut self) -> Value {
        let ms = std::mem::take(&mut self.pending);
        match &self.track {
            Some(track) if ms > 0 => json!({"track":track,"milliseconds":ms}),
            _ => Value::Null,
        }
    }
    pub fn event(&mut self, input: &Value) -> Result<Value, String> {
        let position = input["positionMs"].as_i64().unwrap_or(0).max(0);
        let event = input["event"].as_str().ok_or("missing listening event")?;
        match event {
            "begin" => {
                self.track = input
                    .get("track")
                    .filter(|v| !v.is_null())
                    .map(baka_core::entity_snapshot::canonicalize)
                    .transpose()?;
                self.last = position;
                self.pending = 0;
                self.playing = input["playing"] == true;
                self.skip = false;
            }
            "position" => {
                self.sample(position);
            }
            "playing" => {
                let playing = input["playing"] == true;
                if !playing && self.playing {
                    self.sample(position);
                }
                self.playing = playing;
                self.last = position;
                if !playing {
                    return Ok(self.flush());
                }
            }
            "seek" => {
                self.sample(position);
                self.skip = true;
            }
            "finish" => {
                self.sample(position);
                let result = self.flush();
                self.track = None;
                self.playing = false;
                self.skip = false;
                return Ok(result);
            }
            _ => return Err("unknown listening event".into()),
        }
        Ok(if self.pending >= 15000 {
            self.flush()
        } else {
            Value::Null
        })
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn seek_pause_and_finish_count_only_played_time() {
        let mut s = Listening::default();
        s.event(&json!({"event":"begin","track":{"providerId":"test.fixture","kind":"music","id":1},"playing":true}))
            .unwrap();
        s.event(&json!({"event":"position","positionMs":1000}))
            .unwrap();
        s.event(&json!({"event":"seek","positionMs":1500})).unwrap();
        s.event(&json!({"event":"position","positionMs":80000}))
            .unwrap();
        assert_eq!(
            s.event(&json!({"event":"playing","playing":false,"positionMs":80500}))
                .unwrap()["milliseconds"],
            2000
        );
        s.event(&json!({"event":"position","positionMs":81000}))
            .unwrap();
        s.event(&json!({"event":"playing","playing":true,"positionMs":81000}))
            .unwrap();
        assert_eq!(
            s.event(&json!({"event":"finish","positionMs":82000}))
                .unwrap()["milliseconds"],
            1000
        );
        assert!(
            s.event(&json!({"event":"finish","positionMs":83000}))
                .unwrap()
                .is_null()
        );
    }
}
