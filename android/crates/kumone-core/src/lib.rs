#![doc = "Shared, platform-neutral domain core for Kumone."]

pub mod account;
pub mod crypto;
pub mod decode;
pub mod errors;
pub mod lyrics;
pub mod netease;
pub mod playback;
pub mod queue;
pub mod search;
pub mod unblock;

use serde::{Deserialize, Deserializer, Serialize, Serializer};
use thiserror::Error;

pub type Result<T> = std::result::Result<T, CoreError>;

#[derive(Debug, Error, Clone, PartialEq, Eq)]
pub enum CoreError {
    #[error("invalid track id: {0}")]
    InvalidTrackId(String),
    #[error("unsupported audio quality: {0}")]
    UnsupportedAudioQuality(String),
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash)]
pub struct TrackId(u64);

// Serializes as a bare number (as the old `#[serde(transparent)]` did), but
// deserializes leniently: upstream ids may arrive as floats or strings.
impl Serialize for TrackId {
    fn serialize<S>(&self, serializer: S) -> std::result::Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        serializer.serialize_u64(self.0)
    }
}

impl<'de> Deserialize<'de> for TrackId {
    fn deserialize<D>(deserializer: D) -> std::result::Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        decode::u64_lenient(deserializer).map(Self)
    }
}

impl TrackId {
    pub fn new(value: u64) -> Result<Self> {
        if value == 0 {
            return Err(CoreError::InvalidTrackId(value.to_string()));
        }
        Ok(Self(value))
    }

    #[must_use]
    pub const fn get(self) -> u64 {
        self.0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AudioQuality {
    Standard,
    Higher,
    ExHigh,
    Lossless,
    HiRes,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Artist {
    #[serde(default, deserialize_with = "decode::u64_lenient")]
    pub id: u64,
    #[serde(default, deserialize_with = "decode::string_lenient")]
    pub name: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Track {
    #[serde(default)]
    pub id: TrackId,
    #[serde(default, deserialize_with = "decode::string_lenient")]
    pub name: String,
    #[serde(default, deserialize_with = "decode::vec_lenient")]
    pub artists: Vec<Artist>,
    #[serde(default, deserialize_with = "decode::string_lenient")]
    pub album: String,
    #[serde(default, deserialize_with = "decode::u64_lenient")]
    pub duration_ms: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResolvedAudio {
    #[serde(default)]
    pub track_id: TrackId,
    #[serde(default, deserialize_with = "decode::string_lenient")]
    pub url: String,
    pub quality: AudioQuality,
    #[serde(default, deserialize_with = "decode::option_u32_lenient")]
    pub bitrate: Option<u32>,
    #[serde(default, deserialize_with = "decode::option_u64_lenient")]
    pub size_bytes: Option<u64>,
    pub source: AudioSource,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AudioSource {
    Netease,
    Kuwo,
    Kugou,
    Pyncmd,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn track_id_rejects_zero() {
        assert_eq!(
            TrackId::new(0),
            Err(CoreError::InvalidTrackId("0".to_owned()))
        );
    }

    #[test]
    fn track_id_accepts_positive_values() {
        let id = TrackId::new(42).expect("positive ids are valid");
        assert_eq!(id.get(), 42);
    }

    #[test]
    fn track_id_decodes_float_and_string_ids_but_serializes_as_number() {
        let from_float: TrackId = serde_json::from_str("42.0").expect("float id");
        let from_string: TrackId = serde_json::from_str("\"42\"").expect("string id");
        assert_eq!(from_float.get(), 42);
        assert_eq!(from_string.get(), 42);
        assert_eq!(
            serde_json::to_string(&from_float).expect("serialize id"),
            "42"
        );
    }
}
