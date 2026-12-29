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

import CryptoKit
import Foundation

struct ReleaseInfo: Equatable, Sendable {
  let tagName: String
  let version: String
  let zipURL: URL
  let checksumsURL: URL
}

enum UpdateInstallPhase: Equatable, Sendable {
  case downloading(Int?)
  case verifying
  case installing
}

enum UpdateInstallError: Error, Equatable, Sendable {
  case unwritableBundle
  case networkFailed(String)
  case checksumMissing
  case checksumMismatch
  case invalidArchive(String)
  case invalidSignature
  case cancelled

  var message: String {
    switch self {
    case .unwritableBundle:
      "Warmth.app isn't writable from its current location."
    case .networkFailed(let reason):
      reason
    case .checksumMissing:
      "Release checksum for Warmth.zip is missing."
    case .checksumMismatch:
      "Downloaded archive failed SHA-256 verification."
    case .invalidArchive(let reason):
      reason
    case .invalidSignature:
      "Downloaded Warmth.app failed code signature verification."
    case .cancelled:
      "Update cancelled."
    }
  }
}

func isAllowedReleaseAssetURL(_ url: URL) -> Bool {
  guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
    return false
  }
  switch host {
  case "github.com":
    return url.path.hasPrefix("/freechie/warmth/releases/download/")
  case "objects.githubusercontent.com", "release-assets.githubusercontent.com":
    return true
  default:
    return false
  }
}

func normalizeReleaseVersionTag(_ text: String) -> String? {
  var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !value.isEmpty else { return nil }
  if value.first == "v" || value.first == "V" {
    value.removeFirst()
  }
  let pieces = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
  guard let core = pieces.first else { return nil }
  let coreParts = core.split(separator: ".", omittingEmptySubsequences: false)
  guard (1...3).contains(coreParts.count) else { return nil }
  var numbers: [String] = []
  for part in coreParts {
    guard (1...4).contains(part.count), part.allSatisfy({ $0 >= "0" && $0 <= "9" }), let num = Int(part) else {
      return nil
    }
    numbers.append(String(num))
  }
  var labels: [String] = []
  if pieces.count == 2 {
    let parts = pieces[1].split(separator: ".", omittingEmptySubsequences: false)
    guard (1...4).contains(parts.count) else { return nil }
    for part in parts {
      let safe = part.allSatisfy {
        ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z")
      }
      guard (1...20).contains(part.count), safe else { return nil }
      labels.append(String(part))
    }
  }
  let base = numbers.joined(separator: ".")
  return labels.isEmpty ? base : base + "-" + labels.joined(separator: ".")
}

func parseReleaseInfo(from data: Data) -> (tagName: String, release: ReleaseInfo?)? {
  struct AssetPayload: Decodable {
    let name: String
    let browserDownloadURL: String
    enum CodingKeys: String, CodingKey {
      case name
      case browserDownloadURL = "browser_download_url"
    }
  }
  struct ReleasePayload: Decodable {
    let tagName: String
    let assets: [AssetPayload]?
    enum CodingKeys: String, CodingKey {
      case tagName = "tag_name"
      case assets
    }
  }
  guard let payload = try? JSONDecoder().decode(ReleasePayload.self, from: data) else {
    return nil
  }
  guard let version = normalizeReleaseVersionTag(payload.tagName), let assets = payload.assets else {
    return (payload.tagName, nil)
  }
  var zipURL: URL?
  var checksumsURL: URL?
  for asset in assets {
    guard let url = URL(string: asset.browserDownloadURL), isAllowedReleaseAssetURL(url) else {
      continue
    }
    if asset.name == "Warmth.zip" {
      zipURL = url
    } else if asset.name == "SHA256SUMS.txt" {
      checksumsURL = url
    }
  }
  guard let zipURL, let checksumsURL else {
    return (payload.tagName, nil)
  }
  return (
    payload.tagName,
    ReleaseInfo(tagName: payload.tagName, version: version, zipURL: zipURL, checksumsURL: checksumsURL)
  )
}

func parseSHA256Sum(from text: String, forFile filename: String) -> String? {
  for rawLine in text.split(whereSeparator: \.isNewline) {
    let line = rawLine.trimmingCharacters(in: .whitespaces)
    guard !line.isEmpty else { continue }
    let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
    guard parts.count == 2 else { continue }
    let hash = String(parts[0])
    guard hash.count == 64, hash.allSatisfy({ ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "f") || ($0 >= "A" && $0 <= "F") }) else {
      continue
    }
    var name = String(parts[1]).trimmingCharacters(in: .whitespaces)
    if name.hasPrefix("*") {
      name.removeFirst()
    }
    let basename = (name as NSString).lastPathComponent
    if basename == filename {
      return hash.lowercased()
    }
  }
  return nil
}

