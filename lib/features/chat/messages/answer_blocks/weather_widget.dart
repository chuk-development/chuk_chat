import 'package:flutter/material.dart';

import 'package:chuk_chat/features/chat/messages/answer_blocks/pixel_weather/pixel_weather_card.dart';

/// Renders `<weather>` JSON blocks emitted by the AI as the pixel-art weather
/// card (`pixel_weather/`): a dithered landscape for the hour, the big pixel
/// temperature and a 24 hour scrubber. Tapping the scene opens the full page.
///
/// Expected JSON schema (every field optional, wrong types are ignored):
/// ```json
/// {
///   "location": "Kiel, Germany",
///   "current": {
///     "temp": 8, "feels_like": 5, "condition": "Partly cloudy", "code": 2,
///     "humidity": 72, "wind_speed": 14, "wind_dir": "W",
///     "precipitation": 0, "unit_temp": "C", "unit_wind": "km/h",
///     "unit_precip": "mm", "time": "14:20", "sunrise": "07:41",
///     "sunset": "16:02"
///   },
///   "daily": [ {"date":"2026-04-24","code":2,"temp_max":10,"temp_min":3,
///               "precip_prob":20,"condition":"...","sunrise":"07:41",
///               "sunset":"16:02"}, ... ],
///   "hourly": [ {"time":"14:00","code":2,"temp":8,"precip_prob":10}, ... ]
/// }
/// ```
class WeatherBlockWidget extends StatelessWidget {
  final Map<String, dynamic> data;

  const WeatherBlockWidget({super.key, required this.data});

  @override
  Widget build(BuildContext context) => PixelWeatherCard(data: data);
}
