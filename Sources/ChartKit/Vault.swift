import CommonCrypto
import CryptoKit
import Foundation

public final class Vault {
  private let url: URL
  private let key: SymmetricKey
  private let header: Data
  private var revision: SHA256.Digest?
  private static let magic = Data("OHF1".utf8)
  private static let limit = 16 * 1024 * 1024
  private let lockFile: FileHandle
  private let writer = NSLock()
  private init(_ url: URL, _ password: String, salt: Data) throws {
    self.url = url
    let fm = FileManager.default
    try fm.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let fd = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Issue.locked }
    lockFile = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Issue.conflict }
    header = Self.magic + salt
    var bytes = [UInt8](repeating: 0, count: 32)
    let result = password.utf8CString.withUnsafeBufferPointer { p in
      salt.withUnsafeBytes { saltBytes in
        CCKeyDerivationPBKDF(
          CCPBKDFAlgorithm(kCCPBKDF2), p.baseAddress, p.count - 1,
          saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
      }
    }
    guard result == kCCSuccess else { throw Issue.locked }
    key = SymmetricKey(data: bytes)
  }
  public static func create(_ url: URL, password: String) throws -> Vault {
    guard password.count >= 12, !FileManager.default.fileExists(atPath: url.path) else {
      throw Issue.invalid
    }
    let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    let v = try Vault(url, password, salt: salt)
    try v.save(Household())
    return v
  }
  private static func read(_ url: URL) throws -> Data {
    let f = try FileHandle(forReadingFrom: url)
    defer { try? f.close() }
    guard let data = try f.read(upToCount: limit + 1), data.count <= limit, data.count >= 48,
      data.prefix(4) == magic
    else { throw Issue.invalid }
    return data
  }
  /// Validate under the original writer lock before publishing an independent copy.
  public static func migrate(from original: URL, to destination: URL, password: String) throws -> (
    Vault, Household
  ) {
    let (old, book) = try unlock(original, password: password)
    let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    let next = try Vault(destination, password, salt: salt)
    try withExtendedLifetime(old) {
      guard !FileManager.default.fileExists(atPath: destination.path),
        try SHA256.hash(data: read(original)) == old.revision
      else { throw Issue.conflict }
      try next.save(book)
    }
    return (next, book)
  }
  public static func unlock(_ url: URL, password: String) throws -> (Vault, Household) {
    let data = try read(url)
    let v = try Vault(url, password, salt: data.subdata(in: 4..<20))
    guard try read(url) == data else { throw Issue.conflict }
    let box = try AES.GCM.SealedBox(combined: data.dropFirst(20))
    let plain = try AES.GCM.open(box, using: v.key, authenticating: v.header)
    v.revision = SHA256.hash(data: data)
    return (v, try JSONDecoder().decode(Household.self, from: plain))
  }
  public func save(_ book: Household) throws {
    writer.lock()
    defer { writer.unlock() }
    let plain = try JSONEncoder().encode(book)
    guard let sealed = try AES.GCM.seal(plain, using: key, authenticating: header).combined,
      header.count + sealed.count <= Self.limit
    else { throw Issue.limit }
    let data = header + sealed
    if let revision {
      let previous = try Self.read(url)
      guard SHA256.hash(data: previous) == revision else { throw Issue.conflict }
      try previous.write(to: url.appendingPathExtension("backup"), options: .atomic)
      try data.write(to: url, options: .atomic)
    } else {
      let staged = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
      try data.write(to: staged, options: .atomic)
      defer { try? FileManager.default.removeItem(at: staged) }
      try FileManager.default.linkItem(at: staged, to: url)
    }
    revision = SHA256.hash(data: data)
  }
}
