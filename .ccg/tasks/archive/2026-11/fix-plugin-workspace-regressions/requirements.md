# Requirements

- Resolve the four failing plugin/workspace regressions reported after the download-quality fix.
- Disabled plugin replacement, migration and restoration must not execute the disabled source; retain identity, variables and resolver bindings.
- Local collection data must not acquire an online/plugin permit, while remote detail still obeys admission/expiry and workspace switching.
- Cleanup must complete on failed assertions and normal shutdown; do not hide failures or loosen security expectations.
- Preserve the committed batch/default download quality behavior and run affected native/Flutter regressions.
- Skip all external Claude calls under the user override. Review locally, validate, make atomic commits and archive this task.
