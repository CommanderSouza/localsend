package org.localsend.localsend_app

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.ClipData
import android.content.ClipboardManager
import android.content.pm.ServiceInfo
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

private const val TAG = "ReceiverService"
private const val ENGINE_ID = "localsend_receiver"
private const val RECEIVER_CHANNEL = "org.localsend.localsend_app/receiver"
private const val NOTIFICATION_CHANNEL_SERVICE = "localsend_receiver"
private const val NOTIFICATION_CHANNEL_REQUESTS = "localsend_requests"
private const val NOTIFICATION_ID_SERVICE = 53317
private const val NOTIFICATION_CHANNEL_RECEIVED = "localsend_received"
private const val NOTIFICATION_ID_REQUEST = 53318
private const val NOTIFICATION_ID_RECEIVED = 53319
private const val ACTION_QUIT = "org.localsend.localsend_app.action.QUIT"
private const val ACTION_ACCEPT = "org.localsend.localsend_app.action.ACCEPT"
private const val ACTION_DECLINE = "org.localsend.localsend_app.action.DECLINE"
private const val ACTION_COPY = "org.localsend.localsend_app.action.COPY"
private const val EXTRA_TEXT = "text"

/// Shortcut and notification intents that the app handles once it is open. Dart takes them with "takeLaunchAction".
const val ACTION_OPEN_HISTORY = "org.localsend.localsend_app.action.OPEN_HISTORY"
const val ACTION_SEND_CLIPBOARD = "org.localsend.localsend_app.action.SEND_CLIPBOARD"
private const val PHASE_IDLE = "idle"
private const val PHASE_WAITING = "waiting"
private const val PHASE_RECEIVING = "receiving"

/// Upper bound for the wake lock, in case the end of a session is never reported.
private const val WAKE_LOCK_TIMEOUT_MS = 4 * 60 * 60 * 1000L

/// fork: keeps LocalSend receiving while no activity is open.
///
/// The service owns the app's only Flutter engine. It starts that engine without a view (at boot,
/// after an update, or when the activity first opens), so the Dart side runs its normal start-up
/// and starts the receive server. [MainActivity] attaches to this engine instead of creating its
/// own, and leaving or swiping away the activity no longer stops the server. "Quit" in the
/// notification stops the service and, when no activity is shown, the engine with it.
class ReceiverService : Service() {

    companion object {
        /// Whether an activity is currently attached to the engine.
        var activityAttached = false

        /// Set once the Dart side subscribed to share intents; it does so once per engine.
        var shareIntentReady = false

        /// Whether the service runs, which is when the keep-awake locks are held.
        private var running = false

        /// What the app should do once it is open (one of the ACTION_ constants above), until Dart takes it.
        private var launchAction: String? = null

        /// The shared engine, started on first use.
        fun engine(context: Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
            val engine = FlutterEngine(context.applicationContext)
            installHeadlessChannels(context.applicationContext, engine)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
            return engine
        }

        /// Stops the engine of a closed activity when nothing keeps the app receiving in the background.
        fun destroyEngine() {
            shareIntentReady = false
            val cache = FlutterEngineCache.getInstance()
            val engine = cache.get(ENGINE_ID)
            cache.remove(ENGINE_ID)
            engine?.destroy()
        }

        /// Remembers a launcher shortcut or notification tap for Dart and tells it, if it runs already.
        fun setLaunchAction(intent: Intent?) {
            val action = intent?.action
            if (action != ACTION_OPEN_HISTORY && action != ACTION_SEND_CLIPBOARD) {
                return
            }
            launchAction = action
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let {
                MethodChannel(it.dartExecutor.binaryMessenger, RECEIVER_CHANNEL).invokeMethod("launchAction", null)
            }
        }

        /// Starts the service, and with it the engine, unless background receiving is switched off.
        /// Allowed from the foreground and at boot.
        fun start(context: Context) {
            if (!ForkSettings.get(context, ForkSettings.BACKGROUND)) {
                return
            }
            try {
                context.startForegroundService(Intent(context, ReceiverService::class.java))
            } catch (e: Exception) {
                // Android 12+ refuses foreground services started from the background.
                Log.w(TAG, "Could not start the receiver service", e)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ReceiverService::class.java))
        }

