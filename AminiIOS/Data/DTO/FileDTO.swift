import Foundation

struct FileUploadResponseDTO: Decodable {
    let file_id: String
    let size: Int
}
