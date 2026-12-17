package com.localtransfer.local_transfer

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.localtransfer/native"
    private val btChannelName = "com.localtransfer/bluetooth"
    private var methodChannel: MethodChannel? = null
    private var btManager: BluetoothTransferManager? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var initialSharePayload: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialSharePayload = extractSharePayload(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractSharePayload(intent)
        if (payload != null) {
            if (methodChannel != null) {
                methodChannel?.invokeMethod("onShareReceived", payload)
            } else {
                initialSharePayload = payload
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val btChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, btChannelName)
        btManager = BluetoothTransferManager(this, btChannel)
        btChannel.setMethodCallHandler { call, result ->
            btManager?.handleMethodCall(call, result)
        }

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "isAndroidTv" -> {
                    val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
                    val isTvMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                    val hasLeanback = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                    result.success(isTvMode || hasLeanback)
                }
                "isAndroidTablet" -> {
                    val sw = resources.configuration.smallestScreenWidthDp
                    result.success(sw >= 600)
                }
                "getDeviceModel" -> {
                    val m = Build.MODEL ?: "Android"
                    result.success(m)
                }
                "getAppVersion" -> {
                    val ver = try {
                        packageManager.getPackageInfo(packageName, 0).versionName ?: "1.3.1"
                    } catch (_: Exception) {
                        "1.3.1"
                    }
                    result.success(ver)
                }
                "getDownloadDir" -> {
                    val publicDl = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                    val appDl = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
                    val chosen = if (publicDl != null && (publicDl.exists() || publicDl.mkdirs()) && publicDl.canWrite()) {
                        publicDl.absolutePath
                    } else {
                        appDl?.absolutePath ?: filesDir.absolutePath
                    }
                    result.success(chosen)
                }
                "acquireMulticastLock" -> {
                    try {
                        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                        if (multicastLock == null && wifi != null) {
                            multicastLock = wifi.createMulticastLock("LocalTransferMulticastLock").apply {
                                setReferenceCounted(false)
                            }
                        }
                        if (multicastLock?.isHeld == false) {
                            multicastLock?.acquire()
                        }
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "releaseMulticastLock" -> {
                    try {
                        if (multicastLock?.isHeld == true) {
                            multicastLock?.release()
                        }
                    } catch (_: Exception) {}
                    result.success(true)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.success("无效的 APK 路径")
                    } else {
                        result.success(installApkFile(path))
                    }
                }
                "openFile" -> {
                    val path = call.argument<String>("path")
                    if (!path.isNullOrEmpty()) {
                        openGenericFile(path)
                    }
                    result.success(true)
                }
                "getInitialShare" -> {
                    val payload = initialSharePayload
                    initialSharePayload = null
                    result.success(payload)
                }
                "queryLinkHelperApps" -> {
                    val url = call.argument<String>("url") ?: ""
                    result.success(queryLinkHelperApps(url))
                }
                "launchLinkHelperApp" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    val cls = call.argument<String>("activityName") ?: ""
                    val uri = call.argument<String>("uri") ?: ""
                    result.success(launchLinkHelperApp(pkg, cls, uri))
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        btManager?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        btManager?.stopServer()
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun installApkFile(filePath: String): String {
        val file = File(filePath)
        if (!file.exists()) return "APK 文件不存在"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (!packageManager.canRequestPackageInstalls()) {
                try {
                    val permIntent = Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")
                    ).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(permIntent)
                    return "permission_requested"
                } catch (e: Exception) {
                    return "无法打开安装权限设置：${e.message}"
                }
            }
        }

        return try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            "ok"
        } catch (e: Exception) {
            "无法启动系统安装器：${e.message}"
        }
    }

    private fun openGenericFile(filePath: String) {
        try {
            val file = File(filePath)
            if (!file.exists()) return
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "*/*")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
        } catch (_: Exception) {}
    }

    private fun queryLinkHelperApps(rawUrl: String): List<Map<String, String>> {
        if (rawUrl.isBlank()) return emptyList()
        val encoded = Uri.encode(rawUrl.trim())
        val candidateUris = listOf(
            "clash://install-config?url=$encoded",
            "clashmeta://install-config?url=$encoded",
            "flclash://install-config?url=$encoded",
            "sing-box://import-remote-profile?url=$encoded"
        )

        val seenPackages = LinkedHashMap<String, Map<String, String>>()
        for (uriStr in candidateUris) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uriStr)).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
            }
            val matches = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.queryIntentActivities(
                        intent,
                        PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong())
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
                }
            } catch (_: Exception) {
                emptyList()
            }

            for (ri in matches) {
                val ai = ri.activityInfo ?: continue
                val pkg = ai.packageName ?: continue
                if (pkg == packageName || seenPackages.containsKey(pkg)) continue
                val label = try {
                    packageManager.getApplicationLabel(ai.applicationInfo)?.toString()?.takeIf { it.isNotBlank() }
                        ?: ri.loadLabel(packageManager)?.toString()?.takeIf { it.isNotBlank() }
                        ?: pkg
                } catch (_: Exception) {
                    pkg
                }
                seenPackages[pkg] = mapOf(
                    "label" to label,
                    "packageName" to pkg,
                    "activityName" to ai.name,
                    "uri" to uriStr
                )
            }
        }
        return seenPackages.values.toList()
    }

    private fun launchLinkHelperApp(pkg: String, cls: String, uriStr: String): Boolean {
        if (pkg.isBlank() || uriStr.isBlank()) return false
        return try {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uriStr)).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                if (cls.isNotBlank()) {
                    setClassName(pkg, cls)
                } else {
                    setPackage(pkg)
                }
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Intent.ACTION_VIEW, Uri.parse(uriStr)).apply {
                    setPackage(pkg)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun extractSharePayload(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null

        var sharedText: String? = null
        val filePaths = mutableListOf<String>()

        if (action == Intent.ACTION_SEND) {
            val txt = intent.getStringExtra(Intent.EXTRA_TEXT)
            if (!txt.isNullOrBlank()) {
                sharedText = txt
            }
            val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (uri != null) {
                copyUriToCache(uri)?.let { filePaths.add(it) }
            }
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val uris: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            uris?.forEach { uri ->
                copyUriToCache(uri)?.let { filePaths.add(it) }
            }
        }

        if (sharedText.isNullOrBlank() && filePaths.isEmpty()) return null
        return mapOf(
            "text" to sharedText,
            "filePaths" to filePaths
        )
    }

    private fun copyUriToCache(uri: Uri): String? {
        if (uri.scheme == "file" && uri.path != null) {
            return uri.path
        }
        return try {
            val displayName = queryDisplayName(uri) ?: "shared_${System.currentTimeMillis()}"
            val shareDir = File(cacheDir, "shared_inbox").apply { mkdirs() }
            val outFile = File(shareDir, displayName.replace(Regex("[\\\\/:*?\"<>|]"), "_"))
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            if (outFile.exists()) outFile.absolutePath else null
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }
}
