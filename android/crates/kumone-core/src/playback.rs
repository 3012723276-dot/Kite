//! Shared NetEase playback URL request/response behavior.

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use thiserror::Error;

use crate::netease::{
    EapiContext, RequestBuildError, RequestSpec, SessionCookies, build_eapi_request,
};

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FreeTimeTrialPrivilege {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub remain_time: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FreeTrialPrivilege {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub cannot_listen_reason: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SongUrlData {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub id: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    pub url: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub br: i64,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub size: i64,
    #[serde(
        default,
        rename = "type",
        deserialize_with = "crate::decode::option_string_lenient"
    )]
    pub format: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    pub level: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub fee: i64,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub time: i64,
    // Per-item status (404 = unplayable), not the envelope code: null means 0.
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub code: i64,
    #[serde(default)]
    pub free_trial_info: Option<Value>,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    pub free_time_trial_privilege: Option<FreeTimeTrialPrivilege>,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    pub free_trial_privilege: Option<FreeTrialPrivilege>,
}

impl SongUrlData {
    #[must_use]
    pub fn is_trial_or_restricted(&self) -> bool {
        // `time` is the served stream length. A full-length stream is
        // not a trial whatever privilege bookkeeping rides along:
        // VIP/full responses can still carry freeTimeTrialPrivilege /
        // freeTrialPrivilege fields, and rejecting on those alone
        // misjudged whole songs as previews (forced unblock/source
        // walk, or an outright skip). Privilege flags therefore only
        // condemn a preview-sized (or unknown-length) stream.
        // `freeTrialInfo` with an actual start/end window stays a
        // hard trial marker (iOS parity); an empty object does not.
        let preview_sized_or_unknown = self.time <= 65_000;
        let trial_window = self.free_trial_info.as_ref().is_some_and(|info| {
            info.get("start").is_some_and(|value| !value.is_null())
                || info.get("end").is_some_and(|value| !value.is_null())
        });
        trial_window
            || (preview_sized_or_unknown
                && (self.code == 404
                    || self
                        .free_time_trial_privilege
                        .as_ref()
                        .is_some_and(|privilege| privilege.remain_time > 0)
                    || self
                        .free_trial_privilege
                        .as_ref()
                        .is_some_and(|privilege| privilege.cannot_listen_reason == 1)))
    }
}

#[derive(Debug, Deserialize)]
struct SongUrlResponse {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    data: Vec<SongUrlData>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
}

const fn ok_code() -> i64 {
    200
}

/// `Display` is user-facing (the FFI layer forwards it to the UI); the raw
/// serde detail is available via [`PlaybackDecodeError::detail`] for logs.
#[derive(Debug, Error, PartialEq, Eq)]
pub enum PlaybackDecodeError {
    #[error("网易云播放数据解析失败，请稍后重试")]
    Decode(String),
    #[error("网易云播放请求失败（{code}）：{message}")]
    Business { code: i64, message: String },
    #[error("没有可播放的完整音源")]
    NoPlayableUrl(i64),
}

impl PlaybackDecodeError {
    /// Internal detail (serde message / track id), for logs only.
    #[must_use]
    pub fn detail(&self) -> Option<String> {
        match self {
            Self::Decode(detail) => Some(detail.clone()),
            Self::NoPlayableUrl(track_id) => Some(format!("no playable url for track {track_id}")),
            Self::Business { .. } => None,
        }
    }

    /// Stable classification for UI state mapping.
    #[must_use]
    pub fn class(&self) -> crate::errors::ErrorClass {
        match self {
            Self::Decode(_) => crate::errors::ErrorClass::Decoding,
            Self::NoPlayableUrl(_) => crate::errors::ErrorClass::Unplayable,
            Self::Business { code, message } => {
                crate::errors::classify_business_code(*code, message)
            }
        }
    }
}

pub fn build_song_url_request(
    ids: &[i64],
    level: &str,
    cookies: &SessionCookies,
    context: &EapiContext,
) -> Result<RequestSpec, RequestBuildError> {
    let ids = format!(
        "[{}]",
        ids.iter()
            .map(ToString::to_string)
            .collect::<Vec<_>>()
            .join(",")
    );
    let mut payload = json!({
        "ids": ids,
        "level": level,
        "encodeType": "flac"
    });
    if level == "sky" {
        payload["immerseType"] = json!("c51");
    }
    build_eapi_request("/song/enhance/player/url/v1", &payload, cookies, context)
}

/// Ordered quality fallback used by all clients.  A server may advertise a
/// trial/restricted URL at a requested quality; callers should retry lower
/// qualities before invoking an external unblock provider.
#[must_use]
pub fn quality_fallbacks(requested: &str) -> Vec<&str> {
    // Downgrade only: a trial/empty answer at the requested tier is
    // retried at lower tiers (no-VIP accounts often get the full
    // song at standard), but never *upgraded* — the old chain asked
    // standard -> lossless -> exhigh serially, three requests before
    // any fallback source was even tried.
    const LADDER: [&str; 6] = ["standard", "higher", "exhigh", "lossless", "hires", "sky"];
    let rank = LADDER.iter().position(|level| *level == requested);
    let mut levels = vec![requested];
    for level in ["lossless", "exhigh", "standard"] {
        let below_requested = match (rank, LADDER.iter().position(|l| *l == level)) {
            (Some(requested_rank), Some(level_rank)) => level_rank < requested_rank,
            // Unknown tier (jymaster etc.): allow the full downgrade.
            _ => true,
        };
        if below_requested && !levels.contains(&level) {
            levels.push(level);
        }
    }
    levels
}

