package io.crossp.clip_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import java.net.Inet4Address

/** Tells Dart when the phone joins another local network, and when its screen goes on or off. */
internal class Surroundings(context: Context) {
    /** The networks that other devices can be in, and the addresses of this phone there. */
    private val networks = mutableMapOf<Network, Set<String>>()
    private var isScreenOn = context.getSystemService(PowerManager::class.java).isInteractive

    /** Dart asks when it starts. Before that, it doesn't have to hear about changes. */
    private var hasAsked = false

    init {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        manager.registerNetworkCallback(
            NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                .build(),
            object : ConnectivityManager.NetworkCallback() {
                override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                    val addresses = addressesIn(properties)
                    if (networks.put(network, addresses) != addresses) tell()
                }

                override fun onLost(network: Network) {
                    if (networks.remove(network) != null) tell()
                }
            },
            Handler(Looper.getMainLooper()),
        )
        // The first call above comes a moment later, but Dart asks at once.
        manager.activeNetwork?.let { network ->
            val properties = manager.getLinkProperties(network)
            if (properties != null && manager.getNetworkCapabilities(network)?.isLocal() == true) {
                networks[network] = addressesIn(properties)
            }
        }
        context.registerReceiver(
            object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) {
                    isScreenOn = intent.action == Intent.ACTION_SCREEN_ON
                    tell()
                }
            },
            IntentFilter(Intent.ACTION_SCREEN_ON).apply { addAction(Intent.ACTION_SCREEN_OFF) },
        )
    }

    /** The same networks as in the request above. A VPN over Wi-Fi also counts as Wi-Fi. */
    private fun NetworkCapabilities.isLocal() =
        hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
            (
                hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                )

    /** How things are now. */
    fun now(): Map<String, Any> {
        hasAsked = true
        return state()
    }

    /** Only IPv4: the others change every few hours, without a reason to do anything. */
    private fun addressesIn(properties: LinkProperties): Set<String> = properties.linkAddresses
        .map { it.address }
        .filterIsInstance<Inet4Address>()
        .mapNotNullTo(mutableSetOf()) { it.hostAddress }

    private fun state() = mapOf(
        "isScreenOn" to isScreenOn,
        "addresses" to networks.values.flatten(),
        "hasNetwork" to networks.isNotEmpty(),
    )

    private fun tell() {
        if (hasAsked) DartSide.call("surroundings", state())
    }
}
