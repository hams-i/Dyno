import AppKit
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

@main
struct RegressionChecks {
    @MainActor static func main() async throws {
        let root = DynoDataStore.rootDirectory
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var checks = 0
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            checks += 1
        }

        // Axis locking: first-event jitter, vertical lock, momentum, diagonal and wheel input.
        var gesture = TabScrollGesture()
        check(gesture.handle(dx: 1.5, dy: 0.1, phase: .began, momentum: [], time: 0) == .pass, "Jitter moved page")
        check(gesture.handle(dx: 0.5, dy: 4, phase: .changed, momentum: [], time: 0) == .pass, "Vertical input moved page")
        check(gesture.handle(dx: 15, dy: 0, phase: .changed, momentum: [], time: 0) == .pass, "Vertical lock lost")
        check(gesture.handle(dx: 0, dy: 0, phase: .ended, momentum: [], time: 0) == .pass, "Vertical end consumed")
        check(gesture.handle(dx: 10, dy: 0, phase: [], momentum: .changed, time: 0) == .pass, "Vertical momentum moved page")
        check(gesture.handle(dx: -10, dy: 0.2, phase: .began, momentum: [], time: 1) == .change(-10), "Horizontal begin discarded")
        check(gesture.handle(dx: -7, dy: 12, phase: .changed, momentum: [], time: 1) == .change(-7), "Horizontal lock lost")
        check(gesture.handle(dx: 0, dy: 0, phase: .ended, momentum: [], time: 1) == .end, "No page snap")
        check(gesture.handle(dx: -8, dy: 0, phase: [], momentum: .began, time: 1) == .consume, "Momentum stepped twice")
        check(gesture.handle(dx: 4, dy: 7, phase: .began, momentum: [], time: 2) == .pass, "Diagonal scroll moved page")
        check(gesture.handle(dx: 1, dy: 12, phase: [], momentum: [], time: 3) == .pass, "Vertical wheel moved page")
        check(gesture.handle(dx: -12, dy: 0, phase: [], momentum: [], time: 3) == .step(1), "Horizontal wheel failed")
        check(gesture.handle(dx: -12, dy: 0, phase: [], momentum: [], time: 3.1) == .consume, "Wheel debounce failed")

        // Model transitions: all three scrolling tabs enlarge and reset on every exit.
        let model = AppModel()
        model.forceExpandedForLaunch()
        model.selectedTab = .clipboard
        model.toggleTabHeight()
        check(model.expandedPanelSize.height == 568, "Clipboard did not grow 300 px")
        model.toggleTabHeight()
        check(model.expandedPanelSize.height == 268, "Corner did not shrink clipboard")
        model.toggleTabHeight()
        for tab in IslandTab.allCases where tab != .clipboard {
            model.selectedTab = tab
            check(model.expandedPanelSize.height == 268, "Height leaked into \(tab)")
            model.toggleTabHeight()
            check(model.expandedPanelSize.height == (tab.canEnlarge ? 568 : 268), "Tab enlargement mismatch")
            model.selectedTab = .clipboard
            check(!model.isTabEnlarged && model.expandedPanelSize.height == 268, "Reopening clipboard kept height")
            model.toggleTabHeight()
        }
        model.dockActivityToIsland()
        check(!model.isTabEnlarged && !model.isExpanded, "Dock did not reset height")
        model.expandFromDock()
        check(model.expandedPanelSize.height == 268, "Dock reopening enlarged")
        model.selectedTab = .timer
        model.timer.start()
        model.counter.increment()
        let count = model.counter.count
        model.hideIsland()
        check(!model.isIslandVisible && !model.isExpanded && !model.isActivityDocked, "Hide failed")
        model.hoverChanged(isInside: true)
        model.expandImmediately()
        model.toggleIslandFromHotKey()
        model.togglePin()
        check(!model.isExpanded && !model.isIslandVisible, "Hidden island reopened without menu")
        check(model.timer.isRunning && model.counter.count == count, "Hide changed activity")
        model.toggleIslandVisibility()
        check(model.isIslandVisible && !model.isExpanded && model.selectedTab == .timer, "Menu show failed")
        model.selectedTab = .counter
        model.toggleIslandVisibility()
        check(!model.isIslandVisible && model.counter.count == count, "Menu hide failed")
        model.timer.stop()

