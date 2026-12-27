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
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import CNightshift
import Darwin
import Foundation
import os

private let log = Logger(subsystem: WarmthConstants.bundleID, category: "command")

/// Owns warmthd.lock and warmthd.sock so the existing warmth command
/// can talk to this app. Accept on a serial queue; handle on the main queue.
final class CommandListener: @unchecked Sendable {
  private static let maxClients = 8
  private static let acceptQueueKey = DispatchSpecificKey<Bool>()
  private var lockFD: Int32 = -1
  private var listenFD: Int32 = -1
  private var acceptSource: DispatchSourceRead?
  private var acceptSuspended = false
  private let acceptQueue = DispatchQueue(label: "io.github.freechie.warmth.command")
  private let clientQueue = DispatchQueue(
    label: "io.github.freechie.warmth.command.client",
    attributes: .concurrent
  )
  private var activeClients = 0
  private let state = NSLock()
  private var running = false
  private var sockPath: String?
  private var onLine: (@MainActor (String) -> String)?

  init() {
    acceptQueue.setSpecific(key: Self.acceptQueueKey, value: true)
  }

  deinit {
    stop()
  }

  /// Takes the lock, then binds the sock. False when another Warmth already holds them.
  @discardableResult
  func start(handler: @escaping @MainActor (String) -> String) -> Bool {
    stop()
    let dir = Self.supportDir()
    do {
      try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      _ = chmod(dir, S_IRWXU)
    } catch {
      log.error("command support dir failed")
      return false
    }
    guard holdLock(in: dir) else {
      log.info("command lock held; CLI keeps talking to the other process")
      return false
    }
    let path = (dir as NSString).appendingPathComponent(kWarmthSocketName)
    guard let fd = listenSocket(path: path) else {
      releaseLock()
      log.error("command socket bind failed")
      return false
    }
    let source = makeAcceptSource(fd: fd)
    state.lock()
    listenFD = fd
    sockPath = path
    onLine = handler
    running = true
    acceptSource = source
    acceptSuspended = false
    state.unlock()
    source.resume()
    log.info("listening on warmthd.sock")
    return true
  }

  func stop() {
    state.lock()
    running = false
    onLine = nil
    let source = acceptSource
    acceptSource = nil
    let wasSuspended = acceptSuspended
    acceptSuspended = false
    let fd = listenFD
    listenFD = -1
    let path = sockPath
    sockPath = nil
    let heldLockFD = lockFD
    lockFD = -1
    state.unlock()
    if let source {
      let onAcceptQueue = DispatchQueue.getSpecific(key: Self.acceptQueueKey) == true
      let done = onAcceptQueue ? nil : DispatchSemaphore(value: 0)
      source.setCancelHandler {
        shutdown(fd, SHUT_RDWR)
        close(fd)
        if let path {
          unlink(path)
        }
        if heldLockFD >= 0 {
          close(heldLockFD)
        }
        done?.signal()
      }
      if wasSuspended {
        source.resume()
      }
      source.cancel()
      done?.wait()
      return
    }
    if fd >= 0 {
      shutdown(fd, SHUT_RDWR)
      close(fd)
    }
    if let path {
      unlink(path)
    }
    if heldLockFD >= 0 {
      close(heldLockFD)
    }
  }

  private static func supportDir() -> String {
    warmthSupportDir()
  }

