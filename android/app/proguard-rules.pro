# Flutter embedding & plugin JNI entrypoints (narrowed for R8 shrinking)
-keep class io.flutter.embedding.engine.FlutterJNI { *; }
-keep class io.flutter.embedding.engine.plugins.** { *; }
-keep class io.flutter.plugin.common.** { *; }
-keep class io.flutter.view.FlutterCallbackInformation { *; }

# TensorFlow Lite (CPU runtime only; GPU delegate excluded in build.gradle.kts)
-keep class org.tensorflow.lite.NativeInterpreterWrapper { *; }
-keep class org.tensorflow.lite.Interpreter* { *; }
-keep class org.tensorflow.lite.Tensor* { *; }
-dontwarn org.tensorflow.lite.gpu.**
-dontwarn org.tensorflow.lite.**

# Firebase / WorkManager / Local Notifications rely on their own AAR consumer-rules.pro.
# Keep MainActivity & annotated keep classes cleanly while allowing R8 to strip unused symbols.
-keep class com.attentionlens.attention_lens.MainActivity { *; }
-keep @androidx.annotation.Keep class * { *; }

# Flutter deferred components / Play Core optional classes (not used, avoid R8 warnings)
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
