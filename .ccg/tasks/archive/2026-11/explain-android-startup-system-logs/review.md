# Startup log classification

Fresh cold launch captured on 2026-11-29; raw logs remain in host temporary storage. No product code changed.

Observed current process: Zygote process_name_ptr/SetMemoryProtected diagnostics at E priority; vendor-property permission warnings (qos, frameprefetcher, mivk); MI-PreRender cloud whitelist initialization failure; automatic non-UI to UI context conversion; floating-window flag false; LB missing node; SELinux denied getopt on a zygote USAP socket. None was accompanied by a fatal Java/Dart/Rust exception or a release-buffer callback in the captured startup. The specific LB node and its functional impact are unknown from this log.

Earlier captured SettingTrigger/miui.contentcatcher reflection failure originated in Xiaomi framework classes, rather than a Baka callsite. Android hidden-API restrictions explain denied reflection, but no device-wide policy was modified. Global surfaceflinger gralloc warnings must not be attributed to Baka based on timing alone.

One application-origin issue remains visible: FlowingBackground artwork preload is rejected with workspace_network_disabled during startup. Rust workspace admission intentionally denies the request; the preload catches the exception. This is distinct from a rendering crash and could justify a separate startup sequencing improvement. Do not bypass workspace admission or present its absence as proved.

Reviewed AppLog recordPlatformLine and _startLogcat: diagnostics collect the current app PID, including system/vendor code executing inside that process, and map Android E priority to ERROR. Therefore a system-category error is not by itself an application exception. FlowingBackground.preload and Rust workspace permit source were inspected. No tests run because no application behavior changed; evidence is a cold-start log capture and source inspection.