pub fn decode_song_url_response(body: &str) -> Result<Vec<SongUrlData>, PlaybackDecodeError> {
    let response: SongUrlResponse = serde_json::from_str(body)
        .map_err(|error| PlaybackDecodeError::Decode(error.to_string()))?;
    if response.code != 200 {
        return Err(PlaybackDecodeError::Business {
            code: response.code,
            message: response.message.unwrap_or_default(),
        });
    }
    Ok(response.data)
}

pub fn first_playable_url(body: &str, track_id: i64) -> Result<SongUrlData, PlaybackDecodeError> {
    decode_song_url_response(body)?
        .into_iter()
        .find(|item| {
            item.id == track_id
                && item.url.as_deref().is_some_and(|url| !url.is_empty())
                && !item.is_trial_or_restricted()
        })
        .ok_or(PlaybackDecodeError::NoPlayableUrl(track_id))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn request_matches_upstream_song_url_contract() {
        let request = build_song_url_request(
            &[42],
            "lossless",
            &SessionCookies::default(),
            &EapiContext::new("12345678", "1777777777"),
        )
        .expect("request");
        assert_eq!(
            request.url,
            "https://interface.music.163.com/eapi/song/enhance/player/url/v1"
        );
        assert!(request.body.starts_with("params="));
    }

    #[test]
    fn decoder_preserves_playback_fields() {
        let data = decode_song_url_response(
            r#"{"code":200,"data":[{"id":42,"url":"https://audio","br":999000,"size":1234,"type":"flac","level":"lossless","fee":0,"time":180000}]}"#,
        )
        .expect("response");
        assert_eq!(data[0].id, 42);
        assert_eq!(data[0].url.as_deref(), Some("https://audio"));
        assert_eq!(data[0].level.as_deref(), Some("lossless"));
        assert!(!data[0].is_trial_or_restricted());
    }

    #[test]
    fn float_string_and_null_numeric_fields_decode() {
        let data = decode_song_url_response(
            r#"{"code":"200","data":[{"id":"42","url":"https://audio","br":999000.0,"size":"1234","type":"flac","level":"lossless","fee":null,"time":180000.0,"code":200.0,"freeTimeTrialPrivilege":{"remainTime":"0"}}]}"#,
        )
        .expect("lenient numeric shapes decode");
        assert_eq!(data[0].id, 42);
        assert_eq!(data[0].br, 999_000);
        assert_eq!(data[0].size, 1234);
        assert_eq!(data[0].fee, 0);
        assert_eq!(data[0].time, 180_000);
        assert!(!data[0].is_trial_or_restricted());

        let empty = decode_song_url_response(r#"{"code":200.0,"data":null}"#)
            .expect("null data is an empty list");
        assert!(empty.is_empty());
    }

    #[test]
    fn missing_url_is_explicit_error() {
        let error = first_playable_url(r#"{"code":200,"data":[{"id":42,"url":null}]}"#, 42)
            .expect_err("unplayable");
        assert_eq!(error, PlaybackDecodeError::NoPlayableUrl(42));
    }

    #[test]
    fn trial_url_is_not_treated_as_full_playback() {
        let body = r#"{"code":200,"data":[{"id":42,"url":"https://trial","time":30000,"freeTrialInfo":{"start":0,"end":30}}]}"#;
        let error = first_playable_url(body, 42).expect_err("trial should fall through to unblock");
        assert_eq!(error, PlaybackDecodeError::NoPlayableUrl(42));
    }

    #[test]
    fn privilege_restrictions_trigger_unblock_fallback() {
        let body = r#"{"code":200,"data":[{"id":42,"url":"https://trial","freeTimeTrialPrivilege":{"remainTime":30}}]}"#;
        let error = first_playable_url(body, 42).expect_err("time trial should not be accepted");
        assert_eq!(error, PlaybackDecodeError::NoPlayableUrl(42));
    }

    #[test]
    fn full_length_stream_with_privilege_fields_is_not_a_trial() {
        // Privilege bookkeeping on a full-length stream must not
        // misjudge the whole song as a preview.
        let body = r#"{"code":200,"data":[{"id":42,"url":"https://full","time":243000,"code":200,"freeTrialInfo":{},"freeTimeTrialPrivilege":{"remainTime":30},"freeTrialPrivilege":{"cannotListenReason":1}}]}"#;
        let data = first_playable_url(body, 42).expect("full stream stays playable");
        assert_eq!(data.url.as_deref(), Some("https://full"));
    }

    #[test]
    fn preview_sized_privilege_stream_is_still_a_trial() {
        let body = r#"{"code":200,"data":[{"id":42,"url":"https://trial","time":30000,"freeTrialPrivilege":{"cannotListenReason":1}}]}"#;
        let error = first_playable_url(body, 42).expect_err("preview stays rejected");
        assert_eq!(error, PlaybackDecodeError::NoPlayableUrl(42));
    }

    #[test]
    fn quality_fallbacks_are_deterministic_and_deduplicated() {
        assert_eq!(
            quality_fallbacks("lossless"),
            vec!["lossless", "exhigh", "standard"]
        );
        assert_eq!(quality_fallbacks("standard"), vec!["standard"]);
        assert_eq!(
            quality_fallbacks("hires"),
            vec!["hires", "lossless", "exhigh", "standard"]
        );
    }
}
