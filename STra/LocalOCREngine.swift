import CoreGraphics
import Darwin
import Foundation
import NaturalLanguage

nonisolated struct LocalOCRLine: Decodable, Sendable {
    let text: String
    let box: [Double]
    let characterBoxes: [[Double]]
    let script: String
    let scriptConfidence: Double
    let confidence: Double

    var bounds: CGRect { Self.rectangle(box) }

    var canPresent: Bool {
        guard ["Latin", "Han", "Japanese", "Hiragana", "Katakana"].contains(script),
              scriptConfidence >= 5, confidence >= 0.8,
              text.filter(\.isLetter).count >= 12, !bounds.isEmpty,
              characterBoxes.count == text.count,
              characterBoxes.allSatisfy({ !Self.rectangle($0).isEmpty }) else { return false }
        let written = text.filter(\.isLetter)
        if written.range(of: #"[^\p{Latin}\p{Han}\p{Hiragana}\p{Katakana}\p{Mark}]"#, options: .regularExpression) != nil { return false }
        let containsLatin = written.range(of: #"\p{Latin}"#, options: .regularExpression) != nil
        let containsEastAsian = written.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
        if containsLatin == containsEastAsian || containsLatin != (script == "Latin") { return false }
        if let language = NLLanguageRecognizer.dominantLanguage(for: text),
           !LocalOCRLanguageCoverage.supports(language.rawValue) {
            return false
        }
        return true
    }

    var words: [RecognizedWord] {
        guard canPresent else { return [] }
        return OCRService.tokenRanges(in: text).compactMap { range in
            let lower = text.distance(from: text.startIndex, to: range.lowerBound)
            let upper = text.distance(from: text.startIndex, to: range.upperBound)
            let boxes = characterBoxes[lower..<upper].map(Self.rectangle)
            guard boxes.allSatisfy({ !$0.isEmpty }) else { return nil }
            let bounds = boxes.reduce(CGRect.null) { $0.union($1) }
            return RecognizedWord(text: String(text[range]), boundingBox: bounds,
                                  context: .init(line: text, range: range))
        }
    }

    private static func rectangle(_ values: [Double]) -> CGRect {
        guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { return .zero }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}

nonisolated enum LocalOCRLanguageCoverage {
    private static let languages: Set<String> = [
        "zh", "en", "ja", "af", "az", "bs", "ca", "cs", "cy", "da", "de", "es", "et", "eu", "fi", "fr",
        "ga", "gl", "hr", "hu", "id", "is", "it", "ku", "la", "lb", "lt", "lv", "mi", "ms", "mt", "nl",
        "no", "oc", "pl", "pt", "qu", "rm", "ro", "sk", "sl", "sq", "sv", "sw", "tl", "tr", "uz", "vi",
    ]

    static func supports(_ identifier: String) -> Bool {
        let language = Locale.Language(identifier: identifier)
        let code = language.languageCode?.identifier ?? identifier
        let script = language.script?.identifier
        if code == "sr" { return script == "Latn" }
        if code == "zh" { return script == "Hans" || script == "Hant" || script == nil }
        if code == "ja" { return script == "Jpan" || script == nil }
        return languages.contains(code) && (script == "Latn" || script == nil)
    }
}

actor LocalOCREngine {
    private let libraryURL: URL?
    private let modelURL: URL?
    private var initialization: Task<NativeOCR?, Never>?
    private var busy = false

    init(
        libraryURL: URL? = Bundle.main.privateFrameworksURL?.appendingPathComponent("libSTraLocalOCR.dylib"),
        modelURL: URL? = Bundle.main.resourceURL?.appendingPathComponent("LocalOCR", isDirectory: true)
    ) {
        self.libraryURL = libraryURL
        self.modelURL = modelURL
    }

    func prepare() async {
        if let sample = try? OCRService.preparationImage(language: "en") {
            _ = await recognize(sample, point: nil)
        }
    }

    func recognizeWord(in image: CGImage, point: CGPoint) async -> (word: RecognizedWord, boxes: [CGRect])? {
        guard let lines = await eligibleLines(in: image, point: point) else { return nil }
        let words = lines.flatMap(\.words)
        guard let word = OCRService.selectWord(from: words, normalizedPoint: point) else { return nil }
        return (word, words.map(\.boundingBox))
    }

    func recognizeRegion(in image: CGImage) async -> [RecognizedTextLine]? {
        await eligibleLines(in: image, point: nil)?.map {
            RecognizedTextLine(text: $0.text, boundingBox: $0.bounds)
        }
    }

    private func eligibleLines(in image: CGImage, point: CGPoint?) async -> [LocalOCRLine]? {
        guard let lines = await recognize(image, point: point), !lines.isEmpty,
              lines.allSatisfy(\.canPresent) else { return nil }
        return lines
    }

    private func recognize(_ image: CGImage, point: CGPoint?) async -> [LocalOCRLine]? {
        guard !busy, !Task.isCancelled else { return nil }
        busy = true
        defer { busy = false }
        guard let native = await engine(), !Task.isCancelled else { return nil }
        let result = await Task.detached(priority: .userInitiated) {
            native.recognize(image, point: point)
        }.value
        return Task.isCancelled ? nil : result
    }

    private func engine() async -> NativeOCR? {
        if let initialization { return await initialization.value }
        guard let libraryURL, let modelURL else { return nil }
        let task = Task.detached(priority: .utility) {
            NativeOCR(libraryURL: libraryURL, modelURL: modelURL)
        }
        initialization = task
        return await task.value
    }
}

// The actor grants one recognition at a time and retains the handle until the native call exits.
nonisolated private final class NativeOCR: @unchecked Sendable {
    private typealias Create = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
    private typealias Destroy = @convention(c) (UnsafeMutableRawPointer) -> Void
    private typealias Run = @convention(c) (
        UnsafeMutableRawPointer, UnsafePointer<UInt8>, Int32, Int32, Double, Double
    ) -> UnsafeMutablePointer<CChar>?
    private typealias Free = @convention(c) (UnsafeMutablePointer<CChar>) -> Void

    private let library: UnsafeMutableRawPointer
    private let engine: UnsafeMutableRawPointer
    private let destroy: Destroy
    private let run: Run
    private let free: Free

    init?(libraryURL: URL, modelURL: URL) {
        guard let library = dlopen(libraryURL.path, RTLD_NOW | RTLD_LOCAL) else { return nil }
        guard let create = dlsym(library, "stra_ocr_create"),
              let destroy = dlsym(library, "stra_ocr_destroy"),
              let run = dlsym(library, "stra_ocr_run"),
              let free = dlsym(library, "stra_ocr_free"),
              let engine = modelURL.path.withCString(unsafeBitCast(create, to: Create.self)) else {
            dlclose(library)
            return nil
        }
        self.library = library
        self.engine = engine
        self.destroy = unsafeBitCast(destroy, to: Destroy.self)
        self.run = unsafeBitCast(run, to: Run.self)
        self.free = unsafeBitCast(free, to: Free.self)
    }

    deinit {
        destroy(engine)
        dlclose(library)
    }

    func recognize(_ image: CGImage, point: CGPoint?) -> [LocalOCRLine]? {
        guard image.width > 0, image.height > 0, image.width <= 12_000, image.height <= 12_000,
              image.width * image.height <= 40_000_000,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: color,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ), let pixels = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let result = run(engine, pixels.assumingMemoryBound(to: UInt8.self), Int32(image.width), Int32(image.height),
                               Double(point?.x ?? -1), Double(point?.y ?? -1)) else { return nil }
        defer { free(result) }
        return try? JSONDecoder().decode([LocalOCRLine].self, from: Data(String(cString: result).utf8))
    }
}
