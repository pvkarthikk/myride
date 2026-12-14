package com.pvkarthikk.myride

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.Sensor
import android.hardware.SensorManager
import android.os.BatteryManager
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
                    "getBatteryStatus" -> {
                        try {
                            result.success(readBatteryStatus())
                        } catch (e: Exception) {
                            result.error("BATTERY_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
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
