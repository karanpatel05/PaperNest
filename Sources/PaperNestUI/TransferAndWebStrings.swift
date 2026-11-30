import Foundation

/// Wi-Fi Transfer and the web browser in the left sidebar and on the phone's
/// Home. The keys are the block marked "Transfer and web, QR transfer" in the
/// en/fr/es `Localizable.strings`. Wi-Fi Transfer's own name is `wifiTitle`.
extension L10n {
    /// The heading over the two on the phone's Home.
    static var transferWebTitle: String { tr("transferWeb.title") }
    static var transferWebWifiDetail: String { tr("transferWeb.wifi.detail") }
    static var transferWebBrowser: String { tr("transferWeb.browser") }
    static var transferWebBrowserDetail: String { tr("transferWeb.browser.detail") }
}
