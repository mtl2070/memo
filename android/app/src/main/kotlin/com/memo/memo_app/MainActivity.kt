package com.memo.memo_app

import android.annotation.TargetApi
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "memo/notifications")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAndroidSdkVersion" -> result.success(Build.VERSION.SDK_INT)
                    "showLiveFocusCountdown" -> {
                        showLiveFocusCountdown(
                            call.argument<Int>("id")!!,
                            call.argument<String>("channelId")!!,
                            call.argument<String>("title")!!,
                            call.argument<Long>("endMillis")!!,
                        )
                        result.success(null)
                    }
                    "setTaskInterval" -> {
                        TaskIntervalReceiver.update(this, call.arguments as? Map<*, *>)
                        result.success(null)
                    }
                    "openNotificationSettings" -> {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        startActivity(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "memo/timezone",
        ).setMethodCallHandler { call, result ->
            if (call.method == "getLocalTimezone") {
                result.success(TimeZone.getDefault().id)
            } else {
                result.notImplemented()
            }
        }
    }

    @TargetApi(36)
    private fun showLiveFocusCountdown(id: Int, channelId: String, title: String, endMillis: Long) {
        val remaining = endMillis - System.currentTimeMillis()
        if (remaining <= 0) return
        val openMemo = PendingIntent.getActivity(
            this, id, Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val builder = Notification.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_focus_timer)
            .setContentTitle(title)
            .setContentIntent(openMemo)
            .setCategory(Notification.CATEGORY_STOPWATCH)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setWhen(endMillis)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setTimeoutAfter(remaining)
        // 公开的实时更新请求。36.0 可读此 extra，具名的 Builder 方法从 36.1 才提供。
        builder.extras.putBoolean("android.requestPromotedOngoing", true)
        getSystemService(NotificationManager::class.java).notify(id, builder.build())
    }
}
