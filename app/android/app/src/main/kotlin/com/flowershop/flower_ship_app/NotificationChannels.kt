package com.flowershop.flower_ship_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build

/**
 * Registers Android 8+ (API 26+) high-priority notification channels matching
 * Cloud Functions `functions/src/constants.ts`:
 * - [NEW_ORDER_CHANNEL_ID] (`new_orders`)
 * - [URGENT_ALERT_CHANNEL_ID] (`urgent_order_alerts`) with urgent alarm sound,
 *   red LED, triple-pulse vibration, and heads-up importance for red alerts.
 */
object NotificationChannels {
    const val METHOD_CHANNEL_NAME = "com.flowershop.flower_ship_app/notifications"
    const val NEW_ORDER_CHANNEL_ID = "new_orders"
    const val URGENT_ALERT_CHANNEL_ID = "urgent_order_alerts"

    private const val URGENT_RED_COLOR = 0xFFD32F2F.toInt()
    private val NEW_ORDER_VIBRATION_PATTERN = longArrayOf(0L, 300L, 150L, 300L)
    private val URGENT_ALERT_VIBRATION_PATTERN = longArrayOf(0L, 500L, 200L, 500L, 200L, 700L)

    fun ensureChannelsCreated(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }

        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return

        // 1. Standard high-priority channel for newly created flower orders.
        val defaultNotificationSound =
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val newOrderAudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val newOrdersChannel = NotificationChannel(
            NEW_ORDER_CHANNEL_ID,
            "Đơn hoa mới",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "Thông báo ngay khi có đơn hoa mới cần giao."
            enableVibration(true)
            vibrationPattern = NEW_ORDER_VIBRATION_PATTERN
            enableLights(true)
            lightColor = Color.GREEN
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setSound(defaultNotificationSound, newOrderAudioAttributes)
        }

        // 2. Urgent high-priority channel for mid-delivery edit/cancel red alerts.
        val urgentAlertSound =
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                ?: defaultNotificationSound
        val urgentAudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val urgentAlertsChannel = NotificationChannel(
            URGENT_ALERT_CHANNEL_ID,
            "Cảnh báo khẩn (Sửa / Hủy đơn đang giao)",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description =
                "Cảnh báo đỏ ưu tiên cao kèm âm báo khẩn khi đơn đang giao bị sửa băng chữ hoặc bị hủy."
            enableVibration(true)
            vibrationPattern = URGENT_ALERT_VIBRATION_PATTERN
            enableLights(true)
            lightColor = URGENT_RED_COLOR
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setBypassDnd(true)
            setSound(urgentAlertSound, urgentAudioAttributes)
        }

        manager.createNotificationChannels(listOf(newOrdersChannel, urgentAlertsChannel))
    }
}
