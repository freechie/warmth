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

struct CLIQuickCommand: Equatable, Sendable {
  let command: String
  let summary: String
}

enum CLIInstallStatus: Equatable, Sendable {
  case bundledMissing
  case installed(path: String, inPath: Bool)
  case externalInstall(path: String, isSymlink: Bool, inPath: Bool)
  case notInstalled(targetPath: String, targetDirInPath: Bool)
}

enum CLIInstallError: Error, Equatable, Sendable {
  case bundledMissing
  case existingFile(String)
  case failed(String)

  var message: String {
    switch self {
    case .bundledMissing:
      "Bundled warmth CLI wasn't found in Warmth.app."
    case .existingFile(let path):
      "A non-symlink file already exists at \(path)."
    case .failed(let reason):
      reason
    }
  }
}

struct CLIInstaller: Sendable {
  let bundledPath: String
  let homeDirectory: String
  let pathEnv: String
  let systemBinDir: String
  let shellConfigFiles: [String]

  static let quickCommands: [CLIQuickCommand] = [
    CLIQuickCommand(command: "warmth", summary: "Show current warmth and schedule"),
    CLIQuickCommand(command: "warmth 40", summary: "Set screen warmth to 40%"),
    CLIQuickCommand(command: "warmth 0", summary: "Turn warmth off"),
    CLIQuickCommand(command: "warmth max 60", summary: "Set evening ramp max to 60%"),
    CLIQuickCommand(command: "warmth ramp 8:30pm", summary: "Reach max warmth at 8:30 PM"),
  ]

  static let localBinPathSnippet = #"export PATH="$HOME/.local/bin:$PATH""#

  init(
    bundledPath: String,
    homeDirectory: String,
    pathEnv: String,
    systemBinDir: String = "/usr/local/bin",
    shellConfigFiles: [String]? = nil
  ) {
    self.bundledPath = bundledPath
    self.homeDirectory = homeDirectory
    self.pathEnv = pathEnv
    self.systemBinDir = systemBinDir
    self.shellConfigFiles = shellConfigFiles ?? Self.defaultShellConfigFiles(home: homeDirectory)
  }

  static var live: CLIInstaller {
    CLIInstaller(
      bundledPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/warmth").path,
      homeDirectory: NSHomeDirectory(),
      pathEnv: ProcessInfo.processInfo.environment["PATH"] ?? ""
    )
  }

  static func defaultShellConfigFiles(home: String) -> [String] {
    let base = URL(fileURLWithPath: home).standardized
    return [".zshrc", ".zprofile", ".bash_profile", ".bashrc"].map {
      base.appendingPathComponent($0).path
    }
  }

  func abbreviatePath(_ path: String) -> String {
    let home = normalizeDir(homeDirectory)
    let clean = normalizeDir(path)
    if clean == home { return "~" }
    if clean.hasPrefix(home + "/") {
      return "~" + clean.dropFirst(home.count)
    }
    return clean
  }

  func isDirectoryInPath(_ dir: String) -> Bool {
    let normalized = normalizeDir(dir)
    if normalized == "/usr/local/bin" {
      return true
    }
    let home = normalizeDir(homeDirectory)
    for rawEntry in pathEnv.split(separator: ":") {
      var entry = String(rawEntry)
      if entry == "~" {
        entry = home
      } else if entry.hasPrefix("~/") {
        entry = home + entry.dropFirst(1)
      }
      if normalizeDir(entry) == normalized {
        return true
      }
    }
    let localBin = normalizeDir(URL(fileURLWithPath: home).appendingPathComponent(".local/bin").path)
    if normalized == localBin {
      for file in shellConfigFiles {
        if let contents = try? String(contentsOfFile: file, encoding: .utf8),
          contents.contains(".local/bin")
        {
          return true
        }
      }
    }
    return false
  }

  func status() -> CLIInstallStatus {
    let fm = FileManager.default
    guard fm.isExecutableFile(atPath: bundledPath) else {
      return .bundledMissing
    }
    let bundledCanonical = URL(fileURLWithPath: bundledPath).resolvingSymlinksInPath().path
    let systemDir = normalizeDir(systemBinDir)
    let localDir = normalizeDir(URL(fileURLWithPath: homeDirectory).appendingPathComponent(".local/bin").path)
    let candidates: [(target: String, dir: String)] = [
      (URL(fileURLWithPath: systemDir).appendingPathComponent("warmth").path, systemDir),
      (URL(fileURLWithPath: localDir).appendingPathComponent("warmth").path, localDir),
    ]

    for candidate in candidates {
      if itemType(atPath: candidate.target) != nil,
        fm.isExecutableFile(atPath: candidate.target),
        URL(fileURLWithPath: candidate.target).resolvingSymlinksInPath().path == bundledCanonical
      {
        return .installed(path: candidate.target, inPath: isDirectoryInPath(candidate.dir))
      }
    }

    for candidate in candidates {
      if let type = itemType(atPath: candidate.target) {
        return .externalInstall(
          path: candidate.target,
          isSymlink: type == .typeSymbolicLink,
          inPath: isDirectoryInPath(candidate.dir)
        )
      }
    }

    if canWriteDirectory(systemDir) {
      return .notInstalled(targetPath: candidates[0].target, targetDirInPath: isDirectoryInPath(systemDir))
    }
    return .notInstalled(targetPath: candidates[1].target, targetDirInPath: isDirectoryInPath(localDir))
  }

  func install() -> Result<CLIInstallStatus, CLIInstallError> {
    let fm = FileManager.default
    guard fm.isExecutableFile(atPath: bundledPath) else {
      return .failure(.bundledMissing)
    }
    let systemDir = normalizeDir(systemBinDir)
    let systemTarget = URL(fileURLWithPath: systemDir).appendingPathComponent("warmth").path
    let localDir = normalizeDir(URL(fileURLWithPath: homeDirectory).appendingPathComponent(".local/bin").path)
    let localTarget = URL(fileURLWithPath: localDir).appendingPathComponent("warmth").path

    let systemType = itemType(atPath: systemTarget)
    let useSystem = canWriteDirectory(systemDir) && (systemType == nil || systemType == .typeSymbolicLink)
    let targetDir = useSystem ? systemDir : localDir
    let target = useSystem ? systemTarget : localTarget

    do {
      try fm.createDirectory(atPath: targetDir, withIntermediateDirectories: true)
    } catch {
      return .failure(.failed("Couldn't create \(abbreviatePath(targetDir)): \(error.localizedDescription)"))
    }

    if let existingType = itemType(atPath: target) {
      if existingType == .typeSymbolicLink {
        do {
          try fm.removeItem(atPath: target)
        } catch {
          return .failure(.failed("Couldn't update \(abbreviatePath(target)): \(error.localizedDescription)"))
        }
      } else {
        return .failure(.existingFile(target))
      }
    }

    do {
      try fm.createSymbolicLink(atPath: target, withDestinationPath: bundledPath)
    } catch {
      return .failure(.failed("Couldn't link \(abbreviatePath(target)): \(error.localizedDescription)"))
    }

    return .success(status())
  }

  private func itemType(atPath path: String) -> FileAttributeType? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
      return nil
    }
    return attrs[.type] as? FileAttributeType
  }

  private func canWriteDirectory(_ path: String) -> Bool {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
      return false
    }
    return FileManager.default.isWritableFile(atPath: path)
  }

  private func normalizeDir(_ path: String) -> String {
    let standardized = URL(fileURLWithPath: path).standardized.path
    if standardized.count > 1 && standardized.hasSuffix("/") {
      return String(standardized.dropLast())
    }
    return standardized
  }
}
