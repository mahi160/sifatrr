package com.mahi.sifatrr

import android.app.Activity
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import io.flutter.plugin.common.EventChannel

/** Tells Dart when a network comes or goes, so it looks for the servers again. */
class NetworkChanges(private val activity: Activity) : EventChannel.StreamHandler {
    private val manager = activity.getSystemService(ConnectivityManager::class.java)
    private var callback: ConnectivityManager.NetworkCallback? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        // Networks that are already there are not news.
        @Suppress("DEPRECATION")
        val known = manager.allNetworks.toMutableSet()
        val watcher = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (known.add(network)) changed()
            }

            override fun onLost(network: Network) {
                if (known.remove(network)) changed()
            }

            private fun changed() = activity.runOnUiThread { events.success(null) }
        }
        // VPNs too: turning Tailscale on or off changes which address works.
        val every = NetworkRequest.Builder()
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        manager.registerNetworkCallback(every, watcher)
        callback = watcher
    }

    override fun onCancel(arguments: Any?) {
        callback?.let(manager::unregisterNetworkCallback)
        callback = null
    }
}
