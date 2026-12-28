package com.example.ticketing_mobile

import org.json.JSONObject

// The page can identify a table, seat or admission section.
// Quantities, reservations and payments stay on the Flutter side.
internal fun validatedViewerMessage(raw: String): String? {
    if (raw.length !in 1..256) return null
    val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
    return when (val type = json.opt("type")) {
        "ready" -> if (json.length() == 2 && json.opt("version") == 1)
            """{"type":"ready","version":1}""" else null
        "toggleSeat", "chooseAdmission", "toggleTable" -> {
            val field = when (type) {
                "toggleSeat" -> "seatId"
                "toggleTable" -> "tableId"
                else -> "sectionId"
            }
            val id = json.opt(field)
            if (json.length() != 2 || (id !is Int && id !is Long) ||
                (id as Number).toLong() !in 1..9007199254740991L) return null
            """{"type":"$type","$field":$id}"""
        }
        "stadiumFrame" -> {
            val frame = json.optJSONArray("values") ?: return null
            if (json.length() != 2 || frame.length() !in listOf(0, 8)) return null
            for (i in 0 until frame.length()) {
                val n = frame.opt(i)
                if (n !is Int || n !in -800000..800000) return null
            }
            """{"type":"stadiumFrame","values":$frame}"""
        }
        "playStadiumVideo" -> if (json.length() == 1) """{"type":"playStadiumVideo"}""" else null
        "rendered" -> if (json.length() == 1) """{"type":"rendered"}""" else null
        // An explicit JS error or a malformed message both trigger fallback.
        else -> null
    }
}