  private func holdLock(in dir: String) -> Bool {
    let path = (dir as NSString).appendingPathComponent(kWarmthLockName)
    let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { return false }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
      close(fd)
      return false
    }
    state.lock()
    lockFD = fd
    state.unlock()
    return true
  }

  private func releaseLock() {
    state.lock()
    let fd = lockFD
    lockFD = -1
    state.unlock()
    if fd >= 0 {
      close(fd)
    }
  }

  private static func makeUnixAddress(path: String) -> sockaddr_un? {
    var addr = sockaddr_un()
    let cap = MemoryLayout.size(ofValue: addr.sun_path)
    guard path.utf8.count < cap else { return nil }
    addr.sun_family = sa_family_t(AF_UNIX)
    path.withCString { src in
      withUnsafeMutablePointer(to: &addr.sun_path) { dst in
        dst.withMemoryRebound(to: CChar.self, capacity: cap) { buf in
          _ = strncpy(buf, src, cap - 1)
        }
      }
    }
    return addr
  }

  private func listenSocket(path: String) -> Int32? {
    guard var addr = Self.makeUnixAddress(path: path) else { return nil }
    if Self.daemonAlreadyRunning(path: path) { return nil }
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
      _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, len)
      }
    }
    if bound < 0 {
      close(fd)
      return nil
    }
    if chmod(path, S_IRUSR | S_IWUSR) < 0 || listen(fd, 4) < 0 {
      close(fd)
      unlink(path)
      return nil
    }
    return fd
  }

  private static func daemonAlreadyRunning(path: String) -> Bool {
    guard var addr = makeUnixAddress(path: path) else { return false }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    defer { close(fd) }
    let len = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, len) == 0
      }
    }
  }

  private func makeAcceptSource(fd: Int32) -> DispatchSourceRead {
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
    source.setEventHandler { [weak self] in
      guard let self else { return }
      while true {
        self.state.lock()
        let active = self.running
        self.state.unlock()
        guard active else { return }
        let client = accept(fd, nil, nil)
        if client < 0 {
          if errno == EINTR || errno == ECONNABORTED { continue }
          if errno == EAGAIN || errno == EWOULDBLOCK { return }
          let err = errno
          log.error("accept failed: errno \(err, privacy: .public)")
          if err == EBADF || err == EINVAL {
            self.stop()
          } else if err == EMFILE || err == ENFILE {
            self.state.lock()
            let shouldSuspend = self.running && self.acceptSource === source && !self.acceptSuspended
            if shouldSuspend {
              self.acceptSuspended = true
            }
            self.state.unlock()
            if shouldSuspend {
              source.suspend()
              self.acceptQueue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                guard let self else { return }
                self.state.lock()
                let shouldResume = self.running && self.acceptSource === source && self.acceptSuspended
                if shouldResume {
                  self.acceptSuspended = false
                }
                self.state.unlock()
                if shouldResume {
                  source.resume()
                }
              }
            }
          }
          return
        }
        _ = fcntl(client, F_SETFD, FD_CLOEXEC)
        self.state.lock()
        let stillActive = self.running
        let canAccept = stillActive && self.activeClients < Self.maxClients
        if canAccept {
          self.activeClients += 1
        }
        self.state.unlock()
        guard canAccept else {
          close(client)
          if !stillActive { return }
          continue
        }
        self.clientQueue.async { [weak self] in
          guard let self else {
            close(client)
            return
          }
          defer {
            self.state.lock()
            self.activeClients -= 1
            self.state.unlock()
          }
          self.serve(client: client)
        }
      }
    }
    source.setCancelHandler {
      shutdown(fd, SHUT_RDWR)
      close(fd)
    }
    return source
  }

  private func serve(client: Int32) {
    defer { close(client) }
    guard configureAndAuthClient(client) else { return }
    guard let raw = readCommandLine(from: client) else { return }
    state.lock()
    let active = running
    state.unlock()
    guard active else { return }
    let replyBody: String = DispatchQueue.main.sync {
      MainActor.assumeIsolated {
        self.state.lock()
        let handler = self.onLine
        self.state.unlock()
        return handler?(raw) ?? "failed"
      }
    }
    writeReply(replyBody, to: client)
  }

  private func configureAndAuthClient(_ client: Int32) -> Bool {
    let flags = fcntl(client, F_GETFL, 0)
    if flags >= 0, (flags & O_NONBLOCK) != 0 {
      guard fcntl(client, F_SETFL, flags & ~O_NONBLOCK) == 0 else { return false }
    }
    var one: Int32 = 1
    guard setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
      return false
    }
    var tv = timeval(tv_sec: 2, tv_usec: 0)
    _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var peer: uid_t = 0
    var gid: gid_t = 0
    return getpeereid(client, &peer, &gid) == 0 && peer == getuid()
  }

  private func readCommandLine(from client: Int32) -> String? {
    var buf = [CChar](repeating: 0, count: 128)
    var used = 0
    var nlIndex: Int?
    let deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
    while used < buf.count - 1 {
      let now = DispatchTime.now().uptimeNanoseconds
      guard now < deadline else { return nil }
      let remUs = max(1, Int((deadline - now) / 1_000))
      var rem = timeval(tv_sec: remUs / 1_000_000, tv_usec: Int32(remUs % 1_000_000))
      _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &rem, socklen_t(MemoryLayout<timeval>.size))
      let n = buf.withUnsafeMutableBufferPointer { ptr -> Int in
        guard let base = ptr.baseAddress else { return -1 }
        return read(client, base + used, ptr.count - 1 - used)
      }
      if n < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if n == 0 { break }
      let prev = used
      used += n
      if let found = buf[prev..<used].firstIndex(of: Int8(UInt8(ascii: "\n"))) {
        nlIndex = found
        break
      }
    }
    guard used > 0 else { return nil }
    buf[used] = 0
    guard let nl = nlIndex, nl > 0, !buf[0..<nl].contains(0) else {
      _ = "failed\n".withCString { write(client, $0, 7) }
      return nil
    }
    return String(decoding: buf[0..<nl].map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  private func writeReply(_ body: String, to client: Int32) {
    let bytes = Array((body + "\n").utf8)
    let writeDeadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
    var written = 0
    bytes.withUnsafeBufferPointer { ptr in
      guard let base = ptr.baseAddress else { return }
      while written < ptr.count {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < writeDeadline else { break }
        let remUs = max(1, Int((writeDeadline - now) / 1_000))
        var rem = timeval(tv_sec: remUs / 1_000_000, tv_usec: Int32(remUs % 1_000_000))
        _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &rem, socklen_t(MemoryLayout<timeval>.size))
        let n = write(client, base + written, ptr.count - written)
        if n <= 0 {
          if n < 0 && errno == EINTR { continue }
          break
        }
        written += n
      }
    }
  }
}