func sha256Hex(ofFileAt url: URL) throws -> String {
  let handle = try FileHandle(forReadingFrom: url)
  defer { try? handle.close() }
  var hasher = SHA256()
  while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
    hasher.update(data: chunk)
  }
  return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

func canSelfUpdate(bundleURL: URL) -> Bool {
  guard bundleURL.pathExtension == "app" else { return false }
  let path = bundleURL.standardizedFileURL.path
  if path.contains("/AppTranslocation/") {
    return false
  }
  let fm = FileManager.default
  var isDir: ObjCBool = false
  guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
    return false
  }
  let parent = bundleURL.deletingLastPathComponent().standardizedFileURL.path
  return fm.isWritableFile(atPath: path) && fm.isWritableFile(atPath: parent)
}

func verifyStagedApp(at appURL: URL, expectedVersion: String, runCodesign: Bool = true) throws {
  let fm = FileManager.default
  let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
  guard let plistData = try? Data(contentsOf: plistURL),
    let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
  else {
    throw UpdateInstallError.invalidArchive("Downloaded Warmth.app is missing Info.plist.")
  }
  let bundleID = plist["CFBundleIdentifier"] as? String
  guard bundleID == WarmthConstants.bundleID else {
    throw UpdateInstallError.invalidArchive("Downloaded app bundle ID doesn't match Warmth.")
  }
  let rawVersion = plist["CFBundleShortVersionString"] as? String ?? ""
  guard let actualVersion = normalizeReleaseVersionTag(rawVersion),
    let wantVersion = normalizeReleaseVersionTag(expectedVersion),
    actualVersion == wantVersion
  else {
    throw UpdateInstallError.invalidArchive("Downloaded Warmth.app version doesn't match release \(expectedVersion).")
  }
  let execURL = appURL.appendingPathComponent("Contents/MacOS/warmth-swift")
  guard fm.isExecutableFile(atPath: execURL.path) else {
    throw UpdateInstallError.invalidArchive("Downloaded Warmth.app is missing its executable.")
  }
  if runCodesign {
    let status = try runSubprocess("/usr/bin/codesign", arguments: ["--verify", "--strict", "--deep", appURL.path])
    guard status == 0 else {
      throw UpdateInstallError.invalidSignature
    }
  }
}

private func runSubprocess(_ path: String, arguments: [String]) throws -> Int32 {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  process.standardInput = FileHandle.nullDevice
  process.standardOutput = FileHandle.nullDevice
  process.standardError = FileHandle.nullDevice
  try process.run()
  process.waitUntilExit()
  return process.terminationStatus
}

private final class ReleaseAssetSessionDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest
  ) async -> URLRequest? {
    _ = (session, task, response)
    guard let url = request.url, isAllowedReleaseAssetURL(url) else {
      return nil
    }
    return request
  }
}

enum VerifiedUpdater {
  private static let maxChecksumsBytes = 65_536
  private static let maxArchiveBytes = 50 * 1024 * 1024

  static func downloadAndStage(
    release: ReleaseInfo,
    onProgress: @escaping @Sendable (UpdateInstallPhase) -> Void
  ) async throws -> (workDir: URL, stagedApp: URL) {
    let fm = FileManager.default
    let workDir = fm.temporaryDirectory.appendingPathComponent("warmth-update-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: workDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

    do {
      try Task.checkCancellation()
      onProgress(.downloading(nil))

      let session = URLSession(
        configuration: .ephemeral,
        delegate: ReleaseAssetSessionDelegate(),
        delegateQueue: nil
      )
      defer { session.finishTasksAndInvalidate() }

      let checksumData = try await downloadBytes(from: release.checksumsURL, maxBytes: maxChecksumsBytes, session: session)
      guard let checksumText = String(data: checksumData, encoding: .utf8),
        let expectedHash = parseSHA256Sum(from: checksumText, forFile: "Warmth.zip")
      else {
        throw UpdateInstallError.checksumMissing
      }

      let zipURL = workDir.appendingPathComponent("Warmth.zip")
      let actualHash = try await downloadFileAndHash(
        from: release.zipURL,
        to: zipURL,
        maxBytes: maxArchiveBytes,
        session: session,
        onProgress: onProgress
      )
      guard actualHash == expectedHash else {
        throw UpdateInstallError.checksumMismatch
      }

      try Task.checkCancellation()
      onProgress(.verifying)

      let extractDir = workDir.appendingPathComponent("extract", isDirectory: true)
      try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
      let dittoStatus = try runSubprocess("/usr/bin/ditto", arguments: ["-x", "-k", zipURL.path, extractDir.path])
      guard dittoStatus == 0 else {
        throw UpdateInstallError.invalidArchive("Couldn't extract Warmth.zip.")
      }

      let stagedApp = extractDir.appendingPathComponent("Warmth.app", isDirectory: true)
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: stagedApp.path, isDirectory: &isDir), isDir.boolValue else {
        throw UpdateInstallError.invalidArchive("Warmth.app wasn't found inside Warmth.zip.")
      }

      try verifyStagedApp(at: stagedApp, expectedVersion: release.version, runCodesign: true)
      try Task.checkCancellation()
      return (workDir, stagedApp)
    } catch is CancellationError {
      try? fm.removeItem(at: workDir)
      throw UpdateInstallError.cancelled
    } catch let err as UpdateInstallError {
      try? fm.removeItem(at: workDir)
      throw err
    } catch {
      try? fm.removeItem(at: workDir)
      throw UpdateInstallError.networkFailed(error.localizedDescription)
    }
  }

