# ML Kit text recognition ships optional script models; only Latin is bundled.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# ML Kit finds its components by reflection (Firebase-style ComponentRegistrar).
# Without these, R8 strips them and on-device OCR / the document scanner crash in
# release builds with "NullPointerException ... Object.getClass() on a null
# object reference" (seen on v1.0.6, 2026-11-26).
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_** { *; }
-keep class com.google.android.gms.common.internal.** { *; }
-keep class com.google.firebase.components.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }
-keep class com.google_mlkit_** { *; }
-keepattributes Signature,*Annotation*,InnerClasses,EnclosingMethod

# Google Mobile Ads (google_mobile_ads) and the User Messaging Platform.
# The SDK ships its own consumer rules; these keep the plugin's platform
# views and mediation adapters that are found by reflection.
-keep class com.google.android.gms.ads.** { *; }
-keep class com.google.android.ump.** { *; }
-keep class io.flutter.plugins.googlemobileads.** { *; }
-dontwarn com.google.android.gms.ads.**

# WorkManager + Room (pulled in by play-services-ads since v1.0.9). Room
# creates each database's generated *_Impl class by reflection; R8 stripped
# WorkDatabase_Impl's constructor and every v1.0.9 launch died before the
# first frame in androidx.startup.InitializationProvider with
# "RuntimeException: Failed to create an instance of
# androidx.work.impl.WorkDatabase" (reproduced on API 30 and 34, 2026-11-26).
-keep class * extends androidx.room.RoomDatabase { <init>(...); }
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
-keep class androidx.work.impl.** { *; }
-keep class * extends androidx.work.ListenableWorker { <init>(...); }
-keep class * extends androidx.work.InputMerger { <init>(...); }
-keep class androidx.startup.** { *; }
-keep class * implements androidx.startup.Initializer { <init>(); }
-dontwarn androidx.work.**

# ONNX Runtime (flutter_onnxruntime): on-device layout model for PDF -> Word.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