        /// Answers the method channels while no activity is attached. [MainActivity] replaces these
        /// handlers while it is attached and puts them back when it detaches.
        fun installHeadlessChannels(context: Context, engine: FlutterEngine) {
            val contextMethods = ContextMethods(context)
            MethodChannel(engine.dartExecutor.binaryMessenger, LOCALSEND_CHANNEL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareIntentReady" -> {
                        shareIntentReady = true
                        result.success(null)
                    }

                    // Asking needs an activity; report the current state and ask once the app opens.
                    "requestLocalNetworkPermission" -> result.success(contextMethods.hasLocalNetworkPermission())
                    "requestNotificationPermission" -> result.success(contextMethods.hasNotificationPermission())

                    else -> if (!contextMethods.handle(call, result)) {
                        result.error("NO_ACTIVITY", "${call.method} needs the app to be open", null)
                    }
                }
            }
            MethodChannel(engine.dartExecutor.binaryMessenger, RECEIVER_CHANNEL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "notifyIncomingRequest" -> {
                        notifyIncomingRequest(
                            context,
                            call.argument<String>("title") ?: "LocalSend",
                            call.argument<String>("text") ?: "",
                            call.argument<String>("message"),
                        )
                        result.success(null)
                    }

                    "sessionPhase" -> {
                        onSessionPhase(context, call.argument<String>("phase") ?: PHASE_IDLE)
                        result.success(null)
                    }

                    "notifyReceived" -> {
                        notifyReceived(context, call.argument<String>("title") ?: "LocalSend", call.argument<String>("text") ?: "")
                        result.success(null)
                    }

                    "getSettings" -> result.success(ForkSettings.all(context))

                    "setSetting" -> {
                        val key = call.argument<String>("key")
                        val value = call.argument<Boolean>("value")
                        if (key == null || value == null || !ForkSettings.isKnown(key)) {
                            result.error("INVALID_ARGUMENT", "Unknown setting", null)
                        } else {
                            ForkSettings.set(context, key, value)
                            applySetting(context, key, value)
                            result.success(null)
                        }
                    }

                    "takeLaunchAction" -> {
                        result.success(launchAction)
                        launchAction = null
                    }

                    "isIgnoringBatteryOptimizations" -> result.success(isIgnoringBatteryOptimizations(context))
                    "requestIgnoreBatteryOptimizations" -> {
                        requestIgnoreBatteryOptimizations(context)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        /// Shows an incoming request that waits for a decision while the app is in the background.
        /// With "requestActions" on it has Accept and Decline buttons; a text message gets a Copy button.
        private fun notifyIncomingRequest(context: Context, title: String, text: String, message: String?) {
            if (activityAttached && MainActivity.resumed) {
                return
            }
            val manager = context.getSystemService(NotificationManager::class.java)
            createChannels(context, manager)
            val builder = Notification.Builder(context, NOTIFICATION_CHANNEL_REQUESTS)
                .setSmallIcon(R.drawable.ic_stat_receiver)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setContentIntent(openAppIntent(context))
                .setAutoCancel(true)
            if (message != null) {
                builder.addAction(action(context, R.string.request_copy, ACTION_COPY, 4, message))
            }
            if (ForkSettings.get(context, ForkSettings.REQUEST_ACTIONS)) {
                builder.addAction(action(context, R.string.request_accept, ACTION_ACCEPT, 2, null))
                builder.addAction(action(context, R.string.request_decline, ACTION_DECLINE, 3, null))
            }
            manager.notify(NOTIFICATION_ID_REQUEST, builder.build())
        }

        private fun action(context: Context, label: Int, action: String, requestCode: Int, text: String?): Notification.Action {
            val intent = Intent(context, RequestActionReceiver::class.java).setAction(action).putExtra(EXTRA_TEXT, text)
            val pending = PendingIntent.getBroadcast(
                context, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return Notification.Action.Builder(null, context.getString(label), pending).build()
        }

        /// Passes the user's decision from a notification button to the Dart side, which answers the sender.
        fun decide(context: Context, accept: Boolean) {
            MethodChannel(engine(context).dartExecutor.binaryMessenger, RECEIVER_CHANNEL)
                .invokeMethod("decide", mapOf("accept" to accept))
        }

        /// Tells that a transfer is complete while the app is in the background. Tapping it opens the received list.
        private fun notifyReceived(context: Context, title: String, text: String) {
            if (!ForkSettings.get(context, ForkSettings.NOTIFY_RECEIVED) || (activityAttached && MainActivity.resumed)) {
                return
            }
            val manager = context.getSystemService(NotificationManager::class.java)
            createChannels(context, manager)
            val intent = Intent(context, MainActivity::class.java).setAction(ACTION_OPEN_HISTORY).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val notification = Notification.Builder(context, NOTIFICATION_CHANNEL_RECEIVED)
                .setSmallIcon(R.drawable.ic_stat_receiver)
                .setContentTitle(title)
                .setContentText(text)
                .setCategory(Notification.CATEGORY_STATUS)
                .setContentIntent(PendingIntent.getActivity(context, 5, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
                .setAutoCancel(true)
                .build()
            manager.notify(NOTIFICATION_ID_RECEIVED, notification)
        }

        fun copyToClipboard(context: Context, text: String) {
            context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("LocalSend", text))
        }

        private fun applySetting(context: Context, key: String, value: Boolean) {
            when (key) {
                ForkSettings.BACKGROUND -> if (value) start(context) else stop(context)
                ForkSettings.KEEP_AWAKE -> applyKeepAwake(context)
            }
        }

        private fun isIgnoringBatteryOptimizations(context: Context): Boolean =
            context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

        /// Asks the system to exempt the app from battery optimisation; the system settings list opens if the
        /// direct request is refused.
        @android.annotation.SuppressLint("BatteryLife")
        private fun requestIgnoreBatteryOptimizations(context: Context) {
            val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${context.packageName}"))
            val list = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            try {
                context.startActivity(direct.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (e: Exception) {
                Log.w(TAG, "Could not ask for the battery exemption", e)
                context.startActivity(list.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        }

        private var visibleWakeLock: PowerManager.WakeLock? = null
        private var multicastLock: WifiManager.MulticastLock? = null

        /// Holds a CPU wake lock and a multicast lock while the service runs and "keepAwake" is on, so the phone
        /// still answers discovery with the screen off. Released as soon as either condition ends.
        fun applyKeepAwake(context: Context) {
            if (running && ForkSettings.get(context, ForkSettings.KEEP_AWAKE)) {
                if (visibleWakeLock?.isHeld != true) {
                    visibleWakeLock = context.getSystemService(PowerManager::class.java)
                        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "LocalSend:Visible")
                        .apply {
                            setReferenceCounted(false)
                            acquire()
                        }
                }
                if (multicastLock?.isHeld != true) {
                    multicastLock = context.applicationContext.getSystemService(WifiManager::class.java)
                        .createMulticastLock("LocalSend:Visible")
                        .apply {
                            setReferenceCounted(false)
                            acquire()
                        }
                }
            } else {
                visibleWakeLock?.let { if (it.isHeld) it.release() }
                visibleWakeLock = null
                multicastLock?.let { if (it.isHeld) it.release() }
                multicastLock = null
            }
        }

        fun cancelIncomingRequest(context: Context) {
            context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID_REQUEST)
        }

        private var wakeLock: PowerManager.WakeLock? = null

        /// What the receive session does, reported by the Dart side whenever it changes.
        /// A request that is no longer waiting (accepted, declined, or cancelled by the sender) drops its
        /// notification. While files arrive, a wake lock keeps the CPU awake, so a transfer with the screen
        /// off does not stall between packets; it is released when the session ends.
        private fun onSessionPhase(context: Context, phase: String) {
            if (phase != PHASE_WAITING) {
                cancelIncomingRequest(context)
            }
            if (phase == PHASE_RECEIVING) {
                acquireWakeLock(context)
            } else {
                releaseWakeLock()
            }
        }

        // The partial wake lock upstream gets from flutter_foreground_task while a transfer runs, held here too
        // because this service already runs when a transfer starts in the background. No Wi-Fi lock: since
        // Android 14 WIFI_MODE_FULL_HIGH_PERF becomes WIFI_MODE_FULL_LOW_LATENCY, which only works while the
        // screen is on and the app is in the foreground.
        private fun acquireWakeLock(context: Context) {
            if (wakeLock?.isHeld != true) {
                wakeLock = context.getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "LocalSend:Receiver")
                    .apply {
                        setReferenceCounted(false)
                        acquire(WAKE_LOCK_TIMEOUT_MS)
                    }
            }
        }

        fun releaseWakeLock() {
            wakeLock?.let { if (it.isHeld) it.release() }
            wakeLock = null
        }

        private fun openAppIntent(context: Context): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        private fun createChannels(context: Context, manager: NotificationManager) {
            manager.createNotificationChannel(
                NotificationChannel(
                    NOTIFICATION_CHANNEL_SERVICE,
                    context.getString(R.string.receiver_channel_service),
                    NotificationManager.IMPORTANCE_MIN,
                ).apply { setShowBadge(false) },
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    NOTIFICATION_CHANNEL_REQUESTS,
                    context.getString(R.string.receiver_channel_requests),
                    NotificationManager.IMPORTANCE_HIGH,
                ),
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    NOTIFICATION_CHANNEL_RECEIVED,
                    context.getString(R.string.receiver_channel_received),
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_QUIT) {
            quit()
            return START_NOT_STICKY
        }

        val manager = getSystemService(NotificationManager::class.java)
        createChannels(this, manager)
        val quitIntent = PendingIntent.getService(
            this, 1, Intent(this, ReceiverService::class.java).setAction(ACTION_QUIT), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, NOTIFICATION_CHANNEL_SERVICE)
            .setSmallIcon(R.drawable.ic_stat_receiver)
            .setContentTitle(getString(R.string.receiver_notification_title))
            .setContentText(getString(R.string.receiver_notification_text))
            .setContentIntent(openAppIntent(this))
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, getString(R.string.receiver_quit), quitIntent).build())
            .build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID_SERVICE, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID_SERVICE, notification)
        }

        running = true
        applyKeepAwake(this)
        engine(this)
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        applyKeepAwake(this)
        releaseWakeLock()
        super.onDestroy()
    }

    /// Ends receiving: closes the app's window too, if one is open, so the engine and its server do not keep
    /// running unseen, then ends the process, which closes the server and its sockets.
    /// Opening the app again starts receiving again.
    private fun quit() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        releaseWakeLock()
        cancelIncomingRequest(this)
        getSystemService(ActivityManager::class.java).appTasks.forEach { it.finishAndRemoveTask() }
        android.os.Process.killProcess(android.os.Process.myPid())
    }
}

/// fork: starts receiving after a reboot (when "start at boot" is on) and after the app was updated.
class ReceiverStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> if (ForkSettings.get(context, ForkSettings.BOOT)) ReceiverService.start(context)
            Intent.ACTION_MY_PACKAGE_REPLACED -> ReceiverService.start(context)
        }
    }
}

/// fork: the buttons of an incoming request notification.
class RequestActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ReceiverService.cancelIncomingRequest(context)
        when (intent.action) {
            ACTION_ACCEPT -> ReceiverService.decide(context, true)
            ACTION_DECLINE -> ReceiverService.decide(context, false)
            ACTION_COPY -> {
                intent.getStringExtra(EXTRA_TEXT)?.let { ReceiverService.copyToClipboard(context, it) }
                ReceiverService.decide(context, true)
            }
        }
    }
}
