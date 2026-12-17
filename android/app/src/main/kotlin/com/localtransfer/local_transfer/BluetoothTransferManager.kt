package com.localtransfer.local_transfer

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class BluetoothTransferManager(
    private val activity: Activity,
    private val channel: MethodChannel
) {
    companion object {
        val SERVICE_UUID: UUID = UUID.fromString("7b4e9c20-3a1f-4d8a-9b6c-1e5f2a8d4c30")
        const val SERVICE_NAME = "LocalTransfer"
        const val PERM_REQUEST_CODE = 9527
        const val DISCOVERABLE_REQUEST_CODE = 9528
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newCachedThreadPool()
    private val serverRunning = AtomicBoolean(false)
    private var serverSocket: BluetoothServerSocket? = null
    private var saveDirPath: String = activity.filesDir.absolutePath
    private var pendingPermResult: MethodChannel.Result? = null
    private var receiverRegistered = false

    private val btReceiver = object : BroadcastReceiver() {
        @SuppressLint("MissingPermission")
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            when (intent.action) {
                BluetoothDevice.ACTION_FOUND -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    if (device != null && hasBluetoothPermission()) {
                        val addr = device.address ?: return
                        val name = try { device.name } catch (_: Exception) { null }
                        val bonded = try { device.bondState == BluetoothDevice.BOND_BONDED } catch (_: Exception) { false }
                        mainHandler.post {
                            channel.invokeMethod(
                                "onBtDeviceFound",
                                mapOf(
                                    "name" to (name?.takeIf { it.isNotBlank() } ?: addr),
                                    "address" to addr,
                                    "bonded" to bonded
                                )
                            )
                        }
                    }
                }
                BluetoothAdapter.ACTION_DISCOVERY_FINISHED -> {
                    mainHandler.post {
                        channel.invokeMethod("onBtDiscoveryFinished", null)
                    }
                }
                BluetoothDevice.ACTION_BOND_STATE_CHANGED -> {
                    val device: BluetoothDevice? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
                    } else {
                        @Suppress("DEPRECATION")
                        intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
                    }
                    val bondState = intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, BluetoothDevice.BOND_NONE)
                    if (device != null && hasBluetoothPermission()) {
                        val addr = device.address ?: return
                        val name = try { device.name } catch (_: Exception) { null }
                        mainHandler.post {
                            channel.invokeMethod(
                                "onBtBondStateChanged",
                                mapOf(
                                    "name" to (name?.takeIf { it.isNotBlank() } ?: addr),
                                    "address" to addr,
                                    "bonded" to (bondState == BluetoothDevice.BOND_BONDED)
                                )
                            )
                        }
                    }
                }
            }
        }
    }

    private fun ensureReceiverRegistered() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_FOUND)
            addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED)
            addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(btReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            activity.registerReceiver(btReceiver, filter)
        }
        receiverRegistered = true
    }

    private fun getAdapter(): BluetoothAdapter? {
        val mgr = activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return mgr?.adapter
    }

    fun hasBluetoothPermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val connectOk = ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.BLUETOOTH_CONNECT
            ) == PackageManager.PERMISSION_GRANTED
            val scanOk = ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.BLUETOOTH_SCAN
            ) == PackageManager.PERMISSION_GRANTED
            return connectOk && scanOk
        }
        return true
    }

    fun hasAdvertisePermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.BLUETOOTH_ADVERTISE
            ) == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode == PERM_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPermResult?.success(granted)
            pendingPermResult = null
        }
    }

    @SuppressLint("MissingPermission")
    fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> {
                val adapter = getAdapter()
                result.success(adapter != null && adapter.isEnabled)
            }
            "getLocalBluetoothInfo" -> {
                val adapter = getAdapter()
                if (adapter == null || !adapter.isEnabled || !hasBluetoothPermission()) {
                    result.success(mapOf("enabled" to false, "name" to "", "discoverable" to false))
                } else {
                    val name = try { adapter.name ?: "" } catch (_: Exception) { "" }
                    val disc = try {
                        adapter.scanMode == BluetoothAdapter.SCAN_MODE_CONNECTABLE_DISCOVERABLE
                    } catch (_: Exception) { false }
                    result.success(
                        mapOf(
                            "enabled" to true,
                            "name" to name,
                            "discoverable" to disc
                        )
                    )
                }
            }
            "requestPermission" -> {
                if (hasBluetoothPermission() && hasAdvertisePermission()) {
                    result.success(true)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    pendingPermResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(
                            Manifest.permission.BLUETOOTH_CONNECT,
                            Manifest.permission.BLUETOOTH_SCAN,
                            Manifest.permission.BLUETOOTH_ADVERTISE
                        ),
                        PERM_REQUEST_CODE
                    )
                } else {
                    result.success(true)
                }
            }
            "makeDiscoverable" -> {
                val duration = call.argument<Int>("duration") ?: 300
                try {
                    val intent = Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE).apply {
                        putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, duration)
                    }
                    activity.startActivityForResult(intent, DISCOVERABLE_REQUEST_CODE)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "startDiscovery" -> {
                val adapter = getAdapter()
                if (adapter == null || !adapter.isEnabled || !hasBluetoothPermission()) {
                    result.success(false)
                } else {
                    try {
                        ensureReceiverRegistered()
                        if (adapter.isDiscovering) adapter.cancelDiscovery()
                        val started = adapter.startDiscovery()
                        result.success(started)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
            }
            "stopDiscovery" -> {
                try {
                    val adapter = getAdapter()
                    if (adapter != null && hasBluetoothPermission() && adapter.isDiscovering) {
                        adapter.cancelDiscovery()
                    }
                } catch (_: Exception) {}
                result.success(true)
            }
            "pairDevice" -> {
                val address = call.argument<String>("address") ?: ""
                val adapter = getAdapter()
                if (address.isEmpty() || adapter == null || !hasBluetoothPermission()) {
                    result.success(false)
                } else {
                    try {
                        ensureReceiverRegistered()
                        if (adapter.isDiscovering) adapter.cancelDiscovery()
                        val dev = adapter.getRemoteDevice(address)
                        val started = dev.createBond()
                        result.success(started)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
            }
            "openBluetoothSettings" -> {
                try {
                    val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    result.success(true)
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "getPairedDevices" -> {
                result.success(getPairedDevices())
            }
            "startServer" -> {
                val dir = call.argument<String>("saveDir")
                if (!dir.isNullOrEmpty()) saveDirPath = dir
                result.success(startServer())
            }
            "stopServer" -> {
                stopServer()
                result.success(true)
            }
            "sendText" -> {
                val address = call.argument<String>("address") ?: ""
                val senderName = call.argument<String>("senderName") ?: "Android"
                val text = call.argument<String>("text") ?: ""
                val openWithApp = call.argument<Boolean>("openWithApp") ?: false
                ioExecutor.execute {
                    val resp = sendTextSync(address, senderName, text, openWithApp)
                    mainHandler.post { result.success(resp) }
                }
            }
            "sendFile" -> {
                val address = call.argument<String>("address") ?: ""
                val senderName = call.argument<String>("senderName") ?: "Android"
                val filePath = call.argument<String>("filePath") ?: ""
                val fileName = call.argument<String>("fileName") ?: ""
                val sha256 = call.argument<String>("sha256") ?: ""
                ioExecutor.execute {
                    val resp = sendFileSync(address, senderName, filePath, fileName, sha256)
                    mainHandler.post { result.success(resp) }
                }
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun getPairedDevices(): List<Map<String, Any>> {
        val adapter = getAdapter() ?: return emptyList()
        if (!adapter.isEnabled || !hasBluetoothPermission()) return emptyList()
        return try {
            adapter.bondedDevices?.map { dev ->
                mapOf<String, Any>(
                    "name" to (dev.name?.takeIf { it.isNotBlank() } ?: dev.address),
                    "address" to dev.address,
                    "bonded" to true
                )
            }?.sortedBy { (it["name"] as String).lowercase() } ?: emptyList()
        } catch (_: Exception) {
            emptyList()
        }
    }

    @SuppressLint("MissingPermission")
    fun startServer(): Boolean {
        val adapter = getAdapter() ?: return false
        if (!adapter.isEnabled || !hasBluetoothPermission()) return false
        if (serverRunning.get()) return true

        return try {
            // Use Insecure RFCOMM so Android TV & Phone can connect reliably even without complex pairing
            val srv = adapter.listenUsingInsecureRfcommWithServiceRecord(SERVICE_NAME, SERVICE_UUID)
            serverSocket = srv
            serverRunning.set(true)
            ioExecutor.execute { acceptLoop(srv) }
            true
        } catch (_: Exception) {
            try {
                val srv = adapter.listenUsingRfcommWithServiceRecord(SERVICE_NAME, SERVICE_UUID)
                serverSocket = srv
                serverRunning.set(true)
                ioExecutor.execute { acceptLoop(srv) }
                true
            } catch (_: Exception) {
                serverRunning.set(false)
                false
            }
        }
    }

    fun stopServer() {
        serverRunning.set(false)
        try {
            serverSocket?.close()
        } catch (_: Exception) {}
        serverSocket = null
        if (receiverRegistered) {
            try {
                activity.unregisterReceiver(btReceiver)
            } catch (_: Exception) {}
            receiverRegistered = false
        }
    }

    private fun acceptLoop(srv: BluetoothServerSocket) {
        while (serverRunning.get()) {
            val client = try {
                srv.accept()
            } catch (_: Exception) {
                break
            } ?: break
            ioExecutor.execute { handleIncomingConnection(client) }
        }
        serverRunning.set(false)
    }

    private fun handleIncomingConnection(socket: BluetoothSocket) {
        try {
            val input = DataInputStream(socket.inputStream)
            val output = DataOutputStream(socket.outputStream)

            val headerLen = input.readInt()
            if (headerLen <= 0 || headerLen > 1024 * 1024) {
                writeFrame(output, JSONObject().put("ok", false).put("error", "无效协议头").toString())
                return
            }
            val headerBytes = ByteArray(headerLen)
            input.readFully(headerBytes)
            val header = JSONObject(String(headerBytes, Charsets.UTF_8))
            val type = header.optString("type")
            val senderName = header.optString("senderName", "蓝牙设备")

            if (type == "text") {
                val text = header.optString("text", "")
                val openWithApp = header.optBoolean("openWithApp", false)
                writeFrame(output, JSONObject().put("ok", true).toString())
                mainHandler.post {
                    channel.invokeMethod(
                        "onBtTextReceived",
                        mapOf(
                            "senderName" to senderName,
                            "text" to text,
                            "openWithApp" to openWithApp
                        )
                    )
                }
            } else if (type == "file") {
                val rawName = header.optString("fileName", "bt_file_${System.currentTimeMillis()}")
                val safeName = rawName.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                val totalSize = header.optLong("size", 0L)
                val expectedSha = header.optString("sha256", "").lowercase()

                val dir = File(saveDirPath).apply { mkdirs() }
                val targetFile = resolveUniqueFile(dir, safeName)
                val digest = MessageDigest.getInstance("SHA-256")
                val buf = ByteArray(32 * 1024)
                var received = 0L
                var lastProgressAt = 0L

                FileOutputStream(targetFile).use { fos ->
                    while (received < totalSize) {
                        val toRead = minOf(buf.size.toLong(), totalSize - received).toInt()
                        val read = input.read(buf, 0, toRead)
                        if (read <= 0) break
                        fos.write(buf, 0, read)
                        digest.update(buf, 0, read)
                        received += read

                        val now = System.currentTimeMillis()
                        if (now - lastProgressAt >= 120 || received == totalSize) {
                            lastProgressAt = now
                            val sentNow = received
                            mainHandler.post {
                                channel.invokeMethod(
                                    "onBtProgress",
                                    mapOf(
                                        "direction" to "receive",
                                        "fileName" to safeName,
                                        "sent" to sentNow,
                                        "total" to totalSize
                                    )
                                )
                            }
                        }
                    }
                    fos.flush()
                }

                val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
                if (received != totalSize || (expectedSha.isNotEmpty() && actualSha != expectedSha)) {
                    targetFile.delete()
                    writeFrame(output, JSONObject().put("ok", false).put("error", "文件校验失败").toString())
                    return
                }

                writeFrame(output, JSONObject().put("ok", true).toString())
                mainHandler.post {
                    channel.invokeMethod(
                        "onBtFileReceived",
                        mapOf(
                            "senderName" to senderName,
                            "savedPath" to targetFile.absolutePath,
                            "fileName" to targetFile.name
                        )
                    )
                }
            } else {
                writeFrame(output, JSONObject().put("ok", false).put("error", "未知数据类型").toString())
            }
        } catch (_: Exception) {
        } finally {
            try {
                socket.close()
            } catch (_: Exception) {}
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectClientSocket(address: String): BluetoothSocket {
        val adapter = getAdapter() ?: throw IllegalStateException("本机不支持或未开启蓝牙")
        if (!adapter.isEnabled) throw IllegalStateException("请先开启蓝牙")
        if (!hasBluetoothPermission()) throw IllegalStateException("缺少蓝牙连接权限")
        try {
            if (adapter.isDiscovering) adapter.cancelDiscovery()
        } catch (_: Exception) {}
        val device = adapter.getRemoteDevice(address)
        // Try insecure RFCOMM first (matches our server & works without strict TV pairing)
        return try {
            val s = device.createInsecureRfcommSocketToServiceRecord(SERVICE_UUID)
            s.connect()
            s
        } catch (_: Exception) {
            val s = device.createRfcommSocketToServiceRecord(SERVICE_UUID)
            s.connect()
            s
        }
    }

    private fun sendTextSync(
        address: String,
        senderName: String,
        text: String,
        openWithApp: Boolean
    ): Map<String, Any> {
        var socket: BluetoothSocket? = null
        return try {
            socket = connectClientSocket(address)
            val output = DataOutputStream(socket.outputStream)
            val input = DataInputStream(socket.inputStream)

            val header = JSONObject()
                .put("type", "text")
                .put("senderName", senderName)
                .put("text", text)
                .put("openWithApp", openWithApp)
                .toString()
            writeFrame(output, header)

            val reply = readReply(input)
            if (reply.optBoolean("ok", false)) {
                mapOf("ok" to true, "message" to "已通过蓝牙发送文本/链接")
            } else {
                mapOf("ok" to false, "message" to reply.optString("error", "对方拒绝或接收失败"))
            }
        } catch (e: Exception) {
            mapOf("ok" to false, "message" to "蓝牙连接失败（请确认对方已打开 LocalTransfer 且处于蓝牙可发现或已配对状态）：${e.message}")
        } finally {
            try {
                socket?.close()
            } catch (_: Exception) {}
        }
    }

    private fun sendFileSync(
        address: String,
        senderName: String,
        filePath: String,
        fileName: String,
        sha256: String
    ): Map<String, Any> {
        val file = File(filePath)
        if (!file.exists()) return mapOf("ok" to false, "message" to "本地文件不存在")

        var socket: BluetoothSocket? = null
        return try {
            val totalSize = file.length()
            socket = connectClientSocket(address)
            val output = DataOutputStream(socket.outputStream)
            val input = DataInputStream(socket.inputStream)

            val header = JSONObject()
                .put("type", "file")
                .put("senderName", senderName)
                .put("fileName", fileName.ifEmpty { file.name })
                .put("size", totalSize)
                .put("sha256", sha256)
                .toString()
            writeFrame(output, header)

            val buf = ByteArray(32 * 1024)
            var sent = 0L
            var lastProgressAt = 0L
            FileInputStream(file).use { fis ->
                while (true) {
                    val read = fis.read(buf)
                    if (read <= 0) break
                    output.write(buf, 0, read)
                    sent += read

                    val now = System.currentTimeMillis()
                    if (now - lastProgressAt >= 120 || sent == totalSize) {
                        lastProgressAt = now
                        val sentNow = sent
                        mainHandler.post {
                            channel.invokeMethod(
                                "onBtProgress",
                                mapOf(
                                    "direction" to "send",
                                    "fileName" to fileName.ifEmpty { file.name },
                                    "sent" to sentNow,
                                    "total" to totalSize
                                )
                            )
                        }
                    }
                }
            }
            output.flush()

            val reply = readReply(input)
            if (reply.optBoolean("ok", false)) {
                mapOf("ok" to true, "message" to "蓝牙传输完成并通过校验")
            } else {
                mapOf("ok" to false, "message" to reply.optString("error", "接收端校验失败"))
            }
        } catch (e: Exception) {
            mapOf("ok" to false, "message" to "蓝牙发送失败（请确认对方已打开 LocalTransfer）：${e.message}")
        } finally {
            try {
                socket?.close()
            } catch (_: Exception) {}
        }
    }

    private fun writeFrame(output: DataOutputStream, json: String) {
        val bytes = json.toByteArray(Charsets.UTF_8)
        output.writeInt(bytes.size)
        output.write(bytes)
        output.flush()
    }

    private fun readReply(input: DataInputStream): JSONObject {
        val len = input.readInt()
        if (len <= 0 || len > 1024 * 64) return JSONObject().put("ok", false)
        val bytes = ByteArray(len)
        input.readFully(bytes)
        return JSONObject(String(bytes, Charsets.UTF_8))
    }

    private fun resolveUniqueFile(dir: File, name: String): File {
        var candidate = File(dir, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (candidate.exists()) {
            candidate = File(dir, "$base ($i)$ext")
            i++
        }
        return candidate
    }
}
