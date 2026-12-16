package com.moxton.ranch.ranch_app

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PatternMatcher
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 复刻并收口自旧版 moxton-camera Android SoftAP 通道：
 * Android 10+ 通过 WifiNetworkSpecifier 请求设备无外网热点并 bindProcessToNetwork，
 * 断开时注销网络回调并解绑进程网络，自动恢复蜂窝/常规 Wi-Fi。
 */
internal class CameraWifiChannel(context: Context) {
    private val appContext = context.applicationContext
    private val connectivityManager =
        appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    private val wifiManager =
        appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
    private val timeoutHandler = Handler(Looper.getMainLooper())

    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var timeoutRunnable: Runnable? = null
    private var pollRunnable: Runnable? = null
    private var activeNetwork: Network? = null
    private var activeSsid: String? = null
    private val connecting = AtomicBoolean(false)

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "moxton.counter/wifi").setMethodCallHandler { call, result ->
            when (call.method) {
                "connectHotspot" -> {
                    val ssid = call.argument<String>("ssid")
                    val psk = call.argument<String>("psk")
                    val timeoutSec = call.argument<Int>("timeoutSec") ?: 25
                    val expectedHost = call.argument<String>("expectedHost")
                    val expectedPort = call.argument<Int>("expectedPort")
                    if (ssid.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "ssid 不能为空", null)
                        return@setMethodCallHandler
                    }
                    connectHotspot(ssid, psk, timeoutSec, expectedHost, expectedPort, result)
                }

                "disconnectHotspot" -> {
                    disconnectHotspot(result)
                }

                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        connectivityManager?.let { clearNetworkRequest(it) }
    }

    private fun connectHotspot(
        ssid: String,
        psk: String?,
        timeoutSec: Int,
        expectedHost: String?,
        expectedPort: Int?,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("UNSUPPORTED", "Android 10 以下暂不支持应用内连接热点", null)
            return
        }
        if (connecting.get()) {
            result.error("BUSY", "正在连接热点，请稍后重试", null)
            return
        }
        val cm = connectivityManager
        if (cm == null) {
            result.error("NO_SERVICE", "系统网络服务不可用", null)
            return
        }
        if (isConnectedToTargetSsid(ssid) || isOnExpectedSubnet(expectedHost, expectedPort)) {
            result.success(mapOf("ok" to true, "ssid" to ssid))
            return
        }

        clearNetworkRequest(cm)

        val request = try {
            val specifierBuilder = WifiNetworkSpecifier.Builder()
                .setSsidPattern(PatternMatcher(ssid, PatternMatcher.PATTERN_LITERAL))
            if (!psk.isNullOrBlank()) {
                specifierBuilder.setWpa2Passphrase(psk)
            }
            NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(specifierBuilder.build())
                .build()
        } catch (error: IllegalArgumentException) {
            result.error("INVALID_ARGS", "热点参数错误: ${error.message}", null)
            return
        }

        connecting.set(true)
        var completed = false

        fun completeSuccess() {
            if (completed) return
            completed = true
            cancelTimeout()
            connecting.set(false)
            result.success(mapOf("ok" to true, "ssid" to ssid))
        }

        fun completeError(code: String, message: String) {
            if (completed) return
            completed = true
            cancelTimeout()
            clearNetworkRequest(cm)
            result.error(code, message, null)
        }

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                activeNetwork = network
                activeSsid = ssid
                cm.bindProcessToNetwork(network)
                if (isNetworkReady(network, ssid, expectedHost, expectedPort)) {
                    completeSuccess()
                }
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                activeNetwork = network
                val ssidFromCaps = extractSsidFromCapabilities(networkCapabilities)
                if (ssidFromCaps.isNotEmpty()) {
                    activeSsid = ssidFromCaps
                }
                cm.bindProcessToNetwork(network)
                if (isNetworkReady(network, ssid, expectedHost, expectedPort)) {
                    activeSsid = ssid
                    completeSuccess()
                }
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                activeNetwork = network
                cm.bindProcessToNetwork(network)
                if (isNetworkReady(network, ssid, expectedHost, expectedPort)) {
                    activeSsid = ssid
                    completeSuccess()
                }
            }

            override fun onUnavailable() {
                // 部分 ROM 会先触发 onUnavailable，再由系统弹窗完成连接，交给轮询与超时统一判定。
            }

            override fun onLost(network: Network) {
                if (activeNetwork == network) {
                    activeNetwork = null
                    activeSsid = null
                    cm.bindProcessToNetwork(null)
                }
            }
        }

        networkCallback = callback
        try {
            cm.requestNetwork(request, callback)
        } catch (error: SecurityException) {
            clearNetworkRequest(cm)
            result.error("NO_PERMISSION", "缺少系统权限: ${error.message}", null)
            return
        } catch (error: Exception) {
            clearNetworkRequest(cm)
            result.error("REQUEST_FAILED", "请求热点连接失败: ${error.message}", null)
            return
        }

        val safeTimeoutSec = timeoutSec.coerceIn(5, 60)
        fun schedulePoll() {
            if (completed) return
            pollRunnable = Runnable {
                if (completed) return@Runnable
                val candidate = activeNetwork
                if (candidate != null && isNetworkReady(candidate, ssid, expectedHost, expectedPort)) {
                    completeSuccess()
                    return@Runnable
                }
                schedulePoll()
            }
            timeoutHandler.postDelayed(pollRunnable!!, 800L)
        }
        schedulePoll()

        timeoutRunnable = Runnable {
            completeError("TIMEOUT", "连接热点超时，请检查密码和信号强度")
        }
        timeoutHandler.postDelayed(timeoutRunnable!!, safeTimeoutSec * 1000L)
    }

    private fun disconnectHotspot(result: MethodChannel.Result) {
        connectivityManager?.let { clearNetworkRequest(it) }
        result.success(mapOf("ok" to true))
    }

    private fun clearNetworkRequest(cm: ConnectivityManager) {
        cancelTimeout()
        networkCallback?.let { callback ->
            try {
                cm.unregisterNetworkCallback(callback)
            } catch (_: Exception) {
            }
        }
        networkCallback = null
        activeNetwork = null
        activeSsid = null
        connecting.set(false)
        try {
            cm.bindProcessToNetwork(null)
        } catch (_: Exception) {
        }
    }

    private fun cancelTimeout() {
        timeoutRunnable?.let { timeoutHandler.removeCallbacks(it) }
        timeoutRunnable = null
        pollRunnable?.let { timeoutHandler.removeCallbacks(it) }
        pollRunnable = null
    }

    private fun normalizeSsid(raw: String?): String {
        val text = raw?.trim().orEmpty()
        if (text.isEmpty() || text == WifiManager.UNKNOWN_SSID) {
            return ""
        }
        return if (text.length >= 2 && text.first() == '"' && text.last() == '"') {
            text.substring(1, text.length - 1)
        } else {
            text
        }
    }

    private fun extractSsidFromCapabilities(networkCapabilities: NetworkCapabilities?): String {
        if (networkCapabilities == null) return ""
        val wifiInfo = networkCapabilities.transportInfo as? WifiInfo ?: return ""
        return normalizeSsid(wifiInfo.ssid)
    }

    private fun isConnectedToTargetSsid(targetSsid: String): Boolean {
        val cm = connectivityManager
        if (cm != null) {
            try {
                val active = cm.activeNetwork
                val caps = if (active != null) cm.getNetworkCapabilities(active) else null
                val fromCaps = extractSsidFromCapabilities(caps)
                if (fromCaps.isNotEmpty()) {
                    return fromCaps == targetSsid
                }
            } catch (_: Exception) {
            }
        }
        val wm = wifiManager ?: return false
        return try {
            @Suppress("DEPRECATION")
            val fromLegacy = normalizeSsid(wm.connectionInfo?.ssid)
            fromLegacy.isNotEmpty() && fromLegacy == targetSsid
        } catch (_: Exception) {
            false
        }
    }

    private fun isNetworkReady(
        network: Network,
        targetSsid: String,
        expectedHost: String?,
        expectedPort: Int?,
    ): Boolean {
        val cm = connectivityManager ?: return false
        return try {
            val caps = cm.getNetworkCapabilities(network)
            val ssidFromCaps = extractSsidFromCapabilities(caps)
            val ssidMatches = ssidFromCaps.isEmpty() || ssidFromCaps == targetSsid
            if (expectedHost.isNullOrBlank() || (expectedPort ?: 0) <= 0) {
                ssidMatches
            } else {
                ssidMatches && isOnExpectedSubnet(network, expectedHost, expectedPort)
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun isOnExpectedSubnet(expectedHost: String?, expectedPort: Int?): Boolean {
        val cm = connectivityManager ?: return false
        val active = cm.activeNetwork ?: return false
        return isOnExpectedSubnet(active, expectedHost, expectedPort)
    }

    private fun isOnExpectedSubnet(
        network: Network,
        expectedHost: String?,
        expectedPort: Int?,
    ): Boolean {
        val host = expectedHost?.trim().orEmpty()
        val port = expectedPort ?: 0
        if (host.isEmpty() || port <= 0) return false
        val cm = connectivityManager ?: return false
        return try {
            val link = cm.getLinkProperties(network) ?: return false
            val hostPrefix = ipv4Prefix(host) ?: return false
            for (linkAddress in link.linkAddresses) {
                val addr = linkAddress.address?.hostAddress ?: continue
                val addrPrefix = ipv4Prefix(addr) ?: continue
                if (addrPrefix == hostPrefix) {
                    return true
                }
            }
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun ipv4Prefix(ip: String): String? {
        val parts = ip.split('.')
        if (parts.size != 4) return null
        return "${parts[0]}.${parts[1]}.${parts[2]}"
    }
}
