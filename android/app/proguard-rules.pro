# Project-specific R8 rules. Flutter and AndroidX publish their own consumer
# rules; do not keep whole dependency packages here or shrinking becomes moot.

# Native method names are part of the JNI contract. Keep only declarations that
# actually expose native methods, rather than every application class.
-keepclasseswithmembernames,includedescriptorclasses,allowoptimization class * {
    native <methods>;
}

# Preserve metadata used by Android/plugin APIs while still allowing declaring
# classes and members to be shrunk and optimised.
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod

# Pigeon JNI looks up these APIs using literal JVM descriptors. @Keep on the
# registrars preserves their names/members, but does not preserve descriptor
# classes: R8 renamed kotlin.coroutines.Continuation and getAll then failed
# with NoSuchMethodError before the first Flutter frame. Cover both preferences
# APIs, including writes, without keeping the entire plugin/coroutines packages.
-keep,includedescriptorclasses class io.flutter.plugins.sharedpreferences.SharedPreferencesApiRegistrar { *; }
-keep,includedescriptorclasses class io.flutter.plugins.sharedpreferences.SharedPreferencesAsyncApiRegistrar { *; }

# package:jni 1.1.0/lib/src/kotlin.dart also resolves the Kotlin suspend bridge
# by name. Its consumer rules only cover com.github.dart_lang.jni; preserve
# these runtime contracts as well (including fields used for success/failure).
-keep class kotlin.coroutines.Continuation { *; }
-keep class kotlin.coroutines.intrinsics.CoroutineSingletons { *; }
-keep class kotlin.coroutines.intrinsics.IntrinsicsKt** { *; }
-keep class kotlin.Result { *; }
-keep class kotlin.Result$Failure { *; }
-keep class kotlin.Unit { *; }

# These components are named from AndroidManifest.xml and instantiated by the
# framework. Keep the rules deliberately narrow.
-keep class cc.baka.music.MainActivity { *; }
-keep class cc.baka.music.DesktopLyricsPlugin { *; }
-keep class com.ryanheise.audioservice.AudioService { *; }
-keep class com.ryanheise.audioservice.MediaButtonReceiver { *; }

# Rust ALAC JNI exports use this class and its native method names.
-keep class com.ryanheise.just_audio.BakaAlacDataSource { native <methods>; }
-keep class com.ryanheise.just_audio.BakaAc4Decoder { native <methods>; }
-keep class com.ryanheise.just_audio.BakaAv3aDecoder { native <methods>; }
-keep class com.ryanheise.just_audio.BakaAv3aExtractor { native <methods>; }
