#pragma once
#include <cmath>
#include <string>

// Material Symbols Outlined codepoints (UTF-8 encoded by the compiler).
// Precipitation and fog win over cloud cover; otherwise the icon follows the
// cloud_coverage percentage, falling back to the condition when it is missing.
inline const char *weather_icon(const std::string &cond, float cloud_pct, bool night) {
  if (cond == "rainy" || cond == "pouring" || cond == "hail") return "\uf176";
  if (cond == "snowy" || cond == "snowy-rainy") return "\ue2cd";
  if (cond == "lightning" || cond == "lightning-rainy") return "\uebdb";
  if (cond == "fog") return "\ue818";
  float pct = cloud_pct;
  if (std::isnan(pct)) {
    if (cond == "sunny" || cond == "clear-night") pct = 0;
    else if (cond == "partlycloudy") pct = 40;
    else pct = 100;
  }
  if (pct < 15.0f) return night ? "\uf159" : "\uf157";
  if (pct < 65.0f) return night ? "\uf174" : "\uf172";
  return "\ue2bd";
}
