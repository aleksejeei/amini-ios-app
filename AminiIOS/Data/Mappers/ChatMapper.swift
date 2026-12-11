import Foundation

enum ChatMapper {
    static func domain(_ dto: ChatDTO) -> Chat {
        let kind: ChatKind
        switch dto.type?.lowercased() {
        case "direct": kind = .direct
        case "group": kind = .group
        default: kind = dto.peerUserID == nil ? .unknown : .direct
        }
        return Chat(
            id: dto.chatID,
            kind: kind,
            title: dto.title ?? "",
            peerUserID: dto.peerUserID,
            createdByID: dto.createdByID,
            createdAt: Date.fromUnixMilliseconds(dto.createdAt),
            unreadCount: dto.unreadCount,
            notificationsMuted: dto.notificationsMuted,
            lastMessagePreview: dto.lastMessagePreview,
            lastMessageAt: Date.fromUnixMilliseconds(dto.lastMessageAt)
        )
    }

    static func domain(_ dto: GroupDTO) -> GroupDetails {
        GroupDetails(chatID: dto.chatID, name: dto.name ?? "Группа", memberIDs: dto.memberIDs)
    }
}
