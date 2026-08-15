# Ebco Distribution — WMS Frontend (Flutter)

Cross-platform (**web + mobile**) client for the WMS v2 API, built with Flutter.
It replaces the old server-rendered HTML page (`app/web/index.html` in the
backend repo) with a single Flutter codebase that runs in the browser, on
Android, and on iOS.

## Features (parity with the old web UI)

- **Login** (JWT bearer auth; token persisted via secure storage)
- **Overview** — KPIs + recent orders
- **Orders** — list, create, view detail, approve / reject / cancel, and fulfil
  (generate picklist → enter picked quantities → complete)
- **Stock** — on-hand by product/warehouse, receive & adjust
- **Products** (SKUs) — list + create
- **Dealers** — list + create
- **Warehouses** — list + create

The UI is adaptive: a navigation rail on wide screens (web/tablet) and a bottom
navigation bar on phones.

## Architecture

| Layer | Choice |
|-------|--------|
| State management | **Riverpod 3** (`Notifier` + `FutureProvider`) |
| HTTP | **Dio** with a bearer-token request interceptor |
| Routing | **go_router** with an auth-gated redirect |
| Token storage | **flutter_secure_storage** |

```
lib/
  core/        config, Dio client + error mapping, theme, formatters
  models/      Dart mirrors of the backend Pydantic schemas
  state/       auth notifier + repositories and data providers
  screens/     login, app shell, and the 6 feature screens
  widgets/     shared UI (status badge, KPI card, async view, ...)
  router.dart  go_router config + auth redirect
  main.dart    ProviderScope + MaterialApp.router
```

## Prerequisites

- Flutter SDK (3.44+) — `flutter doctor`
- The **WMS backend** running and reachable — this is now the `wms-tool` repo
  (`api-server-flask`), which absorbed the former `wms-v2-backend`. Bring it up
  with `docker compose up` from the `wms-tool` root; the API is served through
  nginx at `http://localhost:5002`, with the mobile routes under `/api/v1/*`.

> The backend must allow CORS for the browser build. That's already wired
> (`flask-cors`, `CORS(app)` — all origins in development).

## Running

```bash
flutter pub get

# Web (Chrome)
flutter run -d chrome

# iOS simulator / Android emulator
flutter run
```

Default login: **admin / admin** (after the backend's `./start.sh` seeds it).

## Configuring the API base URL

Defaults to `http://localhost:5002` (the `wms-tool` backend). Override without
touching code:

```bash
# Point at a LAN backend
flutter run -d chrome --dart-define=API_BASE_URL=http://192.168.1.10:5002

# Android emulator: localhost is the emulator itself, so use 10.0.2.2 for the host
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:5002
```

### Dev auto-login (optional)

For screenshots / quick iteration you can have the app skip the login screen and
authenticate automatically. It's inert unless the define is set, so production
builds are unaffected:

```bash
flutter run -d chrome --dart-define=DEV_LOGIN=admin:admin
```

## Building for release

```bash
flutter build web                 # -> build/web (static, deploy anywhere)
flutter build apk                 # Android — defaults to production now;
                                  # pass --dart-define=API_BASE_URL=... for a local backend
flutter build ipa                 # iOS (needs Xcode signing)
```
