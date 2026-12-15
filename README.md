# Amini iOS

Нативный iOS-клиент мессенджера Amini на SwiftUI с Clean Architecture + MVVM.

## Что уже есть

- регистрация и вход без auto-login после регистрации;
- refresh-сессии через backend cookie flow, при этом refresh-cookie хранится в Keychain и не попадает в системное cookie storage;
- RSA-2048 ключ устройства в Keychain и регистрация SPKI public key;
- end-to-end encrypted текстовые сообщения (AES-GCM + RSA-OAEP-SHA-256 wrapped keys);
- личные и групповые чаты;
- realtime через WebSocket без JWT в query;
- durable sync через `/sync`, повторная отправка outbox после reconnect;
- локальный кэш чатов/сообщений, зашифрованный AES-GCM ключом из Keychain поверх iOS Data Protection;
- поиск пользователей, создание групп, управление участниками и mute чатов;
- страницы истории, зашифрованные вложения и экспорт данных аккаунта;
- доступ к административным и audit API с проверкой прав на сервере;
- список/переименование/отзыв устройств, смена пароля, logout и удаление аккаунта;
- необязательный локальный код-пароль приложения с разблокировкой через Face ID/Touch ID, когда биометрия доступна;
- обнаружение смены fingerprint с явным подтверждением нового ключа перед отправкой;
- воспроизводимая сборка проекта и `.ipa` через GitHub Actions.

## Требования

- macOS с Xcode 16+ для сборки через Xcode, либо Linux/WSL со Swift 6.4 и xtool 2.x для локальной кросс-сборки;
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

## Локальная сборка через xtool на Linux/WSL

Репозиторий дополнительно содержит SwiftPM/xtool-конфигурацию (`Package.swift`, `xtool.yml`, `XToolInfo.plist`). Основная CI-сборка по-прежнему использует XcodeGen и `xcodebuild`; xtool не заменяет её, а даёт локальный способ собрать приложение без macOS.

1. Установите Swift 6.4, `zip` и xtool 2.x. Используйте официальный релиз/AppImage xtool: если при запуске возникает crash про `SwiftBuild_SWBAndroidPlatform`, установленный пакет не содержит необходимые SwiftBuild resource bundles.
2. Скачайте Xcode 27.1 `.xip` с Apple Developer и установите Darwin SDK:

   ```bash
   xtool sdk install /path/to/Xcode.xip --slim
   ```

3. Из корня репозитория выполните:

   ```bash
   xtool dev build --configuration release --ipa
   ```

IPA появится как `xtool/Amini.ipa`. Этот файл предназначен для последующей переподписи бесплатным Apple-сертификатом/сайдлоадером. xtool 2.x может добавить ad-hoc signature даже без `--sign`: это не Apple development/distribution подпись, а `.mobileprovision` в IPA отсутствует. Строго unsigned artifact без `_CodeSignature` по-прежнему собирается в GitHub Actions.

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

Backend передаёт opaque ciphertext. Клиент реализует профиль `amini-e2ee-1` из `docs-api/encryption.md`: AAD — точные UTF-8 байты `chat_id:client_msg_id:sender_device_id` в каноническом lowercase, текст внутри AES-GCM кодируется как JSON:

```json
{"v":1,"kind":"text","text":"..."}
```

`data` содержит `ciphertext || 16-byte GCM tag`, `iv` — 12-byte nonce. Per-device message key оборачивается RSA-OAEP-SHA-256. Метаданные вложения — JSON `kind:"file"`; байты файла шифруются отдельным ключом с AAD `file:` + обычный AAD сообщения. Контрольные векторы находятся в `docs-api/e2ee-vectors.json` и используются в `E2EEVectorTests`.

## Ограничения MVP

- ручное резервирование ключа и перенос истории требуют экспортируемого RSA-ключа; сценарий реализован, но ещё не проверен на двух реальных устройствах;
- нативные push-уведомления невозможны без нового контракта backend: текущий API принимает Web Push, а не APNs-токен;
- локальный кэш сообщений нужен для offline UX, шифруется AES-GCM ключом из Keychain и дополнительно защищается iOS Data Protection; при logout, инвалидировании сессии или удалении аккаунта активный scoped-кэш очищается;
- документация backend v1.1 закреплена в `docs-api/` вместе с исходным commit; DTO чатов и устройств декодируются по опубликованной схеме;
- direct peer извлекается из `GET /chats/{chat_id}` (`members`), но отображение имени для собеседника без отдельного endpoint может потребовать поиска по пользователям;
- старые кэши из общего `Amini/Messages` сохраняются на диске в зашифрованном виде, но не импортируются автоматически в новый scope: принадлежность старого кэша серверу и аккаунту достоверно неизвестна.
