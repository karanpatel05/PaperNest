import Foundation

/// Wi-Fi transfer, on the device and on the computer's page. The keys are
/// the block marked "Wi-Fi transfer" in the en/fr/es `Localizable.strings`.
extension L10n {
    static var importWifi: String { tr("import.wifi") }
    static var wifiTitle: String { tr("wifi.title") }
    static var wifiOpen: String { tr("wifi.open") }
    static var wifiAddress: String { tr("wifi.address") }
    static var wifiCode: String { tr("wifi.code") }
    static var wifiCodeLabel: String { tr("wifi.codeLabel") }
    static var wifiStarting: String { tr("wifi.starting") }
    static var wifiNoNetwork: String { tr("wifi.noNetwork") }
    static var wifiFailed: String { tr("wifi.failed") }
    static var wifiNotice: String { tr("wifi.notice") }
    /// The Mac's: "this window", and any device as the other end.
    static var wifiOpenMac: String { tr("wifi.open.mac") }
    static var wifiNoticeMac: String { tr("wifi.notice.mac") }
    static func wifiWrongCodes(_ count: Int) -> String { tr("wifi.wrongCodes", count) }
    static var wifiActivity: String { tr("wifi.activity") }
    static func wifiReceived(_ name: String) -> String { tr("wifi.received", name) }
    static func wifiNotAdded(_ name: String) -> String { tr("wifi.notAdded", name) }
    static func wifiSent(_ name: String) -> String { tr("wifi.sent", name) }
    /// An upload whose name could not be used.
    static var wifiUntitled: String { tr("wifi.untitled") }

    // The computer's page.
    static var wifiWebTitle: String { tr("wifi.web.title") }
    static var wifiWebEnterCode: String { tr("wifi.web.enterCode") }
    static var wifiWebCodeLabel: String { tr("wifi.web.codeLabel") }
    static var wifiWebConnect: String { tr("wifi.web.connect") }
    static var wifiWebWrong: String { tr("wifi.web.wrong") }
    static var wifiWebLocked: String { tr("wifi.web.locked") }
    static var wifiWebUpload: String { tr("wifi.web.upload") }
    static var wifiWebChoose: String { tr("wifi.web.choose") }
    static var wifiWebDrop: String { tr("wifi.web.drop") }
    static var wifiWebSending: String { tr("wifi.web.sending") }
    static var wifiWebAdded: String { tr("wifi.web.added") }
    static var wifiWebFailed: String { tr("wifi.web.failed") }
    static var wifiWebLibrary: String { tr("wifi.web.library") }
    static var wifiWebDownload: String { tr("wifi.web.download") }
    static var wifiWebEmpty: String { tr("wifi.web.empty") }
    static var wifiWebNotice: String { tr("wifi.web.notice") }
    static var wifiWebEnded: String { tr("wifi.web.ended") }
    static var wifiWebDocument: String { tr("wifi.web.document") }
    static var wifiWebFile: String { tr("wifi.web.file") }

    // By QR code: the block marked "Transfer and web, QR transfer".
    /// Over the QR code, on the device that shares.
    static var wifiScan: String { tr("wifi.scan") }
    /// The QR code, read out.
    static var wifiQRLabel: String { tr("wifi.qrLabel") }
    /// The page's answer to a scanned link whose code is no longer the one shown.
    static var wifiWebStale: String { tr("wifi.web.stale") }
}
