import Foundation

enum AppError: LocalizedError, Equatable, Sendable {
    case invalidServerURL
    case missingAccessToken
    case missingSession
    case deviceKeyUnavailable
    case keyTrustRequired
    case unsupportedPayload
    case offline
    case networkUnavailable
    case invalidResponse
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "Проверьте адрес сервера. Используйте https://; http:// разрешён только для локальной разработки."
        case .missingAccessToken, .missingSession:
            return "Сессия закончилась. Войдите ещё раз."
        case .deviceKeyUnavailable:
            return "Ключ устройства недоступен. Попробуйте ещё раз."
        case .keyTrustRequired:
            return "Отпечаток ключа шифрования изменился. Сверьте его и подтвердите доверие перед отправкой."
        case .unsupportedPayload:
            return "Этот тип сообщения пока не поддерживается."
        case .offline:
            return "Нет соединения. Сообщение будет отправлено позже."
        case .networkUnavailable:
            return "Нет соединения с сервером. Проверьте сеть."
        case .invalidResponse:
            return "Сервер вернул неожиданный ответ."
        case .operationFailed(let message):
            return message
        }
    }
}
