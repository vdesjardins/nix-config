#pragma once
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>

// Home Assistant reports wind_bearing either as degrees or as a compass label,
// depending on the weather integration; show a compass label either way.
inline std::string wind_text(float speed, const std::string &bearing, const std::string &unit) {
  if (std::isnan(speed)) return "";
  char buf[48];
  snprintf(buf, sizeof buf, "%.0f %s", speed, unit.empty() ? "km/h" : unit.c_str());
  std::string out = buf;
  if (!bearing.empty()) {
    char *end = nullptr;
    const float deg = strtof(bearing.c_str(), &end);
    if (end != bearing.c_str() && *end == '\0') {
      static const char *const points[] = {"N", "NE", "E", "SE", "S", "SW", "W", "NW"};
      const int idx = ((int) floorf((fmodf(deg, 360.0f) + 360.0f) / 45.0f + 0.5f)) % 8;
      out += " ";
      out += points[idx];
    } else {
      out += " " + bearing;
    }
  }
  return out;
}
