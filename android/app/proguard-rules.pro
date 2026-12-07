# Flutter
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# TensorFlow Lite — keep ALL tflite classes to prevent R8 stripping
-keep class org.tensorflow.** { *; }
-keep class org.tensorflow.lite.** { *; }
-keep class org.tensorflow.lite.gpu.** { *; }
-dontwarn org.tensorflow.lite.gpu.GpuDelegateFactory$Options
-dontwarn org.tensorflow.lite.**

# WorkManager
-keep class androidx.work.** { *; }
-keep class com.facebook.infer.annotation.** { *; }

# Firebase
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# SQLite / SQLCipher
-keep class net.sqlcipher.** { *; }
-dontwarn net.sqlcipher.**

# Flutter Local Notifications
-keep class com.dexterous.** { *; }

# System Alert Window
-keep class com.tl.systemalertwindow.** { *; }
-dontwarn com.tl.systemalertwindow.**

# Shared Preferences
-keep class androidx.preference.** { *; }

# Keep app entry points
-keep class com.attentionlens.attention_lens.** { *; }
-keep class com.attentionlens.attention_lens.MainActivity { *; }

# Flutter deferred components / Play Core optional classes (not used, avoid R8 warnings)
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
