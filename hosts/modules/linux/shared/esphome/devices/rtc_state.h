#pragma once
#include <cstdint>
#include "esp_attr.h"

// RTC slow memory survives deep sleep (but not a power cycle), so the panel can
// tell on each timer wake whether anything visible changed.
static RTC_DATA_ATTR uint32_t g_last_signature = 0;
static RTC_DATA_ATTR uint32_t g_skipped_redraws = 0;
