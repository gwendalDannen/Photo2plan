import Foundation

/// Lecture directe d'une archive USDZ (zip non compressé, aligné sur 64 octets).
///
/// Object Capture écrit la texture dans le paquet USDZ (`baked_mesh_…_tex0.png`)
/// mais les références USD ne se résolvent pas toujours via SceneKit ou ModelIO.
/// Lire l'archive évite cette couche et donne la texture réellement produite.
public enum USDZArchive {
    public struct Entry: Sendable {
        public let name: String
        public let compressedSize: Int
        public let uncompressedSize: Int
        public let compressionMethod: UInt16
        public let localHeaderOffset: Int
    }

    /// Liste les entrées de l'archive.
    public static func entries(in url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let endOfCentralDirectory = findEndOfCentralDirectory(in: data) else { return [] }

        let entryCount = Int(readUInt16(data, at: endOfCentralDirectory + 10))
        var offset = Int(readUInt32(data, at: endOfCentralDirectory + 16))
        guard entryCount > 0, offset > 0, offset < data.count else { return [] }

        var result: [Entry] = []
        result.reserveCapacity(entryCount)
        for _ in 0..<entryCount {
            guard offset + 46 <= data.count, readUInt32(data, at: offset) == 0x0201_4B50 else { break }
            let method = readUInt16(data, at: offset + 10)
            let compressed = Int(readUInt32(data, at: offset + 20))
            let uncompressed = Int(readUInt32(data, at: offset + 24))
            let nameLength = Int(readUInt16(data, at: offset + 28))
            let extraLength = Int(readUInt16(data, at: offset + 30))
            let commentLength = Int(readUInt16(data, at: offset + 32))
            let localOffset = Int(readUInt32(data, at: offset + 42))
            guard offset + 46 + nameLength <= data.count else { break }
            let nameData = data[(offset + 46)..<(offset + 46 + nameLength)]
            let name = String(decoding: nameData, as: UTF8.self)
            result.append(
                Entry(
                    name: name,
                    compressedSize: compressed,
                    uncompressedSize: uncompressed,
                    compressionMethod: method,
                    localHeaderOffset: localOffset
                )
            )
            offset += 46 + nameLength + extraLength + commentLength
        }
        return result
    }

    /// Contenu brut d'une entrée stockée sans compression.
    public static func data(of entry: Entry, in url: URL) -> Data? {
        guard entry.compressionMethod == 0,
              let fileData = try? Data(contentsOf: url) else { return nil }

        let headerOffset = entry.localHeaderOffset
        guard headerOffset + 30 <= fileData.count,
              readUInt32(fileData, at: headerOffset) == 0x0403_4B50 else { return nil }
        let nameLength = Int(readUInt16(fileData, at: headerOffset + 26))
        let extraLength = Int(readUInt16(fileData, at: headerOffset + 28))
        let start = headerOffset + 30 + nameLength + extraLength
        let end = start + entry.compressedSize
        guard start >= 0, end <= fileData.count, start < end else { return nil }
        return fileData.subdata(in: start..<end)
    }

    /// Texture diffuse du modèle : l'entrée `_tex0.png` de préférence, puis la
    /// première image qui n'est ni une normale ni une occlusion.
    public static func diffuseTexture(in url: URL) -> Data? {
        let all = entries(in: url)
        guard !all.isEmpty else { return nil }

        let candidates = all.filter { $0.name.lowercased().hasSuffix(".png") }
        let preferred = candidates.first { $0.name.lowercased().contains("_tex") }
            ?? candidates.first {
                let name = $0.name.lowercased()
                return !name.contains("_norm") && !name.contains("_ao")
            }
        guard let preferred else { return nil }
        return data(of: preferred, in: url)
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        let signature: UInt32 = 0x0605_4B50
        let minimumSize = 22
        guard data.count >= minimumSize else { return nil }
        let searchStart = max(0, data.count - 65_557)
        var index = data.count - minimumSize
        while index >= searchStart {
            if readUInt32(data, at: index) == signature {
                return index
            }
            index -= 1
        }
        return nil
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        let start = data.startIndex + offset
        return UInt16(data[start]) | (UInt16(data[start + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let start = data.startIndex + offset
        return UInt32(data[start])
            | (UInt32(data[start + 1]) << 8)
            | (UInt32(data[start + 2]) << 16)
            | (UInt32(data[start + 3]) << 24)
    }
}
