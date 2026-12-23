import Foundation

/// A stable, platform-neutral 128-bit digest (two FNV-1a 64 passes with different offset bases)
/// over length-prefixed UTF-8 parts. Used where Android derives a value with `UUID.nameUUIDFromBytes`
/// or SHA-256 and Linux has no CryptoKit: idempotency keys of re-enqueued consent logs and the
/// content-derived TCF presentation revision. Not a security boundary.
enum StableDigest {
    static func hex(_ parts: String...) -> String { hex(parts) }

    static func hex(_ parts: [String]) -> String {
        var first: UInt64 = 0xcbf2_9ce4_8422_2325
        var second: UInt64 = 0x8422_2325_cbf2_9ce4
        func mix(_ byte: UInt8) {
            first = (first ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            second = (second ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        for part in parts {
            let bytes = Array(part.utf8)
            var count = UInt32(bytes.count).bigEndian
            withUnsafeBytes(of: &count) { $0.forEach(mix) }
            bytes.forEach(mix)
        }
        return String(format: "%016llx%016llx", first, second)
    }
}
