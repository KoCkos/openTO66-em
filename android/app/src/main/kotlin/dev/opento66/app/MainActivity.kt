package dev.opento66.app

import android.app.KeyguardManager
import android.content.ContentValues
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {
    // Ana ekran widget'ına dokunulduğunda açılacak ekran (OpenTo66WidgetRenderer.TARGETS).
    // Yalnızca sabit bir rota anahtarıdır; VIN/konum taşımaz.
    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetTarget: String? = null

    // Paylaş menüsünden gelen metin ([ShareActivity]).
    private var shareChannel: MethodChannel? = null
    private var pendingShare: String? = null
    private var placeFinder: PlaceFinder? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Sistem yeniden oluşturması (savedInstanceState != null) yeni dokunma değildir.
        if (savedInstanceState == null) {
            captureWidgetTarget(intent)
            captureShare(intent)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        // Etkinlik kapanınca Dart tarafı da gider; servis tek başına kalmaz.
        // Servis çalışıyorduysa durduğu bildirimle söylenir.
        WalkAwayService.onStopRequested = null
        WalkAwayService.onUserPresent = null
        if (isChangingConfigurations) {
            WalkAwayService.stop(applicationContext)
        } else {
            WalkAwayService.engineGone(applicationContext)
        }
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (captureWidgetTarget(intent)) pushWidgetTarget()
        if (captureShare(intent)) pushShare()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Güvenli anahtar (ECDSA P-256) köprüsü: MethodChannel 'smart_access_ble_package'.
        flutterEngine.plugins.add(SmartAccessKeyPlugin())
        // Widget dokunma köprüsü: soğuk açılışta Dart `consume` ile alır.
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "dev.opento66/widget_launch",
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consume" -> {
                    result.success(pendingWidgetTarget)
                    pendingWidgetTarget = null
                }
                else -> result.notImplemented()
            }
        }
        widgetChannel = channel

        val share = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/share")
        share.setMethodCallHandler { call, result ->
            if (call.method == "consume") {
                result.success(pendingShare)
                pendingShare = null
            } else {
                result.notImplemented()
            }
        }
        shareChannel = share

        // "Otomatik kilit" ön plan servisi ve telefon kilidi sorgusu.
        val walkAway = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/walk_away")
        walkAway.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(WalkAwayService.start(applicationContext))
                "update" -> {
                    (call.arguments as? String)?.let { WalkAwayService.update(applicationContext, it) }
                    result.success(null)
                }
                "isDeviceLocked" -> result.success(
                    getSystemService(KeyguardManager::class.java)?.isDeviceLocked ?: true,
                )
                "stop" -> {
                    WalkAwayService.stop(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        WalkAwayService.onStopRequested = { walkAway.invokeMethod("stopped", null) }
        WalkAwayService.onUserPresent = { walkAway.invokeMethod("userPresent", null) }

        val finder = PlaceFinder(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/places")
            .setMethodCallHandler(finder)
        placeFinder = finder

        // Teşhis günlüğü: cihaz modeli ve dosyayı İndirilenler'e kaydetme.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.opento66/diag")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "model" -> result.success("${Build.MANUFACTURER} ${Build.MODEL}")
                    "save" -> {
                        val name = call.argument<String>("name")
                        val content = call.argument<String>("content")
                        if (name == null || content == null) {
                            result.error("args", null, null)
                        } else {
                            try {
                                result.success(saveTextFile(name, content))
                            } catch (e: Exception) {
                                result.error("save", e.javaClass.simpleName, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Saat gelen kutusu: ekransız açılmış motor varsa kapanır, teslim buraya geçer.
        WatchInbox.attach(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        placeFinder?.close()
        placeFinder = null
        WatchInbox.detach(flutterEngine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Android 10+ herkese açık İndirilenler klasörüne izinsiz yazar; daha eskisinde
     * uygulamanın harici klasörünü kullanır. Kullanıcıya gösterilecek konumu döndürür.
     */
    private fun saveTextFile(name: String, content: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, "text/plain")
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("insert")
            contentResolver.openOutputStream(uri)?.use { it.write(content.toByteArray()) }
                ?: throw IOException("open")
            return "İndirilenler/$name"
        }
        val file = File(getExternalFilesDir(null) ?: filesDir, name)
        file.writeText(content)
        return file.absolutePath
    }

    /** Paylaşılan metni bir kez alır; geçmişten dönüş yeni paylaşım sayılmaz. */
    private fun captureShare(intent: Intent?): Boolean {
        if (intent == null || intent.action != ShareActivity.ACTION_ROUTE) return false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val text = intent.getStringExtra(ShareActivity.EXTRA_TEXT)
        intent.action = Intent.ACTION_MAIN
        intent.removeExtra(ShareActivity.EXTRA_TEXT)
        if (text.isNullOrBlank()) return false
        pendingShare = text
        return true
    }

    /** Uygulama açıkken: Dart dinleyicisi alınca bekleyen metin silinir. */
    private fun pushShare() {
        val text = pendingShare ?: return
        shareChannel?.invokeMethod(
            "open",
            text,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (pendingShare == text) pendingShare = null
                }

                override fun error(code: String, message: String?, details: Any?) {}

                override fun notImplemented() {}
            },
        )
    }

    /** Intent widget'tan geldiyse hedefi saklar; geçmişten dönüş yok sayılır. */
    private fun captureWidgetTarget(intent: Intent?): Boolean {
        if (intent == null || intent.action != OpenTo66WidgetRenderer.ACTION_OPEN) return false
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return false
        val target = intent.getStringExtra(OpenTo66WidgetRenderer.EXTRA_TARGET)
        if (target == null || target !in OpenTo66WidgetRenderer.TARGETS) return false
        pendingWidgetTarget = target
        // Aynı intent tekrar işlenmesin.
        intent.action = Intent.ACTION_MAIN
        return true
    }

    /** Uygulama açıkken: Dart dinleyicisine iletir; dinleyici yoksa hedef beklemede kalır. */
    private fun pushWidgetTarget() {
        val target = pendingWidgetTarget ?: return
        widgetChannel?.invokeMethod(
            "open",
            target,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (pendingWidgetTarget == target) pendingWidgetTarget = null
                }

                override fun error(code: String, message: String?, details: Any?) {}

                override fun notImplemented() {}
            },
        )
    }
}
