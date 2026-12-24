package org.opendeck.opendeck_music

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.webkit.CookieManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestStartupPermissionsOnce()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CookieManager.getInstance().setAcceptCookie(true)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "opendeck/webview_cookies",
        ).setMethodCallHandler { call, result ->
            if (call.method != "getCookies") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val url = call.argument<String>("url")
            if (url.isNullOrBlank()) {
                result.error("INVALID_ARGUMENT", "url is required", null)
            } else {
                // Includes HttpOnly auth cookies (SAPISID etc.) that
                // document.cookie inside WebView intentionally cannot read.
                result.success(CookieManager.getInstance().getCookie(url) ?: "")
            }
        }
    }

    private fun requestStartupPermissionsOnce() {
        val prefs = getSharedPreferences("opendeck_startup_permissions", Context.MODE_PRIVATE)
        val missing = mutableListOf<String>()
        val editor = prefs.edit()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean("asked_notifications", false)
        ) {
            missing.add(Manifest.permission.POST_NOTIFICATIONS)
            editor.putBoolean("asked_notifications", true)
        }

        val audioPermission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        if (checkSelfPermission(audioPermission) != PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean("asked_audio", false)
        ) {
            missing.add(audioPermission)
            editor.putBoolean("asked_audio", true)
        }

        editor.apply()
        if (missing.isNotEmpty()) {
            requestPermissions(missing.toTypedArray(), 1001)
        }
    }
}
