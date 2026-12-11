# Amini iOS

Нативный iOS-клиент мессенджера Amini на SwiftUI с Clean Architecture + MVVM.

## Что уже есть

- регистрация и вход без auto-login после регистрации;
- refresh-сессии через backend cookie flow;
- RSA-2048 ключ устройства в Keychain и регистрация SPKI public key;
- end-to-end encrypted текстовые сообщения (AES-GCM + RSA-OAEP-SHA-256 wrapped keys);
- личные и групповые чаты;
- realtime через WebSocket без JWT в query;
- durable sync через `/sync`, повторная отправка outbox после reconnect;
- локальный защищённый кэш чатов/сообщений;
- поиск пользователей, создание групп, mute чатов;
- список/отзыв устройств, смена пароля, logout и удаление аккаунта;
- воспроизводимая сборка проекта и `.ipa` через GitHub Actions.

## Требования

- macOS с Xcode 16+;
- iOS 16+ на устройстве/симуляторе;
- backend Amini, доступный по HTTP/HTTPS.

## Локальный запуск

```bash
./scripts/generate-project.sh
open Amini.xcodeproj
```

Скрипт скачивает XcodeGen `2.48.0` и проверяет SHA-256 архива, поэтому проект генерируется воспроизводимо.

По умолчанию приложение использует production backend `https://api.cdnfolder.ru`. Для локальной разработки адрес можно передать пользовательской build setting:

```bash
API_BASE_URL="http://127.0.0.1:8000" ./scripts/build-ipa.sh
```

Также адрес можно один раз изменить на экране входа через «Изменить сервер». Для сборки на физическое устройство `localhost`/`127.0.0.1` не подходит: используйте HTTPS backend или адрес сервера в локальной сети.

## GitHub Actions

Workflow `.github/workflows/ios.yml`:

1. генерирует Xcode project из `project.yml`;
2. запускает unit tests на iOS Simulator;
3. собирает unsigned `.ipa` artifact;
4. при ручном запуске с `sign_ipa=true` может собрать подписанный `.ipa`.

Для signed IPA нужны repository secrets:

- `IOS_DISTRIBUTION_CERTIFICATE_P12` — base64 P12 distribution certificate;
- `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` — пароль P12;
- `IOS_PROVISIONING_PROFILE` — base64 `.mobileprovision`;
- `IOS_TEAM_ID` — Apple Developer Team ID.

При ручном запуске выберите `export_method` (`ad-hoc` используется по умолчанию для distribution certificate; также доступны `enterprise` и `app-store-connect`) и при необходимости задайте `api_base_url`.

## Архитектура

```text
AminiIOS/
├── App/                  # composition root, DI, lifecycle
├── Core/                 # HTTP/WebSocket, crypto, Keychain, cache, logger
├── Domain/               # entities, repository interfaces, use-case contracts
├── Data/                 # DTO, API clients, mappers, repository implementations
└── Presentation/         # SwiftUI views + MVVM view models
```

DTO не выходят за пределы Data layer. UI работает только с Domain entities через однонаправленные `State`/`Action` во ViewModels.

## Криптографический формат клиента

Backend передаёт opaque ciphertext. Для interoperability между экземплярами этого iOS-клиента plaintext внутри AES-GCM кодируется как JSON:

```json
{"v":1,"kind":"text","text":"..."}
```

`data` содержит `ciphertext || 16-byte GCM tag`, `iv` — 12-byte nonce. Per-device message key оборачивается RSA-OAEP-SHA-256, как требует backend contract.

## Ограничения MVP

- файловые вложения, encrypted key backup, push-уведомления, privacy export (`GET /me/export`) и admin UI пока не реализованы;
- локальный кэш сообщений нужен для offline UX и защищён iOS Data Protection, но не шифруется дополнительным ключом на уровне приложения; при logout, инвалидировании сессии или удалении аккаунта он очищается;
- backend docs не описывают точный response schema `GET /chats` и `GET /devices`, поэтому клиент декодирует их максимально tolerant и использует безопасные fallback'и;
- если в `GET /chats` direct chat не содержит peer user id, клиент восстанавливает его через `created_by`, deterministic direct chat id и историю; полная схема API позволит убрать этот fallback;
- history UI сейчас загружает последние 100 сообщений без infinite scroll pagination.
