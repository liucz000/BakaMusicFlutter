//! LX activation policy for the complete persisted registry. Flutter stores the
//! returned records; only enabled records are published as runnable plugins.
use serde_json::{Value, json};
use std::collections::HashSet;

pub(super) struct RegistryUpdate {
    pub plugins: Vec<Value>,
    imported: Option<(String, bool)>,
    expected_lx_name: Option<String>,
    expected_provider_id: Option<String>,
    toggled_on: Option<String>,
    // None keeps the first enabled LX. Some(None) explicitly selects none.
    preferred_lx: Option<Option<String>>,
}

fn enabled(plugin: &Value) -> bool {
    plugin["enabled"] != "false"
}

impl RegistryUpdate {
    pub fn new(request: &Value) -> Result<Self, String> {
        let plugins = request["plugins"]
            .as_array()
            .ok_or("plugins must be an array")?
            .clone();
        let mut ids = HashSet::new();
        for plugin in &plugins {
            let id = plugin["platform"]
                .as_str()
                .ok_or("plugin entry is missing platform")?;
            if !ids.insert(id) {
                return Err(format!("platform `{id}` appears more than once"));
            }
        }
        let activation = &request["activation"];
        let imported = if let Some(import) = activation.get("import") {
            let id = import["id"].as_str().ok_or("import is missing id")?;
            if !ids.contains(id) {
                return Err(format!("Unknown plugin id: {id}"));
            }
            Some((
                id.to_owned(),
                import["isNew"].as_bool().ok_or("missing isNew")?,
            ))
        } else {
            None
        };
        let preferred_lx = activation
            .get("legacySelectedLx")
            .map(|id| id.as_str().map(str::to_owned));
        let mut update = Self {
            plugins,
            imported,
            expected_lx_name: activation["import"]["expectedLxName"]
                .as_str()
                .map(str::to_owned),
            expected_provider_id: activation["import"]["expectedProviderId"]
                .as_str()
                .map(str::to_owned),
            toggled_on: None,
            preferred_lx,
        };
        if let Some(toggle) = activation.get("toggle") {
            let id = toggle["id"].as_str().ok_or("toggle is missing id")?;
            let enabled = toggle["enabled"].as_bool().ok_or("missing enabled")?;
            let plugin = update
                .plugins
                .iter_mut()
                .find(|p| p["platform"] == id)
                .ok_or_else(|| format!("Unknown plugin id: {id}"))?;
            plugin["enabled"] = json!(enabled.to_string());
            plugin["error"] = json!("");
            if enabled {
                update.toggled_on = Some(id.to_owned());
            }
        }
        update.normalize();
        Ok(update)
    }

    pub fn load_entries(&self) -> Vec<Value> {
        self.plugins
            .iter()
            .filter(|plugin| {
                enabled(plugin)
                    || self
                        .imported
                        .as_ref()
                        .is_some_and(|(id, _)| plugin["platform"] == *id)
            })
            .cloned()
            .collect()
    }

    pub fn remember_metadata(&mut self, id: &str, metadata: &Value) {
        let plugin = self
            .plugins
            .iter_mut()
            .find(|p| p["platform"] == id)
            .unwrap();
        let mut display = metadata.clone();
        let snapshot = display.as_object_mut().unwrap().remove("_lazySnapshot");
        plugin["kind"] = metadata["kind"].clone();
        plugin["metadata"] = json!(display.to_string());
        if let Some(snapshot) = snapshot {
            plugin["lazySnapshot"] = snapshot;
        }
    }

    pub fn validate_metadata(&self, id: &str, metadata: &Value) -> Result<(), String> {
        // Persisted metadata also protects disabled providers, which have no
        // running slot. A display-name change is allowed; identity is stable.
        if let Some(plugin) = self.plugins.iter().find(|p| p["platform"] == id)
            && let Some(raw) = plugin["metadata"].as_str()
            && let Ok(previous) = serde_json::from_str::<Value>(raw)
        {
            validate_provider_identity(&previous, metadata)?;
        }
        if self
            .imported
            .as_ref()
            .is_some_and(|(imported, _)| imported == id)
            && let Some(expected) = &self.expected_provider_id
            && (metadata["apiVersion"] != 2 || metadata["providerId"] != *expected)
        {
            return Err("V2 update provider id does not match installed plugin".into());
        }
        if self
            .imported
            .as_ref()
            .is_some_and(|(imported, _)| imported == id)
            && let Some(name) = &self.expected_lx_name
            && (metadata["kind"] != "lx" || metadata["platform"] != *name)
        {
            return Err("LX update name does not match installed plugin".into());
        }
        Ok(())
    }

