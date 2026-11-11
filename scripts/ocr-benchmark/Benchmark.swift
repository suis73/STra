import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Sample: Codable {
    let id: String
    let kind: String
    let language: String
    let group: String
    let expected: String
    let cursor: [Double]?
}

struct CandidateLine: Codable {
    let text: String
    let box: [Double]
    let characterBoxes: [[Double]]
}

struct CandidateRun: Codable {
    let id: String
    let profile: String
    let phase: String
    let milliseconds: Double
    let lines: [CandidateLine]
    let error: String?
}

struct Measurement: Codable {
    let id: String
    let profile: String
    let phase: String
    let milliseconds: Double
    let result: String
    let error: String?
    let modes: [String]
}

struct TextRow {
    let text: String
    let x: CGFloat
    let y: CGFloat
    let size: CGFloat

    init(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
        self.text = text
        self.x = x
        self.y = y
        self.size = size
    }

    func line(color: CGColor) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
    }
}

enum BenchmarkError: Error {
    case invalidArguments
    case invalidFixture(String)
    case invalidImage(String)
    case invalidTarget(String)
    case invalidCandidate(String)
}

@main
struct Benchmark {
    static let profiles: [(String, [String])] = [
        ("default", []),
        ("ordered", ["en-US", "zh-Hans", "zh-Hant", "ja-JP", "fr-FR", "ko-KR", "ru-RU"]),
    ]

