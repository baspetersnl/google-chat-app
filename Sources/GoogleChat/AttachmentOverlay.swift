// Google Chat for macOS
// Copyright (C) 2026 Bas Peters
//
// This program is free software: you can redistribute it and/or modify it under the terms of the
// GNU General Public License as published by the Free Software Foundation, either version 3 of the
// License, or (at your option) any later version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without
// even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
// General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with this program. If not,
// see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import WebKit

/// Layer over the chat that shows an opened attachment (image, PDF, video) in its own web view.
/// The chat stays loaded underneath. It shares cookies with the chat, so attachment URLs that
/// require sign-in load as well. Closes with the close button, Escape or a click next to it.
@MainActor
final class AttachmentOverlay: NSView, WKScriptMessageHandler {
    private static let margin: CGFloat = 56

    private let url: URL
    private let webView: WKWebView
    private let downloads: DownloadManager
    private let onClose: (AttachmentOverlay) -> Void

    init(url: URL, frame: NSRect, downloads: DownloadManager, onClose: @escaping (AttachmentOverlay) -> Void) {
        self.url = url
        self.downloads = downloads
        self.onClose = onClose

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        webView = WKWebView(
            frame: frame.insetBy(dx: Self.margin, dy: Self.margin),
            configuration: configuration
        )
        webView.customUserAgent = LinkPolicy.userAgent
        webView.isInspectable = true
        webView.autoresizingMask = [.width, .height]
        // Transparent until the page draws something, so an image floats on the dimmed chat.
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear

        super.init(frame: frame)

        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        addSubview(webView)

        let closeButton = NSButton(
            image: NSImage(
                systemSymbolName: "xmark.circle.fill",
                accessibilityDescription: NSLocalizedString("Close", comment: "Button")
            )!,
            target: self,
            action: #selector(close)
        )
        closeButton.isBordered = false
        closeButton.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        closeButton.toolTip = NSLocalizedString("Close", comment: "Button")
        closeButton.frame = NSRect(x: frame.width - 46, y: frame.height - 46, width: 32, height: 32)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(closeButton)

        let downloadButton = NSButton(
            image: NSImage(
                systemSymbolName: "arrow.down.circle.fill",
                accessibilityDescription: NSLocalizedString("Download", comment: "Button")
            )!,
            target: self,
            action: #selector(download)
        )
        downloadButton.isBordered = false
        downloadButton.contentTintColor = closeButton.contentTintColor
        downloadButton.symbolConfiguration = closeButton.symbolConfiguration
        downloadButton.toolTip = NSLocalizedString("Download", comment: "Button")
        downloadButton.frame = closeButton.frame.offsetBy(dx: -40, dy: 0)
        downloadButton.autoresizingMask = [.minXMargin, .minYMargin]
        addSubview(downloadButton)

        webView.navigationDelegate = self
        webView.uiDelegate = self
        configuration.userContentController.add(self, name: AttachmentImagePage.messageName)

        NSLog("Opening attachment: \(url.absoluteString)")
        if AttachmentImagePage.isImage(url) {
            webView.loadHTMLString(AttachmentImagePage.html(for: url), baseURL: AttachmentImagePage.baseURL)
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            return
        }

        window?.makeFirstResponder(webView)
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            animator().alphaValue = 1
        }
    }

    /// A click next to the image (see `AttachmentImagePage`).
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        close()
    }

    /// Clicks on the dimmed area next to the attachment; the web view handles its own clicks.
    override func mouseDown(with event: NSEvent) {
        close()
    }

    /// Escape, also when the web view has focus: it passes keys it does not handle up the responder chain.
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            close()
        } else {
            super.keyDown(with: event)
        }
    }

    /// Saves the attachment to Downloads, like other downloads (see `DownloadManager`).
    @objc private func download() {
        webView.startDownload(using: URLRequest(url: url)) { [downloads] download in
            download.delegate = downloads
        }
    }

    @objc func close() {
        guard superview != nil else {
            return
        }

        webView.stopLoading()
        // The content controller retains its handlers; removing it breaks the cycle with this view.
        webView.configuration.userContentController.removeScriptMessageHandler(forName: AttachmentImagePage.messageName)
        onClose(self)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.removeFromSuperview()
            }
        })
    }
}

// MARK: - Navigation

extension AttachmentOverlay: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }

        // Redirects (attachment URL to googleusercontent.com) stay here; clicked links open in the browser.
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url, LinkPolicy.isWeb(url) {
            NSLog("Opened externally: \(url.absoluteString)")
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = downloads
    }

    /// A file WebKit cannot show (zip, docx) is saved to Downloads; the empty layer is not needed.
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = downloads
        NSLog("Attachment cannot be shown, downloading: \(navigationResponse.response.url?.absoluteString ?? "")")
        close()
    }
}

// MARK: - UI

extension AttachmentOverlay: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url, LinkPolicy.isWeb(url) {
            NSLog("Opened externally: \(url.absoluteString)")
            NSWorkspace.shared.open(url)
        }

        return nil
    }
}
