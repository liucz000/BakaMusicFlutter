//! Native catalog permutations with stable ties and bounded JSON admission.
use crate::{Error, Result, alphabetic};
use serde_json::{Value, json};
use std::cmp::Ordering;

#[derive(serde::Serialize)]
#[serde(untagged)]
pub(crate) enum BrowseKey {
    Text(String),
    Number(Option<i64>),
}

pub(crate) fn browse_sort(scope: &Value) -> Result<&str> {
    let sort = match scope.get("sort") {
        None => "title",
        Some(value) => value.as_str().ok_or(Error::InvalidInput)?,
    };
    match sort {
        "title" | "titleDesc" | "artist" | "album" | "fileName" | "duration" | "durationDesc"
        | "modifiedDesc" | "sizeDesc" | "playCountDesc" => Ok(sort),
        _ => Err(Error::InvalidInput),
    }
}

fn numeric(left: Option<i64>, right: Option<i64>, descending: bool) -> Ordering {
    match (left, right) {
        (Some(a), Some(b)) => {
            if descending {
                b.cmp(&a)
            } else {
                a.cmp(&b)
            }
        }
        (Some(_), None) => Ordering::Less,
        (None, Some(_)) => Ordering::Greater,
        (None, None) => Ordering::Equal,
    }
}

fn text_order<'a>(labels: impl Iterator<Item = &'a str>, descending: bool) -> Value {
    if !descending {
        return alphabetic::order_text(labels);
    }
    let keys: Vec<_> = labels.map(alphabetic::text_key).collect();
    let mut indices: Vec<_> = (0..keys.len()).collect();
    let rank = |i: usize| if keys[i].0 == b'#' { b'~' } else { keys[i].0 };
    indices.sort_by(|&a, &b| {
        rank(b)
            .cmp(&rank(a))
            .then_with(|| keys[b].1.cmp(&keys[a].1))
    });
    // Descending and numeric sorts have no ascending alphabetic rail.
    json!({"indices":indices,"sections":{}})
}

pub(crate) fn browse_order(rows: &[Value], keys: &[BrowseKey], sort: &str) -> Value {
    match sort {
        "title" | "titleDesc" => text_order(
            rows.iter().map(|r| r["title"].as_str().unwrap()),
            sort == "titleDesc",
        ),
        "artist" | "album" | "fileName" => text_order(
            keys.iter().map(|key| match key {
                BrowseKey::Text(text) => text.as_str(),
                BrowseKey::Number(_) => unreachable!("validated text sort key"),
            }),
            false,
        ),
        _ => {
            let value = |i: usize| match keys[i] {
                BrowseKey::Number(value) => value,
                BrowseKey::Text(_) => unreachable!("validated numeric sort key"),
            };
            let mut indices: Vec<_> = (0..rows.len()).collect();
            indices.sort_by(|&a, &b| numeric(value(a), value(b), sort != "duration"));
            json!({"indices":indices,"sections":{}})
        }
    }
}

/// Pure category ordering shared by local catalog pages, retaining input ties.
pub fn catalog_order(items: &Value, sort: &Value) -> Result<Value> {
    let items = items.as_array().ok_or(Error::InvalidInput)?;
    let sort = sort.as_str().ok_or(Error::InvalidInput)?;
    if items.len() > 50_000 || serde_json::to_vec(items)?.len() > 8 * 1024 * 1024 {
        return Err(Error::InvalidInput);
    }
    for item in items {
        if !item.is_object()
            || item["title"].as_str().is_none_or(|s| s.len() > 16384)
            || (!item["artist"].is_null()
                && item["artist"].as_str().is_none_or(|s| s.len() > 16384))
            || item["trackCount"].as_u64().is_none()
        {
            return Err(Error::InvalidInput);
        }
    }
    match sort {
        "title" | "titleDesc" => Ok(text_order(
            items.iter().map(|i| i["title"].as_str().unwrap()),
            sort == "titleDesc",
        )),
        "artist" => Ok(text_order(
            items.iter().map(|i| i["artist"].as_str().unwrap_or("")),
            false,
        )),
        "countAsc" | "countDesc" => {
            let mut indices: Vec<_> = (0..items.len()).collect();
            indices.sort_by(|&a, &b| {
                let order = items[a]["trackCount"]
                    .as_u64()
                    .cmp(&items[b]["trackCount"].as_u64());
                if sort == "countDesc" {
                    order.reverse()
                } else {
                    order
                }
            });
            Ok(json!({"indices":indices,"sections":{}}))
        }
        _ => Err(Error::InvalidInput),
    }
}

#[cfg(test)]
#[path = "catalog_sort_tests.rs"]
mod tests;
