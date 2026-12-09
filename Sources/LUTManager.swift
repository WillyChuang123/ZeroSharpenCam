import Foundation
import CoreImage

struct LUTItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let dimension: Int
    let cubeData: Data

    func makeFilter() -> CIFilter? {
        CIFilter(name: "CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": cubeData,
            "inputColorSpace": CGColorSpaceCreateDeviceRGB()
        ])
    }
}

enum LUTManager {
    /// 自動掃描 App Bundle 內所有 .cube 檔案並預先解析為記憶體資料
    static func loadAllBundleLUTs() -> [LUTItem] {
        guard let urls = Bundle.main.urls(forResourcesWithExtension: "cube", subdirectory: nil) else {
            return []
        }
        return urls
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { parseCubeFile(at: $0) }
    }

    static func parseCubeFile(at url: URL) -> LUTItem? {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var size = 0
        var cubeFloats: [Float] = []

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("TITLE") || trimmed.hasPrefix("DOMAIN") {
                continue
            }
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                size = Int(trimmed.components(separatedBy: .whitespaces).last ?? "0") ?? 0
                if size > 0 {
                    cubeFloats.reserveCapacity(size * size * size * 4)
                }
                continue
            }
            let parts = trimmed.components(separatedBy: .whitespaces).compactMap { Float($0) }
            if parts.count == 3 {
                cubeFloats.append(parts[0])
                cubeFloats.append(parts[1])
                cubeFloats.append(parts[2])
                cubeFloats.append(1.0)
            }
        }

        guard size > 0, cubeFloats.count == size * size * size * 4 else { return nil }
        let data = cubeFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        let displayName = url.deletingPathExtension().lastPathComponent
        return LUTItem(id: url.lastPathComponent, name: displayName, dimension: size, cubeData: data)
    }
}