        check(L10n.showIsland == "Göster" && L10n.hideIsland == "Gizle", "Menu kept chevrons")
        var audible = AudioAudibility()
        check(!audible.update(peak: 0, volume: 1, muted: false, time: 0), "Silence animated waveform")
        check(audible.update(peak: 0.3, volume: 1, muted: false, time: 1), "Audible output did not animate")
        check(!audible.update(peak: 0.3, volume: 1, muted: true, time: 1.01), "Mute animated waveform")
        check(!audible.update(peak: 0.3, volume: 0, muted: false, time: 2), "Zero volume animated waveform")
        check(!audible.update(peak: .nan, volume: 1, muted: false, time: 3), "Invalid sample animated waveform")
        check(audible.update(peak: 0.5, volume: 0.5, muted: false, time: 4), "Low volume lost sound")
        check(audible.update(peak: 0, volume: 1, muted: false, time: 4.1), "Waveform flickered between audio buffers")
        check(!audible.update(peak: 0, volume: 1, muted: false, time: 4.2), "Silent/muted video kept waveform")
        let display = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let overlay = DockWindowGeometry(layer: 18, bounds: display)
        func desktop(_ scale: CGFloat, x: CGFloat = 0) -> DockWindowGeometry {
            DockWindowGeometry(layer: -2_147_483_622,
                               bounds: CGRect(x: x, y: 0, width: display.width * scale, height: display.height * scale))
        }
        check(MissionControlGeometry.progress(windows: [desktop(1)], displays: [display], homeDisplay: display) == 0, "Idle moved island")
        check(MissionControlGeometry.progress(windows: [desktop(1, x: -500), desktop(1, x: 1228)], displays: [display], homeDisplay: display) == 0, "Horizontal Space swipe moved island")
        check(MissionControlGeometry.progress(windows: [overlay, desktop(1)], displays: [display], homeDisplay: display) == 0, "Mission Control jumped at start")
        for scale: CGFloat in [0.9, 0.75, 0.5, 0.25, 0.08] {
            let progress = MissionControlGeometry.progress(windows: [overlay, desktop(scale)], displays: [display], homeDisplay: display)
            check(abs(progress - (1 - scale)) < 0.001, "Mission Control progress not proportional")
            let rest = CGRect(x: 730, y: 1084, width: 268, height: 33)
            let frame = MissionControlGeometry.frame(rest: rest, progress: progress)
            check(frame.midX == rest.midX && abs(frame.minY - rest.minY - 41 * progress) < 0.001, "Island did not remain centered")
        }
        check(MissionControlGeometry.progress(windows: [overlay], displays: [display], homeDisplay: display) == 1, "Overview did not hide island")
        check(MissionControlGeometry.progress(windows: [], displays: [display], homeDisplay: display) == 0, "Overview exit did not restore island")

