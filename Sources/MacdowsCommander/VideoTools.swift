import AppKit
import MacdowsCore

/// The buttons under a video: make a GIF, keep one frame, or one picture for every second.
extension MediaViewerController {
    /// Where the results of a file go: next to it, or in Downloads for a file from a server.
    private func outputFolder(_ item: ViewerItem) -> URL {
        item.localFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    /// A name nothing has yet: "film.gif", then "film 2.gif".
    static func freeName(_ stem: String, _ ext: String, in folder: URL) -> URL {
        var url = folder.appendingPathComponent(ext.isEmpty ? stem : "\(stem).\(ext)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        return url
    }

    @objc func snapshotClicked() {
        guard let url = currentURL else { return }
        let seconds = currentSeconds
        let folder = outputFolder(currentItem)
        let stem = (currentItem.name as NSString).deletingPathExtension
        let output = Self.freeName("\(stem) \(Int(seconds / 60))m\(Int(seconds) % 60)s", "png", in: folder)
        run { try await VideoExport.snapshot(of: url, at: seconds, to: output); return output }
    }

    @objc func framesClicked() {
        guard let url = currentURL else { return }
        let folder = Self.freeName((currentItem.name as NSString).deletingPathExtension + " frames", "", in: outputFolder(currentItem))
        run { [weak self] in
            try await VideoExport.frames(of: url, every: 1, into: folder) { part in
                DispatchQueue.main.async { self?.showStatus("\(Int(part * 100))%") }
            }
            return folder
        }
    }

    @objc func gifClicked() {
        guard let url = currentURL, let window else { return }
        let start = ImageEditUI.numberField(CGFloat(currentSeconds.rounded(.down)))
        let length = ImageEditUI.numberField(5)
        let fps = ImageEditUI.numberField(10)
        let width = ImageEditUI.numberField(480, width: 60)
        let alert = NSAlert()
        alert.messageText = L10n.t("video.gifTitle")
        alert.accessoryView = ImageEditUI.form([
            ImageEditUI.labeled(L10n.t("video.start"), start), ImageEditUI.labeled(L10n.t("video.length"), length),
            ImageEditUI.labeled(L10n.t("video.fps"), fps), ImageEditUI.labeled(L10n.t("video.width"), width),
        ])
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        let item = currentItem
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let folder = self.outputFolder(item)
            let output = Self.freeName((item.name as NSString).deletingPathExtension, "gif", in: folder)
            let from = max(0, start.doubleValue), span = min(60, max(0.1, length.doubleValue))
            let rate = min(30, max(1, fps.doubleValue)), side = CGFloat(min(1920, max(64, width.doubleValue)))
            self.run {
                try await VideoExport.gif(of: url, from: from, length: span, fps: rate, maxWidth: side, to: output) { part in
                    DispatchQueue.main.async { self.showStatus("GIF \(Int(part * 100))%") }
                }
                return output
            }
        }
    }

    private func run(_ work: @escaping () async throws -> URL) {
        guard !isExporting else { return NSSound.beep() }
        isExporting = true
        showStatus("…")
        exportTask = Task { @MainActor [weak self] in
            do {
                let result = try await work()
                self?.isExporting = false
                self?.showStatus(L10n.t("export.done", result.lastPathComponent))
                self?.onSaved?()
            } catch {
                self?.isExporting = false
                self?.showStatus(L10n.t("video.failed") + " " + error.localizedDescription)
            }
        }
    }
}