  static func launchSwapHelper(
    stagedApp: URL,
    targetApp: URL,
    workDir: URL,
    pid: Int32 = ProcessInfo.processInfo.processIdentifier
  ) throws {
    let script = """
      pid="$1"
      staged="$2"
      target="$3"
      workdir="$4"
      backup="${workdir}/Warmth.old.app"
      i=0
      while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 100 ]; do
        sleep 0.1
        i=$((i + 1))
      done
      if [ -e "$target" ]; then
        mv "$target" "$backup" || exit 1
      fi
      if ! mv "$staged" "$target"; then
        [ -e "$backup" ] && mv "$backup" "$target"
        exit 1
      fi
      /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null || true
      /usr/bin/open -n "$target"
      rm -rf "$workdir"
      """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "--", String(pid), stagedApp.path, targetApp.path, workDir.path]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
  }

  private static func downloadBytes(from url: URL, maxBytes: Int, session: URLSession) async throws -> Data {
    guard isAllowedReleaseAssetURL(url) else {
      throw UpdateInstallError.networkFailed("Disallowed release download URL.")
    }
    var request = URLRequest(url: url)
    request.timeoutInterval = 30
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse,
      let finalURL = http.url,
      isAllowedReleaseAssetURL(finalURL),
      http.statusCode == 200
    else {
      throw UpdateInstallError.networkFailed("Couldn't download release checksums.")
    }
    if http.expectedContentLength > Int64(maxBytes) {
      throw UpdateInstallError.networkFailed("Checksum file is too large.")
    }
    var data = Data()
    for try await byte in bytes {
      try Task.checkCancellation()
      guard data.count < maxBytes else {
        throw UpdateInstallError.networkFailed("Checksum file exceeded size limit.")
      }
      data.append(byte)
    }
    return data
  }

  private static func downloadFileAndHash(
    from url: URL,
    to destination: URL,
    maxBytes: Int,
    session: URLSession,
    onProgress: @escaping @Sendable (UpdateInstallPhase) -> Void
  ) async throws -> String {
    guard isAllowedReleaseAssetURL(url) else {
      throw UpdateInstallError.networkFailed("Disallowed release archive URL.")
    }
    var request = URLRequest(url: url)
    request.timeoutInterval = 120
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse,
      let finalURL = http.url,
      isAllowedReleaseAssetURL(finalURL),
      http.statusCode == 200
    else {
      throw UpdateInstallError.networkFailed("Couldn't download Warmth.zip.")
    }
    let expectedTotal = http.expectedContentLength
    if expectedTotal > Int64(maxBytes) {
      throw UpdateInstallError.networkFailed("Release archive exceeds size limit.")
    }

    FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600])
    let handle = try FileHandle(forWritingTo: destination)
    defer { try? handle.close() }

    var hasher = SHA256()
    var buffer = Data()
    buffer.reserveCapacity(65_536)
    var totalRead: Int64 = 0
    var lastReportedPercent = -1

    for try await byte in bytes {
      try Task.checkCancellation()
      totalRead += 1
      guard totalRead <= Int64(maxBytes) else {
        throw UpdateInstallError.networkFailed("Release archive exceeded size limit.")
      }
      buffer.append(byte)
      if buffer.count >= 65_536 {
        try handle.write(contentsOf: buffer)
        hasher.update(data: buffer)
        buffer.removeAll(keepingCapacity: true)
        if expectedTotal > 0 {
          let pct = min(99, Int((totalRead * 100) / expectedTotal))
          if pct != lastReportedPercent {
            lastReportedPercent = pct
            onProgress(.downloading(pct))
          }
        }
      }
    }
    if !buffer.isEmpty {
      try handle.write(contentsOf: buffer)
      hasher.update(data: buffer)
    }
    onProgress(.downloading(100))
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