        // More than 48 history entries survive both load and capture; use a private pasteboard.
        let historyURL = root.appendingPathComponent("history-test.json")
        let entries = (0..<80).map { ClipboardEntry(kind: .text, title: "Entry \($0)", text: "Entry \($0)") }
        try JSONEncoder().encode(entries).write(to: historyURL)
        let board = NSPasteboard(name: NSPasteboard.Name("DynoRegression-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        check(board.setString("Entry 80", forType: .string), "Pasteboard service unavailable")
        let history = ClipboardHistoryService(pasteboard: board, storageURL: historyURL)
        history.start()
        check(history.entries.count == 81, "History trimmed to 48 on load/capture")
        let favorite = history.entries[0]
        history.togglePinned(favorite)
        check(history.pinnedEntries.count == 1 && history.unpinnedEntries.count == 80, "Pin sections incorrect")
        history.stop()
        let pinnedReload = ClipboardHistoryService(pasteboard: board, storageURL: historyURL)
        pinnedReload.start()
        check(pinnedReload.pinnedEntries.first?.id == favorite.id, "Pin lost on restart/duplicate capture")
        check(pinnedReload.entries.count == 81, "Pinned recopy created duplicate")
        pinnedReload.stop()
        history.togglePinned(favorite)
        check(history.pinnedEntries.isEmpty && history.unpinnedEntries.count == 81, "Unpin failed")
        history.copy(history.entries[0])
        check(board.string(forType: .string) == "Entry 80", "Copy failed")
        history.delete(history.entries[0])
        check(history.entries.count == 80, "Delete failed")
        history.stop()
        board.clearContents()
        let reloaded = ClipboardHistoryService(pasteboard: board, storageURL: historyURL)
        reloaded.start()
        check(reloaded.entries.count == 80, "Unlimited history failed to persist")
        reloaded.clear()
        check(reloaded.entries.isEmpty, "Clear failed")
        reloaded.stop()

        // Durable shelf: duplicates, folders, original deletion, restart and drop callbacks.
        let input = root.appendingPathComponent("input", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        let original = input.appendingPathComponent("Sample.txt")
        try Data("retained content".utf8).write(to: original)
        let folder = input.appendingPathComponent("Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("nested content".utf8).write(to: folder.appendingPathComponent("Nested.txt"))
        let shelfURL = root.appendingPathComponent("ShelfTest", isDirectory: true)
        let box = BoxService(directory: shelfURL)
        check(await box.importFile(original), "File import failed")
        check(await box.importFile(original), "Duplicate filename import failed")
        check(await box.importFile(folder), "Folder import failed")
        check(box.items.count == 3 && box.pendingImports == 0, "Lost a multi-file import")
        check(box.items.filter { $0.filename == "Sample.txt" }.count == 2 && box.items[0].filename == "Folder", "Original filenames changed")
        try FileManager.default.removeItem(at: original)
        let retained = box.items.first { $0.filename == "Sample.txt" }!
        check(try Data(contentsOf: box.fileURL(for: retained)) == Data("retained content".utf8), "Shelf depended on original")
        check(try Data(contentsOf: box.fileURL(for: box.items[0]).appendingPathComponent("Nested.txt")) == Data("nested content".utf8), "Folder contents lost")
        let restarted = BoxService(directory: shelfURL)
        check(restarted.items.count == 3, "Shelf restart lost items")
        let exportBoard = NSPasteboard(name: NSPasteboard.Name("DynoExport-\(UUID().uuidString)"))
        defer { exportBoard.releaseGlobally() }
        check(exportBoard.writeObjects([box.fileURL(for: retained) as NSURL]), "Finder drag writer failed")
        check(exportBoard.types?.contains(.fileURL) == true, "Drag does not advertise a file URL")
        check(await box.importFile(box.fileURL(for: retained)) == false, "Self-drop duplicated item")
        let beforeFailure = box.items.count
        check(await box.importFile(input.appendingPathComponent("Missing.txt")) == false, "Missing file accepted")
        check(box.items.count == beforeFailure && box.errorMessage != nil, "Import failure not reported")
        box.delete(retained)
        check(!FileManager.default.fileExists(atPath: box.fileURL(for: retained).path), "Delete kept owned file")
        check(BoxService(directory: shelfURL).items.count == 2, "Delete not persisted")
        try Data("drop".utf8).write(to: original)
        let textDrop = NSItemProvider(object: "saved text" as NSString)
        textDrop.suggestedName = "Notlar.txt"
        let drops = [NSItemProvider(object: original as NSURL), textDrop]
        check(box.receive(drops), "Drop rejected")
        for _ in 0..<50 {
            if box.items.count == 4 && box.pendingImports == 0 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        check(box.items.count == 4, "Multi-provider drop lost items")
        check(box.items.contains { $0.filename == "Notlar.txt" }, "Text name duplicated extension")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        let imageDrop = NSItemProvider(item: png as NSData, typeIdentifier: UTType.png.identifier)
        imageDrop.suggestedName = "Tasarım.png"
        let linkDrop = NSItemProvider(object: URL(string: "https://example.com/test")! as NSURL)
        linkDrop.suggestedName = "Proje.webloc"
        check(box.receive([imageDrop, linkDrop]), "Image/link drop rejected")
        for _ in 0..<50 {
            if box.items.count == 6 && box.pendingImports == 0 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        check(box.items.count == 6 && box.items.contains { $0.filename.hasSuffix(".png") }
              && box.items.contains { $0.filename.hasSuffix(".webloc") }, "Image/link drop failed")
        check(box.items.contains { $0.filename == "Tasarım.png" } && box.items.contains { $0.filename == "Proje.webloc" }, "Image/link name changed")
        let savedImage = box.items.first { $0.filename == "Tasarım.png" }!
        check(try Data(contentsOf: box.fileURL(for: savedImage)) == png, "Named image was re-encoded")
        let request = QLThumbnailGenerator.Request(fileAt: box.fileURL(for: savedImage), size: CGSize(width: 108, height: 64),
            scale: 2, representationTypes: [.thumbnail, .lowQualityThumbnail])
        let thumbnail = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        check(thumbnail.nsImage.size.width > 0 && thumbnail.type != .icon, "Box image has no content preview")
        check(!box.receive([NSItemProvider()]), "Unsupported drop accepted")

        // Fixtures for native renders, isolated from personal data.
        let preview = root.appendingPathComponent("preview", isDirectory: true)
        try FileManager.default.createDirectory(at: preview, withIntermediateDirectories: true)
        let previewEntries = (1...60).map { ClipboardEntry(kind: .text, title: "Pano \($0)", text: "Pano öğesi \($0)\nKalıcı geçmiş · sınırsız öğe", pinnedAt: $0 <= 2 ? Date() : nil) }
        try JSONEncoder().encode(previewEntries).write(to: preview.appendingPathComponent("clipboard-history.json"))
        let previewBox = BoxService(directory: preview.appendingPathComponent("Box", isDirectory: true))
        await previewBox.importFile(folder)
        await previewBox.importData(Data("# Plan\nTasarım ve geliştirme\n1. Pano sabitleme\n2. Box önizlemeleri\n".utf8), filename: "Plan.md")
        await previewBox.importData(Data("Proje notları\n\nDosyalar özgün isimleriyle saklanır.\nİstediğinde Finder’a sürükle.\n".utf8), filename: "Notlar.txt")
        let sampleImage = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("source/readme-now-playing.png")
        await previewBox.importData(try Data(contentsOf: sampleImage), filename: "Island.png")
        print("PASS: \(checks) regression checks; preview fixtures: \(preview.path)")
    }
}
