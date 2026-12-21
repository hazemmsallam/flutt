package com.example.ticketing_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val registry = flutterEngine.platformViewsController.registry
        registry.registerViewFactory("venue-tour", VenueTourFactory())
        registry.registerViewFactory(
            "dynamic-venue", DynamicVenueFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
    }
}
