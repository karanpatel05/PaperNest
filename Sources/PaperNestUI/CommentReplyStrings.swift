import Foundation

/// Replies on comments. Their keys are the block marked "Comment replies" in
/// the en/fr/es `Localizable.strings`; `LocalizationTests` reads this file too.
extension L10n {
    static var commentReplies: String { tr("comments.replies.title") }
    static var commentReplyAdd: String { tr("comments.replies.add") }
    static var commentReply: String { tr("comments.replies.reply") }
    static var commentReplyDelete: String { tr("comments.replies.delete") }
    static func commentReplyCount(_ count: Int) -> String { tr("comments.replies.count", count) }
    static var commentReplyLimit: String { tr("comments.replies.limit") }
    static var commentRepliesNote: String { tr("comments.replies.note") }
}
