package com.pvkarthikk.myride

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews

class MyRideWidgetProvider : AppWidgetProvider() {
    companion object {
        const val ACTION_TOGGLE_RIDE = "com.pvkarthikk.myride.ACTION_TOGGLE_RIDE"
        const val ACTION_FLAG_POTHOLE = "com.pvkarthikk.myride.ACTION_FLAG_POTHOLE"
        const val EXTRA_WIDGET_ACTION = "myride_widget_action"

        private const val PREFS_NAME = "myride_widget_prefs"
        private const val KEY_SPEED = "speed_text"
        private const val KEY_UNIT = "unit_label"
        private const val KEY_SOURCE = "source_label"
        private const val KEY_RECORDING = "is_recording"
        private const val KEY_ELAPSED = "elapsed_text"
        private const val KEY_EVENTS = "event_count"
        private const val KEY_BATTERY = "battery_pct"

        fun saveAndRefreshAll(
            context: Context,
            speedText: String,
            unitLabel: String,
            sourceLabel: String,
            isRecording: Boolean,
            elapsedText: String,
            eventCount: Int,
            batteryPct: Int,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putString(KEY_SPEED, speedText)
                .putString(KEY_UNIT, unitLabel)
                .putString(KEY_SOURCE, sourceLabel)
                .putBoolean(KEY_RECORDING, isRecording)
                .putString(KEY_ELAPSED, elapsedText)
                .putInt(KEY_EVENTS, eventCount)
                .putInt(KEY_BATTERY, batteryPct)
                .apply()

            val appWidgetManager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, MyRideWidgetProvider::class.java)
            val ids = appWidgetManager.getAppWidgetIds(component)
            if (ids.isNotEmpty()) {
                for (appWidgetId in ids) {
                    updateAppWidget(context, appWidgetManager, appWidgetId)
                }
            }
        }

        fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val speedText = prefs.getString(KEY_SPEED, "0") ?: "0"
            val unitLabel = prefs.getString(KEY_UNIT, "km/h") ?: "km/h"
            val sourceLabel = prefs.getString(KEY_SOURCE, "Fused • GPS+IMU") ?: "Fused • GPS+IMU"
            val isRecording = prefs.getBoolean(KEY_RECORDING, false)
            val elapsedText = prefs.getString(KEY_ELAPSED, "READY") ?: "READY"
            val eventCount = prefs.getInt(KEY_EVENTS, 0)
            val batteryPct = prefs.getInt(KEY_BATTERY, -1)

            val views = RemoteViews(context.packageName, R.layout.myride_widget)
            views.setTextViewText(R.id.widget_speed_value, speedText)
            views.setTextViewText(R.id.widget_speed_unit, unitLabel)
            views.setTextViewText(R.id.widget_source_label, sourceLabel)
            views.setTextViewText(R.id.widget_elapsed, elapsedText)
            views.setTextViewText(
                R.id.widget_battery,
                if (batteryPct in 0..100) "$batteryPct%" else "--%",
            )

            if (isRecording) {
                views.setTextViewText(R.id.widget_toggle_button, "STOP")
                views.setInt(
                    R.id.widget_toggle_button,
                    "setBackgroundResource",
                    R.drawable.widget_button_stop,
                )
                views.setTextColor(R.id.widget_toggle_button, Color.WHITE)
                views.setViewVisibility(R.id.widget_pothole_button, View.VISIBLE)
                views.setTextViewText(
                    R.id.widget_pothole_button,
                    "POTHOLE ($eventCount)",
                )
            } else {
                views.setTextViewText(R.id.widget_toggle_button, "START")
                views.setInt(
                    R.id.widget_toggle_button,
                    "setBackgroundResource",
                    R.drawable.widget_button_start,
                )
                views.setTextColor(
                    R.id.widget_toggle_button,
                    Color.parseColor("#04262B"),
                )
                views.setViewVisibility(R.id.widget_pothole_button, View.GONE)
            }

            // Tap speedometer area -> open MyRide app
            val openAppIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val openAppPending = PendingIntent.getActivity(
                context,
                100,
                openAppIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_speed_container, openAppPending)

            // Tap START / STOP button -> broadcast toggle action
            val toggleIntent = Intent(context, MyRideWidgetProvider::class.java).apply {
                action = ACTION_TOGGLE_RIDE
            }
            val togglePending = PendingIntent.getBroadcast(
                context,
                101,
                toggleIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_toggle_button, togglePending)

            // Tap POTHOLE button -> broadcast quick pothole flag
            val potholeIntent = Intent(context, MyRideWidgetProvider::class.java).apply {
                action = ACTION_FLAG_POTHOLE
            }
            val potholePending = PendingIntent.getBroadcast(
                context,
                102,
                potholeIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_pothole_button, potholePending)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_TOGGLE_RIDE -> dispatchAction(context, "toggle_ride")
            ACTION_FLAG_POTHOLE -> dispatchAction(context, "flag_pothole")
        }
    }

    private fun dispatchAction(context: Context, action: String) {
        // If Flutter engine is already running, dispatch directly with zero UI interruption!
        if (MainActivity.dispatchLiveWidgetAction(action)) {
            return
        }
        // Otherwise launch MainActivity cleanly so RideRecorderController executes the action.
        MainActivity.queuePendingWidgetAction(action)
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_WIDGET_ACTION, action)
        }
        context.startActivity(launchIntent)
    }
}
