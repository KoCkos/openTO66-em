package dev.opento66.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * "Otomatik kilit" açıkken uygulama arka plandayken araç bağlantısı (ya da
 * bağlantı beklemesi) sürsün diye çalışan ön plan servisi. Kendisi araca iş
 * yapmaz; karar Dart tarafında. Canlı şarj servisinden ayrıdır.
 */
class WalkAwayService : Service() {
    private var unlockReceiver: BroadcastReceiver? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            running = false
            onStopRequested?.invoke()
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, notification(this, text), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(ID, notification(this, text))
            }
            running = true
            listenForUnlock()
        } catch (e: Exception) {
            // İzin yoksa ya da sistem arka planda başlatmaya izin vermezse
            // (ForegroundServiceStartNotAllowedException) uygulama çalışmaya devam eder.
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Uygulama kaydırılıp kapatıldı: motor gider, sessizce durmasın.
        engineGone(applicationContext)
        stopSelf()
    }

    override fun onDestroy() {
        running = false
        unlockReceiver?.let { unregisterReceiver(it) }
        unlockReceiver = null
        super.onDestroy()
    }

    /** Telefonun kilidi açılınca bekleme araları sıfırlanır. */
    private fun listenForUnlock() {
        if (unlockReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                onUserPresent?.invoke()
            }
        }
        val filter = IntentFilter(Intent.ACTION_USER_PRESENT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(receiver, filter)
        }
        unlockReceiver = receiver
    }

    companion object {
        private const val CHANNEL = "walk_away_link"
        private const val STOPPED_CHANNEL = "walk_away_stopped"
        private const val ID = 1101
        private const val STOPPED_ID = 1102
        private const val ACTION_STOP = "dev.opento66.app.WALK_AWAY_STOP"

        /** Bildirimdeki "Durdur"; etkinlik yaşarken Dart'a iletilir. */
        var onStopRequested: (() -> Unit)? = null

        /** Telefonun kilidi açıldı. */
        var onUserPresent: (() -> Unit)? = null

        private var running = false
        private var text = "Araca bağlı. Uzaklaşınca kilitlenecek."

        /** Etkinlik görünürken ya da servis zaten çalışırken çağrılır. Başlatılamazsa `false`. */
        fun start(context: Context): Boolean = try {
            context.getSystemService(NotificationManager::class.java).cancel(STOPPED_ID)
            context.startService(Intent(context, WalkAwayService::class.java)) != null
        } catch (e: Exception) {
            false
        }

        fun update(context: Context, value: String) {
            text = value
            if (!running) return
            context.getSystemService(NotificationManager::class.java)
                .notify(ID, notification(context, value))
        }

        fun stop(context: Context) {
            running = false
            context.stopService(Intent(context, WalkAwayService::class.java))
        }

        /** Dart motoru gidiyor: servis çalışıyorsa bir kez haber verilir. */
        fun engineGone(context: Context) {
            if (!running) return
            stop(context)
            val manager = context.getSystemService(NotificationManager::class.java)
            val stopped = newBuilder(context, STOPPED_CHANNEL, "Otomatik kilit durdu", NotificationManager.IMPORTANCE_DEFAULT)
            openIntent(context)?.let { stopped.setContentIntent(it) }
            manager.notify(
                STOPPED_ID,
                stopped
                    .setSmallIcon(R.drawable.ic_stat_bolt)
                    .setContentTitle("Otomatik kilit durdu")
                    .setContentText("Otomatik kilit durdu, uygulamayı açın")
                    .setAutoCancel(true)
                    .build(),
            )
        }

        private fun newBuilder(context: Context, channel: String, name: String, importance: Int): Notification.Builder =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.getSystemService(NotificationManager::class.java)
                    .createNotificationChannel(NotificationChannel(channel, name, importance))
                Notification.Builder(context, channel)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

        private fun openIntent(context: Context): PendingIntent? {
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
            return PendingIntent.getActivity(
                context,
                0,
                open,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }

        private fun notification(context: Context, value: String): Notification {
            val builder = newBuilder(context, CHANNEL, "Otomatik kilit", NotificationManager.IMPORTANCE_LOW)
            openIntent(context)?.let { builder.setContentIntent(it) }
            val stop = PendingIntent.getService(
                context,
                1,
                Intent(context, WalkAwayService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            @Suppress("DEPRECATION")
            return builder
                .setSmallIcon(R.drawable.ic_stat_bolt)
                .setContentTitle("Otomatik kilit")
                .setContentText(value)
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .addAction(Notification.Action.Builder(0, "Durdur", stop).build())
                .build()
        }
    }
}
