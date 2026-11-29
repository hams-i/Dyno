import AppKit
import QuickLookThumbnailing
import SwiftUI

struct BoxTabView: View {
    @ObservedObject var service: BoxService
    let isTargeted: Bool
    var isActive = true
    var pageOffset: CGFloat = 0
    @State private var itemFrames: [BoxItem.ID: CGRect] = [:]
    @State private var selectionAtDragStart: Set<BoxItem.ID> = []
    @State private var marquee: CGRect?
    private let selectionSpace = "BoxSelection"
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
                .offset(x: pageOffset)
            } else {
                shelf
            }
            if service.pendingImports > 0 {
                Text(L10n.boxImporting).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                    .offset(x: pageOffset)
            }
            if let error = service.errorMessage {
                Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(2)
                    .offset(x: pageOffset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isTargeted ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1)
                .allowsHitTesting(false)
                .offset(x: pageOffset)
        }
    }

    private var shelf: some View {
        GeometryReader { viewport in
            ScrollView(.vertical) {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(service.items) { item in
                        BoxCard(
                            item: item,
                            url: service.fileURL(for: item),
                            isActive: isActive,
                            isSelected: service.selectedIDs.contains(item.id),
                            onClick: { activate(item, selecting: $0) },
                            dragURLs: { service.dragURLs(startingAt: item) },
                            onDelete: { service.delete(item) }
                        )
                        .background {
                            GeometryReader { card in
                                Color.clear.preference(
                                    key: BoxItemFramesKey.self,
                                    value: [item.id: card.frame(in: .named(selectionSpace))]
                                )
                            }
                        }
                    }
                }
                .padding(4)
                .frame(minHeight: viewport.size.height, alignment: .top)
                .background {
                    BoxSelectionBackground(
                        onStart: { additive in
                            selectionAtDragStart = additive ? service.selectedIDs : []
                            if service.selectedIDs != selectionAtDragStart { service.selectedIDs = selectionAtDragStart }
                        },
                        onUpdate: updateSelection,
                        onFinish: { marquee = nil }
                    )
                }
                .overlay(alignment: .topLeading) {
                    if let marquee {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.18))
                            .strokeBorder(Color.accentColor, lineWidth: 1)
                            .frame(width: marquee.width, height: marquee.height)
                            .offset(x: marquee.minX, y: marquee.minY)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: selectionSpace)
                .offset(x: pageOffset)
            }
            .scrollContentBackground(.hidden)
            .onPreferenceChange(BoxItemFramesKey.self) { itemFrames = $0 }
        }
    }

    private func updateSelection(_ rect: CGRect?) {
        marquee = rect
        let hits = rect.map { rect in
            itemFrames.compactMap { id, frame in frame.intersects(rect) ? id : nil }
        } ?? []
        let next = selectionAtDragStart.union(hits)
        if service.selectedIDs != next {
            service.selectedIDs = next
        }
    }

    private func activate(_ item: BoxItem, selecting: Bool) -> Bool {
        if selecting {
            if service.selectedIDs.remove(item.id) == nil { service.selectedIDs.insert(item.id) }
            return false
        }
        if !service.selectedIDs.isEmpty { service.selectedIDs.removeAll() }
        return service.copy([item])
    }
}

private struct BoxItemFramesKey: PreferenceKey {
    static let defaultValue: [BoxItem.ID: CGRect] = [:]

    static func reduce(value: inout [BoxItem.ID: CGRect], nextValue: () -> [BoxItem.ID: CGRect]) {
        value.merge(nextValue()) { _, newest in newest }
    }
}

private struct BoxSelectionBackground: NSViewRepresentable {
    let onStart: (Bool) -> Void
    let onUpdate: (CGRect?) -> Void
    let onFinish: () -> Void

    func makeNSView(context: Context) -> SelectionView { SelectionView() }
    func updateNSView(_ view: SelectionView, context: Context) { view.actions = self }

