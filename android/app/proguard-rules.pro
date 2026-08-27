# Drift/sqlite3 and Dio are pure Dart; R8 only sees the Flutter embedding and
# the plugins' Java/Kotlin. These keep the plugin entry points R8 cannot prove
# are reachable because Flutter calls them over method channels.
-keep class io.flutter.** { *; }
-keep class in.awajahi.awajahi.** { *; }

# image_picker / file_picker use reflection for their activity results.
-keep class androidx.lifecycle.** { *; }

# Suppress warnings for optional Play Core split-install classes that the
# Flutter embedding references but a non-Play build never loads.
-dontwarn com.google.android.play.core.**
