package com.maxkendall.raw_gnss

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.media.AudioAttributes
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The fixes of LocationManager's "gps" provider, one a second, as an event
 * stream. Google's fused provider is not involved: this is what the satellite
 * receiver itself reports.
 *
 * It needs no Activity (it runs in the recording service's engine as well as
 * the app's) and asks for no permission: without fine location, or with
 * location switched off, the stream gives one error and ends, and listening
 * again later tries again. Nothing here may take the app down, so every
 * platform call is guarded.
 *
 * It also buzzes the phone in a pattern at full strength ("buzz"): a
 * notification's own buzz is the phone maker's to shorten or replace.
 */
class RawGnssPlugin : FlutterPlugin, EventChannel.StreamHandler, MethodChannel.MethodCallHandler {
    private var context: Context? = null
    private var channel: EventChannel? = null
    private var manager: LocationManager? = null
    private var listener: LocationListener? = null
    private var methods: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        val events = EventChannel(binding.binaryMessenger, CHANNEL)
        events.setStreamHandler(this)
        channel = events
        val calls = MethodChannel(binding.binaryMessenger, BUZZ_CHANNEL)
        calls.setMethodCallHandler(this)
        methods = calls
    }

    /**
     * "buzz": a wait, then on and off in turn, in milliseconds, each burst at
     * full strength where the motor can be told how strong. As a
     * notification's buzz, so the phone's silent mode holds it back. True
     * when the motor was asked.
     */
    @SuppressLint("MissingPermission")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "buzz") {
            result.notImplemented()
            return
        }
        try {
            val pattern = call.argument<List<Number>>("pattern")
            val vibrator = context?.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            if (pattern == null || pattern.size < 2 || vibrator == null || !vibrator.hasVibrator()) {
                result.success(false)
                return
            }
            val timings = LongArray(pattern.size) { pattern[it].toLong() }
            val effect = if (vibrator.hasAmplitudeControl()) {
                VibrationEffect.createWaveform(timings, IntArray(timings.size) { if (it % 2 == 1) 255 else 0 }, -1)
            } else {
                VibrationEffect.createWaveform(timings, -1)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_NOTIFICATION))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(
                    effect,
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build())
            }
            result.success(true)
        } catch (e: Throwable) {
            result.success(false)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        stop()
        channel?.setStreamHandler(null)
        channel = null
        methods?.setMethodCallHandler(null)
        methods = null
        context = null
    }

    // The app holds the permission; if it has been taken away, the
    // SecurityException below says so.
    @SuppressLint("MissingPermission")
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        stop()
        if (events == null) return
        try {
            val locations = context?.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            if (locations == null || !locations.allProviders.contains(LocationManager.GPS_PROVIDER)) {
                fail(events, "NO_GPS_PROVIDER", "This phone has no GPS provider")
                return
            }
            if (!locations.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                fail(events, "LOCATION_OFF", "Location is switched off")
                return
            }
            val onFix = object : LocationListener {
                override fun onLocationChanged(location: Location) {
                    try {
                        events.success(describe(location))
                    } catch (e: Throwable) {
                        // A fix that cannot be read or sent is dropped.
                    }
                }

                // Android before 11 calls these three without a default to fall
                // back on.
                @Deprecated("Deprecated in Java")
                override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {
                }

                override fun onProviderEnabled(provider: String) {
                }

                // Location switched off while listening: said once, and the
                // stream ends like one that could not start.
                override fun onProviderDisabled(provider: String) {
                    stop()
                    fail(events, "LOCATION_OFF", "Location is switched off")
                }
            }
            // Callbacks on the main looper, which is also where an event sink
            // must be used from.
            locations.requestLocationUpdates(
                LocationManager.GPS_PROVIDER, INTERVAL_MS, 0f, onFix, Looper.getMainLooper())
            manager = locations
            listener = onFix
        } catch (e: SecurityException) {
            fail(events, "PERMISSION_DENIED", "Fine location is not granted")
        } catch (e: Exception) {
            fail(events, "FAILED", e.toString())
        }
    }

    override fun onCancel(arguments: Any?) {
        stop()
    }

    private fun stop() {
        val locations = manager
        val onFix = listener
        manager = null
        listener = null
        if (locations == null || onFix == null) return
        try {
            locations.removeUpdates(onFix)
        } catch (e: Exception) {
            // Already gone.
        }
    }

    private fun fail(events: EventChannel.EventSink, code: String, message: String) {
        try {
            events.error(code, message, null)
            events.endOfStream()
        } catch (e: Exception) {
            // Nobody is listening any more.
        }
    }

    /** What the receiver reported, and nothing it did not: absent values are left out. */
    private fun describe(fix: Location): Map<String, Any?> {
        val m = HashMap<String, Any?>()
        m["t"] = fix.time
        val elapsedMs = fix.elapsedRealtimeNanos / 1000000L
        m["elapsedMs"] = elapsedMs
        // The same moment by the phone's clock, which everything else the
        // app times goes by. The satellites' own time can be a second out
        // against it, and on old receivers years.
        m["clockT"] = System.currentTimeMillis() - (SystemClock.elapsedRealtime() - elapsedMs)
        m["lat"] = fix.latitude
        m["lon"] = fix.longitude
        m["provider"] = fix.provider
        // Height above the WGS84 ellipsoid, as the platform gives it.
        if (fix.hasAltitude()) m["alt"] = fix.altitude
        if (fix.hasAccuracy()) m["acc"] = fix.accuracy.toDouble()
        if (fix.hasVerticalAccuracy()) m["vAcc"] = fix.verticalAccuracyMeters.toDouble()
        if (fix.hasSpeed()) m["speed"] = fix.speed.toDouble()
        if (fix.hasSpeedAccuracy()) m["speedAcc"] = fix.speedAccuracyMetersPerSecond.toDouble()
        if (fix.hasBearing()) m["bearing"] = fix.bearing.toDouble()
        if (fix.hasBearingAccuracy()) m["bearingAcc"] = fix.bearingAccuracyDegrees.toDouble()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            if (fix.hasMslAltitude()) m["mslAlt"] = fix.mslAltitudeMeters
            if (fix.hasMslAltitudeAccuracy()) m["mslAcc"] = fix.mslAltitudeAccuracyMeters.toDouble()
        }
        try {
            // What Android's GNSS provider adds to each of its fixes.
            val extras = fix.extras
            if (extras != null) {
                if (extras.containsKey("satellites")) m["sats"] = extras.getInt("satellites")
                if (extras.containsKey("meanCn0")) m["cn0Mean"] = extras.getInt("meanCn0")
                if (extras.containsKey("maxCn0")) m["cn0Max"] = extras.getInt("maxCn0")
            }
        } catch (e: Exception) {
            // Extras that cannot be read are not worth a fix.
        }
        return m
    }

    private companion object {
        const val CHANNEL = "com.maxkendall.raw_gnss/fixes"
        const val BUZZ_CHANNEL = "com.maxkendall.raw_gnss/buzz"
        const val INTERVAL_MS = 1000L
    }
}
