import Foundation

struct APIError: LocalizedError, Sendable {
    let statusCode: Int?
    let code: String
    let message: String
    let requestID: String?
    let details: JSONValue?

    var errorDescription: String? {
        switch code {
        case "INVALID_CREDENTIALS": return "Неверное имя пользователя или пароль."
        case "USERNAME_TAKEN": return "Это имя пользователя уже занято."
        case "ACCOUNT_BLOCKED": return "Аккаунт заблокирован."
        case "TOKEN_MISSING", "TOKEN_INVALID", "TOKEN_EXPIRED", "REFRESH_EXPIRED", "TOKEN_REUSED": return "Сессия закончилась. Войдите ещё раз."
        case "RATE_LIMITED": return "Слишком много попыток. Подождите немного."
        case "VALIDATION_ERROR": return validationErrorDescription ?? "Проверьте введённые данные."
        case "KEY_MISMATCH", "CONFLICT": return "Состав ключей чата изменился. Попробуйте отправить ещё раз."
        case "MESSAGE_TOO_LONG": return "Сообщение слишком длинное."
        case "MESSAGE_REJECTED": return "Сервер отклонил сообщение."
        case "RESOURCE_NOT_FOUND": return "Запрашиваемые данные не найдены."
        case "ACCESS_DENIED": return "Недостаточно прав для этого действия."
        default: return message.isEmpty ? "Ошибка сервера (\(code))." : message
        }
    }

    private var validationErrorDescription: String? {
        guard let details, case .array(let items) = details else { return nil }
        for item in items {
            guard let object = item.objectValue,
                  let field = object["field"]?.stringValue,
                  let reason = object["reason"]?.stringValue else {
                continue
            }
            switch (field, reason) {
            case ("password", let value) where value.contains("at least 10"):
                return "Пароль должен содержать не менее 10 символов."
            case ("password", let value) where value.contains("common password"):
                return "Этот пароль слишком распространён. Придумайте более уникальный пароль."
            case ("username", let value) where value.contains("3-50"):
                return "Имя пользователя должно быть от 3 до 50 символов и содержать только латинские буквы, цифры, точку, дефис или подчёркивание."
            case ("consent.accepted", _):
                return "Для регистрации нужно принять политику конфиденциальности."
            default:
                return "Проверьте поле «\(field)»: \(reason)."
            }
        }
        return nil
    }
}
