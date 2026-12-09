package com.flowershop.flower_ship_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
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

    /**
     * Displays a local heads-up notification (used when FCM arrives while the
     * app is already open in the foreground so red alerts still sound loudly).
     */
    fun showForegroundNotification(
        context: Context,
        title: String,
        body: String,
        channelId: String,
        notificationId: Int,
    ): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) {
                return false
            }
        }

        ensureChannelsCreated(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return false

        val resolvedChannelId =
            if (channelId == URGENT_ALERT_CHANNEL_ID) URGENT_ALERT_CHANNEL_ID else NEW_ORDER_CHANNEL_ID
        val isUrgent = resolvedChannelId == URGENT_ALERT_CHANNEL_ID

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            notificationId,
            launchIntent,
            pendingFlags,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, resolvedChannelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .setVisibility(Notification.VISIBILITY_PUBLIC)

        if (isUrgent) {
            builder
                .setColor(URGENT_RED_COLOR)
                .setCategory(Notification.CATEGORY_ALARM)
        } else {
            builder.setCategory(Notification.CATEGORY_MESSAGE)
        }

        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            builder.setPriority(if (isUrgent) Notification.PRIORITY_MAX else Notification.PRIORITY_HIGH)
            builder.setVibrate(
                if (isUrgent) URGENT_ALERT_VIBRATION_PATTERN else NEW_ORDER_VIBRATION_PATTERN,
            )
        }

        manager.notify(notificationId, builder.build())
        return true
    }
}
