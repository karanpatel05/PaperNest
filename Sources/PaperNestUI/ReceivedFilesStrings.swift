import Foundation

/// Words for files received from other apps. Their keys are the block marked
/// "Received files" in the en/fr/es `Localizable.strings`.
extension L10n {
    /// The folder they arrive in, named once, when it is made.
    static var receivedInbox: String { tr("received.inbox") }
}