    @MainActor
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else { throw BenchmarkError.invalidArguments }
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        let manifest = folder.appendingPathComponent("samples.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        switch args[1] {
        case "fixtures":
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var samples = try makeFixtures(in: folder)
            if args.count == 4 {
                let additional = URL(fileURLWithPath: args[3], isDirectory: true)
                try appendFixtures(from: additional, to: folder, samples: &samples)
            } else if args.count != 3 {
                throw BenchmarkError.invalidArguments
            }
            try encoder.encode(samples).write(to: manifest)
        case "vision", "vision-first", "vision-prewarmed":
            let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: manifest))
            let rounds = args.count > 3 ? (Int(args[3]) ?? 1) : 1
            let records = try await runVision(samples, in: folder, rounds: rounds,
                                              firstOnly: args[1] == "vision-first", prewarm: args[1] == "vision-prewarmed")
            FileHandle.standardOutput.write(try encoder.encode(records))
        case "dual", "dual-cold", "dual-gate":
            guard args.count == 4 else { throw BenchmarkError.invalidArguments }
            let payload = URL(fileURLWithPath: args[3], isDirectory: true)
            let gate = try makeDualFixtures(in: folder)
            let samples = args[1] == "dual-gate" ? gate : try JSONDecoder().decode([Sample].self, from: Data(contentsOf: manifest)) + gate
            let results = try await runDual(samples, in: folder, payload: payload, delayVision: args[1] != "dual")
            FileHandle.standardOutput.write(try encoder.encode(results))
        case "score":
            guard args.count == 4 else { throw BenchmarkError.invalidArguments }
            let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: manifest))
            let runs = try JSONDecoder().decode([CandidateRun].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))
            let records = try scoreCandidates(runs, samples: samples)
            FileHandle.standardOutput.write(try encoder.encode(records))
        default:
            throw BenchmarkError.invalidArguments
        }
    }

    struct DualMeasurement: Codable {
        let id: String
        let language: String
        let group: String
        let firstMilliseconds: Double
        let localEligible: Bool
        let visionError: String?
        let localFirst: Bool
        let corrected: Bool
        let first: String
        let final: String
    }

    @MainActor
    static func runDual(_ samples: [Sample], in folder: URL, payload: URL, delayVision: Bool) async throws -> [DualMeasurement] {
        let local = LocalOCREngine(
            libraryURL: payload.appendingPathComponent("Frameworks/libSTraLocalOCR.dylib"),
            modelURL: payload.appendingPathComponent("Resources/LocalOCR", isDirectory: true)
        )
        let vision = OCRService()
        await local.prepare()
        try await vision.waitForPreparation(preferredLanguages: []) {}
        var output: [DualMeasurement] = []
        for sample in samples {
            guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(sample.id + ".png") as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw BenchmarkError.invalidImage(sample.id)
            }
            let point = sample.cursor.map { CGPoint(x: $0[0], y: $0[1]) }
            let start = DispatchTime.now().uptimeNanoseconds
            var firstTime: Double?
            var first: String?
            var localEligible = false
            var visionError: String?
            let result = await DualOCR.run(
                timing: OCRTiming(),
                text: { $0.isEmpty ? nil : $0 },
                vision: {
                    if delayVision {
                        do { try await Task.sleep(for: .milliseconds(400)) } catch { return "" }
                    }
                    do {
                        if let point {
                            return OCRService.selectWord(from: try await vision.recognizeWords(in: image, preferredLanguages: []),
                                                         normalizedPoint: point)?.text ?? ""
                        }
                        return OCRService.recognizedText(from: try await vision.recognizeLines(in: image, preferredLanguages: []))
                    } catch {
                        visionError = String(describing: error)
                        return ""
                    }
                },
                local: {
                    let value: String?
                    if let point {
                        value = await local.recognizeWord(in: image, point: point)?.word.text
                    } else if let lines = await local.recognizeRegion(in: image) {
                        value = OCRService.recognizedText(from: lines)
                    } else {
                        value = nil
                    }
                    localEligible = value != nil
                    return value
                },
                show: { value in
                    firstTime = elapsed(start)
                    first = value
                }
            ) ?? ""
            output.append(DualMeasurement(id: sample.id, language: sample.language, group: sample.group,
                                          firstMilliseconds: firstTime ?? elapsed(start), localEligible: localEligible, visionError: visionError,
                                          localFirst: first != nil,
                                          corrected: first.map { $0 != result } ?? false, first: first ?? result, final: result))
        }
        return output
    }

    static func makeDualFixtures(in folder: URL) throws -> [Sample] {
        let cases: [(String, String, String, String?)] = [
            ("dual-mixed-ko", "ko", "The library is open today. 오늘 도서관이 열려 있습니다.", nil),
            ("dual-mixed-ru", "ru", "The library is open today. Сегодня библиотека открыта.", nil),
            ("dual-mixed-ko-word", "ko", "오늘 도서관이 열려 있습니다. The library is open today.", "도서관"),
            ("dual-mixed-ru-word", "ru", "Сегодня библиотека открыта. The library is open today.", "библиотека"),
            ("dual-lookalike-ru", "ru", "СОСНА РОСЛА РЯДОМ С ДОМОМ", "СОСНА"),
            ("dual-isolated-short", "en", "bird", "bird"),
        ]
        return try cases.map { id, language, text, word in
            let row = TextRow(text, 18, 45, 22)
            let point = try render(id, in: folder, width: 850, height: 100, rows: [row],
                                   dark: false, target: word.map { (row, $0, false) })
            return Sample(id: id, kind: word == nil ? "region" : "word", language: language,
                          group: "dual-gate", expected: word ?? text, cursor: point)
        }
    }

    static func appendFixtures(from source: URL, to destination: URL, samples: inout [Sample]) throws {
        let data = try Data(contentsOf: source.appendingPathComponent("samples.json"))
        let extra = try JSONDecoder().decode([Sample].self, from: data)
        var ids = Set(samples.map(\.id))
        for sample in extra {
            let validID = sample.id.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil
            let validCursor = sample.cursor.map { $0.count == 2 && $0.allSatisfy { (0...1).contains($0) } } ?? false
            let validKind = (sample.kind == "word" && validCursor) || (sample.kind == "region" && sample.cursor == nil)
            guard validID, validKind, ids.insert(sample.id).inserted else { throw BenchmarkError.invalidFixture(sample.id) }
            let filename = sample.id + ".png"
            let image = try Data(contentsOf: source.appendingPathComponent(filename))
            try image.write(to: destination.appendingPathComponent(filename), options: .atomic)
        }
        samples.append(contentsOf: extra)
    }

    static func makeFixtures(in folder: URL) throws -> [Sample] {
        let languageRows = [
            ("en", "A small bird landed beside the garden gate.", "bird", "The library closes at seven.", "Please return the books tomorrow."),
            ("zh-Hans", "很多人周末去图书馆借书。", "图书馆", "用户登录后可以查看审计日志。", "请在设置中启用离线词典。"),
            ("zh-Hant", "請在設定頁面調整權限管理。", "權限", "使用者登入後可以查閱記錄。", "請在星期五以前歸還書籍。"),
            ("ja", "駅の隣にある図書館へ行きます。", "図書館", "今日の会議は午後三時に始まります。", "資料を机の上に置いてください。"),
            ("fr", "Le chat observe les oiseaux près de la fenêtre.", "oiseaux", "Le train arrive à dix heures.", "La bibliothèque est fermée le dimanche."),
            ("ko", "오늘 친구와 함께 도서관에 갑니다.", "친구", "오늘 회의는 세 시에 시작합니다.", "자료를 책상 위에 놓아 주세요."),
            ("ru", "Студенты идут в библиотеку после уроков.", "библиотеку", "Поезд прибывает в десять часов.", "Библиотека закрыта в воскресенье."),
        ]
        var samples: [Sample] = []
        for (language, text, word, first, second) in languageRows {
            for (variant, size, dark) in [("standard", CGFloat(17), false), ("small-dark", CGFloat(11), true)] {
                let wordID = "\(language)-word-\(variant)"
                let row = try cursorCenteredRow(text, word: word, edge: false, size: size)
                let rows = [TextRow("REFERENCE", 13, 111, 10), row, TextRow("Status: ready", 13, 20, 11)]
                let point = try render(wordID, in: folder, width: 520, height: 140, rows: rows, dark: dark, target: (row, word, false))
                samples.append(Sample(id: wordID, kind: "word", language: language, group: variant, expected: word, cursor: point))

                let regionID = "\(language)-region-\(variant)"
                let regionRows = [TextRow(first, 12, 62, size), TextRow(second, 12, 29, size)]
                _ = try render(regionID, in: folder, width: 410, height: 85, rows: regionRows, dark: dark)
                samples.append(Sample(id: regionID, kind: "region", language: language, group: variant, expected: first + "\n" + second, cursor: nil))
            }
        }

        for (id, text, word, edge, width, height, x) in [
            ("mixed-english", "权限管理 Redis 缓存与权限设置", "Redis", false, 520, 140, CGFloat(15)),
            ("mixed-chinese", "生产环境的 MySQL 和 Redis 都是部署在哪里的呢", "部署", false, 520, 140, CGFloat(15)),
            ("near-boundary", "draft bird cloud", "bird", true, 520, 140, CGFloat(15)),
            ("clipped-at-edge", "coast bird nest", "bird", false, 282, 83, CGFloat(1)),
        ] {
            let row = width == 520
                ? try cursorCenteredRow(text, word: word, edge: edge, size: 14)
                : TextRow(text, x, CGFloat(height) / 2 - 4, 14)
            let point = try render(id, in: folder, width: width, height: height, rows: [row], dark: false, target: (row, word, edge))
            samples.append(Sample(id: id, kind: "word", language: "mixed", group: id, expected: word, cursor: point))
        }
        _ = try render("blank-cursor", in: folder, width: 520, height: 140, rows: [TextRow("One line above the pointer.", 13, 110, 14)], dark: false)
        samples.append(Sample(id: "blank-cursor", kind: "word", language: "en", group: "blank", expected: "", cursor: [0.5, 0.5]))

        let columns = [TextRow("Project overview", 20, 186, 19), TextRow("Status ready", 280, 186, 19),
                       TextRow("权限管理和审计日志", 20, 136, 16), TextRow("Library opening hours", 280, 136, 16),
                       TextRow("The train leaves at ten.", 20, 77, 16), TextRow("Le bureau est fermé.", 280, 77, 16)]
        _ = try render("wide-columns", in: folder, width: 740, height: 220, rows: columns, dark: false)
        samples.append(Sample(id: "wide-columns", kind: "region", language: "mixed", group: "columns", expected: columns.map(\.text).joined(separator: "\n"), cursor: nil))
        _ = try render("single-sentence", in: folder, width: 340, height: 51, rows: [TextRow("The train leaves at ten.", 12, 20, 15)], dark: false)
        samples.append(Sample(id: "single-sentence", kind: "region", language: "en", group: "single", expected: "The train leaves at ten.", cursor: nil))
        return samples
    }

    static func cursorCenteredRow(_ text: String, word: String, edge: Bool, size: CGFloat) throws -> TextRow {
        let row = TextRow(text, 0, 0, size)
        return TextRow(text, 260 - (try cursorOffset(in: row, word: word, edge: edge)), 70 - size * 0.28, size)
    }

    static func cursorOffset(in row: TextRow, word: String, edge: Bool) throws -> CGFloat {
        guard let range = row.text.range(of: word) else { throw BenchmarkError.invalidTarget(word) }
        let line = row.line(color: CGColor(gray: 0, alpha: 1))
        let left = CTLineGetOffsetForStringIndex(line, range.lowerBound.utf16Offset(in: row.text), nil)
        let right = CTLineGetOffsetForStringIndex(line, range.upperBound.utf16Offset(in: row.text), nil)
        return edge ? left + (right - left) * 0.15 : (left + right) / 2
    }

    static func render(
        _ id: String, in folder: URL, width: Int, height: Int, rows: [TextRow], dark: Bool,
        target: (row: TextRow, word: String, edge: Bool)? = nil
    ) throws -> [Double]? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width * 2, height: height * 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw BenchmarkError.invalidImage(id) }
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(CGColor(gray: dark ? 0.12 : 0.99, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let ink = CGColor(gray: dark ? 0.92 : 0.08, alpha: 1)
        for row in rows {
            context.textPosition = CGPoint(x: row.x, y: row.y)
            CTLineDraw(row.line(color: ink), context)
        }
        let url = folder.appendingPathComponent(id + ".png")
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw BenchmarkError.invalidImage(id)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw BenchmarkError.invalidImage(id) }

        guard let target else { return nil }
        let x = target.row.x + (try cursorOffset(in: target.row, word: target.word, edge: target.edge))
        let y = target.row.y + target.row.size * 0.28
        guard x > 0, x < CGFloat(width), y > 0, y < CGFloat(height) else { throw BenchmarkError.invalidTarget(id) }
        return [x / CGFloat(width), y / CGFloat(height)]
    }

    @MainActor
    static func runVision(_ samples: [Sample], in folder: URL, rounds: Int, firstOnly: Bool, prewarm: Bool) async throws -> [Measurement] {
        let images = try Dictionary(uniqueKeysWithValues: samples.map { sample in
            let url = folder.appendingPathComponent(sample.id + ".png")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw BenchmarkError.invalidImage(sample.id)
            }
            return (sample.id, image)
        })
        var output: [Measurement] = []
        for (profile, languages) in profiles {
            if firstOnly && profile != "default" { continue }
            if prewarm {
                let prewarmer = OCRRecognitionExecutor(accurateTimeout: 60)
                for sample in samples {
                    guard let image = images[sample.id] else { throw BenchmarkError.invalidImage(sample.id) }
                    _ = try await prewarmer.recognize(in: image, preferredLanguages: languages)
                }
                FileHandle.standardError.write(Data("Vision preflight completed for \(profile)\n".utf8))
            }
            let trace = RecognitionTrace()
            let tracedExecutor = OCRRecognitionExecutor(recognizer: { image, preferred, mode, cancellation in
                trace.append(mode.rawValue)
                return try OCRRecognitionExecutor.performRecognition(
                    image: image, preferredLanguages: preferred, mode: mode, cancellation: cancellation
                )
            })
            let service = OCRService(recognitionExecutor: tracedExecutor)
            let schedule: [(Sample, String)]
            if firstOnly {
                let id = rounds == 2 ? "en-region-standard" : "en-word-standard"
                schedule = samples.filter { $0.id == id }.map { ($0, "process-first") }
            } else {
                schedule = [(samples[0], "startup-first")] + (0..<rounds).flatMap { _ in
                    samples.map { ($0, "warm") }
                }
            }
            for (sample, phase) in schedule {
                guard let image = images[sample.id] else { throw BenchmarkError.invalidImage(sample.id) }
                trace.reset()
                let start = DispatchTime.now().uptimeNanoseconds
                do {
                    try await service.waitForPreparation(preferredLanguages: languages) {}
                    let result: String
                    if let point = sample.cursor {
                        let words = try await service.recognizeWords(in: image, preferredLanguages: languages)
                        result = OCRService.selectWord(from: words, normalizedPoint: CGPoint(x: point[0], y: point[1]))?.text ?? ""
                    } else {
                        result = OCRService.recognizedText(from: try await service.recognizeLines(in: image, preferredLanguages: languages))
                    }
                    output.append(Measurement(id: sample.id, profile: profile, phase: phase,
                                              milliseconds: elapsed(start), result: result, error: nil, modes: trace.values()))
                } catch {
                    output.append(Measurement(id: sample.id, profile: profile, phase: phase,
                                              milliseconds: elapsed(start), result: "", error: String(describing: error), modes: trace.values()))
                }
            }
        }
        return output
    }

    static func scoreCandidates(_ runs: [CandidateRun], samples: [Sample]) throws -> [Measurement] {
        let byID = Dictionary(uniqueKeysWithValues: samples.map { ($0.id, $0) })
        return try runs.map { run in
            guard let sample = byID[run.id] else { throw BenchmarkError.invalidCandidate(run.id) }
            let start = DispatchTime.now().uptimeNanoseconds
            let result: String
            if let point = sample.cursor {
                let words = run.lines.flatMap { line -> [RecognizedWord] in
                    let parent = rect(line.box)
                    let count = line.text.count
                    guard count > 0 else { return [] }
                    var searchFrom = line.text.startIndex
                    return OCRService.tokenTexts(in: line.text).compactMap { token in
                        guard let range = line.text.range(of: token, range: searchFrom..<line.text.endIndex) else { return nil }
                        searchFrom = range.upperBound
                        let lower = line.text.distance(from: line.text.startIndex, to: range.lowerBound)
                        let upper = line.text.distance(from: line.text.startIndex, to: range.upperBound)
                        let estimate = CGRect(
                            x: parent.minX + parent.width * CGFloat(lower) / CGFloat(count), y: parent.minY,
                            width: parent.width * CGFloat(upper - lower) / CGFloat(count), height: parent.height
                        )
                        // CTC column alignment supplies horizontal placement. Use the estimate when the
                        // recognizer's character boundaries cannot be mapped to the token range.
                        let box: CGRect
                        if line.characterBoxes.count == count {
                            let aligned = line.characterBoxes[lower..<upper].map(rect).reduce(CGRect.null) { $0.union($1) }
                            box = aligned.width > 0 && aligned.height > 0 ? aligned : estimate
                        } else {
                            box = estimate
                        }
                        return RecognizedWord(text: token, boundingBox: box)
                    }
                }
                result = OCRService.selectWord(from: words, normalizedPoint: CGPoint(x: point[0], y: point[1]))?.text ?? ""
            } else {
                result = OCRService.recognizedText(from: run.lines.map { RecognizedTextLine(text: $0.text, boundingBox: rect($0.box)) })
            }
            return Measurement(id: run.id, profile: run.profile, phase: run.phase,
                               milliseconds: run.milliseconds + elapsed(start), result: result, error: run.error, modes: [])
        }
    }

    static func rect(_ values: [Double]) -> CGRect {
        guard values.count == 4 else { return .null }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }

    static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }
}

nonisolated final class RecognitionTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var modes: [String] = []

    func reset() { lock.withLock { modes.removeAll() } }
    func append(_ mode: String) { lock.withLock { modes.append(mode) } }
    func values() -> [String] { lock.withLock { modes } }
}
