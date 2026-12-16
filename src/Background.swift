import Foundation
import Darwin

/// Started only after the user enables background delivery.
final class Background {
  private let directory: URL
  private var source: DispatchSourceRead?
  private var descriptor: Int32 = -1
  private var generation = 0
  private var identity: (dev_t, ino_t)?
  private var socketPath: String { directory.appendingPathComponent("text.sock").path }

  init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".skydive-talk")) {
    self.directory = directory
  }

  private func error(_ message: String) -> NSError {
    NSError(domain: "SkydiveBackground", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }

  func start(_ receive: @escaping (String) -> Void) throws {
    guard Thread.isMainThread else { throw error("Start background delivery on the main thread") }
    guard source == nil else { return }
    var address = sockaddr_un()
    let path = Array(socketPath.utf8)
    guard !path.contains(0), path.count < MemoryLayout.size(ofValue: address.sun_path) else {
      throw error("The local socket path is too long")
    }
    var info = stat()
    if lstat(directory.path, &info) != 0 {
      guard errno == ENOENT, mkdir(directory.path, 0o700) == 0,
            lstat(directory.path, &info) == 0 else { throw error("Cannot create the private delivery folder") }
    }
    guard info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFDIR,
          info.st_mode & 0o777 == 0o700 else { throw error("The delivery folder must be owned by you with permissions 0700") }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { bytes in bytes.copyBytes(from: path + [0]) }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else { throw error("Cannot create the local delivery socket") }
    var bound = false
    defer { if !bound { Darwin.close(fd) } }
    guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1,
          fcntl(fd, F_SETFD, FD_CLOEXEC) != -1 else { throw error("Cannot configure the local socket") }
    // Never replace a file, symlink, foreign socket, or active listener.
    if lstat(socketPath, &info) == 0 {
      guard info.st_uid == getuid(), (info.st_mode & S_IFMT) == S_IFSOCK else {
        throw error("The delivery path is occupied")
      }
      let previous = (info.st_dev, info.st_ino)
      let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
      }
      guard result == -1, errno == ECONNREFUSED else { throw error("Background delivery is already running") }
      guard lstat(socketPath, &info) == 0, info.st_uid == getuid(),
            info.st_dev == previous.0, info.st_ino == previous.1,
            unlink(socketPath) == 0 else { throw error("Cannot remove the stale local socket") }
    } else if errno != ENOENT {
      throw error("Cannot inspect the local delivery path")
    }
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard result == 0 else { throw error("Cannot bind the local delivery socket") }
    guard lstat(socketPath, &info) == 0 else { throw error("Cannot inspect the bound socket") }
    identity = (info.st_dev, info.st_ino)
    guard chmod(socketPath, 0o600) == 0 else {
      removeOwnedSocket()
      throw error("Cannot protect the local delivery socket")
    }
    descriptor = fd
    generation += 1
    let token = generation
    let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    reader.setEventHandler { [weak self] in
      guard let self = self, self.generation == token, self.descriptor == fd else { return }
      var buffer = [UInt8](repeating: 0, count: 4097)
      // Yield to the UI even if a sender floods the socket.
      for _ in 0..<32 {
        guard self.generation == token, self.descriptor == fd else { break }
        let count = recv(fd, &buffer, buffer.count, MSG_DONTWAIT)
        if count < 0 { break }
        guard count > 0, count <= 4096,
              let line = String(bytes: buffer.prefix(count), encoding: .utf8),
              line.unicodeScalars.count <= 700,
              !line.trimmingCharacters(in: .whitespaces).isEmpty,
              !line.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { continue }
        receive(line)
      }
    }
    reader.setCancelHandler { Darwin.close(fd) }
    source = reader
    bound = true
    reader.resume()
  }

  private func removeOwnedSocket() {
    guard let expected = identity else { return }
    var info = stat()
    if lstat(socketPath, &info) == 0, info.st_uid == getuid(),
       (info.st_mode & S_IFMT) == S_IFSOCK,
       info.st_dev == expected.0, info.st_ino == expected.1 { _ = unlink(socketPath) }
    identity = nil
  }

  func stop() {
    generation += 1
    descriptor = -1
    source?.cancel()
    source = nil
    removeOwnedSocket()
  }

  deinit { stop() }
}
