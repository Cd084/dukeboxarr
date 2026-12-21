package ca.dukebox.dukebox

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.widget.Toast
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// AudioServiceActivity (audio_service) shares the Flutter engine with the
// background media service, so playback continues while the screen is locked.
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ca.dukebox/update")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") return@setMethodCallHandler result.notImplemented()
                val path = call.arguments as String
                Thread {
                    try {
                        SelfUpdate.install(applicationContext, File(path))
                        runOnUiThread { result.success(null) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("install", e.message, null) }
                    }
                }.start()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ca.dukebox/power")
            .setMethodCallHandler { call, result ->
                val ctx = applicationContext
                when (call.method) {
                    "hold" -> {
                        PlaybackLocks.hold(ctx, call.arguments as Boolean)
                        result.success(null)
                    }
                    "multicast" -> {
                        DiscoveryLock.hold(ctx, call.arguments as Boolean)
                        result.success(null)
                    }
                    "battery" -> {
                        // ACTION_BATTERY_CHANGED is sticky: the current state, no receiver needed.
                        val i = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                        val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                        val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
                        result.success(
                            mapOf(
                                "present" to (i?.getBooleanExtra(BatteryManager.EXTRA_PRESENT, false) ?: false),
                                "percent" to if (level >= 0 && scale > 0) level * 100 / scale else null,
                                "plugged" to ((i?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0),
                            )
                        )
                    }
                    "dim" -> {
                        // Screensaver: lowest backlight for this window only.
                        val lp = window.attributes
                        lp.screenBrightness = if (call.arguments as Boolean) 0.01f
                            else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        window.attributes = lp
                        result.success(null)
                    }
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(ctx.packageName))
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:${ctx.packageName}"),
                            )
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}

/**
 * While music is playing: a partial wake lock keeps the CPU running and a
 * Wi-Fi lock keeps Wi-Fi at full power with the screen off. Without them a
 * real tablet lets Wi-Fi doze once the screen turns off, the stream from Plex
 * drops and playback stops (the emulator never sleeps, so it hides this).
 * Same approach as ExoPlayer-based players (Plexamp, Spotify, ...).
 */
object PlaybackLocks {
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    @SuppressLint("WakelockTimeout")
    @Suppress("DEPRECATION") // HIGH_PERF is what keeps Wi-Fi up with the screen off
    @Synchronized
    fun hold(ctx: Context, on: Boolean) {
        if (on) {
            if (wake == null) {
                val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
                wake = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "DukeBoxarr:playback").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
            if (wifi == null) {
                val wm = ctx.getSystemService(Context.WIFI_SERVICE) as WifiManager
                wifi = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "DukeBoxarr:playback").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } else {
            wake?.let { if (it.isHeld) it.release() }
            wifi?.let { if (it.isHeld) it.release() }
            wake = null
            wifi = null
        }
    }
}

/**
 * While the jukebox accepts wallboxes: Android's Wi-Fi drops broadcast
 * packets unless an app holds a multicast lock, and wallboxes find the
 * jukebox by broadcasting.
 */
object DiscoveryLock {
    private var lock: WifiManager.MulticastLock? = null

    @Synchronized
    fun hold(ctx: Context, on: Boolean) {
        if (on && lock == null) {
            val wm = ctx.getSystemService(Context.WIFI_SERVICE) as WifiManager
            lock = wm.createMulticastLock("DukeBoxarr:wallboxes").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else if (!on) {
            lock?.let { if (it.isHeld) it.release() }
            lock = null
        }
    }
}

/**
 * Installs a downloaded DukeBoxarr APK (from GitHub Releases) with Android's
 * PackageInstaller. Android asks the user to confirm, and the first time to
 * allow DukeBoxarr to install apps. Same approach as HouseCast's updater.
 */
object SelfUpdate {
    fun install(ctx: Context, apk: File) {
        val pi = ctx.packageManager.packageInstaller
        val id = pi.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL))
        pi.openSession(id).use { session ->
            apk.inputStream().use { input ->
                session.openWrite("dukeboxarr.apk", 0, apk.length()).use { out ->
                    input.copyTo(out, 1 shl 16)
                    session.fsync(out)
                }
            }
            val cb = PendingIntent.getBroadcast(
                ctx, id, Intent(ctx, InstallResultReceiver::class.java),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            )
            session.commit(cb.intentSender)
        }
    }
}

/** PackageInstaller results: shows Android's confirm screen when it needs the user. */
class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirm = intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java) ?: return
                ctx.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            PackageInstaller.STATUS_SUCCESS -> {}
            else -> Toast.makeText(
                ctx,
                "DukeBoxarr update failed: " +
                    (intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "unknown error"),
                Toast.LENGTH_LONG,
            ).show()
        }
    }
}
