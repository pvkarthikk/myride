package com.pvkarthikk.myride

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.Sensor
import android.hardware.SensorManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.pvkarthikk.myride/hardware_sensors"
        private const val REQUEST_CODE_PICK_EXPORT_DIR = 4102

        @Volatile
        private var liveChannel: MethodChannel? = null

        @Volatile
        private var pendingWidgetAction: String? = null

        fun queuePendingWidgetAction(action: String) {
            pendingWidgetAction = action
        }

        fun dispatchLiveWidgetAction(action: String): Boolean {
            val ch = liveChannel ?: return false
            Handler(Looper.getMainLooper()).post {
                try {
                    ch.invokeMethod("onWidgetAction", action)
                } catch (_: Exception) {
                    pendingWidgetAction = action
                }
            }
            return true
        }
    }

    private var pendingDirResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureWidgetIntentAction(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val action = intent.getStringExtra(MyRideWidgetProvider.EXTRA_WIDGET_ACTION)
        if (!action.isNullOrEmpty()) {
            intent.removeExtra(MyRideWidgetProvider.EXTRA_WIDGET_ACTION)
            if (!dispatchLiveWidgetAction(action)) {
                pendingWidgetAction = action
            }
        }
    }

    private fun captureWidgetIntentAction(intent: Intent?) {
        val action = intent?.getStringExtra(MyRideWidgetProvider.EXTRA_WIDGET_ACTION)
        if (!action.isNullOrEmpty()) {
            intent.removeExtra(MyRideWidgetProvider.EXTRA_WIDGET_ACTION)
            pendingWidgetAction = action
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        liveChannel = channel

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getHardwareInventory" -> {
                    try {
                        result.success(buildHardwareInventory())
                    } catch (e: Exception) {
                        result.error("SENSOR_ERROR", e.message, null)
                    }
                }
                "getBatteryStatus" -> {
                    try {
                        result.success(readBatteryStatus())
                    } catch (e: Exception) {
                        result.error("BATTERY_ERROR", e.message, null)
                    }
                }
                "pickExportDirectory" -> {
                    launchExportDirectoryPicker(result)
                }
                "writeFileToExportDirectory" -> {
                    val treeUri = call.argument<String>("treeUri")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    val sourceFilePath = call.argument<String>("sourceFilePath")
                    if (treeUri.isNullOrEmpty() || fileName.isNullOrEmpty() || sourceFilePath.isNullOrEmpty()) {
                        result.error("INVALID_ARGS", "Missing export file arguments", null)
                    } else {
                        try {
                            val writtenUri = writeFileToTree(
                                treeUriStr = treeUri,
                                fileName = fileName,
                                mimeType = mimeType,
                                sourceFilePath = sourceFilePath,
                            )
                            result.success(writtenUri)
                        } catch (e: Exception) {
                            result.error("EXPORT_WRITE_ERROR", e.message, null)
                        }
                    }
                }
                "updateHomeWidget" -> {
                    try {
                        MyRideWidgetProvider.saveAndRefreshAll(
                            context = applicationContext,
                            speedText = call.argument<String>("speedText") ?: "0",
                            unitLabel = call.argument<String>("unitLabel") ?: "km/h",
                            sourceLabel = call.argument<String>("sourceLabel") ?: "Fused • GPS+IMU",
                            isRecording = call.argument<Boolean>("isRecording") ?: false,
                            elapsedText = call.argument<String>("elapsedText") ?: "READY",
                            eventCount = call.argument<Int>("eventCount") ?: 0,
                            batteryPct = call.argument<Int>("batteryPct") ?: -1,
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("WIDGET_ERROR", e.message, null)
                    }
                }
                "consumePendingWidgetAction" -> {
                    val action = pendingWidgetAction
                    pendingWidgetAction = null
                    result.success(action)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        liveChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Suppress("DEPRECATION")
    private fun launchExportDirectoryPicker(result: MethodChannel.Result) {
        if (pendingDirResult != null) {
            result.error("PICKER_BUSY", "Directory picker already open", null)
            return
        }
        pendingDirResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
        startActivityForResult(intent, REQUEST_CODE_PICK_EXPORT_DIR)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CODE_PICK_EXPORT_DIR) return

        val callback = pendingDirResult ?: return
        pendingDirResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            callback.success(null)
            return
        }

        val treeUri = data.data!!
        val takeFlags = (
            data.flags and (
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            )
        try {
            contentResolver.takePersistableUriPermission(
                treeUri,
                if (takeFlags != 0) takeFlags else (
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    ),
            )
        } catch (_: SecurityException) {
            // Some custom providers don't support persistable permissions; still return URI.
        }

        val displayName = formatTreeDisplayName(treeUri)
        callback.success(
            mapOf(
                "uri" to treeUri.toString(),
                "displayName" to displayName,
            ),
        )
    }

    private fun formatTreeDisplayName(treeUri: Uri): String {
        return try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val clean = docId.replace("primary:", "Internal Storage/")
            if (clean.isBlank()) treeUri.lastPathSegment ?: "Selected Folder" else clean
        } catch (_: Exception) {
            treeUri.lastPathSegment ?: "Selected Folder"
        }
    }

    private fun writeFileToTree(
        treeUriStr: String,
        fileName: String,
        mimeType: String,
        sourceFilePath: String,
    ): String {
        val sourceFile = File(sourceFilePath)
        if (!sourceFile.exists()) {
            throw IllegalStateException("Source export file does not exist: $sourceFilePath")
        }

        val treeUri = Uri.parse(treeUriStr)
        val parentDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)

        val targetUri = DocumentsContract.createDocument(
            contentResolver,
            parentDocUri,
            mimeType,
            fileName,
        ) ?: throw IllegalStateException("Could not create document in selected folder")

        contentResolver.openOutputStream(targetUri, "w")?.use { output ->
            FileInputStream(sourceFile).use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    output.write(buffer, 0, read)
                }
                output.flush()
            }
        } ?: throw IllegalStateException("Could not open output stream for $targetUri")

        return targetUri.toString()
    }

    private fun readBatteryStatus(): Map<String, Any?> {
        val intentFilter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        val batteryIntent = registerReceiver(null, intentFilter)

        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val statusCode = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
            ?: Int.MIN_VALUE
        val voltageMv = batteryIntent?.getIntExtra(BatteryManager.EXTRA_VOLTAGE, -1) ?: -1

        var percentage: Int? = if (level >= 0 && scale > 0) {
            ((level * 100f) / scale.toFloat()).toInt().coerceIn(0, 100)
        } else {
            null
        }

        if (percentage == null) {
            val bm = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val cap = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            if (cap != null && cap in 0..100) {
                percentage = cap
            }
        }

        val status = when (statusCode) {
            BatteryManager.BATTERY_STATUS_CHARGING -> "charging"
            BatteryManager.BATTERY_STATUS_DISCHARGING -> "discharging"
            BatteryManager.BATTERY_STATUS_FULL -> "full"
            BatteryManager.BATTERY_STATUS_NOT_CHARGING -> "not_charging"
            else -> "unknown"
        }

        val isCharging = statusCode == BatteryManager.BATTERY_STATUS_CHARGING ||
            statusCode == BatteryManager.BATTERY_STATUS_FULL

        val temperatureC: Double? = if (tempTenths != Int.MIN_VALUE) {
            tempTenths / 10.0
        } else {
            null
        }

        return mapOf(
            "percentage" to percentage,
            "isCharging" to isCharging,
            "status" to status,
            "temperatureC" to temperatureC,
            "voltageMv" to if (voltageMv > 0) voltageMv else null,
        )
    }

    private fun buildHardwareInventory(): Map<String, Any?> {
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
        val allSensors = sensorManager.getSensorList(Sensor.TYPE_ALL)

        val sensorList = allSensors.map { sensor ->
            mapOf(
                "name" to sensor.name,
                "vendor" to sensor.vendor,
                "type" to sensor.type,
                "stringType" to sensor.stringType,
                "version" to sensor.version,
                "maxRange" to sensor.maximumRange.toDouble(),
                "resolution" to sensor.resolution.toDouble(),
                "minDelayUs" to sensor.minDelay,
                "powerMa" to sensor.power.toDouble(),
            )
        }

        val availability = mapOf(
            "accelerometer" to (sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null),
            "user_accelerometer" to (sensorManager.getDefaultSensor(Sensor.TYPE_LINEAR_ACCELERATION) != null ||
                sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null),
            "gyroscope" to (sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null),
            "magnetometer" to (sensorManager.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD) != null),
            "barometer" to (sensorManager.getDefaultSensor(Sensor.TYPE_PRESSURE) != null),
            "gps" to packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LOCATION_GPS),
            "battery" to true,
        )

        val device = mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "model" to Build.MODEL,
            "brand" to Build.BRAND,
            "device" to Build.DEVICE,
            "androidVersion" to Build.VERSION.RELEASE,
            "sdkInt" to Build.VERSION.SDK_INT,
        )

        return mapOf(
            "device" to device,
            "availability" to availability,
            "sensors" to sensorList,
        )
    }
}
