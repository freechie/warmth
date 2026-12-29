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

import Foundation

enum TelemetryLicenseState: String, Equatable, Sendable {
  case trial
  case paid
  case unlicensed
}

struct TelemetryPayload: Equatable, Codable, Sendable {
  let appVersion: String
  let osMajor: String
  let schedule: String
  let licenseState: String
  let cliInstalled: Bool
  let nightShiftOK: Bool

  enum CodingKeys: String, CodingKey {
    case appVersion = "app_version"
    case osMajor = "os_major"
    case schedule
    case licenseState = "license_state"
    case cliInstalled = "cli_installed"
    case nightShiftOK = "night_shift_ok"
  }
}

func telemetryScheduleName(_ mode: ScheduleMode) -> String {
  switch mode {
  case .off: "off"
  case .custom: "custom"
  case .sunsetToSunrise: "sunset"
  }
}

func telemetryAppVersion(_ raw: String) -> String? {
  guard let normalized = normalizeReleaseVersionTag(raw) else { return nil }
  let parts = normalized.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
  let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false)
  guard (1...3).contains(numbers.count) else { return nil }
  var padded = numbers.map(String.init)
  while padded.count < 3 {
    padded.append("0")
  }
  let base = padded.joined(separator: ".")
  let result = parts.count == 2 ? "\(base)-\(parts[1])" : base
  guard result.count <= 32 else { return nil }
  return result
}

func telemetryPayload(
  appVersion: String,
  osMajor: Int,
  schedule: ScheduleMode,
  licenseState: TelemetryLicenseState,
  cliInstalled: Bool,
  nightShiftOK: Bool
) -> TelemetryPayload? {
  guard let cleanVersion = telemetryAppVersion(appVersion) else { return nil }
  guard (14...99).contains(osMajor) else { return nil }
  return TelemetryPayload(
    appVersion: cleanVersion,
    osMajor: String(osMajor),
    schedule: telemetryScheduleName(schedule),
    licenseState: licenseState.rawValue,
    cliInstalled: cliInstalled,
    nightShiftOK: nightShiftOK
  )
}

func telemetryEndpointURL(serverOrigin: String?) -> URL? {
  guard let raw = serverOrigin?.trimmingCharacters(in: .whitespacesAndNewlines),
    !raw.isEmpty,
    var components = URLComponents(string: raw),
    let scheme = components.scheme?.lowercased(),
    let host = components.host?.lowercased(),
    !host.isEmpty
  else {
    return nil
  }
  let allowedScheme =
    scheme == "https" || (scheme == "http" && (host == "127.0.0.1" || host == "localhost"))
  guard allowedScheme else { return nil }
  components.path = "/telemetry"
  components.query = nil
  components.fragment = nil
  return components.url
}

func telemetryShouldSend(
  optIn: Bool,
  lastSent: Date?,
  now: Date = Date(),
  interval: TimeInterval = 86_400
) -> Bool {
  guard optIn else { return false }
  guard let lastSent else { return true }
  return now.timeIntervalSince(lastSent) >= interval
}

func formatTelemetryPreview(_ payload: TelemetryPayload) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  guard let data = try? encoder.encode(payload),
    let text = String(data: data, encoding: .utf8)
  else {
    return "{}"
  }
  return text
}

private final class TelemetryNoRedirectDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    _ = (session, task, response, request)
    return nil
  }
}

enum TelemetryClient {
  static func send(_ payload: TelemetryPayload, to endpoint: URL) async -> Bool {
    guard let body = try? JSONEncoder().encode(payload) else { return false }
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.httpBody = body
    request.timeoutInterval = 15
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    let session = URLSession(
      configuration: .ephemeral,
      delegate: TelemetryNoRedirectDelegate(),
      delegateQueue: nil
    )
    defer { session.finishTasksAndInvalidate() }

    do {
      let (_, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else { return false }
      return http.statusCode == 204 || http.statusCode == 200
    } catch {
      return false
    }
  }
}