    final class SelectionView: NSView {
        var actions: BoxSelectionBackground?
        private var origin: CGPoint?

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            origin = convert(event.locationInWindow, from: nil)
            actions?.onStart(event.modifierFlags.contains(.command))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin else { return }
            let point = convert(event.locationInWindow, from: nil)
            let width = abs(point.x - origin.x)
            let height = abs(point.y - origin.y)
            guard max(width, height) > 3 else {
                actions?.onUpdate(nil)
                return
            }
            let rect = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                              width: max(1, width), height: max(1, height)).intersection(visibleRect)
            actions?.onUpdate(rect.isEmpty ? nil : rect)
        }

        override func mouseUp(with event: NSEvent) {
            mouseDragged(with: event)
            origin = nil
            actions?.onFinish()
        }
    }
}

private struct BoxCard: View {
    let item: BoxItem
    let url: URL
    let isActive: Bool
    let isSelected: Bool
    let onClick: (Bool) -> Bool
    let dragURLs: () -> [URL]
    let onDelete: () -> Void
    @State private var isHovering = false
    @State private var preview: NSImage?
    @State private var didLoadPreview = false
    @State private var copyFeedback: UUID?

    var body: some View {
        cardContent
            .opacity(copyFeedback == nil ? 1 : 0.18)
            .overlay {
                Text(L10n.copiedToClipboard)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .opacity(copyFeedback == nil ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .animation(.easeOut(duration: 0.14), value: copyFeedback != nil)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity).frame(height: 122)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? Color.accentColor.opacity(0.22) : .white.opacity(isHovering ? 0.09 : 0.045))
                    .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1)
            }
            .overlay {
                BoxFileDragSource(preview: preview, onClick: handleClick, dragURLs: dragURLs)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.filename)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { handleClick(false) }
            .overlay(alignment: .topTrailing) { deleteButton }
            .help(item.filename)
            .onHover { isHovering = $0 }
            .task(id: copyFeedback) {
                guard let feedback = copyFeedback else { return }
                try? await Task.sleep(for: .milliseconds(1_100))
                if !Task.isCancelled && copyFeedback == feedback { copyFeedback = nil }
            }
            .task(id: isActive) {
                guard isActive, !didLoadPreview else { return }
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 108, height: 64),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .all)
                let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                guard !Task.isCancelled else { return }
                preview = thumbnail?.nsImage
                didLoadPreview = true
            }
    }

    private var cardContent: some View {
        VStack(spacing: 6) {
            Group {
                if let preview {
                    Image(nsImage: preview).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 35))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity).frame(height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(item.filename)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var deleteButton: some View {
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

    private func handleClick(_ selecting: Bool) {
        if onClick(selecting) { copyFeedback = UUID() }
    }
}

private struct BoxFileDragSource: NSViewRepresentable {
    let preview: NSImage?
    let onClick: (Bool) -> Void
    let dragURLs: () -> [URL]

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {
        view.preview = preview
        view.onClick = onClick
        view.dragURLs = dragURLs
    }

    final class DragView: NSView, NSDraggingSource {
        var preview: NSImage?
        var onClick: ((Bool) -> Void)?
        var dragURLs: (() -> [URL])?
        private static let documentIcon = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil)
        private var mouseDownPoint: NSPoint?
        private var selectsOnClick = false
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            selectsOnClick = event.modifierFlags.contains(.command)
        }
        override func mouseUp(with event: NSEvent) {
            defer { mouseDownPoint = nil }
            guard mouseDownPoint != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            onClick?(selectsOnClick)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let origin = mouseDownPoint else { return }
            let point = convert(event.locationInWindow, from: nil)
            guard hypot(point.x - origin.x, point.y - origin.y) > 4 else { return }
            mouseDownPoint = nil
            guard let urls = dragURLs?(), !urls.isEmpty else { return }
            let items = urls.enumerated().map { index, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let thumbnail = index == 0 ? preview : nil
                let size = thumbnail == nil ? CGSize(width: 40, height: 40) : CGSize(width: 80, height: 64)
                item.setDraggingFrame(CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                             width: size.width, height: size.height), contents: thumbnail ?? Self.documentIcon)
                return item
            }
            let session = beginDraggingSession(with: items, event: event, source: self)
            if items.count > 1 { session.draggingFormation = .pile }
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
