package org.localsend.localsend_app

import android.content.Context

/// fork: the switches of the background receiver, kept natively so the service, the boot receiver and the
/// quick settings tile can read them without the Dart side. The settings page reads and writes them through
/// the receiver channel.
object ForkSettings {
    const val BACKGROUND = "background"
    const val BOOT = "boot"
    const val KEEP_AWAKE = "keepAwake"
    const val NOTIFY_RECEIVED = "notifyReceived"
    const val REQUEST_ACTIONS = "requestActions"
    const val FAVORITES_FIRST = "favoritesFirst"

    private val defaults = mapOf(
        BACKGROUND to true,
        BOOT to true,
        KEEP_AWAKE to false,
        NOTIFY_RECEIVED to true,
        REQUEST_ACTIONS to false,
        FAVORITES_FIRST to false,
    )

    private fun prefs(context: Context) = context.getSharedPreferences("fork_receiver", Context.MODE_PRIVATE)

    fun isKnown(key: String) = defaults.containsKey(key)

    fun get(context: Context, key: String): Boolean = prefs(context).getBoolean(key, defaults.getValue(key))

    fun set(context: Context, key: String, value: Boolean) {
        prefs(context).edit().putBoolean(key, value).apply()
    }

    fun all(context: Context): Map<String, Boolean> = defaults.keys.associateWith { get(context, it) }
}
