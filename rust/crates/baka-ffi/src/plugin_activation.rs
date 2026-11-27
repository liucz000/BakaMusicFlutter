//! Atomic V2 registry validation, including disabled package updates.
use baka_core::plugin_contract::{
    PackageManifest, RegisteredPackage, ResolverBinding, valid_package_id,
};
use serde_json::{Value, json};
use std::collections::HashSet;
pub(super) struct RegistryUpdate {
    pub plugins: Vec<Value>,
    pub bindings: Vec<ResolverBinding>,
}
impl RegistryUpdate {
    pub fn new(request: &Value) -> Result<Self, String> {
        let mut plugins = request["plugins"]
            .as_array()
            .ok_or("plugins must be an array")?
            .clone();
        let mut ids = HashSet::new();
        for plugin in &plugins {
            let id = plugin["id"]
                .as_str()
                .filter(|id| valid_package_id(id))
                .ok_or("plugin requires canonical id")?;
            if !ids.insert(id.to_owned()) {
                return Err(format!("duplicate plugin id: {id}"));
            }
            if !plugin["enabled"].is_boolean() {
                return Err("plugin enabled must be bool".into());
            }
            if plugin.get("platform").is_some() || plugin.get("kind").is_some() {
                return Err("deprecated plugin descriptor field".into());
            }
            if !plugin.get("variables").is_none_or(Value::is_object) {
                return Err("Plugin variables must be an object".into());
            }
        }
        if let Some(import) = request["activation"].get("import") {
            let id = import["id"].as_str().ok_or("missing import id")?;
            if !ids.contains(id) || !import["isNew"].is_boolean() {
                return Err("invalid import activation".into());
            }
        }
        if let Some(toggle) = request["activation"].get("toggle") {
            let id = toggle["id"].as_str().ok_or("missing toggle id")?;
            let enabled = toggle["enabled"].as_bool().ok_or("missing enabled")?;
            let plugin = plugins
                .iter_mut()
                .find(|p| p["id"] == id)
                .ok_or("Unknown plugin id")?;
            plugin["enabled"] = json!(enabled);
            plugin["error"] = json!("");
        }
        let bindings = serde_json::from_value(
            request
                .get("bindings")
                .cloned()
                .unwrap_or_else(|| json!([])),
        )
        .map_err(|e| format!("invalid resolver bindings: {e}"))?;
        Ok(Self { plugins, bindings })
    }
    pub fn load_entries(&self) -> Vec<Value> {
        self.plugins.clone()
    }
    pub fn remember_metadata(&mut self, id: &str, metadata: &Value) {
        let plugin = self.plugins.iter_mut().find(|p| p["id"] == id).unwrap();
        let mut metadata = metadata.clone();
        if let Some(snapshot) = metadata.as_object_mut().unwrap().remove("_lazySnapshot") {
            plugin["lazySnapshot"] = snapshot;
        }
        plugin["metadata"] = metadata;
    }
    pub fn validate_metadata(&self, id: &str, metadata: &Value) -> Result<(), String> {
        if metadata["id"] != id {
            return Err("V2 update package id does not match installed plugin".into());
        }
        if let Some(previous) = self
            .plugins
            .iter()
            .find(|p| p["id"] == id)
            .and_then(|p| p.get("metadata"))
        {
            validate_provider_identity(previous, metadata)?;
        }
        Ok(())
    }
    pub fn validate_bindings(&self) -> Result<(), String> {
        let registry = self
            .plugins
            .iter()
            .map(|p| {
                Ok(RegisteredPackage {
                    manifest: PackageManifest::from_value(p["metadata"]["manifest"].clone())
                        .map_err(|e| e.to_string())?,
                    enabled: p["enabled"] == true,
                })
            })
            .collect::<Result<Vec<_>, String>>()?;
        let mut providers = HashSet::new();
        for binding in &self.bindings {
            if !providers.insert(binding.provider_id()) {
                return Err("duplicate provider resolver binding".into());
            }
            binding.validate(&registry).map_err(|e| e.to_string())?;
            let expected_source = match binding.provider_id() {
                "cc.baka.wy" => "wy.v1",
                "cc.baka.qq" => "qq.v1",
                "cc.baka.kg" => "kg.v1",
                "cc.baka.kw" => "kw.v1",
                "cc.baka.mg" => "mg.v1",
                _ => return Err("provider is not eligible for external resolver binding".into()),
            };
            let provider = registry
                .iter()
                .find(|package| package.manifest.id() == binding.provider_id())
                .expect("binding validation requires the provider to exist");
            if provider.manifest.source_id() != Some(expected_source) {
                return Err("public provider sourceId does not match its package id".into());
            }
        }
        Ok(())
    }
    pub fn is_enabled(&self, id: &str) -> bool {
        self.plugins
            .iter()
            .any(|p| p["id"] == id && p["enabled"] == true)
    }
}
pub(super) fn validate_provider_identity(
    previous: &Value,
    candidate: &Value,
) -> Result<(), String> {
    if previous["id"].is_string() && candidate["id"] != previous["id"] {
        return Err("V2 update package id does not match installed plugin".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_five_public_provider_bindings_require_matching_source_and_prepare() {
        for platform in ["am", "wy", "qq", "kg", "kw", "mg", "bilibili"] {
            let id = format!("cc.baka.{platform}");
            let source = format!("{platform}.v1");
            let mut update = RegistryUpdate::new(&json!({
                "plugins":[
                    {"id":id,"enabled":true,"metadata":{"manifest":{
                        "apiVersion":2,"kind":"provider","id":id,"sourceId":source,
                        "name":"Same","author":"Tests","version":"1.0.0",
                        "capabilities":["media.prepare","media.resolve"]}}},
                    {"id":"test.resolver","enabled":true,"metadata":{"manifest":{
                        "apiVersion":2,"kind":"resolver","id":"test.resolver","sources":[source],
                        "name":"Same","author":"Tests","version":"1.0.0",
                        "capabilities":["media.resolve"]}}}],
                "bindings":[{"providerId":id,"resolverId":"test.resolver"}]
            }))
            .unwrap();
            if matches!(platform, "am" | "bilibili") {
                assert!(
                    update
                        .validate_bindings()
                        .unwrap_err()
                        .contains("not eligible")
                );
                update.bindings.clear();
                update.validate_bindings().unwrap();
                continue;
            }
            update.validate_bindings().unwrap();
            update.plugins[0]["metadata"]["manifest"]["capabilities"] = json!(["media.resolve"]);
            assert!(
                update
                    .validate_bindings()
                    .unwrap_err()
                    .contains("media.prepare")
            );
            // No binding is required for providers that resolve their own media.
            update.bindings.clear();
            update.validate_bindings().unwrap();
        }
    }
}
