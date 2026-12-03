//! Tree-authorized sidecars. Names/URI selection and parsing remain native.
use super::{Owner, document_tree, documents, lyrics};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::HashSet;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Name {
    pub uri: String,
    pub name: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Input {
    pub uri: String,
    pub fd: i32,
}

impl Owner {
    pub(super) fn document_lyrics_context(
        &mut self,
        handle: &str,
        id: &str,
    ) -> Result<Value, String> {
        let library = self.library(handle)?;
        let asset = library.asset(id).map_err(|e| e.to_string())?;
        let source = library
            .source(&asset.source_id)
            .map_err(|e| e.to_string())?;
        let root = source
            .grant_ref
            .as_deref()
            .and_then(|g| g.strip_prefix(document_tree::GRANT_PREFIX))
            .ok_or("local_library_document_tree_required")?;
        let parent = library
            .asset_directory(&source.id, id)
            .map_err(|e| e.to_string())?
            .ok_or("local_library_document_parent_missing")?;
        if source.kind != "documentTree"
            || !document_tree::contains_document(root, &parent)
            || !document_tree::contains_document(root, &asset.observed.locator)
        {
            return Err("local_library_document_identity_mismatch".into());
        }
        if source.availability != "available" || !asset.available {
            return Err("local_library_source_unavailable".into());
        }
        let binding = self
            .documents
            .get(id)
            .ok_or("local_library_document_unbound")?;
        if binding.source_id != source.id
            || binding.generation != source.generation
            || binding.uri != asset.observed.locator
        {
            return Err("local_library_document_binding_expired".into());
        }
        if documents::observation(&binding.file, &binding.uri)? != asset.observed {
            return Err("local_library_document_changed".into());
        }
        Ok(json!({"uri":root,"parentUri":parent,"name":binding.name}))
    }

    pub(super) fn select_document_lyrics(
        &mut self,
        handle: &str,
        id: &str,
        parent: &str,
        entries: Vec<Name>,
    ) -> Result<Value, String> {
        let context = self.document_lyrics_context(handle, id)?;
        // Invalidate an old plan even when the replacement listing is rejected.
        self.documents.get_mut(id).unwrap().lyric_choices.clear();
        let root = context["uri"].as_str().unwrap();
        let mut uris = HashSet::new();
        if entries.len() > 16_384
            || context["parentUri"] != parent
            || entries.iter().any(|e| {
                !document_tree::contains_document(root, &e.uri)
                    || !document_tree::valid_name(&e.name)
                    || !uris.insert(e.uri.clone())
            })
        {
            return Err("local_library_document_lyrics_invalid_listing".into());
        }
        let names: Vec<_> = entries.iter().map(|e| e.name.clone()).collect();
        let mut choices = Vec::new();
        for (suffix, name) in lyrics::document_names(context["name"].as_str().unwrap(), &names) {
            let matches: Vec<_> = entries.iter().filter(|e| e.name == name).collect();
            // Providers may expose duplicate display names. Never choose arbitrarily.
            if matches.len() == 1 {
                choices.push((suffix, matches[0].uri.clone()));
            }
        }
        choices.sort_by(|a, b| a.0.cmp(&b.0));
        let result = json!(
            choices
                .iter()
                .map(|(_, uri)| json!({"uri":uri}))
                .collect::<Vec<_>>()
        );
        self.documents.get_mut(id).unwrap().lyric_choices = choices;
        Ok(result)
    }

    pub(super) fn resolve_document_lyrics(
        &mut self,
        handle: &str,
        id: &str,
        entries: Vec<Input>,
    ) -> Result<Value, String> {
        self.document_lyrics_context(handle, id)?;
        let binding = self.documents.get(id).unwrap();
        let mut seen = HashSet::new();
        if entries.len() > 15
            || entries.iter().any(|e| {
                !seen.insert(e.uri.clone())
                    || !binding.lyric_choices.iter().any(|(_, uri)| *uri == e.uri)
            })
        {
            return Err("local_library_document_lyrics_invalid_handles".into());
        }
        let files = entries
            .into_iter()
            .map(|e| {
                let suffix = binding
                    .lyric_choices
                    .iter()
                    .find(|(_, uri)| *uri == e.uri)
                    .unwrap()
                    .0
                    .clone();
                Ok((suffix, documents::open_fd(e.fd)?))
            })
            .collect::<Result<Vec<_>, String>>()?;
        let media = binding.file.try_clone();
        let preferred = self
            .library(handle)?
            .prefer_embedded_lyrics(id, false)
            .map_err(|e| e.to_string())?;
        let embedded = preferred.then(|| {
            lyrics::read_document(
                media
                    .as_ref()
                    .map_err(|e| std::io::Error::new(e.kind(), e.to_string()))
                    .and_then(std::fs::File::try_clone),
            )
        });
        let result = embedded
            .filter(|value| value["source"] != "none")
            .unwrap_or_else(|| lyrics::read_tree_document(media, files));
        self.document_lyrics_context(handle, id)?;
        let asset = self.library(handle)?.asset(id).map_err(|e| e.to_string())?;
        Ok(json!({"assetId":asset.id,"trackId":asset.track_id,"lyrics":result}))
    }
}

#[cfg(test)]
mod tests;
