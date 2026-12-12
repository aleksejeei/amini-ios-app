import Foundation

struct AdminListDTO<Item: Decodable>: Decodable {
    let items: [Item]
}

struct AdminUserDTO: Decodable {
    let ID: String
    let Username: String
    let UsernameNormalized: String
    let Status: String
    let Role: String
    let ConsentPolicyVersion: String
    let ConsentAt: String?
    let CreatedAt: String
    let UpdatedAt: String
    let DeletedAt: String?
}

struct AuditEntryDTO: Decodable {
    let Sequence: Int64
    let OccurredAt: String
    let EventType: String
    let ObjectType: String
    let ObjectID: String
    let Result: String
    let RequestID: String
    let Metadata: JSONValue
    let EntryHash: String
}

struct AuditVerificationDTO: Decodable {
    let valid: Bool
    let last_sequence: Int64
}
