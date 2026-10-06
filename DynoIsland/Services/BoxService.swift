import AppKit
import UniformTypeIdentifiers

@MainActor
final class BoxService: ObservableObject {
    static let dropTypes: [UTType] = [.fileURL, .image, .url, .plainText]

    static func suggestedFilename(_ name: String?, fallback: String, extension suffix: String) -> String {
        let candidate = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = (candidate?.isEmpty == false ? candidate! : fallback) as NSString
        return filename.pathExtension.isEmpty ? "\(filename).\(suffix)" : filename as String
    }

    @Published private(set) var items: [BoxItem] = []
    @Published private(set) var pendingImports = 0
    @Published private(set) var errorMessage: String?

    private let directory: URL
    private var manifestURL: URL { directory.appendingPathComponent("items.json") }

    init(directory: URL = DynoDataStore.rootDirectory.appendingPathComponent("Box", isDirectory: true)) {
        self.directory = directory
        if let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode([BoxItem].self, from: data) {
            items = decoded.filter { FileManager.default.fileExists(atPath: fileURL(for: $0).path) }
        }
    }

    func fileURL(for item: BoxItem) -> URL {
        directory.appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(item.filename)
    }

    /// Copy into owned storage so deleting or moving the original cannot break the shelf.
    @discardableResult
    func importFile(_ source: URL) async -> Bool {
        // A drop back onto Box must not duplicate its own retained file.
        if source.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") { return false }
        return await store(filename: source.lastPathComponent) { destination in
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

    /// Each provider represents one item; accept all providers in a multi-item drop.
    func receive(_ providers: [NSItemProvider]) -> Bool {
        let accepted = providers.filter { provider in
            Self.dropTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
        for provider in accepted {
            let suggestedName = provider.suggestedName
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] value, error in
                    let url: URL?
                    if let data = value as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let value = value as? URL { url = value }
                    else if let value = value as? String { url = URL(string: value) }
                    else { url = nil }
                    Task { @MainActor in
                        guard let self else { return }
                        if let url, url.isFileURL { await self.importFile(url) }
                        else { self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let imageType = provider.registeredTypeIdentifiers.compactMap(UTType.init)
                    .first { $0.conforms(to: .image) && $0.preferredFilenameExtension != nil }
                provider.loadDataRepresentation(forTypeIdentifier: imageType?.identifier ?? UTType.image.identifier) { [weak self] data, error in
                    Task { @MainActor in
                        guard let self else { return }
                        if let data, let suffix = imageType?.preferredFilenameExtension {
                            await self.importData(data, filename: Self.suggestedFilename(suggestedName, fallback: L10n.copiedImage, extension: suffix))
                        } else if let data, let image = NSImage(data: data), let tiff = image.tiffRepresentation,
                           let bitmap = NSBitmapImageRep(data: tiff),
                           let png = bitmap.representation(using: .png, properties: [:]) {
                            let stem = suggestedName.map { ($0 as NSString).deletingPathExtension }
                            await self.importData(png, filename: Self.suggestedFilename(stem, fallback: L10n.copiedImage, extension: "png"))
                        } else { self.errorMessage = error?.localizedDescription ?? L10n.boxImportFailed }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { [weak self] value, error in
                    let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                        ?? (value as? String).flatMap(URL.init(string:))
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
}
