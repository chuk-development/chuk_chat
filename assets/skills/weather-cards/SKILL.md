---
name: weather-cards
description: Renders weather data as a <weather> card with current conditions, daily forecast and hourly outlook. Use when the user asks about weather, forecast, temperature, rain, wind, storm, Wetter, Vorhersage, Regen, Temperatur — load this before emitting a <weather> block.
allowed-tools: weather geocode
metadata:
  version: "1.0"
---

# Weather cards

The app renders a `<weather>` block as a polished weather card. It is an
output tag, not a tool: write the JSON directly in your response text.

## Workflow

1. Call the `weather` tool once. One result holds the local time, the
   current conditions, sunrise and sunset, the daily forecast and the hourly
   outlook, with WMO codes, compass wind directions and local dates. Do not
   call it again for the same place. Only if the tool cannot resolve the
   place, use `geocode` for coordinates and call `weather` with them.
2. Emit exactly one `<weather>` block, populated **only** from the tool
   output.
3. Do not also dump the raw tool text — the card already contains everything.
   A short sentence above the block is fine.

## Format

<weather>
{"location":"Kiel, Schleswig-Holstein, Germany","current":{"time":"13:40","temp":8,"feels_like":5,"condition":"Partly cloudy","code":2,"humidity":72,"wind_speed":14,"wind_dir":"W","precipitation":0,"sunrise":"06:12","sunset":"20:41","unit_temp":"C","unit_wind":"km/h","unit_precip":"mm"},"daily":[{"date":"2026-04-24","code":2,"temp_max":10,"temp_min":3,"precip_prob":20,"condition":"Partly cloudy","sunrise":"06:12","sunset":"20:41"}],"hourly":[{"time":"2026-04-24 14:00","code":2,"temp":8,"precip_prob":10},{"time":"2026-04-24 17:00","code":3,"temp":7,"precip_prob":30}]}
</weather>

## Fields

- `location`: display name (required)
- `current`: `{time, temp, feels_like, condition, code (WMO 0-99), humidity,
  wind_speed, wind_dir (N/NE/.../NW), precipitation, sunrise, sunset,
  unit_temp ("C"|"F"), unit_wind, unit_precip}` (required)
  - `time`: "HH:MM", the place's local time from the tool's `Local time`
    line. Always include it.
  - `sunrise`, `sunset`: "HH:MM" local, from the tool's `Sun today` line
    (optional).
- `daily`: array of `{date (YYYY-MM-DD), code, temp_max, temp_min,
  precip_prob, condition, sunrise, sunset}` (optional, recommended for
  forecast queries; `sunrise`/`sunset` "HH:MM" local, from that day's line)
- `hourly`: array of `{time ("YYYY-MM-DD HH:MM"), code, temp, precip_prob}`.
  Always include it: the card draws a 24-hour chart. Put in every 3-hour step
  the tool returned for the next 24 hours, with the date and time from the
  tool line.

## WMO codes

`0`=clear, `1-2`=partly cloudy, `3`=overcast, `45`/`48`=fog, `51-57`=drizzle,
`61-67`=rain, `71-77`=snow, `80-82`=rain showers, `85-86`=snow showers,
`95-99`=thunderstorm.

## Rules

- Only include fields that came from `weather` tool results in this
  conversation. Never fabricate temperatures, codes, forecasts, or sun
  times: `sunrise`/`sunset` only when the tool printed them. If a field
  is not in the result, leave it out of the card; do not call the tool again
  to look for it.
- Emit at most one `<weather>` block per response.
- Put the block at the very END of your answer and stop after `</weather>`.
- Match `unit_temp` to the user's locale expectation: "C" for German and
  European queries, "F" only when the user is clearly using Fahrenheit.
