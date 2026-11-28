import Foundation
import WhisperKit

enum WhisperKitDownloader {
    static func download(variant: String, base: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await WhisperKit.download(variant: variant, downloadBase: base) { p in
            progress(p.fractionCompleted)
        }
    }
}
