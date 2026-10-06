import AppKit
import QuickLookThumbnailing
import SwiftUI

struct BoxTabView: View {
    @ObservedObject var service: BoxService
    @State private var isTargeted = false
    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: 4)

    var body: some View {
        VStack(spacing: 6) {
            if service.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(isTargeted ? Color.accentColor : .white.opacity(0.4))
                    Text(L10n.boxEmptyTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                    Text(L10n.boxEmptyHint)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.4))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(service.items) { item in
                            BoxCard(item: item, url: service.fileURL(for: item), onDelete: { service.delete(item) })
                        }
                    }
                    .padding(4)
                }
            }
            if service.pendingImports > 0 {
                Text(L10n.boxImporting).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            if let error = service.errorMessage {
                Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isTargeted ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onDrop(of: BoxService.dropTypes, isTargeted: $isTargeted, perform: service.receive)
    }
}

private struct BoxCard: View {
    let item: BoxItem
    let url: URL
    let onDelete: () -> Void
    @State private var isHovering = false
    @State private var preview: NSImage?

    var body: some View {
        VStack(spacing: 8) {
            Image(nsImage: preview ?? NSWorkspace.shared.icon(forFile: url.path))
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity).frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(item.filename)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity).frame(height: 122)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(isHovering ? 0.09 : 0.045)))
        .overlay {
            // Native NSURL pasteboard writer lets Finder and Desktop receive real files/folders.
            BoxFileDragSource(url: url, preview: preview)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.black.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .help(L10n.boxDelete)
            .accessibilityLabel(L10n.boxDelete)
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .padding(4)
        }
        .help(item.filename)
        .onHover { isHovering = $0 }
        .task(id: url) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 108, height: 64),
                scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: [.thumbnail, .lowQualityThumbnail])
            let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled else { return }
            preview = thumbnail?.nsImage
        }
    }
}

private struct BoxFileDragSource: NSViewRepresentable {
    let url: URL
    let preview: NSImage?

    func makeNSView(context: Context) -> DragView { DragView(url: url) }
    func updateNSView(_ view: DragView, context: Context) { view.url = url; view.preview = preview }

    final class DragView: NSView, NSDraggingSource {
        var url: URL
        var preview: NSImage?
        private var mouseDownPoint: NSPoint?
        init(url: URL) { self.url = url; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { mouseDownPoint = convert(event.locationInWindow, from: nil) }
        override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }
        override func mouseDragged(with event: NSEvent) {
            guard let origin = mouseDownPoint else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard hypot(point.x - origin.x, point.y - origin.y) > 4 else { return }
            mouseDownPoint = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let image = preview ?? NSWorkspace.shared.icon(forFile: url.path)
            let size = preview == nil ? NSSize(width: 40, height: 40) : NSSize(width: 80, height: 64)
            item.setDraggingFrame(NSRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                         width: size.width, height: size.height), contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
