import Foundation

struct APIErrorResponseDTO: Decodable {
    struct Body: Decodable {
        let code: String
        let message: String
        let request_id: String?
        let details: JSONValue?
    }

    let error: Body
}
