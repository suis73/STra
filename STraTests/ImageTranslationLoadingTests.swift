import XCTest
@testable import STra

final class ImageTranslationLoadingTests: XCTestCase {
    func testImageTranslationLoadingAppearanceDoesNotDimOriginalImage() {
        XCTAssertEqual(InPlaceImageTranslationLoadingAppearance.backgroundOpacity, 0)
        XCTAssertLessThanOrEqual(InPlaceImageTranslationLoadingAppearance.beamHaloPeakOpacity, 0.38)
        XCTAssertLessThanOrEqual(InPlaceImageTranslationLoadingAppearance.beamCoreOpacity, 0.72)
    }

    func testImageTranslationLoadingScanBeamTravelsAcrossRegion() {
        let width: CGFloat = 240
        let start = InPlaceImageTranslationLoadingAppearance.beamCenterX(elapsed: 0, width: width)
        let middle = InPlaceImageTranslationLoadingAppearance.beamCenterX(
            elapsed: InPlaceImageTranslationLoadingAppearance.scanDuration,
            width: width
        )

        XCTAssertLessThan(start, 0)
        XCTAssertGreaterThan(middle, width)
    }
}

private func makeSolidImage(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let width = 10
    let height = 10
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for index in stride(from: 0, to: pixels.count, by: 4) {
        pixels[index] = UInt8(blue * 255)
        pixels[index + 1] = UInt8(green * 255)
        pixels[index + 2] = UInt8(red * 255)
        pixels[index + 3] = 255
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
}

private extension NSColor {
    var relativeTestLuminance: CGFloat {
        let color = usingColorSpace(.deviceRGB) ?? self
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
    }
}
