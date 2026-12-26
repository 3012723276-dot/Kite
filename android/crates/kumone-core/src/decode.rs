//! Lenient field decoders for upstream JSON responses.
//!
//! NetEase (and the unblock providers) do not keep a stable JSON type for
//! numeric fields: play counts arrive as `25704353800.0`, ids and durations
//! occasionally arrive as strings, and counters may be `null`.  With strict
//! serde types a single such field fails the whole response, which is how
//! the explore page died on a floating-point `playCount`.
//!
//! Every helper here is meant for `#[serde(default, deserialize_with = ...)]`:
//! a missing field falls back to the `default`, and a present field of any
//! JSON shape is coerced instead of erroring.  Unusable values (null, empty
//! or non-numeric strings, objects, arrays) become the zero/empty value for
//! plain fields and `None` for `Option` fields, so one malformed field can
//! never take down a whole page again.

use std::collections::BTreeMap;
use std::fmt;

use serde::de::{DeserializeOwned, IgnoredAny, MapAccess, SeqAccess, Visitor};
use serde::{Deserialize, Deserializer};
use serde_json::Value;

/// One JSON scalar, captured without committing to a Rust type yet.
#[derive(Debug, Clone, PartialEq)]
enum LenientValue {
    Null,
    Bool(bool),
    I64(i64),
    U64(u64),
    F64(f64),
    Str(String),
    /// Arrays and objects: consumed and discarded.
    Other,
}

struct LenientVisitor;

impl<'de> Visitor<'de> for LenientVisitor {
    type Value = LenientValue;

    fn expecting(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str("any JSON value")
    }

    fn visit_bool<E>(self, value: bool) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::Bool(value))
    }

    fn visit_i64<E>(self, value: i64) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::I64(value))
    }

    fn visit_u64<E>(self, value: u64) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::U64(value))
    }

    fn visit_f64<E>(self, value: f64) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::F64(value))
    }

    fn visit_str<E>(self, value: &str) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::Str(value.to_owned()))
    }

    fn visit_string<E>(self, value: String) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::Str(value))
    }

    fn visit_unit<E>(self) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::Null)
    }

    fn visit_none<E>(self) -> Result<LenientValue, E>
    where
        E: serde::de::Error,
    {
        Ok(LenientValue::Null)
    }

    fn visit_some<D>(self, deserializer: D) -> Result<LenientValue, D::Error>
    where
        D: Deserializer<'de>,
    {
        LenientValue::deserialize(deserializer)
    }

    fn visit_seq<A>(self, mut seq: A) -> Result<LenientValue, A::Error>
    where
        A: SeqAccess<'de>,
    {
        while seq.next_element::<IgnoredAny>()?.is_some() {}
        Ok(LenientValue::Other)
    }

    fn visit_map<A>(self, mut map: A) -> Result<LenientValue, A::Error>
    where
        A: MapAccess<'de>,
    {
        while map.next_entry::<IgnoredAny, IgnoredAny>()?.is_some() {}
        Ok(LenientValue::Other)
    }
}

impl<'de> Deserialize<'de> for LenientValue {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        deserializer.deserialize_any(LenientVisitor)
    }
}

fn float_to_i64(value: f64) -> Option<i64> {
    // `as` saturates, so only non-finite input needs rejecting: a count of
    // "inf"/"NaN" is garbage, not i64::MAX.
    value.is_finite().then(|| value.round() as i64)
}

fn float_to_u64(value: f64) -> Option<u64> {
    if !value.is_finite() {
        return None;
    }
    let rounded = value.round();
    Some(if rounded <= 0.0 { 0 } else { rounded as u64 })
}

fn parse_i64_text(text: &str) -> Option<i64> {
    let text = text.trim();
    if text.is_empty() {
        return None;
    }
    text.parse::<i64>()
        .ok()
        .or_else(|| text.parse::<f64>().ok().and_then(float_to_i64))
}

