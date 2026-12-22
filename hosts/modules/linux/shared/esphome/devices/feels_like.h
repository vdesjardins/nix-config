#pragma once
#include <cmath>

// met.no (and many others) publish no apparent_temperature, so derive it:
// Environment Canada wind chill when cold and windy, humidex when warm.
// Returns NaN when the inputs needed for the applicable formula are missing.
inline float feels_like(float temp_c, float wind_kmh, float dew_point_c) {
  if (std::isnan(temp_c)) return NAN;
  if (temp_c <= 10.0f && !std::isnan(wind_kmh) && wind_kmh > 4.8f) {
    const float v = powf(wind_kmh, 0.16f);
    return 13.12f + 0.6215f * temp_c - 11.37f * v + 0.3965f * temp_c * v;
  }
  if (temp_c >= 20.0f && !std::isnan(dew_point_c)) {
    const float e = 6.11f * expf(5417.753f * (1.0f / 273.16f - 1.0f / (273.15f + dew_point_c)));
    const float humidex = temp_c + 0.5555f * (e - 10.0f);
    return humidex > temp_c ? humidex : temp_c;
  }
  return temp_c;
}
