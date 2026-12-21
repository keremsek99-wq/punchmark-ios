import Foundation

/// Classic ZIP "store" records. Thumbnails already contain JPEG-compressed data.
/// Write each entry once; never retain an entire inspection's photos in memory.
final class WorkbookArchive {
    enum Failure: LocalizedError {
        case tooLarge, cannotCreate
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "This workbook is too large. Try exporting one trade or a smaller set of findings."
            case .cannotCreate: return "Could not create the workbook. Check available device storage."
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var x = UInt32(index)
        for _ in 0..<8 { x = (x >> 1) ^ (x & 1 == 1 ? 0xEDB88320 : 0) }
        return x
    }

    static func crc(_ data: Data) -> UInt32 {
        var value = UInt32.max
        for byte in data {
            let key = Int((value ^ UInt32(byte)) & 255)
            value = (value >> 8) ^ crcTable[key]
        }
        return ~value
    }

    private let file: FileHandle
    private var cursor: UInt64 = 0
    private var directory = Data()
    private var entryCount: UInt16 = 0

    private init(file: FileHandle) { self.file = file }

    static func write(to destination: URL, populate: (WorkbookArchive) throws -> Void) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".partial")
        guard fm.createFile(atPath: staging.path, contents: nil,
                            attributes: [.protectionKey: FileProtectionType.complete]) else {
            throw Failure.cannotCreate
        }
        defer { try? fm.removeItem(at: staging) }
        let handle = try FileHandle(forWritingTo: staging)
        do {
            let archive = WorkbookArchive(file: handle)
            try populate(archive)
            try archive.finish()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        try fm.moveItem(at: staging, to: destination)
    }

    private func append(_ value: Data) throws {
        guard cursor + UInt64(value.count) < UInt64(UInt32.max) else { throw Failure.tooLarge }
        try file.write(contentsOf: value)
        cursor += UInt64(value.count)
    }

    func xml(_ path: String, _ body: String) throws {
        let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        try add(path, data: Data((declaration + body).utf8))
    }

    func add(_ path: String, data: Data) throws {
        let name = Data(path.utf8)
        guard entryCount < UInt16.max - 1, name.count < Int(UInt16.max),
              data.count < Int(UInt32.max) else { throw Failure.tooLarge }
        let start = UInt32(cursor)
        var descriptor = Data()
        descriptor.short(20)             // minimum version
        descriptor.short(0x0800)         // UTF-8
        descriptor.short(0)              // stored, no DEFLATE
        descriptor.short(0)
        descriptor.short(0x0021)         // fixed DOS date, 1980-01-01
        descriptor.long(Self.crc(data))
        descriptor.long(UInt32(data.count))
        descriptor.long(UInt32(data.count))
        descriptor.short(UInt16(name.count))
        descriptor.short(0)              // no extra data

        var header = Data()
        header.long(0x04034B50)
        header.append(descriptor)
        header.append(name)
        try append(header)
        try append(data)

        directory.long(0x02014B50)
        directory.short(20)              // made by ZIP 2.0
        directory.append(descriptor)
        directory.short(0)              // comment length
        directory.short(0)              // disk
        directory.short(0)              // internal attributes
        directory.long(0)               // external attributes
        directory.long(start)
        directory.append(name)
        entryCount += 1
    }

    private func finish() throws {
        let start = UInt32(cursor)
        try append(directory)
        var end = Data()
        end.long(0x06054B50)
        end.short(0)
        end.short(0)
        end.short(entryCount)
        end.short(entryCount)
        end.long(UInt32(directory.count))
        end.long(start)
        end.short(0)
        try append(end)
    }
}

private extension Data {
    mutating func short(_ n: UInt16) {
        append(UInt8(truncatingIfNeeded: n))
        append(UInt8(truncatingIfNeeded: n >> 8))
    }
    mutating func long(_ n: UInt32) {
        short(UInt16(truncatingIfNeeded: n))
        short(UInt16(truncatingIfNeeded: n >> 16))
    }
}
