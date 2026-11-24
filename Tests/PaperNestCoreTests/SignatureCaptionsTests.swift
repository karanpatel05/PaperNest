import CoreGraphics
import Testing
@testable import PaperNestCore

/// Where a printed name and a date go with a signature: one line each, under
/// it, on the page, and above it when the signature sits at the foot.
@Suite struct SignatureCaptionsTests {
    private let letter = CGSize(width: 612, height: 792)

    @Test func linesGoUnderTheSignatureOneEach() {
        let signature = CGRect(x: 330, y: 560, width: 200, height: 80)
        let frames = SignatureCaptions.frames(count: 2, under: signature, pageSize: letter)
        #expect(frames.count == 2)
        #expect(frames[0].minY >= signature.maxY && frames[1].minY >= frames[0].maxY - 0.001)
        #expect(frames.allSatisfy { $0.minX == 330 && $0.width == 204 }, "a third of the page at least: \(frames)")
        #expect(abs(SignatureCaptions.fontSize(for: letter) - 11.88) < 0.01)
    }

    @Test func atTheFootOfThePageTheyGoAbove() {
        let signature = CGRect(x: 400, y: 740, width: 180, height: 50)
        let frames = SignatureCaptions.frames(count: 2, under: signature, pageSize: letter)
        #expect(frames.allSatisfy { $0.maxY <= signature.minY + 0.001 }, "\(frames)")
    }

    @Test func theyStayOnThePage() {
        let wide = SignatureCaptions.frames(count: 1, under: CGRect(x: 580, y: 100, width: 20, height: 20), pageSize: letter)
        #expect(wide.allSatisfy { $0.maxX <= 612 && $0.minX >= 0 }, "\(wide)")
        #expect(SignatureCaptions.frames(count: 0, under: .zero, pageSize: letter).isEmpty)
        #expect(SignatureCaptions.fontSize(for: CGSize(width: 200, height: 300)) == 9, "never under 9 points")
    }
}
