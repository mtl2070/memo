package com.memo.memo_app

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import java.time.Instant
import java.time.LocalDate
import java.time.ZonedDateTime

/** One local-clock alarm, rearmed by the OS receiver even while Flutter is closed. */
class TaskIntervalReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
        val first = prefs.getString("first", null) ?: return
        val now = ZonedDateTime.now()
        val start = prefs.getInt("start", 0)
        val end = prefs.getInt("end", 0)
        val step = prefs.getInt("step", 30)
        if (intent.action == TICK) {
            val armedAt = prefs.getLong("next", 0)
            if (intent.getLongExtra("scheduled", -1) != armedAt) return
            val armedDay = Instant.ofEpochMilli(armedAt).atZone(now.zone).toLocalDate()
            val currentMinute = now.hour * 60 + now.minute
            if (armedDay == now.toLocalDate() && currentMinute in start..end) showReminder(context)
        }
        arm(context, LocalDate.parse(first), start, end, step, now)
    }

    companion object {
        private const val STORE = "memo_task_interval"
        private const val TICK = "com.memo.memo_app.TASK_INTERVAL_TICK"
        private const val ID = 910
        private const val CHANNEL = "memo_daily"

        fun update(context: Context, args: Map<*, *>?) {
            val prefs = context.getSharedPreferences(STORE, Context.MODE_PRIVATE)
            if (args == null) {
                if (prefs.contains("first")) {
                    prefs.edit().clear().apply()
                    alarmManager(context).cancel(alarmIntent(context, 0))
                    notificationManager(context).cancel(ID)
                }
                return
            }
            val first = LocalDate.parse(args["firstDate"] as String)
            val start = args["start"] as Int
            val end = args["end"] as Int
            val step = args["minutes"] as Int
            require(start in 0 until end && end < 1440 && (step == 30 || step == 60))
            val now = ZonedDateTime.now()
            val manager = alarmManager(context)
            if (prefs.getString("first", null) == first.toString() && prefs.getInt("start", -1) == start &&
                prefs.getInt("end", -1) == end && prefs.getInt("step", -1) == step &&
                prefs.getString("zone", null) == now.zone.id && prefs.getBoolean("exact", false) == canBeExact(manager) &&
                prefs.getLong("next", 0) + step * 60_000L > now.toInstant().toEpochMilli() &&
                PendingIntent.getBroadcast(context, ID, Intent(context, TaskIntervalReceiver::class.java).setAction(TICK),
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE) != null
            ) return
            prefs.edit().putString("first", first.toString()).putInt("start", start)
                .putInt("end", end).putInt("step", step).apply()
            arm(context, first, start, end, step, now)
        }

        private fun arm(context: Context, first: LocalDate, start: Int, end: Int, step: Int, now: ZonedDateTime) {
            var day = maxOf(now.toLocalDate(), first)
            var next: ZonedDateTime
            while (true) {
                val candidate = (start..end step step).asSequence()
                    .map { day.atTime(it / 60, it % 60).atZone(now.zone) }
                    .firstOrNull { it.isAfter(now) && it.hour * 60 + it.minute in start..end }
                if (candidate != null) { next = candidate; break }
                day = day.plusDays(1)
            }
            val millis = next.toInstant().toEpochMilli()
            val manager = alarmManager(context)
            val alarm = alarmIntent(context, millis)
            var exact = canBeExact(manager)
            if (exact) {
                try { manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, alarm) }
                catch (_: SecurityException) { exact = false }
            }
            if (!exact) manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, millis, alarm)
            context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit()
                .putLong("next", millis).putBoolean("exact", exact).putString("zone", now.zone.id).apply()
        }

        private fun canBeExact(manager: AlarmManager) =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S || manager.canScheduleExactAlarms()

        private fun alarmManager(context: Context) =
            context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

        private fun notificationManager(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun alarmIntent(context: Context, millis: Long): PendingIntent {
            val intent = Intent(context, TaskIntervalReceiver::class.java).setAction(TICK).putExtra("scheduled", millis)
            return PendingIntent.getBroadcast(context, ID, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        @Suppress("DEPRECATION")
        private fun showReminder(context: Context) {
            val manager = notificationManager(context)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(NotificationChannel(CHANNEL, "每日提醒", NotificationManager.IMPORTANCE_DEFAULT))
                Notification.Builder(context, CHANNEL)
            } else Notification.Builder(context)
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
            if (launch != null) builder.setContentIntent(PendingIntent.getActivity(
                context, ID, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            val notification = builder.setSmallIcon(R.drawable.ic_memo_notification)
                .setContentTitle("待办提醒").setContentText("还有未完成的今日待办").setAutoCancel(true).build()
            try { manager.notify(ID, notification) } catch (_: SecurityException) {
                // The user can revoke notification permission after the alarm was armed.
            }
        }
    }
}
