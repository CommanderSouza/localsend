package org.localsend.localsend_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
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
private const val NOTIFICATION_ID_REQUEST = 53318
private const val ACTION_QUIT = "org.localsend.localsend_app.action.QUIT"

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

        /// The shared engine, started on first use.
        fun engine(context: Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { return it }
            val engine = FlutterEngine(context.applicationContext)
            installHeadlessChannels(context.applicationContext, engine)
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
            return engine
        }

        /// Starts the service, and with it the engine. Allowed from the foreground and at boot.
        fun start(context: Context) {
            try {
                context.startForegroundService(Intent(context, ReceiverService::class.java))
            } catch (e: Exception) {
                // Android 12+ refuses foreground services started from the background.
                Log.w(TAG, "Could not start the receiver service", e)
            }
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

                    else -> if (!contextMethods.handle(call, result)) {
                        result.error("NO_ACTIVITY", "${call.method} needs the app to be open", null)
                    }
                }
            }
            MethodChannel(engine.dartExecutor.binaryMessenger, RECEIVER_CHANNEL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "notifyIncomingRequest" -> {
                        notifyIncomingRequest(context, call.argument<String>("title") ?: "LocalSend", call.argument<String>("text") ?: "")
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        /// Shows an incoming request that waits for a decision while the app is in the background.
        private fun notifyIncomingRequest(context: Context, title: String, text: String) {
            if (activityAttached && MainActivity.resumed) {
                return
            }
            val manager = context.getSystemService(NotificationManager::class.java)
            createChannels(context, manager)
            val notification = Notification.Builder(context, NOTIFICATION_CHANNEL_REQUESTS)
                .setSmallIcon(R.drawable.ic_stat_receiver)
                .setContentTitle(title)
                .setContentText(text)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setContentIntent(openAppIntent(context))
                .setAutoCancel(true)
                .build()
            manager.notify(NOTIFICATION_ID_REQUEST, notification)
        }

        fun cancelIncomingRequest(context: Context) {
            context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID_REQUEST)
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

        engine(this)
        return START_STICKY
    }

    private fun quit() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        if (!activityAttached) {
            // Nothing shows the app: end the process, which closes the server and its sockets.
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.destroy()
            FlutterEngineCache.getInstance().remove(ENGINE_ID)
            android.os.Process.killProcess(android.os.Process.myPid())
        }
    }
}

/// fork: starts receiving after a reboot and after the app was updated.
class ReceiverStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> ReceiverService.start(context)
        }
    }
}
