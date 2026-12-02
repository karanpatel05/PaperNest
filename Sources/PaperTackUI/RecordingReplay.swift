import CoreGraphics
import Foundation
import PaperTackCore
import PaperTackRender
import PaperTackStore
import SwiftUI

/// What a recording's replay shows of the ink, and where a tap takes it.
///
/// A stroke counts as written at the moment it was saved (`modifiedAt`), and
/// the recording began at `Recording.createdAt`. So the ink written while it
/// played back is known from what is already stored. A stroke moved,
/// recoloured or partly erased since is dated by that change.
enum ReplayTiming {
    /// Ink saved after `moment` is not written yet.
    static func isWritten(_ object: PageObject, by moment: Date) -> Bool {
        object.modifiedAt <= moment
    }

    /// Where in `recording` the stroke began: its saving time, less the time
    /// its own points took, from the recording's start. Nil when the stroke
    /// was not written while the recording ran.
    static func offset(of object: PageObject, in recording: Recording) -> TimeInterval? {
        guard case .ink(let stroke) = object.payload else { return nil }
        let drawing = max(0, stroke.points.last?.time ?? 0)
        let began = object.modifiedAt.timeIntervalSince(recording.createdAt) - drawing
        let ended = object.modifiedAt.timeIntervalSince(recording.createdAt)
        guard ended >= 0, began <= recording.duration else { return nil }
        return min(max(0, began), recording.duration)
    }

    /// The stroke written during `recording` under `point` (source space),
    /// the nearest when several are: a tap within `tolerance` points of its
    /// outline, widened by half its width.
    static func stroke(at point: CGPoint, in objects: [PageObject], recording: Recording,
                       tolerance: CGFloat = 12) -> PageObject? {
        var best: (object: PageObject, distance: CGFloat)?
        for object in objects {
            guard case .ink(let stroke) = object.payload, offset(of: object, in: recording) != nil else { continue }
            let reach = tolerance + CGFloat(stroke.width) / 2
            let points = stroke.points.map { CGPoint(x: $0.x, y: $0.y) }
            let distance = zip(points, points.dropFirst()).map { Self.distance(from: point, to: $0, $1) }.min()
                ?? points.first.map { hypot($0.x - point.x, $0.y - point.y) } ?? .infinity
            if distance <= reach, distance < (best?.distance ?? .infinity) { best = (object, distance) }
        }
        return best?.object
    }

    /// From `p` to the nearest point of the segment from `a` to `b`.
    static func distance(from p: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        guard length > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

/// The page's ink while a recording plays with the notes: what was written
/// by the moment playing is drawn as it is, the rest faint, and a tap on a
/// stroke written during the recording plays from when it was written.
/// The page under it is drawn without its ink meanwhile.
struct RecordingReplayOverlay: View {
    let audio: DocumentAudio
    let page: Page
    let objects: [PageObject]
    let size: CGSize

    /// Not written yet, drawn this faint.
    static let unwrittenOpacity: CGFloat = 0.22

    var body: some View {
        let pageSize = page.geometry.pageSize
        let toView = page.geometry.sourceToPage.concatenating(
            CGAffineTransform(scaleX: size.width / pageSize.width, y: size.height / pageSize.height))
        let ink = objects.filter { if case .ink = $0.payload { true } else { false } }
        // `replayMoment` follows `playbackTime`, which the audio keeps while
        // it plays: this body is drawn again as it moves.
        let moment = audio.replayMoment ?? .distantFuture
        let written = ink.filter { ReplayTiming.isWritten($0, by: moment) }.count
        Canvas { context, _ in
            context.withCGContext { cg in
                cg.concatenate(toView)
                for object in ink {
                    guard case .ink(let stroke) = object.payload else { continue }
                    cg.saveGState()
                    if !ReplayTiming.isWritten(object, by: moment) { cg.setAlpha(Self.unwrittenOpacity) }
                    PageRenderer.drawStroke(stroke, in: cg)
                    cg.restoreGState()
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.replayInkLabel)
        .accessibilityValue(L10n.replayWritten(written, ink.count))
        .accessibilityIdentifier("recording-replay-ink")
        .contentShape(Rectangle())
        .onTapGesture { location in
            let source = location.applying(toView.inverted())
            guard let recording = audio.playingRecording,
                  let object = ReplayTiming.stroke(at: source, in: ink, recording: recording),
                  let offset = ReplayTiming.offset(of: object, in: recording) else { return }
            audio.seek(to: offset)
        }
        .frame(width: size.width, height: size.height)
    }
}
