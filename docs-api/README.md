# Backend contract snapshot

Source: https://github.com/aleksejeei/amini_backend/tree/fd7016d56c632d607ecf7dcbaabb0c25e81a5760/docs

Branch at snapshot: `beta`. Commit: `fd7016d56c632d607ecf7dcbaabb0c25e81a5760`.
The files under `routes/`, `websocket.md`, `encryption.md`,
`e2ee-vectors.json`, and `ios-review.md` are byte-for-byte copies of the
backend documentation. `ios-review.md` describes an earlier client revision;
the current routes and crypto profile take precedence.
Review upstream changes and update this snapshot before changing network code.
All JSON DTOs belong to Data; Core transports opaque data and Domain/UI use
domain models only.

| Contract | Data/transport | Domain/UI | Status at snapshot |
| --- | --- | --- | --- |
| `POST /register`, `/login`, `/auth/refresh`, `/logout`, `/auth/change-password` | `AuthAPI`, `AuthDTO`, `HTTPClient` | `AuthRepository`, Auth, Settings | Implemented; error-code refresh gating updated |
| `GET /users`, `/users/{id}/keys`, `/devices`; `POST /devices`; `PATCH/DELETE /devices/{id}` | `UserAPI`, `UserDTO+Types` | `UserRepository`, NewChat, Settings | Implemented; strict decoding under test |
| `GET /chats`, `/chats/{id}`, `/groups`, `/groups/{id}`; `POST /groups`; membership changes; `PATCH /chats/{id}/notifications` | `ChatAPI`, `ChatDTO` | `ChatRepository`, Chats, Conversation | Implemented; group roles require backend smoke test |
| `GET /history`, `/sync`; WS auth, reauth, message, ack, read, presence and updates | `ChatAPI`, `MessageDTO`, `RealtimeService` | `MessageRepository`, Chats, Conversation | Pagination and durable cursor changes; needs offline/WS integration test |
| `POST /files`, `GET /files/{id}` | `FileAPI`, `FileCrypto` | Conversation | Implemented; E2EE vector test; upload/download integration pending |
| Key backups and `GET/POST /history/recovery` | `RecoveryAPI`, `KeyBackupCrypto` | Settings/recovery | Manual flow implemented for exportable RSA; end-to-end recovery pending |
| `GET /me/export`, `DELETE /me` | `PrivacyAPI` | Settings | Implemented; export uses temporary protected file |
| `/admin/users`, `/audit`, `/audit/verify`, `/admin/metrics` | `AdminAPI`, `AdminDTO` | Admin/audit screen | Implemented; roles enforced by backend |
| `/healthz`, `/readyz`, `/metrics` | `DiagnosticsAPI` | Settings | Health/readiness implemented; `/metrics` internal-only |
| `POST/DELETE /push/subscribe` | Web Push only | Native iOS push | Blocked: APNs is not Web Push |

WS `set_pubkey` and `get_pubkey` are alternatives to the implemented HTTP
key operations, not additional key registrations. The admin response's
PascalCase/RFC3339 format is an explicit backend v1.1 exception. Native
notifications require a new APNs backend contract; never send an APNs token to
the existing Web Push subscription endpoint.
