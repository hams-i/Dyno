import Foundation

struct BoxItem: Identifiable, Codable, Equatable {
    let id: UUID
    let filename: String
    let createdAt: Date
}
