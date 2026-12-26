//! Shared NetEase authentication, account and playlist request/response behavior.

use serde::{Deserialize, Serialize};
use serde_json::json;
use thiserror::Error;

use crate::{
    netease::{RequestBuildError, RequestSpec, SessionCookies, build_weapi_request},
    search::SearchTrack,
};

/// Decode failures for NetEase account/playlist responses.
///
/// `Display` is the user-facing text the FFI layer forwards to the UI, so it
/// stays human-readable Chinese; the raw serde detail is kept in the variant
/// payload and exposed via [`ApiDecodeError::detail`] for logs/diagnostics
/// instead of being shown to the user.
#[derive(Debug, Error, PartialEq, Eq)]
pub enum ApiDecodeError {
    #[error("网易云数据解析失败，请稍后重试")]
    Decode(String),
    #[error("网易云请求失败（{code}）：{message}")]
    Business { code: i64, message: String },
    #[error("网易云数据不完整，请稍后重试")]
    Missing(&'static str),
}

impl ApiDecodeError {
    /// Internal detail (serde message / missing field name), for logs only.
    #[must_use]
    pub fn detail(&self) -> Option<String> {
        match self {
            Self::Decode(detail) => Some(detail.clone()),
            Self::Missing(field) => Some(format!("missing field: {field}")),
            Self::Business { .. } => None,
        }
    }

    /// Stable classification for UI state mapping.
    #[must_use]
    pub fn class(&self) -> crate::errors::ErrorClass {
        match self {
            Self::Decode(_) | Self::Missing(_) => crate::errors::ErrorClass::Decoding,
            Self::Business { code, message } => {
                crate::errors::classify_business_code(*code, message)
            }
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UserProfile {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub user_id: i64,
    #[serde(default, deserialize_with = "crate::decode::string_lenient")]
    pub nickname: String,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    pub avatar_url: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    pub background_url: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    pub signature: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub vip_type: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaylistSummary {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub id: i64,
    #[serde(default, deserialize_with = "crate::decode::string_lenient")]
    pub name: String,
    // /personalized/playlist and /v1/discovery/recommend/resource name the
    // cover `picUrl`; /user/playlist and playlist detail use `coverImgUrl`
    // (iOS Models.swift decodes both). Without the alias the recommended
    // playlists decoded with a null cover and fell back to placeholders.
    #[serde(
        default,
        alias = "picUrl",
        deserialize_with = "crate::decode::option_string_lenient"
    )]
    pub cover_img_url: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    pub track_count: i64,
    // NetEase sends this as a float (e.g. 25704353800.0) for popular
    // playlists; strict i64 decoding used to fail the whole explore page.
    // Some endpoints also spell it `playcount` (lowercase c), as iOS handles.
    #[serde(
        default,
        alias = "playcount",
        deserialize_with = "crate::decode::i64_lenient"
    )]
    pub play_count: i64,
    #[serde(default, deserialize_with = "crate::decode::bool_lenient")]
    pub subscribed: bool,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    pub creator: Option<UserProfile>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum QrLoginState {
    Expired,
    Waiting,
    Scanned,
    Success,
    Other(i64),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QrCheckResult {
    pub code: i64,
    pub state: QrLoginState,
    pub message: Option<String>,
    pub nickname: Option<String>,
    pub avatar_url: Option<String>,
}

#[derive(Debug, Deserialize)]
struct CodeEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    msg: Option<String>,
}

impl CodeEnvelope {
    fn ensure_success(&self) -> Result<(), ApiDecodeError> {
        if self.code == 0 || self.code == 200 {
            Ok(())
        } else {
            Err(ApiDecodeError::Business {
                code: self.code,
                message: self
                    .message
                    .clone()
                    .or_else(|| self.msg.clone())
                    .unwrap_or_default(),
            })
        }
    }
}

#[derive(Debug, Deserialize)]
struct QrKeyEnvelope {
    #[serde(flatten)]
    base: CodeEnvelope,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    unikey: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct QrCheckEnvelope {
    #[serde(default, deserialize_with = "crate::decode::i64_lenient")]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    nickname: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    avatar_url: Option<String>,
}

#[derive(Debug, Deserialize)]
struct AccountEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    profile: Option<UserProfile>,
}

#[derive(Debug, Deserialize)]
struct UserPlaylistsEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    playlist: Vec<PlaylistSummary>,
}

#[derive(Debug, Deserialize)]
struct PersonalizedEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    result: Vec<PlaylistSummary>,
}

