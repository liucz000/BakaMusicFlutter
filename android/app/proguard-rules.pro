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

# These components are named from AndroidManifest.xml and instantiated by the
# framework. Keep the rules deliberately narrow.
-keep class cc.baka.music.MainActivity { *; }
-keep class cc.baka.music.DesktopLyricsPlugin { *; }
-keep class com.ryanheise.audioservice.AudioService { *; }
-keep class com.ryanheise.audioservice.MediaButtonReceiver { *; }

# Rust ALAC JNI exports use this class and its native method names.
-keep class com.ryanheise.just_audio.BakaAlacDataSource { native <methods>; }
