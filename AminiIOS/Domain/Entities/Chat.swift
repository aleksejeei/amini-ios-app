import Foundation

enum ChatKind: String, Codable, Hashable, Sendable {
    case direct
    case group
    case unknown
}

struct Chat: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var kind: ChatKind
    var title: String
    var peerUserID: String?
    var createdByID: String?
    var createdAt: Date?
    var unreadCount: Int
    var notificationsMuted: Bool
    var lastMessagePreview: String?
    var lastMessageAt: Date?

    init(
        id: String,
        kind: ChatKind = .unknown,
        title: String = "",
        peerUserID: String? = nil,
        createdByID: String? = nil,
        createdAt: Date? = nil,
        unreadCount: Int = 0,
        notificationsMuted: Bool = false,
        lastMessagePreview: String? = nil,
        lastMessageAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.peerUserID = peerUserID
        self.createdByID = createdByID
        self.createdAt = createdAt
        self.unreadCount = unreadCount
        self.notificationsMuted = notificationsMuted
        self.lastMessagePreview = lastMessagePreview
        self.lastMessageAt = lastMessageAt
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if kind == .direct { return "Личный чат" }
        if kind == .group { return "Группа" }
        return "Чат " + String(id.prefix(8))
    }
}

struct GroupDetails: Hashable, Sendable {
    let chatID: String
    let name: String
    let members: [GroupMember]

    var memberIDs: [String] { members.map(\.userID) }
}

enum GroupRole: String, Hashable, Sendable {
    case owner, admin, member
}

struct GroupMember: Hashable, Identifiable, Sendable {
    let userID: String
    let role: GroupRole
    let joinedAt: Date
    let visibleFromSeq: Int64
    let lastReadSeq: Int64
    let notificationsMuted: Bool

    var id: String { userID }
}
