package com.moxton.ranch.ranch_app

import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var cameraWifi: CameraWifiChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "moxton.counter/video", CameraVideoFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        registerCameraCovers(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        cameraWifi = CameraWifiChannel(applicationContext).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "moxton.ranch/network_settings")
            .setMethodCallHandler { call, result ->
                if (call.method == "installedVersion") {
                    @Suppress("DEPRECATION")
                    val info = packageManager.getPackageInfo(packageName, 0)
                    @Suppress("DEPRECATION")
                    val build = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        info.longVersionCode
                    } else {
                        info.versionCode.toLong()
                    }
                    result.success(mapOf("version" to info.versionName, "build" to build.toString()))
                    return@setMethodCallHandler
                }
                if (call.method == "mapsConfigured") {
                    val key = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
                        .metaData?.getString("com.google.android.geo.API_KEY")?.trim().orEmpty()
                    result.success(Regex("^AIza[0-9A-Za-z_-]{35}$").matches(key))
                    return@setMethodCallHandler
                }
                if (call.method == "connectionType") {
                    val manager = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
                    val network = manager.activeNetwork
                    val capabilities = manager.getNetworkCapabilities(network)
                    result.success(if (capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == true) "unmetered" else "metered")
                    return@setMethodCallHandler
                }
                if (call.method != "openWifi") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        Intent(Settings.Panel.ACTION_WIFI)
                    } else {
                        Intent(Settings.ACTION_WIFI_SETTINGS)
                    }
                    startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
    }

    override fun onDestroy() {
        cameraWifi?.dispose()
        cameraWifi = null
        super.onDestroy()
    }
}
