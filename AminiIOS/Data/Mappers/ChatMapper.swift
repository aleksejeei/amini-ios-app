import Foundation

enum ChatMapper {
    static func domain(_ dto: ChatDTO) -> Chat {
        let kind: ChatKind
        switch dto.type {
        case "direct": kind = .direct
        case "group": kind = .group
        default: kind = .unknown
        }
        return Chat(
            id: dto.chatID,
            kind: kind,
            title: dto.title ?? "",
            peerUserID: nil,
            createdByID: dto.createdByID,
            createdAt: Date.fromUnixMilliseconds(dto.createdAt),
            unreadCount: dto.unreadCount,
            notificationsMuted: dto.notificationsMuted,
            lastMessagePreview: nil,
            lastMessageAt: nil
        )
    }

    static func domain(_ dto: GroupDTO) -> GroupDetails {
        GroupDetails(
            chatID: dto.chatID,
            name: dto.name ?? "Группа",
            members: dto.members.map {
                GroupMember(
                    userID: $0.user_id,
                    role: GroupRole(rawValue: $0.role) ?? .member,
                    joinedAt: Date.fromUnixMilliseconds($0.joined_at) ?? .distantPast,
                    visibleFromSeq: $0.visible_from_seq,
                    lastReadSeq: $0.last_read_seq,
                    notificationsMuted: $0.notifications_muted
                )
            }
        )
    }
}
