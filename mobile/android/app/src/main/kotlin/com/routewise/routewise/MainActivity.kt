package com.routewise.routewise

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val HANDOFF_CHANNEL = "routewise/navigation_handoff"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HANDOFF_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "openGoogleMapsLeg") {
                    val lat = call.argument<Double>("latitude")
                    val lng = call.argument<Double>("longitude")
                    val label = call.argument<String>("label") ?: "Destination"
                    if (lat == null || lng == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(launchNavigationIntent(lat, lng, label))
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun launchNavigationIntent(lat: Double, lng: Double, label: String): Boolean {
        val navIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("google.navigation:q=$lat,$lng")
        ).apply {
            setPackage("com.google.android.apps.maps")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(navIntent)
            return true
        } catch (_: ActivityNotFoundException) {
            // Fall back to generic geo URI or browser directions URL.
        }

        val encodedLabel = Uri.encode(label)
        val geoIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("geo:$lat,$lng?q=$lat,$lng($encodedLabel)")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(geoIntent)
            return true
        } catch (_: ActivityNotFoundException) {
            // Final fallback: HTTPS directions URL.
        }

        val webIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("https://www.google.com/maps/dir/?api=1&destination=$lat,$lng")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            startActivity(webIntent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}