#[derive(Debug, Deserialize)]
struct RecommendResourceEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    recommend: Vec<PlaylistSummary>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct DailySongsBody {
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    daily_songs: Vec<SearchTrack>,
}

#[derive(Debug, Deserialize)]
struct DailySongsEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    data: Option<DailySongsBody>,
}

#[derive(Debug, Deserialize)]
struct PlaylistDetailBody {
    #[serde(flatten)]
    summary: PlaylistSummary,
    #[serde(default, deserialize_with = "crate::decode::vec_lenient")]
    tracks: Vec<SearchTrack>,
}

#[derive(Debug, Deserialize)]
struct PlaylistDetailEnvelope {
    #[serde(
        default = "ok_code",
        deserialize_with = "crate::decode::i64_lenient_code"
    )]
    code: i64,
    #[serde(default, deserialize_with = "crate::decode::option_string_lenient")]
    message: Option<String>,
    #[serde(default, deserialize_with = "crate::decode::option_lenient")]
    playlist: Option<PlaylistDetailBody>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PlaylistDetail {
    pub summary: PlaylistSummary,
    pub tracks: Vec<SearchTrack>,
}

const fn ok_code() -> i64 {
    200
}

fn ensure_code(code: i64, message: Option<String>) -> Result<(), ApiDecodeError> {
    if code == 0 || code == 200 {
        Ok(())
    } else {
        Err(ApiDecodeError::Business {
            code,
            message: message.unwrap_or_default(),
        })
    }
}

pub fn build_qr_key_request(cookies: &SessionCookies) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request("/login/qrcode/unikey", &json!({"type": 1}), cookies)
}

pub fn decode_qr_key_response(body: &str) -> Result<String, ApiDecodeError> {
    let envelope: QrKeyEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    envelope.base.ensure_success()?;
    envelope.unikey.ok_or(ApiDecodeError::Missing("unikey"))
}

#[must_use]
pub fn qr_login_url(unikey: &str) -> String {
    format!("https://music.163.com/login?codekey={unikey}")
}

pub fn build_qr_check_request(
    unikey: &str,
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request(
        "/login/qrcode/client/login",
        &json!({"key": unikey, "type": 1}),
        cookies,
    )
}

pub fn decode_qr_check_response(body: &str) -> Result<QrCheckResult, ApiDecodeError> {
    let envelope: QrCheckEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    let state = match envelope.code {
        800 => QrLoginState::Expired,
        801 => QrLoginState::Waiting,
        802 => QrLoginState::Scanned,
        803 => QrLoginState::Success,
        code => QrLoginState::Other(code),
    };
    Ok(QrCheckResult {
        code: envelope.code,
        state,
        message: envelope.message,
        nickname: envelope.nickname,
        avatar_url: envelope.avatar_url,
    })
}

pub fn build_user_account_request(
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request("/w/nuser/account/get", &json!({}), cookies)
}

pub fn decode_user_account_response(body: &str) -> Result<Option<UserProfile>, ApiDecodeError> {
    let envelope: AccountEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    Ok(envelope.profile)
}

pub fn build_user_playlists_request(
    uid: i64,
    limit: i64,
    offset: i64,
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request(
        "/user/playlist",
        &json!({
            "uid": uid,
            "limit": limit.max(1),
            "offset": offset.max(0),
            "includeVideo": true
        }),
        cookies,
    )
}

pub fn decode_user_playlists_response(body: &str) -> Result<Vec<PlaylistSummary>, ApiDecodeError> {
    let envelope: UserPlaylistsEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    Ok(envelope.playlist)
}

