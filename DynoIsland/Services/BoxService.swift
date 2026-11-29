import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class BoxService: ObservableObject {
    private static let mediaTypes: [UTType] = [.image, .movie, .audio]
    static let dropTypes: [UTType] = [.fileURL, .url, .plainText] + mediaTypes
    private static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static let nativeDropTypes = promiseTypes + [.tiff, .png, .string] + (
        dropTypes + [.jpeg, .gif, .heic, .webP, .mpeg4Movie, .quickTimeMovie, .mpeg4Audio, .mp3]
    ).map { NSPasteboard.PasteboardType($0.identifier) }
    private static let urlNameType = NSPasteboard.PasteboardType("public.url-name")
    private static let imageSourcePattern = try! NSRegularExpression(pattern: #"(?i)<img\b[^>]*?\ssrc\s*=\s*["']([^"']+)["']"#)

    static func suggestedFilename(_ name: String?, fallback: String, extension suffix: String) -> String {
        let candidate = name.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let filename = (candidate ?? fallback) as NSString
        return filename.pathExtension.isEmpty ? "\(filename).\(suffix)" : filename as String
    }

    @Published private(set) var items: [BoxItem] = []
    @Published var selectedIDs: Set<BoxItem.ID> = []
    @Published private(set) var pendingImports = 0
    @Published private(set) var errorMessage: String?

    private let directory: URL
    private let pasteboard: NSPasteboard
    private let promiseQueue = OperationQueue()
    private var manifestURL: URL { directory.appendingPathComponent("items.json") }

    init(directory: URL = DynoDataStore.rootDirectory.appendingPathComponent("Box", isDirectory: true),
         pasteboard: NSPasteboard = .general) {
        self.directory = directory
        self.pasteboard = pasteboard
        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode([BoxItem].self, from: data) {
            items = decoded.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
        }
    }

    func fileURL(for item: BoxItem) -> URL {
        directory.appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(item.filename)
    }

    @discardableResult
    func copy(_ items: [BoxItem]) -> Bool {
        let urls = items.map(fileURL)
        guard !urls.isEmpty, urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls as [NSURL])
    }

    func copySelection() -> Bool {
        copy(selectedItems)
    }

    func dragURLs(startingAt item: BoxItem) -> [URL] {
        let others = selectedIDs.contains(item.id) ? selectedItems.filter { $0.id != item.id } : []
        return ([item] + others).map(fileURL)
    }

    private var selectedItems: [BoxItem] { items.filter { selectedIDs.contains($0.id) } }

    /// Copy into owned storage so deleting or moving the original cannot break the shelf.
    @discardableResult
    func importFile(_ source: URL, filename: String? = nil) async -> Bool {
        // A drop back onto Box must not duplicate its own retained file.
        if source.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") { return false }
        return await store(filename: filename ?? source.lastPathComponent) { destination in
            let accessed = source.startAccessingSecurityScopedResource()
            defer { if accessed { source.stopAccessingSecurityScopedResource() } }
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    @discardableResult
    func importData(_ data: Data, filename: String) async -> Bool {
        await store(filename: filename) { destination in
            try data.write(to: destination, options: .atomic)
        }
    }

    private func store(filename: String, write: @escaping @Sendable (URL) throws -> Void) async -> Bool {
        let safeName = URL(fileURLWithPath: filename).lastPathComponent
        guard !safeName.isEmpty, safeName != ".", safeName != ".." else { return false }
        let item = BoxItem(id: UUID(), filename: safeName, createdAt: Date())
        let destination = fileURL(for: item)
        let folder = destination.deletingLastPathComponent()
        pendingImports += 1
        errorMessage = nil
        defer { pendingImports -= 1 }
        do {
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                do { try write(destination) }
                catch {
                    try? FileManager.default.removeItem(at: folder)
                    throw error
                }
            }.value
            items.insert(item, at: 0)
            do { try save() }
            catch {
                items.removeAll { $0.id == item.id }
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return true
        } catch {
            errorMessage = "\(L10n.boxImportFailed): \(error.localizedDescription)"
            return false
        }
    }

    func delete(_ item: BoxItem) {
        let previous = items
        items.removeAll { $0.id == item.id }
        do {
            try save()
            try FileManager.default.removeItem(at: fileURL(for: item).deletingLastPathComponent())
            selectedIDs.remove(item.id)
        } catch {
            items = previous
            try? save()
            errorMessage = error.localizedDescription
        }
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: manifestURL, options: .atomic)
    }

    static func canReceive(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.types?.contains { type in
            promiseTypes.contains(type) || UTType(type.rawValue).map { actual in
                dropTypes.contains { actual.conforms(to: $0) }
            } == true
        } == true
    }

    func receive(_ drop: NSDraggingInfo) -> Bool {
        var promises: [Int: NSFilePromiseReceiver] = [:]
        drop.enumerateDraggingItems(options: [], for: nil, classes: [NSFilePromiseReceiver.self], searchOptions: [:]) { item, index, _ in
            promises[index] = item.item as? NSFilePromiseReceiver
        }
        let receivingPromises = !promises.isEmpty && receivePromises(Array(promises.values))
        let items = drop.draggingPasteboard.pasteboardItems ?? []
        let ordinaryItems = items.enumerated().compactMap { index, item in
            receivingPromises && promises[index] != nil ? nil : item
        }
        let accepted = receivePasteboardItems(ordinaryItems)
        return receivingPromises || accepted
    }

    func receivePasteboardItems(_ items: [NSPasteboardItem]) -> Bool {
        let providers = items.compactMap { item -> NSItemProvider? in
            let provider = NSItemProvider()
            provider.suggestedName = item.string(forType: Self.urlNameType)
            let mediaTypes = item.types.filter { type in
                UTType(type.rawValue).map { actual in Self.mediaTypes.contains { actual.conforms(to: $0) } } == true
            }.sorted { first, second in
                (UTType(first.rawValue)?.preferredFilenameExtension != nil) && (UTType(second.rawValue)?.preferredFilenameExtension == nil)
            }
            let primaryTypes = [.fileURL] + mediaTypes + [.URL, .string]
            guard let (type, data) = primaryTypes.lazy.compactMap({ type in item.data(forType: type).map { (type, $0) } }).first else { return nil }
            Self.register(data, for: type, in: provider)
            if type != .URL {
                if let source = Self.imageSourceURL(in: item) {
                    Self.register(source.dataRepresentation, for: .URL, in: provider)
                } else if let urlData = item.data(forType: .URL) {
                    Self.register(urlData, for: .URL, in: provider)
                }
            }
            return provider
        }
        return receive(providers)
    }

    private static func imageSourceURL(in item: NSPasteboardItem) -> URL? {
        guard let html = item.string(forType: .html),
              let match = imageSourcePattern.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let sourceRange = Range(match.range(at: 1), in: html),
              let url = URL(string: String(html[sourceRange])),
              url.scheme == "https" || url.scheme == "http", isMedia(url) else { return nil }
        return url
    }

    private static func register(_ data: Data, for type: NSPasteboard.PasteboardType, in provider: NSItemProvider) {
        provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .all) { complete in
            complete(data, nil)
            return nil
        }
    }

    private func receivePromises(_ promises: [NSFilePromiseReceiver]) -> Bool {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("DynoDrop-\(UUID())", isDirectory: true)
        do { try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false) }
        catch {
            errorMessage = error.localizedDescription
            return false
        }

        var remaining = 0
        for promise in promises {
            promise.receivePromisedFiles(atDestination: staging, options: [:], operationQueue: promiseQueue) { [weak self] file, error in
                Task { @MainActor in
                    defer {
                        self?.pendingImports -= 1
                        remaining -= 1
                        if remaining == 0 { try? FileManager.default.removeItem(at: staging) }
                    }
                    if let error { self?.errorMessage = error.localizedDescription }
                    else { await self?.importFile(file) }
                }
            }
            remaining += max(1, promise.fileNames.count)
        }
        pendingImports += remaining
        return true
    }

    /// Each provider represents one item; accept all providers in a multi-item drop.
    func receive(_ providers: [NSItemProvider]) -> Bool {
        let accepted = providers.filter { provider in
            Self.dropTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
        for provider in accepted {
            let suggestedName = provider.suggestedName
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                let sourceNames = mediaSourceNames(provider)
                let includesMedia = Self.mediaTypes.contains {
                    provider.hasItemConformingToTypeIdentifier($0.identifier)
                }
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] value, error in
                    let url = Self.droppedURL(value)
                    Task { @MainActor in
                        guard let self else { return }
                        guard let url, url.isFileURL else {
                            self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed
                            return
                        }
                        var filename: String?
                        if Self.isTemporaryMediaFile(url) {
                            var names = sourceNames.makeAsyncIterator()
                            let sourceName = await names.next() ?? (includesMedia ? suggestedName : nil)
                            if let sourceName {
                                filename = Self.suggestedFilename(sourceName, fallback: url.lastPathComponent, extension: url.pathExtension)
                            }
                        }
                        await self.importFile(url, filename: filename)
                    }
                }
            } else if let type = Self.mediaTypes.first(where: { provider.hasItemConformingToTypeIdentifier($0.identifier) }) {
                receiveMedia(provider, type: type)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] value, error in
                    let url = Self.droppedURL(value)
                    Task { @MainActor in
                        guard let self else { return }
                        guard let url else {
                            self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed
                            return
                        }
                        if url.isFileURL { await self.importFile(url) }
                        else if let data = try? PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString], format: .xml, options: 0) {
                            await self.importData(data, filename: Self.suggestedFilename(suggestedName, fallback: url.host ?? "Link", extension: "webloc"))
                        } else { self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed }
                    }
                }
            } else {
                provider.loadObject(ofClass: NSString.self) { [weak self] value, error in
                    let text = value as? String
                    Task { @MainActor in
                        guard let self else { return }
                        if let data = text?.data(using: .utf8) {
                            await self.importData(data, filename: Self.suggestedFilename(suggestedName, fallback: "Text", extension: "txt"))
                        } else { self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed }
                    }
                }
            }
        }
        return !accepted.isEmpty
    }

    private func receiveMedia(_ provider: NSItemProvider, type: UTType) {
        let declaredType = provider.registeredTypeIdentifiers.compactMap(UTType.init)
            .first { $0.conforms(to: type) && $0.preferredFilenameExtension != nil }
        let name = provider.suggestedName
        let sourceNames = mediaSourceNames(provider)
        provider.loadDataRepresentation(forTypeIdentifier: declaredType?.identifier ?? type.identifier) { [weak self] data, error in
            let payload = data.flatMap { data -> (data: Data, suffix: String)? in
                if let suffix = declaredType?.preferredFilenameExtension { return (data, suffix) }
                return type == .image ? Self.imagePayload(data) : nil
            }
            Task { @MainActor in
                guard let self else { return }
                guard let payload else {
                    self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed
                    return
                }
                var names = sourceNames.makeAsyncIterator()
                let sourceName = await names.next() ?? name
                let fallback = type == .image ? L10n.copiedImage : L10n.t("Medya", "Media")
                let filename = Self.suggestedFilename(sourceName, fallback: fallback, extension: payload.suffix)
                await self.importData(payload.data, filename: filename)
            }
        }
    }

    private func mediaSourceNames(_ provider: NSItemProvider) -> AsyncStream<String> {
        AsyncStream { continuation in
            guard provider.registeredTypeIdentifiers.contains(UTType.url.identifier) else {
                continuation.finish()
                return
            }
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { value, _ in
                if let url = Self.droppedURL(value), !url.isFileURL, Self.isMedia(url) {
                    continuation.yield(url.lastPathComponent)
                }
                continuation.finish()
            }
        }
    }

    private static func isTemporaryMediaFile(_ url: URL) -> Bool {
        guard isMedia(url) else { return false }
        // Browser-exported media can arrive as a temporary file with a generated name.
        let path = url.resolvingSymlinksInPath().path
        let temporaryDirectory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        return path.hasPrefix(temporaryDirectory + "/") || path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/")
    }

    nonisolated private static func isMedia(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .audio)
    }

    nonisolated private static func imagePayload(_ data: Data) -> (data: Data, suffix: String)? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let identifier = CGImageSourceGetType(source) as String?,
           let suffix = UTType(identifier)?.preferredFilenameExtension {
            return (data, suffix)
        }
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return (png, "png")
    }

    nonisolated private static func droppedURL(_ value: NSSecureCoding?) -> URL? {
        if let url = value as? URL { return url }
        if let data = value as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        if let string = value as? String { return URL(string: string) }
        return nil
    }
}
