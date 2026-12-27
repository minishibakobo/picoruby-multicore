import Foundation
import ImageIO
import Vision

nonisolated(unsafe) private var held: UnsafeMutablePointer<CChar>?

private func text(in path: String) -> String? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ja-JP", "en-US"]
    request.recognitionLevel = .accurate
    do {
        try VNImageRequestHandler(cgImage: image).perform([request])
    } catch {
        return nil
    }
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
}

@_cdecl("ocr_text")
public func ocrText(_ path: UnsafePointer<CChar>) -> UnsafePointer<CChar>? {
    free(held)
    held = autoreleasepool { text(in: String(cString: path)) }.flatMap { strdup($0) }
    return UnsafePointer(held)
}
