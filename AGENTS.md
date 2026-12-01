# Flutter & Supabase BaaS Project

This project is a Flutter application backed by Supabase Backend-as-a-Service (BaaS).

## Technology Architecture
- **Frontend**: Flutter + Dart (`dodo_universe_flutter/`)
- **Authentication**: Supabase Auth (managed via `supabase_flutter`)
- **Database**: Supabase PostgreSQL with Row Level Security (RLS)
- **Database API**: Supabase auto-generated PostgREST client
- **Server-side Logic**: Supabase Edge Functions (`supabase/functions/` in TypeScript/Deno)
- **File Storage**: Supabase Storage
- **Local / CLI Assets**: `supabase/` (config.toml, migrations, functions)

## Strict Development Rules
1. **Security Isolation**:
   - Only the public `anon` / publishable key is permitted in the Flutter client.
   - NEVER embed the `service_role` key or database connection password in Flutter code, assets, or Git.
   - Enforce Row Level Security (RLS) on all database tables.

2. **Database Schema**:
   - Write database migrations as SQL in `supabase/migrations/`.
   - Never run destructive SQL (`DROP TABLE`, `TRUNCATE`) without explicit user approval.
   - Do not create business tables until the data model is explicitly approved.

3. **Checklist After Making Changes**:
   - `flutter analyze` in `dodo_universe_flutter`
   - `flutter test` in `dodo_universe_flutter`
   - Test UI / compilation with `flutter build apk --debug`

4. **Permanent Responsive Design Rule**:
   - Responsiveness is a mandatory, permanent requirement across all DODO Universe applications (Customer App, Vendor App, Admin App).
   - Every screen, feature, page, component, form, dialog, and table must adapt gracefully across mobile phones (<600px), tablets (600px–1024px), laptops, and desktop monitors (>1024px).
   - Never build mobile-only or desktop-only layouts postponing responsiveness for later.
   - Always reuse the unified responsive builders and utilities:
     - Customer & Vendor App: `dodo_universe_flutter/lib/core/responsive/responsive_layout.dart` (`ResponsiveBuilder`, `ResponsiveContainer`, `ResponsiveRowColumn`).
     - Admin App: `dodo_universe_admin_flutter/lib/core/responsive.dart` (`AdminResponsiveBuilder`, `AdminResponsiveRowColumn`).
   - Tables and filter rows must support horizontal scrolling on narrow viewports; dialogs must be constrained with `ConstrainedBox(maxWidth: ...)`; multi-item inputs must collapse into columns on compact viewports.
