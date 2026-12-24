import Compression
import Foundation

/// iOS'ta hazır zip açıcı yok; albümler çoğunlukla zip indiği için küçük bir okuyucu.
enum Unzip {
    enum Failure: LocalizedError {
        case unreadable, encrypted, tooLarge
        var errorDescription: String? {
            switch self {
            case .unreadable: "Zip dosyası açılamadı, bozuk ya da yarım inmiş olabilir."
            case .encrypted: "Zip dosyası şifreli."
            case .tooLarge: "Zip dosyası 4 GB’tan büyük, önce Dosyalar’da açıp klasörü seç."
            }
        }
    }

    /// `accept` olan dosyaları `folder` içine çıkarır. Zip içindeki yollar kullanılmaz, yalnızca dosya adı alınır.
    static func extract(_ zip: URL, to folder: URL, accept: (String) -> Bool) throws -> [URL] {
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        guard let end = endRecord(data) else { throw Failure.unreadable }
        let count = u16(data, end + 10)
        var entry = u32(data, end + 16)
        if entry == 0xFFFF_FFFF || count == 0xFFFF { throw Failure.tooLarge }

        var files: [URL] = []
        for number in 0..<count {
            guard entry + 46 <= data.count, u32(data, entry) == 0x0201_4B50 else { throw Failure.unreadable }
            let flags = u16(data, entry + 8), method = u16(data, entry + 10)
            let packed = u32(data, entry + 20), size = u32(data, entry + 24)
            let nameLength = u16(data, entry + 28)
            let header = u32(data, entry + 42)
            guard entry + 46 + nameLength <= data.count else { throw Failure.unreadable }
            let path = String(decoding: data[(entry + 46)..<(entry + 46 + nameLength)], as: UTF8.self)
            entry += 46 + nameLength + u16(data, entry + 30) + u16(data, entry + 32)

            let name = (path as NSString).lastPathComponent
            if path.hasSuffix("/") || path.hasPrefix("__MACOSX") || name.hasPrefix(".") || !accept(name) { continue }
            if flags & 1 != 0 { throw Failure.encrypted }
            if packed == 0xFFFF_FFFF || size == 0xFFFF_FFFF || header == 0xFFFF_FFFF { throw Failure.tooLarge }
            guard header + 30 <= data.count, u32(data, header) == 0x0403_4B50 else { throw Failure.unreadable }
            let start = header + 30 + u16(data, header + 26) + u16(data, header + 28)
            guard start + packed <= data.count else { throw Failure.unreadable }

            // Farklı klasörlerdeki aynı adlı dosyalar çakışmasın.
            let target = folder.appending(path: "\(number)")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let file = target.appending(path: name)
            try write(data, start..<(start + packed), method: method, size: size, to: file)
            files.append(file)
        }
        return files
    }

    private static func write(_ data: Data, _ range: Range<Int>, method: Int, size: Int, to file: URL) throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else { throw Failure.unreadable }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var written = 0
        func save(_ part: Data) throws {
            written += part.count
            if written > size { throw Failure.unreadable }
            try handle.write(contentsOf: part)
        }
        let step = 1 << 18
        let chunks = stride(from: range.lowerBound, to: range.upperBound, by: step).map { $0..<min($0 + step, range.upperBound) }
        switch method {
        case 0:
            for chunk in chunks { try save(data.subdata(in: chunk)) }
        case 8:
            let filter = try OutputFilter(.decompress, using: .zlib) { part in
                if let part { try save(part) }
            }
            for chunk in chunks { try filter.write(data.subdata(in: chunk)) }
            try filter.finalize()
        default:
            throw Failure.unreadable
        }
        if written != size { throw Failure.unreadable }
    }

    private static func endRecord(_ data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        var at = data.count - 22
        let limit = max(0, at - 65_535)
        while at >= limit {
            if u32(data, at) == 0x0605_4B50 { return at }
            at -= 1
        }
        return nil
    }

    private static func u16(_ data: Data, _ at: Int) -> Int {
        Int(data[data.startIndex + at]) | Int(data[data.startIndex + at + 1]) << 8
    }

    private static func u32(_ data: Data, _ at: Int) -> Int { u16(data, at) | u16(data, at + 2) << 16 }
}
