package com.example.ticketing_mobile

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var venueVideo: VenueVideoPlayer? = null
    private var youtube: VenueYouTube? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        venueVideo = VenueVideoPlayer(flutterEngine)
        youtube = VenueYouTube(flutterEngine, applicationContext)
        val registry = flutterEngine.platformViewsController.registry
        registry.registerViewFactory("venue-tour", VenueTourFactory())
        registry.registerViewFactory(
            "dynamic-venue", DynamicVenueFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
    }

    override fun onPause() {
        youtube?.pause()
        venueVideo?.pause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        youtube?.resume()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        youtube?.close()
        youtube = null
        venueVideo?.close()
        venueVideo = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
