# Replacement device rendering observation

Device model 22041216C, SoC MT6895Z/TCZA, Android 17 API 37. Installed APK SHA-256 E0D90808AB441D7FE85043B85686300A3F971B008C8101BADEE3EF135AB72D20 matches the previously tested GitHub build. Packaged EnableHcpp metadata is true.

Cold start and three Home/return cycles showed no release-buffer callback error in the captured app-process log. A second cold start was streamed from before process creation because the global log ring overwrote the first startup messages. The streamed capture showed both Flutter engines selecting Impeller OpenGLES, not Vulkan. SurfaceFlinger list contains the main SurfaceView/BLAST layer and no ImpellerSurface layer. Official Flutter 3.50 documentation requires Vulkan for HCPP. Therefore manifest opt-in on this device does not demonstrate active HCPP/SurfaceControl composition, and does not contradict the prior same-payload Vulkan/HCPP reproduction. System HWUI Vulkan messages are not Flutter backend evidence.

No application source changed or APK installed. Raw logs and pulled APK remain in temporary host storage. Tests not run: this was device observation and source inspection only. Do not infer a general device whitelist, performance result, or the reason Flutter chose OpenGLES from these observations.
