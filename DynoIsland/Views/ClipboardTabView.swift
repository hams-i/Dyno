import SwiftUI

struct ClipboardTabView: View {
    @ObservedObject var service: ClipboardHistoryService
    let isActive: Bool
    var pageOffset: CGFloat = 0
    @ObservedObject private var prefs = PreferencesStore.shared
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    private var locale: Locale { Locale(identifier: L10n.isTurkish ? "tr_TR" : "en_US") }

    private let columns = [
        GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top),
        GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top),
        GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top)
    ]

    var body: some View {
        let sections = service.sections(matching: query, locale: locale)

        GeometryReader { viewport in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    searchField

                    if !sections.pinned.isEmpty {
                        Text(L10n.clipboardPinned)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .accessibilityAddTraits(.isHeader)
                        cards(sections.pinned)
                        if !sections.unpinned.isEmpty {
                            Divider().overlay(.white.opacity(0.12))
                        }
                    }

                    ForEach(sections.unpinned) { day in
                        Text(dateLabel(day.date))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .accessibilityAddTraits(.isHeader)
                        cards(day.entries)
                    }

                    if service.entries.isEmpty {
                        emptyState.frame(minHeight: max(0, viewport.size.height - 44))
                    } else if sections.pinned.isEmpty && sections.unpinned.isEmpty {
                        Text(L10n.clipboardNoResults)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(maxWidth: .infinity, minHeight: max(0, viewport.size.height - 44))
                    }
                }
                .padding(.bottom, 2)
                // Keep the native scroll viewport fixed while the page slides underneath it.
                .offset(x: pageOffset)
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(.visible, axes: .vertical)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .id(prefs.preferences.languageCode)
        .onChange(of: isActive) { _, active in
            if !active { isSearchFocused = false }
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.white.opacity(0.5))
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    Text(L10n.clipboardSearch)
                        .foregroundStyle(.white.opacity(0.68))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextField("", text: $query)
                    .textFieldStyle(.plain)
                    .foregroundColor(.white)
                    .focused($isSearchFocused)
                    .accessibilityLabel(L10n.clipboardSearch)
            }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.clipboardClearSearch)
            }
        }
        .environment(\.colorScheme, .dark)
        .font(.system(size: 13))
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
    }

    private func dateLabel(_ date: Date) -> String {
        let format = Date.FormatStyle().day().month(.wide).locale(locale)
        if Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) {
            return date.formatted(format)
        }
        return date.formatted(format.year())
    }

    private func cards(_ entries: [ClipboardEntry]) -> some View {
        LazyVGrid(columns: columns, alignment: .center, spacing: 10) {
            ForEach(entries) { entry in
                ClipboardCard(
                    entry: entry,
                    isCopied: service.recentlyCopiedID == entry.id,
                    onCopy: { service.copy(entry) },
                    onDelete: { service.delete(entry) },
                    onPin: { service.togglePinned(entry) }
                )
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.white.opacity(0.32))
            Text(L10n.clipboardEmptyTitle)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
            Text(L10n.clipboardEmptyHint)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.36))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClipboardCard: View {
    let entry: ClipboardEntry
    let isCopied: Bool
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onPin: () -> Void

    @State private var isHovering = false

    private let cardHeight: CGFloat = 88
    private let textBlockHeight: CGFloat = 58

    var body: some View {
        Button(action: onCopy) {
            ZStack {
                cardBody
                    .opacity(isCopied ? 0.18 : 1)

                if isCopied {
                    Text(L10n.copiedToClipboard)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: cardHeight, maxHeight: cardHeight)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isHovering ? Color.white.opacity(0.09) : Color.white.opacity(0.045))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(isHovering ? 0.14 : 0.06), lineWidth: 0.6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: cardHeight + 20)
        .clipped()
        .overlay(alignment: .topTrailing) {
            Button(action: onPin) {
                Image(systemName: entry.isPinned ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(entry.isPinned ? Color.accentColor : .white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.black.opacity(0.6)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(entry.isPinned ? L10n.clipboardUnpin : L10n.clipboardPin)
            .accessibilityLabel(entry.isPinned ? L10n.clipboardUnpin : L10n.clipboardPin)
            .padding(5)
        }
        .overlay(alignment: .bottomTrailing) {
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.black.opacity(0.6)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.clipboardDelete)
            .accessibilityLabel(L10n.clipboardDelete)
            .padding(5)
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Yeniden kopyala", systemImage: "doc.on.doc", action: onCopy)
            Divider()
            Button(L10n.clipboardDelete, systemImage: "trash", role: .destructive, action: onDelete)
        }
        .help(L10n.copyToClipboard)
    }

    @ViewBuilder
    private var cardBody: some View {
        if entry.kind == .image, let image = entry.image {
            Color.clear
                .overlay {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(displayText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .truncationMode(.tail)
                    .padding(.trailing, 20)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: textBlockHeight, maxHeight: textBlockHeight, alignment: .topLeading)

                Spacer(minLength: 0)

                Text(statsLabel)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.38))
                    .lineLimit(1)
                    .padding(.trailing, 20)
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }

    private var displayText: String {
        let raw = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty { return raw }
        if !entry.title.isEmpty { return entry.title }
        return entry.detail
    }

    private var statsLabel: String {
        let source = displayText
        let characters = source.count
        let words = wordCount(in: source)
        return "\(words) kelime · \(characters) harf"
    }

    private func wordCount(in text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return trimmed.split { $0.isWhitespace || $0.isNewline }.count
    }
}
