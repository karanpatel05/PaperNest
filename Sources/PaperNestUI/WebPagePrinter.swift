#if os(macOS)
import AppKit
import PaperNestCore
import WebKit

/// A web page laid out on paper pages on the Mac, where the print system's
/// page renderer is iOS-only.
///
/// The page is switched to its print styles, then measured: where each line
/// of text and each picture lies. `PageBreaks` picks where pages end (between
/// lines; before a picture that fits on the next page). Each page's part of
/// the page is captured on its own (`WKPDFConfiguration.rect`), so a page
/// carries only its own words, and drawn onto the paper, scaled to the width
/// between the margins. The page is shown at that printed width in the
/// sheet, so the scale is the print system's own: 0.75 point a CSS pixel.
@MainActor enum WebPagePrinter {
    struct Measured {
        let width: Double
        let height: Double
        let lines: [ClosedRange<Double>]
        let blocks: [ClosedRange<Double>]
    }

    /// The page as PDF pages, or nil when it could not be measured or drawn.
    static func pdf(of webView: WKWebView, paper: CGSize, margin: CGFloat, title: String) async -> Data? {
        let shown = webView.mediaType
        webView.mediaType = "print"
        defer { webView.mediaType = shown }
        guard let page = await measure(webView), page.width > 0, page.height > 0 else { return nil }
        let scale = (paper.width - 2 * margin) / page.width
        let starts = PageBreaks.starts(contentHeight: page.height, pageHeight: (paper.height - 2 * margin) / scale,
                                       lines: page.lines, blocks: page.blocks)
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box,
                                      [kCGPDFContextTitle as String: title] as CFDictionary) else { return nil }
        for (index, start) in starts.enumerated() {
            let end = index + 1 < starts.count ? starts[index + 1] : page.height
            let configuration = WKPDFConfiguration()
            configuration.rect = CGRect(x: 0, y: start, width: page.width, height: end - start)
            guard let part = try? await webView.pdf(configuration: configuration),
                  let provider = CGDataProvider(data: part as CFData),
                  let captured = CGPDFDocument(provider)?.page(at: 1) else {
                context.closePDF()
                return nil
            }
            let partBox = captured.getBoxRect(.mediaBox)
            context.beginPDFPage(nil)
            context.saveGState()
            // Top-aligned between the margins.
            context.translateBy(x: margin, y: paper.height - margin - partBox.height * scale)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -partBox.minX, y: -partBox.minY)
            context.drawPDFPage(captured)
            context.restoreGState()
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Where the page's lines of text and pictures lie, in CSS pixels from
    /// its top, once its print styles have been laid out.
    static func measure(_ webView: WKWebView) async -> Measured? {
        // Reading where things lie lays the page out in its print styles
        // there and then; no waiting for a frame, which a page out of sight
        // never gets.
        let script = """
        const lines = [], blocks = [];
        if (document.body) {
            const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!node.textContent.trim()) continue;
                const range = document.createRange();
                range.selectNodeContents(node);
                for (const rect of range.getClientRects()) {
                    if (rect.width > 0 && rect.height > 0) lines.push([rect.top + scrollY, rect.bottom + scrollY]);
                }
            }
            for (const element of document.querySelectorAll('img, svg, canvas, video, iframe, object, embed, tr')) {
                const rect = element.getBoundingClientRect();
                if (rect.width > 0 && rect.height > 0) blocks.push([rect.top + scrollY, rect.bottom + scrollY]);
            }
        }
        const root = document.documentElement;
        return { height: Math.max(root.scrollHeight, document.body ? document.body.scrollHeight : 0), lines, blocks };
        """
        guard let result = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String: Any],
              let height = (result["height"] as? NSNumber)?.doubleValue else { return nil }
        func spans(_ key: String) -> [ClosedRange<Double>] {
            ((result[key] as? [[NSNumber]]) ?? []).compactMap { pair in
                guard pair.count == 2 else { return nil }
                let (top, bottom) = (pair[0].doubleValue, pair[1].doubleValue)
                return top <= bottom ? top...bottom : nil
            }
        }
        return Measured(width: webView.bounds.width, height: height, lines: spans("lines"), blocks: spans("blocks"))
    }
}
#endif