fn parse_u64_text(text: &str) -> Option<u64> {
    let text = text.trim();
    if text.is_empty() {
        return None;
    }
    text.parse::<u64>()
        .ok()
        .or_else(|| {
            text.parse::<i64>()
                .ok()
                .map(|value| value.max(0) as u64)
        })
        .or_else(|| text.parse::<f64>().ok().and_then(float_to_u64))
}

fn float_to_string(value: f64) -> String {
    if value.is_finite() && value.fract() == 0.0 {
        // An id that arrived as 25704353800.0 should read back as the integer,
        // not with a trailing ".0".
        format!("{value:.0}")
    } else {
        value.to_string()
    }
}

impl LenientValue {
    fn to_i64_opt(&self) -> Option<i64> {
        match self {
            Self::Bool(value) => Some(i64::from(*value)),
            Self::I64(value) => Some(*value),
            Self::U64(value) => Some(i64::try_from(*value).unwrap_or(i64::MAX)),
            Self::F64(value) => float_to_i64(*value),
            Self::Str(text) => parse_i64_text(text),
            Self::Null | Self::Other => None,
        }
    }

    fn to_u64_opt(&self) -> Option<u64> {
        match self {
            Self::Bool(value) => Some(u64::from(*value)),
            Self::I64(value) => Some((*value).max(0) as u64),
            Self::U64(value) => Some(*value),
            Self::F64(value) => float_to_u64(*value),
            Self::Str(text) => parse_u64_text(text),
            Self::Null | Self::Other => None,
        }
    }

    fn to_string_opt(&self) -> Option<String> {
        match self {
            Self::Bool(value) => Some(value.to_string()),
            Self::I64(value) => Some(value.to_string()),
            Self::U64(value) => Some(value.to_string()),
            Self::F64(value) => Some(float_to_string(*value)),
            Self::Str(text) => Some(text.clone()),
            Self::Null | Self::Other => None,
        }
    }

    fn to_bool(&self) -> bool {
        match self {
            Self::Bool(value) => *value,
            Self::I64(value) => *value != 0,
            Self::U64(value) => *value != 0,
            Self::F64(value) => *value != 0.0,
            Self::Str(text) => matches!(
                text.trim().to_ascii_lowercase().as_str(),
                "true" | "1" | "yes"
            ),
            Self::Null | Self::Other => false,
        }
    }
}

/// Coerce an already-parsed JSON value to `i64`, for the provider parsers in
/// `unblock` that walk `serde_json::Value` by hand.  `None` means the value
/// carried no usable number (null, garbage string, object, ...).
#[must_use]
pub fn value_to_i64(value: &Value) -> Option<i64> {
    match value {
        Value::Bool(flag) => Some(i64::from(*flag)),
        Value::Number(number) => number
            .as_i64()
            .or_else(|| {
                number
                    .as_u64()
                    .map(|value| i64::try_from(value).unwrap_or(i64::MAX))
            })
            .or_else(|| number.as_f64().and_then(float_to_i64)),
        Value::String(text) => parse_i64_text(text),
        Value::Null | Value::Array(_) | Value::Object(_) => None,
    }
}

/// Coerce an already-parsed JSON value to a string id/name.  Numbers become
/// their integer spelling; null/arrays/objects yield `None`.
#[must_use]
pub fn value_to_string(value: &Value) -> Option<String> {
    match value {
        Value::Bool(flag) => Some(flag.to_string()),
        Value::Number(number) => Some(
            number
                .as_i64()
                .map(|value| value.to_string())
                .or_else(|| number.as_u64().map(|value| value.to_string()))
                .or_else(|| number.as_f64().map(float_to_string))
                .unwrap_or_else(|| number.to_string()),
        ),
        Value::String(text) => Some(text.clone()),
        Value::Null | Value::Array(_) | Value::Object(_) => None,
    }
}

/// `i64` from an integer, float (`25704353800.0`), numeric string, bool, or
/// null/garbage (which becomes 0).
pub fn i64_lenient<'de, D>(deserializer: D) -> Result<i64, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?
        .to_i64_opt()
        .unwrap_or(0))
}

