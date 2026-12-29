package org.opendeck.opendeck_music

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private var cookiesChannel: MethodChannel? = null
    private var updaterChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestStartupPermissionsOnce()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        try {
            CookieManager.getInstance().setAcceptCookie(true)
        } catch (_: Throwable) {
            // WebView package may be disabled or updating on some Android ROMs.
        }
        cookiesChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "opendeck/webview_cookies",
        ).apply {
            setMethodCallHandler { call, result ->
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
                    try {
                        result.success(CookieManager.getInstance().getCookie(url) ?: "")
                    } catch (e: Throwable) {
                        result.error("WEBVIEW_UNAVAILABLE", e.message, null)
                    }
                }
            }
        }

        updaterChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "opendeck/app_updater",
        ).apply {
            setMethodCallHandler { call, result ->
            when (call.method) {
                "canRequestPackageInstalls" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }

                "openUnknownSourcesSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }

                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARGUMENT", "path is required", null)
                        return@setMethodCallHandler
                    }
                    val apkFile = File(path)
                    if (!apkFile.exists() || apkFile.length() <= 0L) {
                        result.error("FILE_NOT_FOUND", "APK file not found: $path", null)
                        return@setMethodCallHandler
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
                    ) {
                        result.error(
                            "NEEDS_PERMISSION",
                            "Unknown app sources install permission required",
                            null,
                        )
                        return@setMethodCallHandler
                    }
                    try {
                        val contentUri = FileProvider.getUriForFile(
                            this@MainActivity,
                            "$packageName.fileprovider",
                            apkFile,
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(
                                contentUri,
                                "application/vnd.android.package-archive",
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        cookiesChannel?.setMethodCallHandler(null)
        cookiesChannel = null
        updaterChannel?.setMethodCallHandler(null)
        updaterChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun requestStartupPermissionsOnce() {
        val prefs = getSharedPreferences("opendeck_startup_permissions", Context.MODE_PRIVATE)
        val missing = mutableListOf<String>()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED &&
            !prefs.getBoolean("asked_notifications", false)
        ) {
            missing.add(Manifest.permission.POST_NOTIFICATIONS)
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
        }

        if (missing.isNotEmpty()) {
            requestPermissions(missing.toTypedArray(), 1001)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1001 && grantResults.isNotEmpty()) {
            val prefs = getSharedPreferences("opendeck_startup_permissions", Context.MODE_PRIVATE)
            val editor = prefs.edit()
            for (perm in permissions) {
                if (perm == Manifest.permission.POST_NOTIFICATIONS) {
                    editor.putBoolean("asked_notifications", true)
                } else if (perm == Manifest.permission.READ_MEDIA_AUDIO ||
                    perm == Manifest.permission.READ_EXTERNAL_STORAGE
                ) {
                    editor.putBoolean("asked_audio", true)
                }
            }
            editor.apply()
        }
    }
}