pub fn build_personalized_playlists_request(
    limit: i64,
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request(
        "/personalized/playlist",
        &json!({"limit": limit.max(1), "total": true, "n": 1000}),
        cookies,
    )
}

pub fn decode_personalized_playlists_response(
    body: &str,
) -> Result<Vec<PlaylistSummary>, ApiDecodeError> {
    let envelope: PersonalizedEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    Ok(envelope.result)
}

pub fn build_recommend_resource_request(
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request("/v1/discovery/recommend/resource", &json!({}), cookies)
}

pub fn decode_recommend_resource_response(
    body: &str,
) -> Result<Vec<PlaylistSummary>, ApiDecodeError> {
    let envelope: RecommendResourceEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    Ok(envelope.recommend)
}

pub fn build_daily_songs_request(
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request("/v3/discovery/recommend/songs", &json!({}), cookies)
}

pub fn decode_daily_songs_response(body: &str) -> Result<Vec<SearchTrack>, ApiDecodeError> {
    let envelope: DailySongsEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    Ok(envelope.data.unwrap_or_default().daily_songs)
}

pub fn build_playlist_detail_request(
    id: i64,
    cookies: &SessionCookies,
) -> Result<RequestSpec, RequestBuildError> {
    build_weapi_request(
        "/v6/playlist/detail",
        &json!({"id": id, "n": 100000, "s": 8}),
        cookies,
    )
}

