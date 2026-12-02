import Foundation
import Observation

/// The video in picture in picture while its player is off screen, so the
/// person can read or browse with it floating. One per library session.
///
/// When picture in picture starts, the player hands its preview here and
/// steps aside; the preview keeps playing (and moving through its list).
/// Asked back by the system, the root shows the player again with the same
/// preview (`restoring`). The system is told it worked once the video is on
/// screen again, or that it did not after `restoreTimeout` (3 s), and then the
/// video stops rather than play with nothing to show it: that happens when
/// another sheet is in the way. Closed from its window, or replaced by
/// another file opened in the preview, the floating video stops.
@MainActor @Observable final class FloatingVideo {
    /// The root's request to show a floating video's player again.
    struct Restore: Identifiable {
        let id = UUID()
        let model: FilePreviewModel
    }

    /// How long the system is kept waiting for the player to come back.
    @ObservationIgnored var restoreTimeout: Duration = .seconds(3)

    /// The preview whose video floats with no player on screen.
    private(set) var floating: FilePreviewModel?
    /// Set to show its player again; the root presents it.
    var restoring: Restore?

    @ObservationIgnored private var answer: ((Bool) -> Void)?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// Which window's root shows the request now out: the first to ask.
    /// Not observed, since it is set while a view is being drawn.
    @ObservationIgnored private var claim: (request: UUID, root: UUID)?

    func holds(_ model: FilePreviewModel) -> Bool { floating === model }

    /// The request to show the player again, for the root that claims it:
    /// the first to ask. Every other window's root gets nothing, so the
    /// player is shown in one window only (the Mac's, an iPad's).
    func restoring(for root: UUID) -> Restore? {
        guard let restoring else { return nil }
        if claim?.request != restoring.id { claim = (restoring.id, root) }
        return claim?.root == root ? restoring : nil
    }

    /// The root that shows it has let it go (the player was closed).
    func dismissRestoring(for root: UUID) {
        guard let restoring, claim?.request == restoring.id, claim?.root == root else { return }
        self.restoring = nil
    }

    /// Picture in picture has started for `model`: it is kept here, playing.
    /// One floating already is stopped.
    func float(_ model: FilePreviewModel) {
        if let other = floating, other !== model { end() }
        floating = model
    }

    /// The system asks for the player back: it is shown, and `answer` is
    /// called once, when the video is on screen or the wait runs out.
    func restore(_ model: FilePreviewModel, answer: @escaping (Bool) -> Void) {
        guard floating === model, self.answer == nil else {
            answer(false)
            return
        }
        self.answer = answer
        restoring = Restore(model: model)
        timeout = Task { [weak self] in
            guard let wait = self?.restoreTimeout else { return }
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.restoreTimedOut(model)
        }
    }

    /// The player shown again has its video on screen. Only while the
    /// system waits for it: the video view also moves between windows as the
    /// player steps aside, and that is not the player coming back.
    func shown(_ model: FilePreviewModel) {
        guard floating === model, answer != nil else { return }
        floating = nil
        reply(true)
    }

    /// Picture in picture has stopped. Not asked back first (its window was
    /// closed), the video stops.
    func stopped(_ model: FilePreviewModel, restored: Bool) {
        guard floating === model, !restored else { return }
        end()
    }

    /// Shows the player again without the system asking: the list moved on
    /// to sound alone, or to something that will not open.
    func bringBack(_ model: FilePreviewModel) {
        guard floating === model else { return }
        floating = nil
        reply(false)
        restoring = Restore(model: model)
    }

    /// Stops the floating video, and its window with it.
    func end() {
        let model = floating
        floating = nil
        if let request = restoring, request.model === model { restoring = nil }
        reply(false)
        model?.close()
    }

    /// `end` also takes back the request to show it, so a player that
    /// turns up late does not show a closed preview.
    private func restoreTimedOut(_ model: FilePreviewModel) {
        guard floating === model, answer != nil else { return }
        end()
    }

    private func reply(_ restored: Bool) {
        timeout?.cancel()
        timeout = nil
        let answer = answer
        self.answer = nil
        answer?(restored)
    }
}