/// Envelope `code` fields: like [`i64_lenient`], but a missing usable code
/// (null, garbage string, object) means the historical success default 200
/// instead of a spurious business error.  Pair with
/// `#[serde(default = "ok_code")]`-style defaults for the absent case.
pub fn i64_lenient_code<'de, D>(deserializer: D) -> Result<i64, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?
        .to_i64_opt()
        .unwrap_or(200))
}

/// `u64` from an integer, float, numeric string, bool, or null/garbage (0).
/// Negative values clamp to 0 instead of wrapping.
pub fn u64_lenient<'de, D>(deserializer: D) -> Result<u64, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?
        .to_u64_opt()
        .unwrap_or(0))
}

/// `Option<u64>`: usable numbers become `Some`, null/garbage becomes `None`.
pub fn option_u64_lenient<'de, D>(deserializer: D) -> Result<Option<u64>, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?.to_u64_opt())
}

/// `Option<u32>`: like [`option_u64_lenient`], clamped to `u32::MAX`.
pub fn option_u32_lenient<'de, D>(deserializer: D) -> Result<Option<u32>, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?
        .to_u64_opt()
        .map(|value| u32::try_from(value).unwrap_or(u32::MAX)))
}

/// `String` from a string, number (ids sent as numbers), or bool;
/// null/objects/arrays become the empty string.
pub fn string_lenient<'de, D>(deserializer: D) -> Result<String, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?
        .to_string_opt()
        .unwrap_or_default())
}

/// `Option<String>`: strings pass through, numbers/bools are spelled out,
/// null/objects/arrays become `None`.
pub fn option_string_lenient<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?.to_string_opt())
}

/// `bool` from a bool, a 0/1 number, or a "true"/"1"/"yes" string;
/// null/garbage becomes `false`.
pub fn bool_lenient<'de, D>(deserializer: D) -> Result<bool, D::Error>
where
    D: Deserializer<'de>,
{
    Ok(LenientValue::deserialize(deserializer)?.to_bool())
}

/// `Vec<T>` that survives `null` (empty), a lone object (one element), and
/// individual malformed elements (dropped instead of failing the page).
pub fn vec_lenient<'de, D, T>(deserializer: D) -> Result<Vec<T>, D::Error>
where
    D: Deserializer<'de>,
    T: DeserializeOwned,
{
    let value = Value::deserialize(deserializer)?;
    Ok(match value {
        Value::Array(items) => items
            .into_iter()
            .filter_map(|item| serde_json::from_value(item).ok())
            .collect(),
        Value::Null => Vec::new(),
        other => serde_json::from_value(other)
            .map(|item| vec![item])
            .unwrap_or_default(),
    })
}

/// `Vec<String>` that survives `null`, a lone string, and numeric elements.
pub fn string_vec_lenient<'de, D>(deserializer: D) -> Result<Vec<String>, D::Error>
where
    D: Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(match value {
        Value::Array(items) => items.iter().filter_map(value_to_string).collect(),
        Value::Null => Vec::new(),
        other => value_to_string(&other).into_iter().collect(),
    })
}

/// `Option<T>` for nested response bodies: a wrong-shaped body becomes
/// `None` instead of failing the whole envelope.
pub fn option_lenient<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: Deserializer<'de>,
    T: DeserializeOwned,
{
    let value = Value::deserialize(deserializer)?;
    if value.is_null() {
        return Ok(None);
    }
    Ok(serde_json::from_value(value).ok())
}

/// A nested struct that falls back to `T::default()` on null/wrong shape
/// (e.g. a track whose `al` album object is `null`).
pub fn default_lenient<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    D: Deserializer<'de>,
    T: DeserializeOwned + Default,
{
    let value = Value::deserialize(deserializer)?;
    if value.is_null() {
        return Ok(T::default());
    }
    Ok(serde_json::from_value(value).unwrap_or_default())
}

