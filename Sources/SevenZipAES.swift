import CommonCrypto
import Foundation

/// The 7z AES coder (method 06 F1 07 01). Only the password entered in the
/// current dialog is used. CommonCrypto handles both SHA-256 and AES-CBC.
final class SevenZipAES {
    private struct Parameters: Hashable {
        let power: Int
        let salt: Data
    }

    private let password: Data
    private var keys: [Parameters: Data] = [:]
    private var budget = 1 << 24

    init(password: String) throws {
        guard let bytes = password.data(using: .utf16LittleEndian), bytes.count <= 1024 else {
            throw ExtractionError.invalid("The 7z password is too long.")
        }
        self.password = bytes
    }

    private func key(_ params: Parameters) throws -> Data {
        if let existing = keys[params] { return existing }
        guard params.power <= 22 else { throw ExtractionError.unsupportedEncryption }
        let rounds = 1 << params.power
        guard rounds <= budget else { throw ExtractionError.limit }
        budget -= rounds
        var hash = CC_SHA256_CTX()
        CC_SHA256_Init(&hash)
        // 7z specifies SHA256 of the concatenated salt, UTF-16LE password
        // and little-endian 64-bit counter for each round. Batch hash updates.
        let record = params.salt + password + Data(count: 8)
        let batch = min(1024, rounds)
        var chunk = Data()
        for _ in 0..<batch { chunk.append(record) }
        try chunk.withUnsafeMutableBytes { bytes in
            for base in stride(from: 0, to: rounds, by: batch) {
                if Task.isCancelled { throw ExtractionError.cancelled }
                for i in 0..<batch {
                    bytes.storeBytes(of: UInt64(base + i).littleEndian,
                                     toByteOffset: (i + 1) * record.count - 8, as: UInt64.self)
                }
                CC_SHA256_Update(&hash, bytes.baseAddress, CC_LONG(bytes.count))
            }
        }
        var key = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = key.withUnsafeMutableBytes { CC_SHA256_Final($0.bindMemory(to: UInt8.self).baseAddress, &hash) }
        keys[params] = key
        return key
    }

    func decode(_ source: ByteStream, properties: Data, length: Int) throws -> ByteStream {
        guard let flags = properties.first, source.length % 16 == 0,
              length <= source.length, source.length - length < 16 else { throw SevenZip.invalid }
        let extra = flags & 0xc0 != 0
        let start = extra ? 2 : 1
        guard properties.count >= start else { throw SevenZip.invalid }
        let sizes = extra ? properties[1] : 0
        let saltLength = Int((flags >> 7) + (sizes >> 4))
        let ivLength = Int(((flags >> 6) & 1) + (sizes & 15))
        guard properties.count == start + saltLength + ivLength else { throw SevenZip.invalid }
        let salt = properties.subdata(in: start..<(start + saltLength))
        let key = try key(Parameters(power: Int(flags & 63), salt: salt))
        let iv = Data(properties.suffix(ivLength)) + Data(count: 16 - ivLength)

        return ByteStream(length: length) { offset, count in
            // For a seek inside a CBC stream the preceding block is the IV.
            let first = offset - offset % 16
            let size = ((offset - first + count + 15) / 16) * 16
            let vector = first == 0 ? iv : try source.read(first - 16, 16)
            let encrypted = try source.read(first, size)
            var output = Data(count: size)
            var written = 0
            let status = output.withUnsafeMutableBytes { dest in
                encrypted.withUnsafeBytes { src in
                    vector.withUnsafeBytes { nonce in
                        key.withUnsafeBytes { k in
                            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0,
                                    k.baseAddress, k.count, nonce.baseAddress, src.baseAddress,
                                    src.count, dest.baseAddress, dest.count, &written)
                        }
                    }
                }
            }
            guard status == kCCSuccess, written == size else { throw ExtractionError.password }
            let begin = offset - first
            return output.subdata(in: begin..<(begin + count))
        }
    }
}
