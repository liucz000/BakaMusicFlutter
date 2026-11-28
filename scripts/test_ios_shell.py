"""Host-only configuration checks, not an Xcode build or device test.

Run: python -m unittest discover -s scripts -p test_ios_shell.py -v
"""

import json
from pathlib import Path
import plistlib
import re
import struct
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / "ios"


class IosShellTests(unittest.TestCase):
    def test_plists_and_storyboards_parse(self):
        for path in IOS.rglob("*.plist"):
            if "Pods" not in path.parts:
                with self.subTest(path=path):
                    plistlib.loads(path.read_bytes())
        for pattern in ("*.storyboard", "*.xcscheme", "*.xcworkspacedata"):
            for path in IOS.rglob(pattern):
                if "Pods" not in path.parts:
                    ET.parse(path)

    def test_minimal_app_configuration(self):
        info = plistlib.loads((IOS / "Runner/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleDisplayName"], "BakaMusic")
        self.assertEqual(info["CFBundleIdentifier"], "$(PRODUCT_BUNDLE_IDENTIFIER)")
        self.assertEqual(info["CFBundleShortVersionString"], "$(FLUTTER_BUILD_NAME)")
        self.assertEqual(info["CFBundleVersion"], "$(FLUTTER_BUILD_NUMBER)")
        self.assertEqual(info["CFBundleLocalizations"], ["zh-Hans", "zh-Hant", "en"])
        self.assertEqual(info["UIBackgroundModes"], ["audio"])
        self.assertFalse(info["UIApplicationSceneManifest"]["UIApplicationSupportsMultipleScenes"])
        self.assertNotIn("NSAppTransportSecurity", info)
        self.assertNotIn("UIFileSharingEnabled", info)
        self.assertEqual(info["NSPhotoLibraryUsageDescription"], "选择照片，用于设置壁纸、桌面图标和启动图案")
        for key in ("NSMicrophoneUsageDescription", "NSContactsUsageDescription", "NSCameraUsageDescription", "NSPhotoLibraryAddUsageDescription"):
            self.assertNotIn(key, info)

    def test_project_identity_and_deployment_target(self):
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        ids = re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", project)
        self.assertEqual(ids.count("cc.baka.music"), 3)
        self.assertEqual(ids.count("cc.baka.music.RunnerTests"), 3)
        targets = re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([^;]+);", project)
        self.assertEqual(targets, ["15.0"] * 3)
        self.assertNotIn("DEVELOPMENT_TEAM =", project)
        self.assertNotIn("PROVISIONING_PROFILE_SPECIFIER =", project)
        self.assertNotIn(".appex", project)
        self.assertIn("FlutterGeneratedPluginSwiftPackage", project)
        self.assertIn("platform :ios, '15.0'", (IOS / "Podfile").read_text())
        for mode in ("Debug", "Release"):
            config = (IOS / f"Flutter/{mode}.xcconfig").read_text()
            self.assertIn('"Generated.xcconfig"', config)
            self.assertIn(f"Pods-Runner.{mode.lower()}.xcconfig", config)
        metadata = (ROOT / ".metadata").read_text()
        for platform in ("android", "ios"):
            self.assertIn(f"platform: {platform}", metadata)

    def test_icons_have_exact_dimensions_and_no_alpha_channel(self):
        folder = IOS / "Runner/Assets.xcassets/AppIcon.appiconset"
        catalog = json.loads((folder / "Contents.json").read_text())
        self.assertTrue(catalog["images"])
        for icon in catalog["images"]:
            with self.subTest(icon=icon["filename"]):
                data = (folder / icon["filename"]).read_bytes()
                self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
                size = round(float(icon["size"].split("x")[0]) * float(icon["scale"][:-1]))
                self.assertEqual(struct.unpack(">II", data[16:24]), (size, size))
                self.assertEqual(data[25], 2)  # PNG truecolour RGB, no alpha.

    def test_scene_engine_registers_plugins(self):
        delegate = (IOS / "Runner/AppDelegate.swift").read_text()
        self.assertIn("FlutterImplicitEngineDelegate", delegate)
        self.assertIn("GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)", delegate)
        self.assertIn("FlutterSceneDelegate", (IOS / "Runner/SceneDelegate.swift").read_text())

    def test_icon_export_is_registered_without_dynamic_bundle_icon_claims(self):
        delegate = (IOS / "Runner/AppDelegate.swift").read_text()
        self.assertIn('registrar(forPlugin: "AppIconPlugin")', delegate)
        plugin = (IOS / "Runner/AppIconPlugin.swift").read_text()
        for contract in ("UIDocumentPickerViewController(forExporting:", "asCopy: true",
                         "documentPickerWasCancelled", "presentationControllerDidDismiss",
                         "registrar.viewController", 'finish("cancelled")'):
            self.assertIn(contract, plugin)
        self.assertNotIn("setAlternateIconName", plugin)
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(project.count("AppIconPlugin.swift in Sources"), 2)

    def test_documents_and_share_plugins_are_registered(self):
        delegate = (IOS / "Runner/AppDelegate.swift").read_text()
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        self.assertIn('registrar(forPlugin: "DocumentsPlugin")', delegate)
        self.assertIn('registrar(forPlugin: "SharePlugin")', delegate)
        documents = (IOS / "Runner/DocumentsPlugin.swift").read_text(encoding="utf-8")
        for contract in (
            'cc.baka.music/documents',
            'UIDocumentPickerViewController(forExporting:',
            'UIDocumentPickerViewController(forOpeningContentTypes:',
            'startAccessingSecurityScopedResource',
            'readScopedLimited',
            'presentationControllerDidDismiss',
        ):
            self.assertIn(contract, documents)
        share = (IOS / "Runner/SharePlugin.swift").read_text(encoding="utf-8")
        for contract in (
            'cc.baka.music/share',
            'UIActivityViewController',
            'popoverPresentationController',
            'completionWithItemsHandler',
        ):
            self.assertIn(contract, share)
        self.assertEqual(project.count("DocumentsPlugin.swift in Sources"), 2)
        self.assertEqual(project.count("SharePlugin.swift in Sources"), 2)

    def test_ios_backup_exports_use_the_files_picker(self):
        service = (ROOT / "lib/services/backup_file_service.dart").read_text(encoding="utf-8")
        self.assertEqual(service.count("Platform.isAndroid || Platform.isIOS"), 3)
        for method in ("saveBytes", "saveBackup", "pickBackup", "saveFile"):
            self.assertIn(f"'{method}'", service)
        documents = (IOS / "Runner/DocumentsPlugin.swift").read_text(encoding="utf-8")
        for contract in ("case \"saveFile\":", "containedReadableFile", "resolvingSymlinksInPath", "copyItem"):
            self.assertIn(contract, documents)

    def test_ios_settings_keep_renewal_record_inside_a_shared_card(self):
        settings = (ROOT / "lib/features/settings/settings_page.dart").read_text(encoding="utf-8")
        for contract in (
            "if (Platform.isIOS)",
            "ios.lastRenewalDate",
            "记录最近一次续签",
            "清除续签记录",
            "showDatePicker",
        ):
            self.assertIn(contract, settings)

    def test_keychain_plugin_is_registered_without_shared_preferences_secret(self):
        delegate = (IOS / "Runner/AppDelegate.swift").read_text()
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        plugin = (IOS / "Runner/KeychainPlugin.swift").read_text(encoding="utf-8")
        self.assertIn('registrar(forPlugin: "KeychainPlugin")', delegate)
        for contract in (
            'cc.baka.music/keychain',
            'SecItemCopyMatching',
            'SecItemUpdate',
            'SecItemAdd',
            'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly',
            'KeychainPlugin(service: "cc.baka.music")',
        ):
            self.assertIn(contract, plugin)
        self.assertEqual(project.count("KeychainPlugin.swift in Sources"), 2)

    def test_background_download_plugin_owns_urlsession_and_sandbox_destination(self):
        delegate = (IOS / "Runner/AppDelegate.swift").read_text()
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        plugin = (IOS / "Runner/BackgroundDownloadPlugin.swift").read_text(encoding="utf-8")
        for contract in (
            'registrar(forPlugin: "BackgroundDownloadPlugin")',
            "handleEventsForBackgroundURLSession",
        ):
            self.assertIn(contract, delegate)
        for contract in (
            'cc.baka.music/background_download',
            'cc.baka.music/background_download/events',
            'completionHandler()',
            'unrelated system session',
            'URLSessionConfiguration.background',
            'sessionSendsLaunchEvents',
            'taskDescription',
            'taskIdentifier',
            'urlSessionState',
            'errorCode',
            'errorDomain',
            'statusCode',
            'contentType',
            'countOfBytesReceived',
            'getAllTasks',
            'reused',
            'existingGeneration',
            'didFinishDownloadingTo',
            'guard !FileManager.default.fileExists(atPath: destination.path)',
            'FileManager.default.moveItem(at: location, to: destination)',
            'Self.canonicalGeneration(args["generation"])',
            '"version": 2',
            'case "stopAll": stopAll(result: finish)',
            'case "acknowledge": acknowledge(call.arguments, result: finish)',
            'self.callbacks.addBarrierBlock { result(true) }',
            'containedDestination',
            'applicationSupportDirectory',
            'documentDirectory',
        ):
            self.assertIn(contract, plugin)
        self.assertEqual(project.count("BackgroundDownloadPlugin.swift in Sources"), 2)

    def test_background_download_dart_contract_uses_task_generation(self):
        bridge = (ROOT / "lib/download/ios_background_download.dart").read_text(encoding="utf-8")
        for contract in (
            "background_download",
            "background_download/events",
            "taskId",
            "generation",
            "destination",
            "IosBackgroundDownloadEvent",
            "iosBackgroundDownloadStagingPath",
            "finalizeIosBackgroundDownload",
            "discardIosBackgroundDownloadStagingFile",
        ):
            self.assertIn(contract, bridge)
        service = (ROOT / "lib/download/download_service.dart").read_text(encoding="utf-8")
        for contract in (
            "_startIosBackgroundBridge",
            "_backgroundEventChain",
            "_enqueueIosBackgroundEvent",
            "_reconcileIosBackgroundTasks",
            "NativeDownloadCoordinator",
            "event.generation != task.generation",
            "await IosBackgroundDownload.acknowledge(event.eventId!)",
            "handleIosBackgroundEvent",
            "_backgroundEventsSubscription",
            "_runIosBackgroundTask",
            "IosBackgroundDownload.cancel(taskId, generation: task.generation)",
            "generation: task.generation",
            "waitingForForeground",
            "MissingPluginException",
            "PlatformException",
            "IosBackgroundDownload.start",
            "Platform.isIOS",
        ):
            self.assertIn(contract, service)
        # Rust opens the durable restore barrier after platform writers exit;
        # terminal acknowledgements follow a durable ledger checkpoint.
        self.assertLess(
            service.index("if (Platform.isIOS) await IosBackgroundDownload.stopActive();"),
            service.index("await _ledger.send('restore', {'ready': true})"),
        )
        enqueue = service[service.index("void _enqueueIosBackgroundEvent"):
                          service.index("Future<void> _reconcileIosBackgroundTasks")]
        self.assertLess(enqueue.index("await _ledger.flush()"),
                        enqueue.index("await IosBackgroundDownload.acknowledge"))

    def test_background_download_submission_uses_rust_policy_without_ambient_credentials(self):
        adapter = (ROOT / "lib/download/ios_background_download.dart").read_text(encoding="utf-8")
        self.assertLess(adapter.index("NativeBackgroundDownloadPolicy.evaluate"),
                        adapter.index("invokeMapMethod<String, dynamic>('start'"))
        self.assertIn("if (!decision.eligible)", adapter)
        self.assertIn("Map<String, String>.unmodifiable(headers)", adapter)
        service = (ROOT / "lib/download/download_service.dart").read_text(encoding="utf-8")
        self.assertIn("on IosBackgroundDownloadForegroundRequired", service)
        self.assertEqual(service.count("resolvedMedia: resolved"), 3)
        swift = (IOS / "Runner/BackgroundDownloadPlugin.swift").read_text(encoding="utf-8")
        for contract in (
            "configuration.httpCookieStorage = nil",
            "configuration.httpShouldSetCookies = false",
            "configuration.urlCredentialStorage = nil",
            "request.httpShouldHandleCookies = false",
        ):
            self.assertIn(contract, swift)

    def test_audio_interruption_policy_is_wired_to_player_service(self):
        policy = (ROOT / "lib/services/audio_interruption_policy.dart").read_text(encoding="utf-8")
        for contract in (
            "AudioInterruptionEvent",
            "AudioInterruptionType.pause",
            "userPaused",
            "userStopped",
            "Future<void> drain()",
        ):
            self.assertIn(contract, policy)
        service = (ROOT / "lib/services/player_service.dart").read_text(encoding="utf-8")
        for contract in (
            "interruptionEventStream",
            "_interruptionPolicy.handle(event)",
            "_interruptionPolicy.userPaused()",
            "_interruptionPolicy.userStopped()",
        ):
            self.assertIn(contract, service)

    def test_audio_route_policy_is_wired_to_ios_player_service(self):
        policy = (ROOT / "lib/services/audio_route_policy.dart").read_text(encoding="utf-8")
        for contract in (
            "IosAudioRouteChange",
            "lostExternalOutput",
            "cancelAutomaticResume",
            "Future<void>.sync",
        ):
            self.assertIn(contract, policy)
        service = (ROOT / "lib/services/player_service.dart").read_text(encoding="utf-8")
        for contract in (
            "IosAudioRoute.events",
            "defaultTargetPlatform == TargetPlatform.iOS",
            "_routePolicy.handle(event)",
            "routeRevision == _routeRevision",
        ):
            self.assertIn(contract, service)
        plugin = (IOS / "Runner/AudioRoutePlugin.swift").read_text(encoding="utf-8")
        for contract in (
            "AVAudioSessionRouteChangePreviousRouteKey",
            "current.outputs",
            "previous.outputs",
            "oldDeviceUnavailable",
            "builtInSpeaker",
            "builtInReceiver",
            "DispatchQueue.main.async",
            "removeObserver",
            "self.listenerID == listenerID",
        ):
            self.assertIn(contract, plugin)
        self.assertNotIn("setActive(", plugin)
        self.assertNotIn("setCategory(", plugin)
        self.assertNotIn(".inputs", plugin)
        project = (IOS / "Runner.xcodeproj/project.pbxproj").read_text()
        self.assertEqual(project.count("AudioRoutePlugin.swift in Sources"), 2)
        app = (IOS / "Runner/AppDelegate.swift").read_text()
        self.assertIn("AudioRoutePlugin.register(with: registrar)", app)
        player = (ROOT / "lib/services/mixing_audio_player.dart").read_text()
        self.assertIn("handleInterruptions: defaultTargetPlatform != TargetPlatform.iOS", player)

    def test_external_document_inbox_handles_cold_and_warm_scene_urls(self):
        scene = (IOS / "Runner/SceneDelegate.swift").read_text()
        documents = (IOS / "Runner/DocumentsPlugin.swift").read_text(encoding="utf-8")
        for contract in (
            "willConnectTo session",
            "openURLContexts",
            "enqueueExternalURLs",
            "applicationSupportDirectory",
            "startAccessingSecurityScopedResource",
            "cleanupInbox",
        ):
            self.assertIn(contract, scene + documents)
        inbox = (ROOT / "lib/services/external_document_inbox.dart").read_text(encoding="utf-8")
        for contract in ("documents/events", "takePending", "ExternalDocument.fromMap"):
            self.assertIn(contract, inbox)


if __name__ == "__main__":
    unittest.main()
