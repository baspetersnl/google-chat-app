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

import Foundation

/// Page that shows an image attachment centred and scaled to fit on a transparent background,
/// so the dimmed chat shows around it. A click next to the image asks Swift to close the layer.
///
/// The attachment URL itself cannot be styled: Google serves it in a sandbox that blocks all
/// JavaScript ("Cannot execute JavaScript in this document"). This page is loaded with
/// `chat.google.com` as base URL, so the image request carries the sign-in cookies.
enum AttachmentImagePage {
    static let messageName = "gchatAttachment"
    static let baseURL = URL(string: "https://chat.google.com/")!

    /// Whether the URL is an image, from Chat's `content_type` query parameter (`image/png`).
    static func isImage(_ url: URL) -> Bool {
        let contentType = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "content_type" }?
            .value ?? ""

        return contentType.lowercased().hasPrefix("image/")
    }

    static func html(for url: URL) -> String {
        let source = url.absoluteString
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")

        return #"""
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
            html, body {
                margin: 0;
                width: 100%;
                height: 100%;
                background: transparent;
            }
            body {
                display: flex;
                align-items: center;
                justify-content: center;
                overflow: hidden;
            }
            img {
                max-width: 100%;
                max-height: 100%;
                object-fit: contain;
                border-radius: 6px;
                box-shadow: 0 12px 40px rgba(0, 0, 0, 0.5);
            }
        </style>
        </head>
        <body>
        <img src="\#(source)" alt="">
        <script>
            document.addEventListener('click', (event) => {
                if (event.target instanceof HTMLImageElement) return;
                window.webkit?.messageHandlers?.gchatAttachment?.postMessage('close');
            });
        </script>
        </body>
        </html>
        """#
    }
}