pub fn decode_playlist_detail_response(body: &str) -> Result<PlaylistDetail, ApiDecodeError> {
    let envelope: PlaylistDetailEnvelope =
        serde_json::from_str(body).map_err(|error| ApiDecodeError::Decode(error.to_string()))?;
    ensure_code(envelope.code, envelope.message)?;
    let playlist = envelope
        .playlist
        .ok_or(ApiDecodeError::Missing("playlist"))?;
    Ok(PlaylistDetail {
        summary: playlist.summary,
        tracks: playlist.tracks,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn qr_contract_matches_upstream_codes() {
        let key = decode_qr_key_response(r#"{"code":200,"unikey":"abc"}"#).expect("key");
        assert_eq!(key, "abc");
        assert_eq!(
            qr_login_url(&key),
            "https://music.163.com/login?codekey=abc"
        );

        let scanned =
            decode_qr_check_response(r#"{"code":802,"message":"scanned"}"#).expect("check");
        assert_eq!(scanned.state, QrLoginState::Scanned);
    }

    #[test]
    fn account_and_playlist_models_decode_tolerantly() {
        let profile = decode_user_account_response(
            r#"{"code":200,"profile":{"userId":42,"nickname":"Kumone","avatarUrl":"https://avatar"}}"#,
        )
        .expect("account")
        .expect("profile");
        assert_eq!(profile.user_id, 42);

        let playlists = decode_user_playlists_response(
            r#"{"code":200,"playlist":[{"id":7,"name":"Liked","trackCount":12,"coverImgUrl":"https://cover"}]}"#,
        )
        .expect("playlists");
        assert_eq!(playlists[0].track_count, 12);
        assert_eq!(playlists[0].cover_img_url.as_deref(), Some("https://cover"));
    }

    #[test]
    fn recommended_playlists_decode_pic_url_cover_and_lowercase_playcount() {
        // Regression: /personalized/playlist and
        // /v1/discovery/recommend/resource name the cover `picUrl` (not
        // `coverImgUrl`), so recommended playlists showed gradient
        // placeholders; recommend/resource also spells play count
        // `playcount`. iOS Models.swift decodes both spellings.
        let personalized = decode_personalized_playlists_response(
            r#"{"code":200,"result":[{"id":7,"name":"Hot","picUrl":"https://pic","playCount":100,"trackCount":12}]}"#,
        )
        .expect("personalized picUrl");
        assert_eq!(personalized[0].cover_img_url.as_deref(), Some("https://pic"));
        assert_eq!(personalized[0].play_count, 100);

        let recommended = decode_recommend_resource_response(
            r#"{"code":200,"recommend":[{"id":8,"name":"Daily","picUrl":"https://daily","playcount":25704353800.0,"trackCount":9}]}"#,
        )
        .expect("recommend picUrl");
        assert_eq!(recommended[0].cover_img_url.as_deref(), Some("https://daily"));
        assert_eq!(recommended[0].play_count, 25_704_353_800);
        assert_eq!(recommended[0].track_count, 9);
    }

    #[test]
    fn daily_songs_reuse_tolerant_shared_track_shape() {
        let songs = decode_daily_songs_response(
            r#"{"code":200,"data":{"dailySongs":[{"id":1,"name":"Song","ar":[{"id":2,"name":"Artist"}],"al":{"id":3,"name":"Album"},"dt":1234}]}}"#,
        )
        .expect("daily songs");
        assert_eq!(songs[0].artist_names(), "Artist");
    }

    #[test]
    fn personalized_playlists_survive_float_play_count() {
        // Regression: NetEase sends playCount as 25704353800.0 for popular
        // playlists, which used to fail the whole explore page.
        let playlists = decode_personalized_playlists_response(
            r#"{"code":200.0,"result":[{"id":7.0,"name":"Hot","playCount":25704353800.0,"trackCount":"42","subscribed":1,"creator":{"userId":"99","nickname":"DJ","vipType":null}},{"id":"8","name":"Quiet","playCount":null,"trackCount":null}]}"#,
        )
        .expect("float playCount must not fail the page");
        assert_eq!(playlists[0].play_count, 25_704_353_800);
        assert_eq!(playlists[0].track_count, 42);
        assert_eq!(playlists[0].id, 7);
        assert!(playlists[0].subscribed);
        let creator = playlists[0].creator.as_ref().expect("creator");
        assert_eq!(creator.user_id, 99);
        assert_eq!(creator.vip_type, 0);
        assert_eq!(playlists[1].id, 8);
        assert_eq!(playlists[1].play_count, 0);
        assert_eq!(playlists[1].track_count, 0);
    }

    #[test]
    fn null_playlist_list_and_string_code_decode_as_empty() {
        let playlists = decode_user_playlists_response(r#"{"code":"200","playlist":null}"#)
            .expect("null playlist list is an empty list");
        assert!(playlists.is_empty());
    }

    #[test]
    fn decode_error_display_is_human_and_detail_is_separate() {
        let error = decode_personalized_playlists_response("not json")
            .expect_err("garbage body must error");
        assert_eq!(error.to_string(), "网易云数据解析失败，请稍后重试");
        // "not json" starts with 'n', so serde_json tries to parse `null`
        // and reports "expected ident at line 1 column 2" — assert on the
        // stable position suffix instead of serde's exact wording.
        assert!(
            error
                .detail()
                .is_some_and(|detail| detail.contains("at line 1")),
            "serde detail stays available for logs"
        );
        assert_eq!(error.class(), crate::errors::ErrorClass::Decoding);
    }

    #[test]
    fn playlist_detail_decodes_embedded_tracks() {
        let playlist = decode_playlist_detail_response(
            r#"{"code":200,"playlist":{"id":7,"name":"Mix","trackCount":1,"tracks":[{"id":1,"name":"Song","ar":[],"al":{"id":0,"name":""},"dt":1000}]}}"#,
        )
        .expect("playlist");
        assert_eq!(playlist.summary.name, "Mix");
        assert_eq!(playlist.tracks.len(), 1);
    }

    #[test]
    fn playlist_detail_survives_float_fields_inside_flattened_summary() {
        let playlist = decode_playlist_detail_response(
            r#"{"code":200,"playlist":{"id":7,"name":"Mix","playCount":25704353800.0,"trackCount":"1","creator":null,"tracks":[{"id":"1","name":"Song","ar":null,"al":null,"dt":1000.0}]}}"#,
        )
        .expect("flattened summary tolerates float playCount");
        assert_eq!(playlist.summary.play_count, 25_704_353_800);
        assert_eq!(playlist.summary.creator, None);
        assert_eq!(playlist.tracks[0].id, 1);
        assert_eq!(playlist.tracks[0].duration_ms, 1000);
        assert!(playlist.tracks[0].artists.is_empty());
    }
}
