package com.flowershop.flower_ship_app

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        NotificationChannels.ensureChannelsCreated(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NotificationChannels.METHOD_CHANNEL_NAME,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureChannelsCreated" -> {
                    NotificationChannels.ensureChannelsCreated(this)
                    result.success(true)
                }
                "showForegroundNotification" -> {
                    val title = call.argument<String>("title")?.trim().orEmpty()
                    val body = call.argument<String>("body")?.trim().orEmpty()
                    val channelId = call.argument<String>("channelId")?.trim()
                        ?: NotificationChannels.NEW_ORDER_CHANNEL_ID
                    val notificationId = call.argument<Int>("notificationId")
                        ?: (System.currentTimeMillis() and 0x7FFFFFFF).toInt()
                    if (title.isEmpty() && body.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val shown = NotificationChannels.showForegroundNotification(
                        context = this,
                        title = title,
                        body = body,
                        channelId = channelId,
                        notificationId = notificationId,
                    )
                    result.success(shown)
                }
                else -> result.notImplemented()
            }
        }
    }
}
