package io.github.e3fko.landrop

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper

/**
 * Routes LanDrop over Wi-Fi when Android prefers mobile data.
 *
 * A hotspot without internet is not the default network, so connections to it
 * would leave through mobile data and fail. The process is bound to Wi-Fi only
 * in that case, because binding would hide clients of this phone's own hotspot.
 */
class NetworkBinder(
    private val manager: ConnectivityManager,
    private val onChanged: () -> Unit,
) {
    private var wifi: Network? = null
    private var defaultIsLocal = false
    private var bound: Network? = null

    fun start() {
        val handler = Handler(Looper.getMainLooper())
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        manager.registerNetworkCallback(
            request,
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    wifi = network
                    update()
                }

                override fun onLost(network: Network) {
                    if (wifi == network) wifi = null
                    update()
                }
            },
            handler,
        )
        manager.registerDefaultNetworkCallback(
            object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                    val local = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                    if (local != defaultIsLocal) {
                        defaultIsLocal = local
                        update()
                    }
                }

                override fun onLost(network: Network) {
                    defaultIsLocal = false
                    update()
                }
            },
            handler,
        )
    }

    private fun update() {
        val target = if (defaultIsLocal) null else wifi
        if (target != bound) {
            manager.bindProcessToNetwork(target)
            bound = target
        }
        onChanged()
    }
}