/// `BTreeMap<String, String>` whose values may be numbers/bools; unusable
/// entries are dropped and null becomes an empty map.
pub fn string_map_lenient<'de, D>(deserializer: D) -> Result<BTreeMap<String, String>, D::Error>
where
    D: Deserializer<'de>,
{
    let value = Value::deserialize(deserializer)?;
    Ok(match value {
        Value::Object(entries) => entries
            .into_iter()
            .filter_map(|(key, value)| value_to_string(&value).map(|text| (key, text)))
            .collect(),
        _ => BTreeMap::new(),
    })
}

#[cfg(test)]
mod tests {
    use serde::Deserialize;

    use super::*;

    #[derive(Debug, Default, Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Fixture {
        #[serde(default, deserialize_with = "i64_lenient")]
        play_count: i64,
        #[serde(default, deserialize_with = "i64_lenient")]
        track_count: i64,
        #[serde(default, deserialize_with = "u64_lenient")]
        duration_ms: u64,
        #[serde(default, deserialize_with = "string_lenient")]
        id: String,
        #[serde(default, deserialize_with = "option_string_lenient")]
        cover: Option<String>,
        #[serde(default, deserialize_with = "bool_lenient")]
        subscribed: bool,
        #[serde(default, deserialize_with = "string_vec_lenient")]
        aliases: Vec<String>,
    }

    #[test]
    fn float_string_and_null_numbers_all_decode() {
        // The exact shape that killed the explore page, plus its neighbours.
        let fixture: Fixture = serde_json::from_str(
            r#"{"playCount":25704353800.0,"trackCount":"42","durationMs":180000.0,"id":12345,"cover":null,"subscribed":1,"aliases":["a",7,null]}"#,
        )
        .expect("lenient fixture decodes");
        assert_eq!(fixture.play_count, 25_704_353_800);
        assert_eq!(fixture.track_count, 42);
        assert_eq!(fixture.duration_ms, 180_000);
        assert_eq!(fixture.id, "12345");
        assert_eq!(fixture.cover, None);
        assert!(fixture.subscribed);
        assert_eq!(fixture.aliases, vec!["a".to_owned(), "7".to_owned()]);
    }

    #[test]
    fn missing_null_and_garbage_become_zero_values() {
        let fixture: Fixture = serde_json::from_str(
            r#"{"playCount":null,"trackCount":"not-a-number","durationMs":-5,"id":{"nested":true},"subscribed":"false","aliases":null}"#,
        )
        .expect("garbage fixture still decodes");
        assert_eq!(fixture.play_count, 0);
        assert_eq!(fixture.track_count, 0);
        assert_eq!(fixture.duration_ms, 0);
        assert_eq!(fixture.id, "");
        assert_eq!(fixture.cover, None);
        assert!(!fixture.subscribed);
        assert!(fixture.aliases.is_empty());

        let empty: Fixture = serde_json::from_str("{}").expect("empty fixture decodes");
        assert_eq!(empty.play_count, 0);
        assert_eq!(empty.id, "");
    }

    #[test]
    fn string_floats_and_exponents_parse() {
        let fixture: Fixture =
            serde_json::from_str(r#"{"playCount":"25704353800.0","trackCount":"1.2e3"}"#)
                .expect("string numbers decode");
        assert_eq!(fixture.play_count, 25_704_353_800);
        assert_eq!(fixture.track_count, 1200);
    }

    #[test]
    fn value_coercion_matches_field_coercion() {
        assert_eq!(value_to_i64(&serde_json::json!(25704353800.0)), Some(25_704_353_800));
        assert_eq!(value_to_i64(&serde_json::json!("225")), Some(225));
        assert_eq!(value_to_i64(&serde_json::json!(null)), None);
        assert_eq!(value_to_i64(&serde_json::json!("abc")), None);
        assert_eq!(
            value_to_string(&serde_json::json!(25704353800.0)).as_deref(),
            Some("25704353800")
        );
        assert_eq!(value_to_string(&serde_json::json!(null)), None);
    }
}
