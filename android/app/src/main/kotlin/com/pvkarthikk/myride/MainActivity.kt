package com.pvkarthikk.myride

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.pvkarthikk.myride/hardware_sensors"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getHardwareInventory" -> {
                        try {
                            result.success(buildHardwareInventory())
                        } catch (e: Exception) {
                            result.error("SENSOR_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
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
