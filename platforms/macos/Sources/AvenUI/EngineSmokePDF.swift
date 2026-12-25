import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkPDFViewer() async {
        for (path, check) in [("inline-document", "pdf-inline"), ("binary.PDF", "pdf-binary")] {
            let url = fixture.appendingPathComponent(path)
            shortcutStore.navigate(url.absoluteString)
            guard
                await waitFor(
                    {
                        guard let page = self.shortcutStore.selectedPage,
                            let pdf = page.pdfController ?? nil
                        else { return false }
                        return page.committedURL == url && pdf.documentName == "Aven two page document"
                            && pdf.pageCount == 2 && !page.loading
                    }, iterations: 150), let pdf = shortcutStore.selectedPage?.pdfController ?? nil,
                shortcutStore.downloads.items.isEmpty, shortcutStore.downloads.active.isEmpty
            else {
                let page = shortcutStore.selectedPage
                let count = (page?.pdfController ?? nil)?.pageCount ?? 0
                finish(error: "Missing inline PDF for \(path), title \(page?.title ?? "none"), pages \(count)")
                return
            }
            guard await exercisePDF(pdf) else { return }
            checks.append(check)
        }
        shortcutStore.selectedPage?.load(fixture.appendingPathComponent("attachment"))
        guard await waitFor({ self.shortcutStore.downloads.items.first?.previewURL != nil }),
            let item = shortcutStore.downloads.items.first, item.isPDF,
            let data = try? await item.pdfPreviewData()
        else {
            finish(error: "Missing verified PDF attachment")
            return
        }
        checks.append("pdf-attachment")
        // Local headless PDF checks have no key window. Exercise stacked shortcuts in the guest.
        let glances = (window.windowController as? AvenWindowController)?.glances
        var link: GlanceSession?
        if !Self.isHeadless {
            glances?.open(fixture.appendingPathComponent("next"), asQuickView: true)
            guard await waitFor({ glances?.activeSession?.contentRevealed == true }), let current = glances?.quickView
            else {
                finish(error: "Missing underlying link Quick View")
                return
            }
            link = current
        }
        shortcutStore.librarySection = .downloads
        shortcutStore.previewDownload(item)
        guard await waitFor({ self.shortcutStore.downloadPDFController?.pageCount == 2 }, iterations: 150),
            let selection = shortcutStore.downloadPDFController, selection.documentName == item.name
        else {
            finish(error: "The selected Downloads PDF did not open")
            return
        }
        if let link, glances?.activeSession != nil || glances?.quickView !== link {
            finish(error: "Link Quick View retained shortcuts behind the PDF")
            return
        }
        guard await exercisePDF(selection) else { return }
        if let link, !Self.isHeadless {
            guard shortcutStore.dismissActiveFeature(), glances?.activeSession === link else {
                finish(error: "Closing a file did not restore the covered link")
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard await sendShortcut(ShortcutBinding(" ", modifiers: 0), keyCode: 49),
                await waitFor({ self.shortcutStore.mediaLibrary.preview?.download?.id == item.id })
            else {
                finish(error: "The covered link took keyboard focus from the selected download")
                return
            }
        }
        shortcutStore.librarySection = nil
        guard await waitFor({ self.shortcutStore.downloadPDFController == nil }) else {
            finish(error: "Leaving Downloads did not close the PDF")
            return
        }
        if let link {
            guard glances?.activeSession === link else {
                finish(error: "Downloads did not restore the link Quick View")
                return
            }
            glances?.close(link.id)
        }
        checks.append("pdf-downloads")
        // Exercise the exact reveal callback without opening Finder in a hidden test.
        var failed = false
        var revealed = false
        guard
            let preview = engine.previewPDF?(
                data, name: item.name, profile: item.profile.uuidString,
                reveal: { revealed = true }, failed: { failed = true })
        else {
            finish(error: "Could not create PDF preview")
            return
        }
        preview.nativeView.frame = NSRect(x: 0, y: 0, width: 480, height: 640)
        window.contentView?.addSubview(preview.nativeView)
        let pdf = preview.pdfController
        guard await waitFor({ failed || pdf.pageCount == 2 }, iterations: 150), !failed,
            pdf.documentName == item.name, !revealed
        else {
            preview.close()
            finish(error: "PDF preview failed \(failed), pages \(pdf.pageCount), title \(pdf.documentName)")
            return
        }
        pdf.send("reveal", value: 0)
        preview.close()
        guard revealed, !failed, shortcutStore.downloads.items.count == 1 else {
            finish(error: "PDF preview failed to reveal or duplicated the attachment")
            return
        }
        checks.append("pdf-preview")
        guard let page = shortcutStore.selectedPage, let controller = page.pdfController ?? nil else {
            finish(error: "PDF page unavailable")
            return
        }
        page.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ controller.pageCount == 0 && page.title.hasPrefix("next-") }) else {
            finish(error: "PDF controls survived navigation")
            return
        }
        checks.append("pdf-exit")
        finish(error: nil)
    }

    private func exercisePDF(_ pdf: AVPDFController) async -> Bool {
        shortcutStore.performCommand(.resetZoom)
        guard await waitFor({ pdf.zoomPercent == 100 }) else {
            finish(error: "PDF reset failed at \(pdf.zoomPercent)%")
            return false
        }
        shortcutStore.performCommand(.zoomIn)
        guard await waitFor({ pdf.zoomPercent > 100 }) else {
            finish(error: "PDF zoom shortcut failed at \(pdf.zoomPercent)%")
            return false
        }
        pdf.send("zoom", value: 300)
        guard await waitFor({ pdf.zoomPercent == 300 }) else {
            finish(error: "PDF zoom failed at \(pdf.zoomPercent)%")
            return false
        }
        pdf.send("page", value: 2)
        guard await waitFor({ pdf.pageNumber == 2 }) else {
            finish(error: "PDF page change failed at \(pdf.pageNumber)")
            return false
        }
        pdf.send("fit", value: 0)
        guard await waitFor({ pdf.zoomPercent > 0 && pdf.zoomPercent < 300 }) else {
            finish(error: "PDF fit failed at \(pdf.zoomPercent)%")
            return false
        }
        return true
    }
}