    pub fn normalize(&mut self) {
        if let Some(id) = &self.toggled_on
            && self
                .plugins
                .iter()
                .any(|p| p["platform"] == *id && p["kind"] == "lx")
        {
            self.preferred_lx = Some(Some(id.clone()));
        }
        // Import validation still runs, including explicit/automatic LX and
        // disabled updates. A fresh LX import never changes the active source.
        if let Some((id, true)) = &self.imported
            && let Some(plugin) = self
                .plugins
                .iter_mut()
                .find(|p| p["platform"] == *id && p["kind"] == "lx")
        {
            plugin["enabled"] = json!("false");
        }
        let selected =
            self.plugins
                .iter()
                .find(|plugin| {
                    plugin["kind"] == "lx"
                        && enabled(plugin)
                        && self.preferred_lx.as_ref().is_none_or(|id| {
                            id.as_ref().is_some_and(|id| plugin["platform"] == *id)
                        })
                })
                .map(|p| p["platform"].clone());
        for plugin in &mut self.plugins {
            if plugin["kind"] == "lx" {
                plugin["enabled"] =
                    json!((Some(&plugin["platform"]) == selected.as_ref()).to_string());
            }
        }
    }

    pub fn is_enabled(&self, id: &str) -> bool {
        self.plugins
            .iter()
            .any(|p| p["platform"] == id && enabled(p))
    }
}

