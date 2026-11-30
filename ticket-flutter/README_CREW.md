# ticket-flutter — 3-Member Crew Guide (Phase 0 Foundation)

Multi-platform Flutter frontend for the QA Software & Ticketing System (`ticket-backend`).
Supports **Android**, **iOS**, **Windows**, **macOS**, and **Web** using the shared Blue & Dark Navy design system (`#2563EB`, `#1E3A8A`, `#0F172A`, `#F1F5F9`).

---

## 1. Prerequisites & Environment

- **Flutter SDK**: `>= 3.x` (Dart `^3.14.0`).
- **Windows Desktop Builds**: Plugins (`flutter_secure_storage`, etc.) require symlinks. Enable **Developer Mode** in Windows Settings (`start ms-settings:developers`) before running `flutter run -d windows`.
- **Install dependencies**:
  ```bash
  cd ticket-flutter
  flutter pub get
  ```

---

## 2. Running Against `ticket-backend`

Configure the backend base URL at build/run time using `--dart-define=API_BASE=...` (see `lib/core/config/app_config.dart`).
Defaults to `http://localhost:5000/api` when omitted.

Examples:
- **Windows / macOS / Web (local backend)**:
  ```bash
  flutter run -d windows --dart-define=API_BASE=http://localhost:5000/api
  ```
- **Android Emulator (maps `10.0.2.2` to host `localhost`)**:
  ```bash
  flutter run -d android --dart-define=API_BASE=http://10.0.2.2:5000/api
  ```
- **Physical Phone (use your machine's LAN IP)**:
  ```bash
  flutter run --dart-define=API_BASE=http://192.168.1.50:5000/api
  ```

`SocketService` (`lib/core/network/socket_service.dart`) automatically strips `/api` from `API_BASE` to connect to the Socket.IO server and passes the JWT token in `auth: { token }`.

---

## 3. Shared Phase 0 Architecture (`lib/core/` & `lib/shared/`)

**Do not duplicate these files per feature.** All 3 crew members import directly from:
- `lib/core/config/app_config.dart` — `AppConfig.apiBaseUrl`, `AppConfig.socketUrl`, `AppConfig.resolveMediaUrl(...)`
- `lib/core/storage/auth_storage.dart` — `AuthSession`, `authProvider` (`NotifierProvider<AuthController, AuthSession>`), secure token storage + `SharedPreferences` theme/user cache
- `lib/core/network/dio_client.dart` — `dioClientProvider` (`Dio` with `Authorization: Bearer <token>` interceptor + `401` auto-sign-out + `ApiException`)
- `lib/core/network/socket_service.dart` — `socketServiceProvider` (Socket.IO client + broadcast `events` stream)
- `lib/core/theme/app_theme.dart` — `AppColors`, `AppTheme.light`, `AppTheme.dark`
- `lib/core/routing/role_routes.dart` — `RoleRoutes.navItemsFor(role)` & `RoleRoutes.homeFor(role)`
- `lib/core/routing/app_router.dart` — `appRouterProvider` (`GoRouter` with auth & admin role guards)
- `lib/shared/widgets/` — `ResponsiveShell`, `StatusBadge`, `showConfirmDialog`

---

## 4. Crew Track Ownership (3 Parallel Feature Tracks)

After Phase 0 is pulled, split into 3 non-overlapping feature folders under `lib/features/`:

1. **Member A — Auth, Dashboards & Admin (`lib/features/auth/`, `lib/features/dashboard/`, `lib/features/admin/`)**
   - Login, Force Password Change, Profile, Dark/Light toggle
   - Role Dashboards (`Admin`, `Project Lead`, `QA Lead`, `Developer`, `QA Member`)
   - Admin Users (`/admin/users`), Admin Departments (`/admin/departments`), Analytics (`/analytics`)

2. **Member B — Tickets & Workspace (`lib/features/tickets/`, `lib/features/notifications/`)**
   - Ticket List, Filters, Create Ticket, Ticket Detail (status transitions, resolution details, media attachments, comments/chat)
   - Developer Ticket Queue & Real-Time Notifications (`SocketService`)

3. **Member C — Projects & QA Test Sheets (`lib/features/projects/`, `lib/features/sheets/`)**
   - Projects List & Project Workspace
   - Test Sheet Editor (responsive desktop table / mobile card view, cell editing, Pass/Fail status, screenshot upload, auto-ticket raising, export)

When a track finishes a screen, replace the matching `_ModulePlaceholderScreen` route in `lib/core/routing/app_router.dart` with the real screen widget.

---

## 5. Verification Before Pushing

```bash
cd ticket-flutter
flutter analyze
flutter test
```
