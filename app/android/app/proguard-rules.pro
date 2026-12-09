# Keep app entrypoints & Android Notification Channels bridged from Dart MethodChannel
-keep class com.flowershop.flower_ship_app.MainActivity { *; }
-keep class com.flowershop.flower_ship_app.NotificationChannels { *; }

# Keep Flutter wrapper & generated plugin registrant
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Flutter PlayStoreDeferredComponentManager references Play Core optionally
# (unused for direct sideload .apk distribution).
-dontwarn com.google.android.play.core.**

# Suppress harmless optional annotation warnings from third-party libraries
-dontwarn javax.annotation.**
-dontwarn org.codehaus.mojo.animal_sniffer.IgnoreJRERequirement