pub(super) fn validate_provider_identity(
    previous: &Value,
    candidate: &Value,
) -> Result<(), String> {
    if previous["apiVersion"] == 2
        && (candidate["apiVersion"] != 2 || candidate["providerId"] != previous["providerId"])
    {
        return Err("V2 update provider id does not match installed plugin".into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plugins() -> Value {
        json!([
            {"platform":"native", "kind":"native", "enabled":"true"},
            {"platform":"a", "kind":"lx", "enabled":"true"},
            {"platform":"b", "kind":"lx", "enabled":"false"}
        ])
    }

    #[test]
    fn enable_is_exclusive_and_disabling_does_not_select_another() {
        let update = RegistryUpdate::new(&json!({"plugins":plugins(), "activation":{
            "toggle":{"id":"b","enabled":true}
        }}))
        .unwrap();
        assert!(update.is_enabled("native"));
        assert!(!update.is_enabled("a"));
        assert!(update.is_enabled("b"));
        let update = RegistryUpdate::new(&json!({"plugins":update.plugins, "activation":{
            "toggle":{"id":"b","enabled":false}
        }}))
        .unwrap();
        assert!(update.is_enabled("native"));
        assert!(!update.is_enabled("a"));
        assert!(!update.is_enabled("b"));
    }

    #[test]
    fn new_import_is_disabled_but_still_validated() {
        let mut plugins = plugins();
        plugins[2]["enabled"] = json!("true");
        let update = RegistryUpdate::new(&json!({"plugins":plugins, "activation":{
            "import":{"id":"b","isNew":true}
        }}))
        .unwrap();
        assert!(update.is_enabled("a"));
        assert!(!update.is_enabled("b"));
        assert_eq!(update.load_entries().len(), 3);
    }

    #[test]
    fn legacy_selection_is_preserved_only_when_enabled() {
        let mut legacy = plugins();
        legacy[2]["enabled"] = json!("true");
        let update = RegistryUpdate::new(&json!({"plugins":legacy, "activation":{
            "legacySelectedLx":"b"
        }}))
        .unwrap();
        assert!(!update.is_enabled("a"));
        assert!(update.is_enabled("b"));
        for selected in [json!("b"), json!("missing"), Value::Null] {
            let update = RegistryUpdate::new(&json!({"plugins":plugins(), "activation":{
                "legacySelectedLx":selected
            }}))
            .unwrap();
            assert!(!update.is_enabled("a"));
            assert!(!update.is_enabled("b"));
        }
    }

    #[test]
    fn automatic_kind_detection_controls_import_and_toggle() {
        let mut unknown = plugins();
        unknown[2]["kind"] = json!("auto");
        unknown[2]["enabled"] = json!("true");
        for import in [true, false] {
            let activation = if import {
                json!({"import":{"id":"b","isNew":true}})
            } else {
                json!({"toggle":{"id":"b","enabled":true}})
            };
            let mut update =
                RegistryUpdate::new(&json!({"plugins":unknown,"activation":activation})).unwrap();
            update.remember_metadata("b", &json!({"kind":"lx"}));
            update.normalize();
            assert_eq!(update.is_enabled("a"), import);
            assert_eq!(update.is_enabled("b"), !import);
        }
    }

    #[test]
    fn native_toggles_leave_lx_unchanged_and_unknown_ids_fail() {
        let update = RegistryUpdate::new(&json!({"plugins":plugins(), "activation":{
            "toggle":{"id":"native","enabled":false}
        }}))
        .unwrap();
        assert!(!update.is_enabled("native"));
        assert!(update.is_enabled("a"));
        assert!(
            RegistryUpdate::new(&json!({"plugins":plugins(), "activation":{
                "toggle":{"id":"missing","enabled":true}
            }}))
            .is_err()
        );
    }

    #[test]
    fn registry_validates_disabled_imports_before_atomic_publication() {
        use crate::{BakaEngine, baka_engine_free, baka_engine_new, baka_string_free};
        use std::ffi::{CStr, CString};

        fn decode(raw: *mut std::ffi::c_char) -> Value {
            let result =
                serde_json::from_str(unsafe { CStr::from_ptr(raw) }.to_str().unwrap()).unwrap();
            unsafe { baka_string_free(raw) };
            result
        }
        fn restore(
            engine: *mut BakaEngine,
            plugins: Value,
            activation: Value,
        ) -> Result<Value, String> {
            let raw = CString::new(json!({"plugins":plugins,"activation":activation}).to_string())
                .unwrap();
            unsafe { crate::reload_plugins_impl(engine, raw.as_ptr(), true) }.map(decode)
        }

        let empty = CString::new("{}").unwrap();
        let engine = unsafe { baka_engine_new(empty.as_ptr()) };
        assert!(!engine.is_null());
        let script = "const s=globalThis['l'+'x'];s.on('request',async()=> 'https://example.test/audio');s.send('inited',{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});";
        let result = restore(
            engine,
            json!([
                {"platform":"native","source":"module.exports={platform:'Native'}"},
                {"platform":"lx","kind":"auto","source":script}
            ]),
            json!({"import":{"id":"lx","isNew":true}}),
        )
        .unwrap();
        assert_eq!(result["catalog"].as_array().unwrap().len(), 1);
        assert_eq!(result["plugins"][1]["kind"], "lx");
        assert_eq!(result["plugins"][1]["enabled"], "false");
        assert!(result["plugins"][1]["lazySnapshot"].is_string());
        let result = restore(
            engine,
            result["plugins"].clone(),
            json!({"toggle":{"id":"lx","enabled":true}}),
        )
        .unwrap();
        assert_eq!(result["catalog"].as_array().unwrap().len(), 2);

        let mut invalid = result["plugins"].clone();
        invalid.as_array_mut().unwrap().push(json!({
            "platform":"invalid","kind":"lx","source":"throw Error('invalid plugin')"
        }));
        assert!(
            restore(
                engine,
                invalid,
                json!({"import":{"id":"invalid","isNew":true}})
            )
            .is_err()
        );
        assert_eq!(
            decode(unsafe { crate::catalog_impl(engine) }.unwrap()),
            result["catalog"]
        );

        let mut invalid = result["plugins"].clone();
        invalid[1]["source"] = json!("throw Error('invalid update')");
        invalid[1]["enabled"] = json!("false");
        invalid[1].as_object_mut().unwrap().remove("lazySnapshot");
        assert!(restore(engine, invalid, json!({"import":{"id":"lx","isNew":false}})).is_err());
        assert_eq!(
            decode(unsafe { crate::catalog_impl(engine) }.unwrap()),
            result["catalog"]
        );
        unsafe { baka_engine_free(engine) };
    }
}
