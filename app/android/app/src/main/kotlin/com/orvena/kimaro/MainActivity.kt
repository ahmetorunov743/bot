package com.orvena.kimaro

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

// Этап 6.5: мост к OBD2-адаптеру ELM327 по Bluetooth (SPP). Только уже сопряжённые устройства:
// без поиска устройств и без геолокации. Весь обмен — в фоновом потоке.
class MainActivity : FlutterActivity() {
    private val spp: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var socket: BluetoothSocket? = null
    private var pendingPerm: MethodChannel.Result? = null

    private fun adapter(): BluetoothAdapter? =
        (getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    private fun hasPerm(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kimaro/obd").setMethodCallHandler { call, result ->
            when (call.method) {
                "permission" -> {
                    if (hasPerm()) result.success(true)
                    else if (pendingPerm != null) result.success(false)
                    else {
                        pendingPerm = result
                        requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 7301)
                    }
                }
                "devices" -> {
                    val a = adapter()
                    if (a == null) { result.error("no_bt", "Bluetooth нет", null); return@setMethodCallHandler }
                    if (!a.isEnabled) { result.error("bt_off", "Bluetooth выключен", null); return@setMethodCallHandler }
                    if (!hasPerm()) { result.error("perm", "Нет разрешения", null); return@setMethodCallHandler }
                    try {
                        result.success(a.bondedDevices.map { mapOf("name" to (it.name ?: it.address), "address" to it.address) })
                    } catch (e: SecurityException) {
                        result.error("perm", "Нет разрешения", null)
                    }
                }
                "connect" -> {
                    val addr = call.argument<String>("address") ?: ""
                    io.execute {
                        try {
                            close()
                            val a = adapter() ?: throw Exception("Bluetooth нет")
                            if (!BluetoothAdapter.checkBluetoothAddress(addr)) throw Exception("Неверный адрес")
                            val dev = a.getRemoteDevice(addr)
                            try { a.cancelDiscovery() } catch (_: SecurityException) {}
                            var s: BluetoothSocket = dev.createRfcommSocketToServiceRecord(spp)
                            try {
                                s.connect()
                            } catch (e: Exception) {
                                try { s.close() } catch (_: Exception) {}
                                s = dev.createInsecureRfcommSocketToServiceRecord(spp)
                                s.connect()
                            }
                            socket = s
                            main.post { result.success(true) }
                        } catch (e: Exception) {
                            close()
                            main.post { result.error("connect", e.message ?: "Не удалось подключиться", null) }
                        }
                    }
                }
                "send" -> {
                    val cmd = call.argument<String>("cmd") ?: ""
                    val timeout = (call.argument<Int>("timeout") ?: 3000).toLong()
                    // Только команды ELM327/OBD: буквы, цифры, пробелы
                    if (!Regex("^[A-Za-z0-9 ]{1,20}$").matches(cmd)) { result.error("cmd", "Плохая команда", null); return@setMethodCallHandler }
                    io.execute {
                        try {
                            val s = socket ?: throw Exception("Адаптер не подключён")
                            val ins = s.inputStream
                            while (ins.available() > 0) ins.read()
                            s.outputStream.write((cmd + "\r").toByteArray(Charsets.US_ASCII))
                            s.outputStream.flush()
                            val sb = StringBuilder()
                            val end = System.currentTimeMillis() + timeout
                            while (System.currentTimeMillis() < end) {
                                if (ins.available() > 0) {
                                    val c = ins.read()
                                    if (c < 0) break
                                    if (c == '>'.code) break
                                    sb.append(c.toChar())
                                    if (sb.length > 4096) break
                                } else Thread.sleep(10)
                            }
                            val out = sb.toString()
                            main.post { result.success(out) }
                        } catch (e: Exception) {
                            close()
                            main.post { result.error("io", e.message ?: "Связь с адаптером потеряна", null) }
                        }
                    }
                }
                "disconnect" -> { io.execute { close() }; result.success(true) }
                else -> result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7301) {
            pendingPerm?.success(grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED)
            pendingPerm = null
        }
    }

    private fun close() {
        try { socket?.close() } catch (_: Exception) {}
        socket = null
    }

    override fun onDestroy() {
        io.execute { close() }
        io.shutdown()
        super.onDestroy()
    }
}
