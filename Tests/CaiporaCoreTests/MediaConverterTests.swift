// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Edgard Mello
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import AppKit
import PDFKit
import Testing
@testable import CaiporaCore

/// The marker that keeps a PDF from being compressed twice has to be read
/// under both its names: PDFs compressed by earlier builds carry the old one.
@Suite struct MediaConverterTests {
    @Test func pdfsMarkedByEitherNameAreLeftAlone() throws {
        func marked(_ keywords: [String]) throws -> PDFDocument {
            let image = NSImage(size: NSSize(width: 20, height: 20))
            image.lockFocus()
            NSColor.white.set()
            NSRect(x: 0, y: 0, width: 20, height: 20).fill()
            image.unlockFocus()
            let document = PDFDocument()
            document.insert(try #require(PDFPage(image: image)), at: 0)
            document.documentAttributes = [PDFDocumentAttribute.keywordsAttribute: keywords]
            return document
        }
        #expect(try MediaConverter.isCompressedByCaipora(marked(["caipora-compressed"])))
        #expect(try MediaConverter.isCompressedByCaipora(marked(["reports", "forel-compressed"])))
        #expect(try !MediaConverter.isCompressedByCaipora(marked(["reports"])))
        #expect(try !MediaConverter.isCompressedByCaipora(marked([])))
    }
}
