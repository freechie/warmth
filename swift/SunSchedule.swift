// Copyright 2026 John Richard Molina
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
// implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import CWarmth
import Foundation

/// Offline solar sunrise/sunset estimator used when CoreBrightness's
/// SunriseSunsetProvider isn't available (or in deterministic tests).
enum SunCalculator {
  private static let zoneCoords: [String: (lat: Double, lon: Double)] = [
    "America/New_York": (40.71, -74.01),
    "America/Detroit": (42.33, -83.05),
    "America/Toronto": (43.65, -79.38),
    "America/Chicago": (41.88, -87.63),
    "America/Denver": (39.74, -104.99),
    "America/Phoenix": (33.45, -112.07),
    "America/Los_Angeles": (34.05, -118.24),
    "America/Vancouver": (49.28, -123.12),
    "America/Anchorage": (61.22, -149.90),
    "Pacific/Honolulu": (21.31, -157.86),
    "America/Mexico_City": (19.43, -99.13),
    "America/Sao_Paulo": (-23.55, -46.63),
    "America/Argentina/Buenos_Aires": (-34.60, -58.38),
    "Europe/London": (51.51, -0.13),
    "Europe/Dublin": (53.35, -6.26),
    "Europe/Lisbon": (38.72, -9.14),
    "Europe/Paris": (48.86, 2.35),
    "Europe/Berlin": (52.52, 13.40),
    "Europe/Amsterdam": (52.37, 4.90),
    "Europe/Madrid": (40.42, -3.70),
    "Europe/Rome": (41.90, 12.50),
    "Europe/Zurich": (47.37, 8.54),
    "Europe/Stockholm": (59.33, 18.07),
    "Europe/Warsaw": (52.23, 21.01),
    "Europe/Athens": (37.98, 23.73),
    "Asia/Dubai": (25.20, 55.27),
    "Asia/Kolkata": (28.61, 77.21),
    "Asia/Singapore": (1.35, 103.82),
    "Asia/Shanghai": (31.23, 121.47),
    "Asia/Hong_Kong": (22.32, 114.17),
    "Asia/Taipei": (25.03, 121.57),
    "Asia/Seoul": (37.57, 126.98),
    "Asia/Tokyo": (35.68, 139.69),
    "Australia/Sydney": (-33.87, 151.21),
    "Australia/Melbourne": (-37.81, 144.96),
    "Pacific/Auckland": (-36.85, 174.76),
  ]

  static func coordinates(for timeZone: TimeZone, on date: Date) -> (lat: Double, lon: Double) {
    if let known = zoneCoords[timeZone.identifier] {
      return known
    }
    let offsetHours = Double(timeZone.secondsFromGMT(for: date)) / 3600.0
    return (40.0, offsetHours * 15.0)
  }

  /// Computes today's Sunset -> Sunrise window in local minutes (0..<1440)
  /// using the NOAA fractional-year solar declination and equation of time.
  static func sunWindow(
    for date: Date,
    timeZone: TimeZone = .autoupdatingCurrent,
    latitude: Double? = nil,
    longitude: Double? = nil
  ) -> ScheduleWindow {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let dayOfYear = calendar.ordinality(of: .day, in: .year, for: date) ?? 172
    let coords = coordinates(for: timeZone, on: date)
    let lat = latitude ?? coords.lat
    let lon = longitude ?? coords.lon
    let tzMinutes = Double(timeZone.secondsFromGMT(for: date)) / 60.0

    // NOAA solar equation at local solar noon.
    let gamma = (2.0 * .pi / 365.0) * Double(dayOfYear - 1)
    let eqTime = 229.18 * (
      0.000075
        + 0.001868 * cos(gamma)
        - 0.032077 * sin(gamma)
        - 0.014615 * cos(2 * gamma)
        - 0.040849 * sin(2 * gamma)
    )
    let decl =
      0.006918
      - 0.399912 * cos(gamma)
      + 0.070257 * sin(gamma)
      - 0.006758 * cos(2 * gamma)
      + 0.000907 * sin(2 * gamma)
      - 0.002697 * cos(3 * gamma)
      + 0.001480 * sin(3 * gamma)

    let latRad = lat * .pi / 180.0
    let zenithRad = 90.833 * .pi / 180.0
    let cosHA = (cos(zenithRad) / (cos(latRad) * cos(decl))) - tan(latRad) * tan(decl)
    let clampedCos = max(-0.985, min(0.985, cosHA))
    let haDeg = acos(clampedCos) * 180.0 / .pi

    let sunriseUTC = 720.0 - 4.0 * (lon + haDeg) - eqTime
    let sunsetUTC = 720.0 - 4.0 * (lon - haDeg) - eqTime

    let sunriseLocal = wrapMinute(Int((sunriseUTC + tzMinutes).rounded()))
    let sunsetLocal = wrapMinute(Int((sunsetUTC + tzMinutes).rounded()))

    if sunsetLocal != sunriseLocal,
      let start = Minute(sunsetLocal),
      let end = Minute(sunriseLocal)
    {
      return ScheduleWindow(start: start, end: end)
    }
    return ScheduleWindow(start: Minute(18 * 60)!, end: Minute(6 * 60)!)
  }

  private static func wrapMinute(_ value: Int) -> Int {
    let mod = value % 1440
    return mod < 0 ? mod + 1440 : mod
  }
}

/// Computes the target Full at minute for "+offsetMinutes after sunset",
/// clamped so it never passes the window's sunrise end minute.
func sunsetOffsetFullAt(window: ScheduleWindow, offsetMinutes: Int) -> Minute {
  let clamped = max(1, offsetMinutes)
  let span = Int(minutesBetween(window.start.c, window.end.c))
  if span > 0 && clamped >= span {
    return window.end
  }
  return Minute((window.start.value + clamped) % 1440) ?? window.end
}

/// Computes when a quick pause should automatically resume.
func nextRampUnpauseDate(
  kind: RampPauseKind,
  window: ScheduleWindow?,
  now: Date,
  calendar: Calendar = menuCalendar()
) -> Date {
  switch kind {
  case .oneHour:
    return now.addingTimeInterval(3600)
  case .untilTomorrow:
    let nowMin = minute(of: now, calendar: calendar)
    if let window, window.contains(Minute(nowMin) ?? Minute(0)!) {
      let remaining = max(1, Int(minutesBetween(Int32(nowMin), window.end.c)))
      return now.addingTimeInterval(TimeInterval(remaining * 60))
    }
    let startOfToday = calendar.startOfDay(for: now)
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) {
      if let window {
        return tomorrow.addingTimeInterval(TimeInterval(window.start.value * 60))
      }
      return tomorrow
    }
    return now.addingTimeInterval(12 * 3600)
  }
}
