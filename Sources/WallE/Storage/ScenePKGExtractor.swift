import AppKit
import CoreGraphics
import Foundation

/// Unpacks Wallpaper Engine `scene.pkg` (PKGV0001..PKGV0020+) archives and converts
/// proprietary `.tex` textures (TEXV/TEXI/TEXB with raw LZ4, RGBA8888, RG88, R8, DXT1/3/5, PNG/JPEG)
/// into standard web-ready PNG/JPEG assets alongside a self-contained WebGL2 scene player.
enum ScenePKGExtractor {
    enum ExtractionError: LocalizedError {
        case invalidPKGHeader
        case truncatedData
        case missingSceneJSON

        var errorDescription: String? {
            switch self {
            case .invalidPKGHeader: return "Invalid Wallpaper Engine scene.pkg header."
            case .truncatedData: return "scene.pkg appears truncated or corrupted."
            case .missingSceneJSON: return "scene.pkg does not contain a scene.json file."
            }
        }
    }

    struct ExtractedSceneInfo {
        let entryHTMLFilename: String
        let extractedTextureCount: Int
        let hasAudio: Bool
    }

    static let playerFilename = "_walle_scene_player.html"
    static let manifestFilename = "_walle_scene_manifest.json"
    static let playerVersion = 2

    /// Extracts `scene.pkg` inside `sceneDir`, decodes `.tex` files to `.png`/`.jpg`,
    /// builds `_walle_scene_manifest.json`, and writes `_walle_scene_player.html`.
    static func extractAndPrepare(pkgURL: URL, into sceneDir: URL) throws -> ExtractedSceneInfo {
        let data = try Data(contentsOf: pkgURL, options: .mappedIfSafe)
        var reader = BinaryReader(data: data)

        guard let magic = reader.readLengthPrefixedString(),
              magic.hasPrefix("PKGV") else {
            throw ExtractionError.invalidPKGHeader
        }

        guard let entryCount = reader.readUInt32() else {
            throw ExtractionError.truncatedData
        }

        struct PKGEntry {
            let path: String
            let offset: Int
            let size: Int
        }

        var entries: [PKGEntry] = []
        entries.reserveCapacity(Int(entryCount))

        for _ in 0..<entryCount {
            guard let path = reader.readLengthPrefixedString(),
                  let offset = reader.readUInt32(),
                  let size = reader.readUInt32() else {
                throw ExtractionError.truncatedData
            }
            entries.append(PKGEntry(path: path, offset: Int(offset), size: Int(size)))
        }

        let dataStart = reader.offset
        let fm = FileManager.default
        let unpackedDir = sceneDir.appendingPathComponent("_unpacked", isDirectory: true)
        try fm.createDirectory(at: unpackedDir, withIntermediateDirectories: true)

        var decodedTextures: [String: String] = [:] // logical material/texture path -> relative web path
        var audioFiles: [String] = []
        var foundSceneJSON = false

        for entry in entries {
            let start = dataStart + entry.offset
            let end = start + entry.size
            guard start >= dataStart, end <= data.count, entry.size >= 0 else { continue }

            let cleanPath = sanitizeRelativePath(entry.path)
            guard !cleanPath.isEmpty else { continue }

            let slice = data.subdata(in: start..<end)
            let ext = URL(fileURLWithPath: cleanPath).pathExtension.lowercased()

            if cleanPath.lowercased() == "scene.json" {
                foundSceneJSON = true
            }

            if ext == "tex" {
                if let savedRelPath = decodeAndSaveTEX(slice, logicalPath: cleanPath, unpackedDir: unpackedDir) {
                    // Register lookup keys both with and without "materials/" prefix and ".tex" suffix
                    let normalized = cleanPath.lowercased()
                    decodedTextures[normalized] = savedRelPath
                    let noExt = (normalized as NSString).deletingPathExtension
                    decodedTextures[noExt] = savedRelPath
                    if noExt.hasPrefix("materials/") {
                        decodedTextures[String(noExt.dropFirst("materials/".count))] = savedRelPath
                    }
                }
            } else {
                let destURL = unpackedDir.appendingPathComponent(cleanPath)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try slice.write(to: destURL, options: .atomic)

                if ["mp3", "wav", "ogg", "m4a"].contains(ext) {
                    audioFiles.append("_unpacked/\(cleanPath)")
                }
            }
        }

        guard foundSceneJSON else {
            throw ExtractionError.missingSceneJSON
        }

        // Parse any Wallpaper Engine puppet animation files (.mdl -> MDLS/MDLA keyframes)
        let puppets = parseAllMDLPuppets(in: unpackedDir)

        // Write texture lookup, puppet animations & audio manifest for the WebGL2 player
        let manifest: [String: Any] = [
            "playerVersion": playerVersion,
            "sceneJSON": "_unpacked/scene.json",
            "textures": decodedTextures,
            "audioFiles": audioFiles,
            "puppets": puppets
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
        try manifestData.write(to: sceneDir.appendingPathComponent(manifestFilename), options: .atomic)

        // Write the self-contained WebGL2 Wallpaper Engine Scene Player HTML
        let playerHTML = ScenePlayerHTML.generate()
        try playerHTML.write(
            to: sceneDir.appendingPathComponent(playerFilename),
            atomically: true,
            encoding: .utf8
        )

        return ExtractedSceneInfo(
            entryHTMLFilename: playerFilename,
            extractedTextureCount: decodedTextures.count,
            hasAudio: !audioFiles.isEmpty
        )
    }

    /// Automatically upgrades already-imported `.scene` wallpapers on disk when player capabilities
    /// (like MDLA puppet animations) are updated—no need for the user to re-import!
    static func refreshScenePlayerIfNeeded(in sceneDir: URL) {
        let manifestURL = sceneDir.appendingPathComponent(manifestFilename)
        let unpackedDir = sceneDir.appendingPathComponent("_unpacked", isDirectory: true)
        guard FileManager.default.fileExists(atPath: manifestURL.path),
              FileManager.default.fileExists(atPath: unpackedDir.path),
              let data = try? Data(contentsOf: manifestURL),
              var manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return
        }

        let existingVersion = (manifest["playerVersion"] as? Int) ?? 1
        guard existingVersion < playerVersion else { return }

        manifest["playerVersion"] = playerVersion
        manifest["puppets"] = parseAllMDLPuppets(in: unpackedDir)

        if let updatedData = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]) {
            try? updatedData.write(to: manifestURL, options: .atomic)
        }

        let playerHTML = ScenePlayerHTML.generate()
        try? playerHTML.write(
            to: sceneDir.appendingPathComponent(playerFilename),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - Wallpaper Engine Puppet (.mdl) MDLS/MDLA Keyframe Parser

    static func parseAllMDLPuppets(in unpackedDir: URL) -> [String: Any] {
        var result: [String: Any] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: unpackedDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return result
        }

        let basePath = unpackedDir.standardizedFileURL.path
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "mdl" else { continue }
            guard let data = try? Data(contentsOf: fileURL),
                  let parsed = parseSingleMDL(data: data) else { continue }

            let fullPath = fileURL.standardizedFileURL.path
            let relPath: String
            if fullPath.hasPrefix(basePath + "/") {
                relPath = String(fullPath.dropFirst(basePath.count + 1))
            } else {
                relPath = fileURL.lastPathComponent
            }
            result[relPath.lowercased()] = parsed
        }
        return result
    }

    private static func parseSingleMDL(data: Data) -> [String: Any]? {
        guard let mdlaRange = data.range(of: Data("MDLA".utf8)) else { return nil }

        // 1. Try to extract root bone bind position (bindX, bindY) from MDLS chunk
        var bindX: Double? = nil
        var bindY: Double? = nil
        if let mdlsRange = data.range(of: Data("MDLS".utf8)), mdlsRange.lowerBound < mdlaRange.lowerBound {
            let chunk = data.subdata(in: mdlsRange.lowerBound..<mdlaRange.lowerBound)
            if let bind = findRootBindTranslation(in: chunk) {
                bindX = bind.0
                bindY = bind.1
            }
        }

        // 2. Parse MDLA chunk animations
        var r = BinaryReader(data: data, offset: mdlaRange.lowerBound)
        guard let magic = r.readNullTerminatedString(maxLen: 16), magic.hasPrefix("MDLA"),
              let _ = r.readUInt32(), // mdlaEndOffset
              let animCount = r.readUInt32(),
              animCount > 0, animCount <= 64 else {
            return nil
        }

        var animations: [String: Any] = [:]

        for _ in 0..<animCount {
            guard let animID = r.readUInt32(),
                  let _ = r.readUInt32(), // unk0
                  let name = r.readNullTerminatedString(maxLen: 256),
                  let mode = r.readNullTerminatedString(maxLen: 64),
                  let fpsRaw = r.readFloat32(),
                  let frameCountU32 = r.readUInt32(),
                  let _ = r.readUInt32(), // unk1
                  let boneCount = r.readUInt32() else {
                break
            }

            let frameCount = Int(frameCountU32)
            let fps = (fpsRaw > 0 && fpsRaw.isFinite) ? Double(fpsRaw) : 30.0
            guard frameCount > 0, frameCount <= 10000, boneCount > 0 else { break }

            var rootFrames: [[Double]] = []
            for b in 0..<Int(boneCount) {
                guard let _ = r.readUInt32(), // bone flags/unk
                      let frameByteCount = r.readUInt32(),
                      let frameBlob = r.readBytes(Int(frameByteCount)) else {
                    break
                }

                // Only extract root bone (bone 0) translation/rotation/scale deltas for layer motion
                if b == 0 {
                    let stride = Int(frameByteCount) / frameCount
                    guard stride >= 24 else { continue }
                    let floatCount = stride / 4

                    var baseX = bindX
                    var baseY = bindY

                    rootFrames.reserveCapacity(frameCount)
                    frameBlob.withUnsafeBytes { rawBuf in
                        for f in 0..<frameCount {
                            let off = f * stride
                            func rf(_ idx: Int) -> Double {
                                guard idx < floatCount, off + (idx + 1) * 4 <= frameBlob.count else { return 0 }
                                let bits = rawBuf.loadUnaligned(fromByteOffset: off + idx * 4, as: UInt32.self).littleEndian
                                let val = Float(bitPattern: bits)
                                return val.isFinite ? Double(val) : 0
                            }

                            let px = rf(0)
                            let py = rf(1)
                            let rz = rf(5)
                            let sx = floatCount >= 7 ? rf(6) : 1.0
                            let sy = floatCount >= 8 ? rf(7) : 1.0

                            if baseX == nil { baseX = px }
                            if baseY == nil { baseY = py }

                            let dx = ((px - (baseX ?? px)) * 100.0).rounded() / 100.0
                            let dy = ((py - (baseY ?? py)) * 100.0).rounded() / 100.0
                            let rot = (rz * 10000.0).rounded() / 10000.0
                            let scX = ((sx == 0 ? 1.0 : sx) * 1000.0).rounded() / 1000.0
                            let scY = ((sy == 0 ? 1.0 : sy) * 1000.0).rounded() / 1000.0

                            rootFrames.append([dx, dy, rot, scX, scY])
                        }
                    }
                }
            }

            if !rootFrames.isEmpty {
                animations[String(animID)] = [
                    "name": name,
                    "mode": mode.lowercased(),
                    "fps": fps,
                    "frames": rootFrames
                ]
            }
        }

        return animations.isEmpty ? nil : ["animations": animations]
    }

    private static func findRootBindTranslation(in chunk: Data) -> (Double, Double)? {
        guard chunk.count >= 64 else { return nil }
        return chunk.withUnsafeBytes { rawBuf -> (Double, Double)? in
            let maxOff = chunk.count - 64
            for off in 0...maxOff {
                func rf(_ idx: Int) -> Float {
                    let bits = rawBuf.loadUnaligned(fromByteOffset: off + idx * 4, as: UInt32.self).littleEndian
                    return Float(bitPattern: bits)
                }
                let m0 = rf(0), m5 = rf(5), m10 = rf(10), m15 = rf(15)
                let m1 = rf(1), m4 = rf(4), m14 = rf(14)
                if abs(m0 - 1.0) < 0.05 && abs(m5 - 1.0) < 0.05 && abs(m10 - 1.0) < 0.05 && abs(m15 - 1.0) < 0.01 &&
                   abs(m1) < 0.05 && abs(m4) < 0.05 && abs(m14) < 10.0 {
                    let tx = Double(rf(12))
                    let ty = Double(rf(13))
                    if tx.isFinite && ty.isFinite && abs(tx) < 10000 && abs(ty) < 10000 {
                        return (tx, ty)
                    }
                }
            }
            return nil
        }
    }

    // MARK: - TEX Binary Decoder (TEXV0001..0005 / TEXI0001 / TEXB0001..0004)

    private static func decodeAndSaveTEX(_ data: Data, logicalPath: String, unpackedDir: URL) -> String? {
        var r = BinaryReader(data: data)

        guard let texv = r.readNullTerminatedString(maxLen: 16), texv.hasPrefix("TEXV"),
              let texi = r.readNullTerminatedString(maxLen: 16), texi.hasPrefix("TEXI") else {
            return nil
        }

        guard let format = r.readUInt32(),
              let _ = r.readUInt32(), // flags
              let texWidth = r.readUInt32(),
              let texHeight = r.readUInt32(),
              let imgWidth = r.readUInt32(),
              let imgHeight = r.readUInt32(),
              let _ = r.readUInt32() else { // unkInt0
            return nil
        }

        guard let texb = r.readNullTerminatedString(maxLen: 16), texb.hasPrefix("TEXB") else {
            return nil
        }

        guard let _ = r.readUInt32() else { return nil } // imageCount

        var freeImageFormat: Int32 = -1
        if texb == "TEXB0003" {
            if let fif = r.readInt32() { freeImageFormat = fif }
        } else if texb == "TEXB0004" {
            if let fif = r.readInt32() { freeImageFormat = fif }
            _ = r.readUInt32() // isVideoMp4
        }

        guard let mipmapCount = r.readUInt32(), mipmapCount > 0 else { return nil }

        // Read mip 0 (highest resolution)
        if texb == "TEXB0004" {
            // TEXB0004 mip header has extra param1, param2 before width/height if version >= 4?
            // Standard TEXB0004 mip entry: width(u32), height(u32), isLZ4(u32), decompressedSize(u32), byteCount(u32)
            // (Some TEXB0004 video textures store mp4 directly)
        }

        guard let mipW = r.readUInt32(),
              let mipH = r.readUInt32() else { return nil }

        var isLZ4: UInt32 = 0
        var decompressedSize: UInt32 = 0
        if texb != "TEXB0001" {
            isLZ4 = r.readUInt32() ?? 0
            decompressedSize = r.readUInt32() ?? 0
        }

        guard let byteCount = r.readUInt32(),
              let mipRaw = r.readBytes(Int(byteCount)) else {
            return nil
        }

        let baseRelNoExt = (logicalPath as NSString).deletingPathExtension

        // 1. Check if mipRaw is already an encoded image (PNG / JPEG / GIF / WEBP) via FreeImage flag or magic bytes
        if let directExt = detectEncodedImageExtension(mipRaw, freeImageFormat: freeImageFormat) {
            let relPath = "\(baseRelNoExt).\(directExt)"
            let outURL = unpackedDir.appendingPathComponent(relPath)
            try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? mipRaw.write(to: outURL, options: .atomic)) != nil {
                return "_unpacked/\(relPath)"
            }
            return nil
        }

        // 2. Decompress LZ4 raw block if compressed
        let pixelBytes: Data
        if isLZ4 == 1 && decompressedSize > 0 {
            guard let decoded = decodeRawLZ4Block(mipRaw, expectedSize: Int(decompressedSize)) else {
                return nil
            }
            pixelBytes = decoded
        } else {
            pixelBytes = mipRaw
        }

        // Re-check magic bytes in case PNG/JPG was LZ4-wrapped
        if let directExt = detectEncodedImageExtension(pixelBytes, freeImageFormat: freeImageFormat) {
            let relPath = "\(baseRelNoExt).\(directExt)"
            let outURL = unpackedDir.appendingPathComponent(relPath)
            try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? pixelBytes.write(to: outURL, options: .atomic)) != nil {
                return "_unpacked/\(relPath)"
            }
            return nil
        }

        // 3. Decode raw / block-compressed pixel format to RGBA8888
        let width = max(Int(mipW), Int(texWidth))
        let height = max(Int(mipH), Int(texHeight))
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }

        let actualW = Int(mipW) > 0 ? Int(mipW) : width
        let actualH = Int(mipH) > 0 ? Int(mipH) : height

        guard let rgba = decodePixelsToRGBA(pixelBytes, width: actualW, height: actualH, format: format) else {
            return nil
        }

        // Crop padded power-of-two texture down to original image dimensions (iw x ih)
        let cropW = (imgWidth > 0 && Int(imgWidth) <= actualW) ? Int(imgWidth) : actualW
        let cropH = (imgHeight > 0 && Int(imgHeight) <= actualH) ? Int(imgHeight) : actualH

        guard let pngData = encodeRGBAToPNG(rgba, srcWidth: actualW, srcHeight: actualH, cropWidth: cropW, cropHeight: cropH) else {
            return nil
        }

        let relPath = "\(baseRelNoExt).png"
        let outURL = unpackedDir.appendingPathComponent(relPath)
        try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try pngData.write(to: outURL, options: .atomic)
            return "_unpacked/\(relPath)"
        } catch {
            return nil
        }
    }

    private static func detectEncodedImageExtension(_ data: Data, freeImageFormat: Int32) -> String? {
        guard data.count >= 8 else { return nil }
        let b0 = data[0], b1 = data[1], b2 = data[2], b3 = data[3]
        if b0 == 0x89 && b1 == 0x50 && b2 == 0x4E && b3 == 0x47 { return "png" }
        if b0 == 0xFF && b1 == 0xD8 && b2 == 0xFF { return "jpg" }
        if b0 == 0x47 && b1 == 0x49 && b2 == 0x46 && b3 == 0x38 { return "gif" }
        if b0 == 0x52 && b1 == 0x49 && b2 == 0x46 && b3 == 0x46 && data.count >= 12,
           data[8] == 0x57 && data[9] == 0x45 && data[10] == 0x42 && data[11] == 0x50 {
            return "webp"
        }
        if freeImageFormat == 13 { return "png" }
        if freeImageFormat == 2 { return "jpg" }
        return nil
    }

    // MARK: - Raw LZ4 Block Decompressor (exact match for Wallpaper Engine TEX mipmaps)

    private static func decodeRawLZ4Block(_ src: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= 128 * 1024 * 1024 else { return nil }
        var dst = [UInt8](repeating: 0, count: expectedSize)
        var dstPos = 0

        let ok = src.withUnsafeBytes { rawBuf -> Bool in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return false }
            let srcLen = src.count
            var srcPos = 0

            while srcPos < srcLen {
                let token = Int(ptr[srcPos])
                srcPos += 1

                // 1. Literals
                var literalLen = token >> 4
                if literalLen == 15 {
                    while srcPos < srcLen {
                        let extra = Int(ptr[srcPos])
                        srcPos += 1
                        literalLen += extra
                        if extra != 255 { break }
                    }
                }

                guard srcPos + literalLen <= srcLen, dstPos + literalLen <= expectedSize else {
                    return false
                }
                if literalLen > 0 {
                    for i in 0..<literalLen {
                        dst[dstPos + i] = ptr[srcPos + i]
                    }
                    srcPos += literalLen
                    dstPos += literalLen
                }

                // End of block check
                if srcPos >= srcLen { break }

                // 2. Match copy
                guard srcPos + 2 <= srcLen else { return false }
                let matchOffset = Int(ptr[srcPos]) | (Int(ptr[srcPos + 1]) << 8)
                srcPos += 2
                guard matchOffset > 0, matchOffset <= dstPos else { return false }

                var matchLen = (token & 0x0F) + 4
                if (token & 0x0F) == 15 {
                    while srcPos < srcLen {
                        let extra = Int(ptr[srcPos])
                        srcPos += 1
                        matchLen += extra
                        if extra != 255 { break }
                    }
                }

                guard dstPos + matchLen <= expectedSize else { return false }
                var copyFrom = dstPos - matchOffset
                for _ in 0..<matchLen {
                    dst[dstPos] = dst[copyFrom]
                    dstPos += 1
                    copyFrom += 1
                }
            }
            return true
        }

        return ok ? Data(dst) : nil
    }

    // MARK: - Pixel Format Decoders (RGBA8888, RG88, R8, DXT1, DXT3, DXT5)

    private static func decodePixelsToRGBA(_ src: Data, width: Int, height: Int, format: UInt32) -> [UInt8]? {
        let pixelCount = width * height
        switch format {
        case 0: // RGBA8888
            guard src.count >= pixelCount * 4 else { return nil }
            return Array(src.prefix(pixelCount * 4))

        case 8: // RG88 (2 bytes/px -> flow/shake/displacement masks)
            guard src.count >= pixelCount * 2 else { return nil }
            var out = [UInt8](repeating: 255, count: pixelCount * 4)
            src.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for i in 0..<pixelCount {
                    out[i * 4] = p[i * 2]
                    out[i * 4 + 1] = p[i * 2 + 1]
                    out[i * 4 + 2] = 0
                    out[i * 4 + 3] = 255
                }
            }
            return out

        case 9: // R8 (1 byte/px -> grayscale opacity mask)
            guard src.count >= pixelCount else { return nil }
            var out = [UInt8](repeating: 255, count: pixelCount * 4)
            src.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for i in 0..<pixelCount {
                    let v = p[i]
                    out[i * 4] = v
                    out[i * 4 + 1] = v
                    out[i * 4 + 2] = v
                    out[i * 4 + 3] = 255
                }
            }
            return out

        case 7: // DXT1
            return decodeDXT(src, width: width, height: height, variant: .dxt1)

        case 6: // DXT3
            return decodeDXT(src, width: width, height: height, variant: .dxt3)

        case 4: // DXT5
            return decodeDXT(src, width: width, height: height, variant: .dxt5)

        default:
            return nil
        }
    }

    private enum DXTVariant { case dxt1, dxt3, dxt5 }

    private static func decodeDXT(_ src: Data, width: Int, height: Int, variant: DXTVariant) -> [UInt8]? {
        let blockBytes = (variant == .dxt1) ? 8 : 16
        let bw = max(1, (width + 3) / 4)
        let bh = max(1, (height + 3) / 4)
        guard src.count >= bw * bh * blockBytes else { return nil }

        var out = [UInt8](repeating: 255, count: width * height * 4)

        src.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            var offset = 0

            for by in 0..<bh {
                for bx in 0..<bw {
                    var alphas = [UInt8](repeating: 255, count: 16)
                    let colorOff: Int

                    if variant == .dxt3 {
                        for i in 0..<8 {
                            let byte = p[offset + i]
                            let a0 = byte & 0x0F
                            let a1 = byte >> 4
                            alphas[i * 2] = a0 | (a0 << 4)
                            alphas[i * 2 + 1] = a1 | (a1 << 4)
                        }
                        colorOff = offset + 8
                    } else if variant == .dxt5 {
                        let a0 = Int(p[offset])
                        let a1 = Int(p[offset + 1])
                        var lut = [UInt8](repeating: 0, count: 8)
                        lut[0] = UInt8(a0)
                        lut[1] = UInt8(a1)
                        if a0 > a1 {
                            for i in 1...6 {
                                lut[i + 1] = UInt8(((7 - i) * a0 + i * a1) / 7)
                            }
                        } else {
                            for i in 1...4 {
                                lut[i + 1] = UInt8(((5 - i) * a0 + i * a1) / 5)
                            }
                            lut[6] = 0
                            lut[7] = 255
                        }
                        var bits: UInt64 = 0
                        for i in 0..<6 {
                            bits |= UInt64(p[offset + 2 + i]) << UInt64(8 * i)
                        }
                        for i in 0..<16 {
                            let code = Int((bits >> UInt64(i * 3)) & 0x7)
                            alphas[i] = lut[code]
                        }
                        colorOff = offset + 8
                    } else {
                        colorOff = offset
                    }

                    let c0 = UInt16(p[colorOff]) | (UInt16(p[colorOff + 1]) << 8)
                    let c1 = UInt16(p[colorOff + 2]) | (UInt16(p[colorOff + 3]) << 8)

                    func rgb565(_ c: UInt16) -> (Int, Int, Int) {
                        let r = Int((c >> 11) & 0x1F)
                        let g = Int((c >> 5) & 0x3F)
                        let b = Int(c & 0x1F)
                        return ((r << 3) | (r >> 2), (g << 2) | (g >> 4), (b << 3) | (b >> 2))
                    }

                    let rgb0 = rgb565(c0)
                    let rgb1 = rgb565(c1)
                    var palette: [(UInt8, UInt8, UInt8, UInt8)] = [
                        (UInt8(rgb0.0), UInt8(rgb0.1), UInt8(rgb0.2), 255),
                        (UInt8(rgb1.0), UInt8(rgb1.1), UInt8(rgb1.2), 255),
                        (0, 0, 0, 255),
                        (0, 0, 0, 255)
                    ]

                    if variant != .dxt1 || c0 > c1 {
                        palette[2] = (
                            UInt8((2 * rgb0.0 + rgb1.0) / 3),
                            UInt8((2 * rgb0.1 + rgb1.1) / 3),
                            UInt8((2 * rgb0.2 + rgb1.2) / 3),
                            255
                        )
                        palette[3] = (
                            UInt8((rgb0.0 + 2 * rgb1.0) / 3),
                            UInt8((rgb0.1 + 2 * rgb1.1) / 3),
                            UInt8((rgb0.2 + 2 * rgb1.2) / 3),
                            255
                        )
                    } else {
                        palette[2] = (
                            UInt8((rgb0.0 + rgb1.0) / 2),
                            UInt8((rgb0.1 + rgb1.1) / 2),
                            UInt8((rgb0.2 + rgb1.2) / 2),
                            255
                        )
                        palette[3] = (0, 0, 0, 0)
                    }

                    let indices = UInt32(p[colorOff + 4])
                        | (UInt32(p[colorOff + 5]) << 8)
                        | (UInt32(p[colorOff + 6]) << 16)
                        | (UInt32(p[colorOff + 7]) << 24)

                    for py in 0..<4 {
                        let y = by * 4 + py
                        if y >= height { continue }
                        for px in 0..<4 {
                            let x = bx * 4 + px
                            if x >= width { continue }
                            let idx = py * 4 + px
                            let code = Int((indices >> UInt32(idx * 2)) & 0x3)
                            let col = palette[code]
                            let dstIdx = (y * width + x) * 4
                            out[dstIdx] = col.0
                            out[dstIdx + 1] = col.1
                            out[dstIdx + 2] = col.2
                            out[dstIdx + 3] = (variant == .dxt1) ? col.3 : alphas[idx]
                        }
                    }

                    offset += blockBytes
                }
            }
        }
        return out
    }

    // MARK: - PNG Encoder

    private static func encodeRGBAToPNG(
        _ rgba: [UInt8],
        srcWidth: Int,
        srcHeight: Int,
        cropWidth: Int,
        cropHeight: Int
    ) -> Data? {
        var cropped: [UInt8]
        if cropWidth == srcWidth && cropHeight == srcHeight {
            cropped = rgba
        } else {
            cropped = [UInt8](repeating: 0, count: cropWidth * cropHeight * 4)
            let rowBytes = cropWidth * 4
            for y in 0..<cropHeight {
                let srcStart = y * srcWidth * 4
                let dstStart = y * rowBytes
                cropped[dstStart..<(dstStart + rowBytes)] = rgba[srcStart..<(srcStart + rowBytes)]
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
        let bytesPerRow = cropWidth * 4

        let data = Data(cropped)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                  width: cropWidth,
                  height: cropHeight,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    private static func sanitizeRelativePath(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/").filter { $0 != ".." && $0 != "." && !$0.isEmpty }
        return components.joined(separator: "/")
    }

    // MARK: - Binary Reader Helper

    private struct BinaryReader {
        let data: Data
        var offset: Int = 0

        mutating func readUInt32() -> UInt32? {
            guard offset + 4 <= data.count else { return nil }
            let val = data.subdata(in: offset..<(offset + 4)).withUnsafeBytes {
                $0.load(as: UInt32.self).littleEndian
            }
            offset += 4
            return val
        }

        mutating func readInt32() -> Int32? {
            guard let u = readUInt32() else { return nil }
            return Int32(bitPattern: u)
        }

        mutating func readFloat32() -> Float? {
            guard let u = readUInt32() else { return nil }
            return Float(bitPattern: u)
        }

        mutating func readBytes(_ count: Int) -> Data? {
            guard count >= 0, offset + count <= data.count else { return nil }
            let sub = data.subdata(in: offset..<(offset + count))
            offset += count
            return sub
        }

        mutating func readLengthPrefixedString() -> String? {
            guard let len = readUInt32(), len <= 4096,
                  let bytes = readBytes(Int(len)) else { return nil }
            return String(data: bytes, encoding: .utf8)
        }

        mutating func readNullTerminatedString(maxLen: Int) -> String? {
            let start = offset
            let limit = min(data.count, offset + maxLen)
            while offset < limit {
                if data[offset] == 0 {
                    let sub = data.subdata(in: start..<offset)
                    offset += 1
                    return String(data: sub, encoding: .ascii)
                }
                offset += 1
            }
            return nil
        }
    }
}
