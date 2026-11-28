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
            if !binding
                .provider_id()
                .strip_prefix("cc.baka.")
                .is_some_and(|series| !series.is_empty() && !series.contains('.'))
            {
                return Err("provider is not eligible for external resolver binding".into());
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

    fn update(id: &str, source: &str) -> RegistryUpdate {
        RegistryUpdate::new(&json!({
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
        .unwrap()
    }

    #[test]
    fn public_provider_bindings_use_declared_protocol_and_require_prepare() {
        for (series, source) in [
            ("wy", "wy.v1"),
            ("qq", "qq.v1"),
            ("kg", "kg.v1"),
            ("kw", "kw.v1"),
            ("mg", "mg.v1"),
            ("am", "am.v1"),
            ("bilibili", "bilibili.v1"),
            ("soda", "soda.v1"),
            ("soda", "catalog.custom-v2"),
            ("future-series", "new.protocol.v3"),
            ("qq", "wy.v2"),
        ] {
            let mut update = update(&format!("cc.baka.{series}"), source);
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

    #[test]
    fn public_provider_binding_requires_a_direct_public_series() {
        for id in [
            "lyra.mesh.qq",
            "org.bakamusic.qq",
            "test.provider",
            "cc.baka",
            "cc.bakax.soda",
            "cc.baka.soda.forged",
        ] {
            assert!(
                update(id, "catalog.custom-v2")
                    .validate_bindings()
                    .unwrap_err()
                    .contains("not eligible"),
                "{id}"
            );
        }
    }

    #[test]
    fn public_provider_binding_preserves_enabled_protocol_and_duplicate_checks() {
        let mut incompatible = update("cc.baka.soda", "catalog.custom-v2");
        incompatible.plugins[1]["metadata"]["manifest"]["sources"] = json!(["soda.v1"]);
        assert!(
            incompatible
                .validate_bindings()
                .unwrap_err()
                .contains("resolver does not support provider sourceId")
        );
        for index in 0..2 {
            let mut disabled = update("cc.baka.soda", "catalog.custom-v2");
            disabled.plugins[index]["enabled"] = json!(false);
            assert!(
                disabled
                    .validate_bindings()
                    .unwrap_err()
                    .contains("bound package disabled")
            );
        }
        let mut duplicate = update("cc.baka.soda", "catalog.custom-v2");
        duplicate.bindings.push(duplicate.bindings[0].clone());
        assert!(
            duplicate
                .validate_bindings()
                .unwrap_err()
                .contains("duplicate provider resolver binding")
        );
    }
}
