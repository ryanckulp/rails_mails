# rails_mails — design

Date: 2026-11-29
Author: Ryan Kulp (published as `ryanckulp`, repo `github.com/ryanckulp/rails_mails`, MIT)

## Intent

Two jobs, one gem:

1. **Mail log.** Every email a Rails app actually delivers is written to a `mail_logs` table, so admins and support can confirm "yes, we sent you that, here's what it said" without opening Postmark/SendGrid.
2. **Broadcasts.** An admin types a short plaintext message, pastes a list of user IDs, picks an approved "send as" address, and the gem sends one 1:1 transactional email per user. This replaces the current routine of ActiveAdmin query → CSV export → Gmail BCC or Google Sheets + YAMM.

First consumer is TRMNL core (Rails 8.1, Ruby 4.0, Postgres, Devise, ActiveAdmin 4 beta, Postmark, Sidekiq). The gem is public and must not assume TRMNL; GetReviews (Rails 7.0, Administrate) is a plausible second consumer.

Prior art this replaces: GetReviews' in-app `MailLog` (`ApplicationMailer#create_mail_log` as an `after_action`, Administrate dashboard, custom show view rendering `body.html_safe`).

## Goals

- Log every delivered email from any mailer in the host app, including Devise and other gems' mailers.
- Readable log UI: list + search, single-email view showing plaintext or rendered HTML.
- Broadcast composer with preview, test-send, and per-recipient delivery tracking.
- Self-contained admin UI mounted like Sidekiq Web / Blazer, working regardless of the host's admin framework.
- Small install: one generator, one initializer, one `mount` line.

## Non-goals

- Marketing email features: templates, HTML composer, open/click tracking, scheduling, A/B tests, segments built in the UI. Recipients are pasted IDs/emails; querying happens elsewhere (ActiveAdmin, Blazer, console).
- Importing GetReviews' existing `mail_logs` data.
- Storing attachments (only their filenames).
- Provider webhooks (bounces, opens). The log records what the app handed to the provider, plus the provider's message ID so support can look it up.

## Anti-goals (failure even if it "works")

- **Logging email that was never sent.** A log row must mean the app handed the message to the delivery method successfully (or, explicitly, that it was suppressed — see status).
- **Exposing working secrets to admins.** Password-reset, unlock, confirmation, and similar token links must not be readable in the log by default.
- **XSS or style bleed in the admin.** Email HTML must never be injected into the admin page's DOM.
- **An accidental blast.** Sending to the wrong list, sending twice on a double-click, or re-sending on job retry.
- **An open admin.** If auth isn't configured, the engine refuses every request.

## Findings that shaped the design (verified)

- `Mail::Message#deliver` (mail 2.9.1, `lib/mail/message.rb:250`) calls `inform_observers` **even when `perform_deliveries` is false** — `do_delivery` just skips the send. So an observer alone still logs suppressed mail; it must check `message.perform_deliveries`. TRMNL's `ApplicationMailer#skip_delivery_when_switched_off` sets exactly that flag for unsubscribed users.
- If the delivery method raises, `inform_observers` is never reached, so failed sends are naturally not logged as delivered.
- Devise mailers inherit `ActionMailer::Base`, not the host's `ApplicationMailer` (TRMNL leaves `config.parent_mailer` at its default), so an `ApplicationMailer` callback misses them; an observer catches them.
- postmark-rails sets `message['X-PM-Message-Id']` after a successful send (`postmark/api_client.rb:390`) and supports `message.message_stream=`.
- GetReviews issues to avoid: `from_address`/`reply_to` stored as `Array#to_s` (`["support@…"]`); only `action_name` stored as "mailer" (ambiguous across mailers); `mail.body.encoded` stores raw MIME for multipart mail; `.html_safe` body rendering (XSS + the email's footer leaking into the admin layout); `@account` ivar coupling for association.

## Approaches considered

- **A. Mountable engine with its own small admin UI** — *chosen.* Works in any host (ActiveAdmin, Administrate, none). The composer needs custom UI anyway. More work up front: three-to-five screens.
- **B. Model + logging only; host builds screens in its own admin.** Least gem code, but the composer would be rebuilt per admin framework, and the gem is much less useful published.
- **C. A plus an ActiveAdmin resource generator.** Deferred; can be added later without changing A.

## Design

### Configuration principle

Every feature, toggle and hook lives in **one place: `config/initializers/rails_mails.rb`** (`RailsMails.configure do |config| … end`), generated with every option present and commented. The engine never stores settings in the database. The admin UI exposes **per-use choices** (sender picker, Text/HTML toggle, filters, cancel/retry) and a **read-only Settings page** showing the effective configuration (lambdas shown as "custom"), so admins can see what's active without reading code. *(Ryan: config in one spot; GUI for runtime-friendly options. Editable-in-GUI settings deliberately not in v1 — they'd need a settings table, cross-process cache invalidation, and would let any admin change security-relevant values like the sender whitelist and recipient cap.)*

### Capture (logging)

- On engine load, register an ActionMailer **observer** (`ActionMailer::Base.register_observer`) and an `on_load(:action_mailer)` concern that adds an `after_action` to every mailer which stashes context on the `Mail::Message` object as a Ruby instance variable (not a header, so nothing extra is transmitted): mailer class name, action name, and an optional explicit recipient record.
- Observer `delivered_email(message)`:
  - `perform_deliveries == false` → write row with `status: "suppressed"` if `config.log_suppressed` (default **true** — useful for "why didn't I get it?"), else skip.
  - Otherwise `status: "delivered"`.
  - Skip entirely if `config.exclude` (lambda on message) returns true.
  - Mail sent outside ActionMailer (raw `Mail.deliver`) has no context: logged with `mailer: nil`.
- Logging must never break delivery: any exception while writing the log is rescued and reported via `Rails.error.report`, then swallowed.
- Mailers can associate a record explicitly: `rails_mails_recipient(@user)` inside a mailer action. Otherwise, if `config.recipient_class` is set (e.g. `"User"`) and the message has exactly one `to` address, the gem looks it up by `config.recipient_email_attribute` (default `:email`). No match → no association.

### Redaction

- `config.redact_mailers` defaults to `["Devise::Mailer"]`. Matching messages are logged with full metadata (to, subject, mailer, action, time, status) but bodies replaced by `"[redacted by rails_mails]"`. Support still sees "reset email sent at 14:02."
- `config.redact` optional lambda `(message) -> bool` for host-specific cases (magic links, etc.).

### Data model

Table names are unprefixed per Ryan's preference. Models live in the gem namespace.

`RailsMails::MailLog` → table `mail_logs`

| column | type | notes |
|---|---|---|
| mailer | string | `"UserMailer"`; null for non-ActionMailer mail |
| action | string | `"low_battery_notification"` |
| status | string | `delivered` / `suppressed` / `failed` (failed: broadcasts only, see below) |
| to, cc, bcc, from, reply_to | string | comma-joined plain addresses, never `Array#to_s` |
| subject | string | |
| text_body | text | text part, or text derived from HTML when no text part exists |
| html_body | text | HTML part when present |
| attachments | json | filenames + content types only |
| message_id | string | RFC Message-ID |
| provider_message_id | string | e.g. `X-PM-Message-Id` when present |
| recipient_type / recipient_id | polymorphic | optional |
| broadcast_id | bigint | optional FK |
| error | text | for failed broadcast sends |
| created_at | datetime | = delivery time; no `updated_at` (rows are immutable) |

Indexes: `to`, `created_at`, `[mailer, action]`, `[recipient_type, recipient_id]`, `broadcast_id`, `provider_message_id`.

`json` (not `jsonb`) so the gem stays database-agnostic; the dummy app tests on SQLite and Postgres.

Convenience: `RailsMails::MailLog.sent?(to:, mailer:, action:, since:)` (ported from GetReviews' `already_sent?`).

`RailsMails::Broadcast` → table `mail_broadcasts`: `subject`, `body` (plaintext), `from`, `reply_to`, `message_stream`, `recipient_count`, `sent_by_id`, `sent_by_label`, `status` (`sending` / `sent` / `cancelled`), timestamps. No draft state: preview re-posts the form; the record is created only at Send. *(Builder-check call.)*

`RailsMails::BroadcastRecipient` → table `mail_broadcast_recipients`: `broadcast_id`, `recipient_type`, `recipient_id`, `email`, `status` (`pending` / `sending` / `sent` / `failed` / `skipped` / `cancelled`), `error`, `attempts`, `mail_log_id`, timestamps. Unique index on `[broadcast_id, recipient_type, recipient_id]`. This is the per-recipient ledger that makes sends idempotent; it is written before anything is sent, so `mail_logs` stays "rows mean delivered". *(Builder-check call — replaces a json `recipient_ids` column.)*

Table names are configurable (`config.table_names = { mail_logs: "mail_logs", broadcasts: "mail_broadcasts", broadcast_recipients: "mail_broadcast_recipients" }`, also accepted as install-generator options) because `mail_logs` is a common name and GetReviews already has one. *(Builder-check call.)*

### Body display

- Show page has a **Text / HTML** toggle (plain links `?view=text|html`, no JS). Default from `config.default_view` (`:text`; `:html` available). `config.html_preview = false` hides the HTML option entirely for hosts that never want it.
- HTML renders inside `<iframe sandbox srcdoc="…">` with an empty `sandbox` attribute (no scripts, no same-origin, no top navigation). Remote images load normally (configurable `config.block_remote_images`, default false).
- Text view: escaped `text_body` with line breaks preserved; derived text keeps bold as `**bold**`-style emphasis rendered as `<strong>` after escaping (matching what GetReviews surfaced). Exact text-derivation approach is the builder's call (Nokogiri is already a Rails dependency).

### Admin UI (engine)

- `mount RailsMails::Engine => "/admin/mails"` inside the host's own auth constraint (TRMNL: inside the existing `authenticated :user, lambda(&:admin?)` block in `config/routes.rb`).
- Defense in depth: `config.authorize = ->(controller) { … }` is **required**; if unset or falsy, every engine request returns 403. `config.parent_controller` defaults to `"ActionController::Base"` (Devise's `current_user` is available there).
- `config.authorize_broadcasts = ->(controller) { … }` — separate gate for composing/sending/cancelling; defaults to `config.authorize`. Broadcast links are hidden when it fails, so support can read logs without being able to email the user base. *(Builder-check call.)*
- `config.current_admin = ->(controller) { controller.current_user }` — used to stamp broadcasts.
- Server-rendered ERB, one layout with inline CSS, no asset-pipeline or JS-bundler dependency (works with Propshaft, Sprockets, importmap, or nothing). Visual style: plain, dense, close to ActiveAdmin's look; detailed styling is the builder's call.
- Screens:
  1. **Log index** — newest first; columns: time, to, mailer#action, subject, status. Search box (matches to/subject), filters for mailer#action and status, date range. Simple built-in pagination (no Kaminari/Pagy dependency).
  2. **Log show** — metadata, Text/HTML toggle, link to recipient if associated, link to broadcast if any. Read-only: no edit, no destroy.
  3. **Broadcasts index** — list with counts by status.
  4. **New broadcast** — form (below).
  5. **Broadcast show** — message, sender, who sent it, progress (delivered / failed / pending), list of its mail logs.
  6. **Settings** — read-only view of the effective configuration.
- Deep-link helper so hosts can link from a user page: `rails_mails.mail_logs_path(to: user.email)` (TRMNL: a link on the ActiveAdmin user show page + a sidebar menu item in `config/initializers/active_admin.rb`).

### Broadcasts

Broadcasts are for **transactional-style messages to a small, specific group** — e.g. "users with plugin X enabled" or "owners of device model Y" being told something changed on their account. Typical size: a few dozen; maximum ~100–200; never thousands (Ryan). The compose page carries short help text saying so: transactional notices only, not feature announcements or marketing.

v1 sends everything through the host's default (transactional) delivery settings. A message-stream picker (Postmark broadcast stream, with the unsubscribe handling it requires) is a planned later addition, not v1; the `message_stream` column is kept so it can be added without a migration.

Form fields:
- **From** — select from `config.senders` (array of `"Name <addr>"` strings; required for broadcasts; empty list disables the feature).
- **Reply-to** — optional free text, default blank (replies go to From).
- **Subject**, **Body** (plaintext textarea).
- **Recipients** — textarea: user IDs or email addresses, separated by commas/whitespace/newlines. Every input must resolve to a `config.recipient_class` record (required for broadcasts); addresses that match no record are listed as unknown and not sent. *(Builder-check call — keeps merge fields, skip rules and idempotency keyed on a record.)*

Merge fields use **Liquid** (`liquid >= 5.6, < 6` runtime dependency — 5.6 introduced `Liquid::Environment`; pure Ruby, already in TRMNL core at 5.14) rather than a hand-rolled parser: `Hi {{ first_name | default: "there" }},`. Templates are parsed in a configurable environment: `config.liquid_environment = -> { Liquid::Environment.default }` by default; TRMNL sets `-> { TRMNL::Liquid.new }` to get trmnl-liquid's extra filters (trmnl-liquid already depends on `liquid`, so the app still has exactly one Liquid gem). Subject and body are each parsed with `Liquid::Template.parse(src, environment:)` and rendered with `render!(vars, strict_variables: true, strict_filters: true)`, so a typo'd variable or filter raises at preview and blocks sending. Variables come only from `config.merge_fields = ->(recipient) { { "first_name" => recipient.first_name } }` — a plain hash of strings, never the record itself, so templates can't reach other attributes. The compose page lists the available variables. Output is plaintext, so no HTML escaping is involved. *(Ryan asked for Liquid over a custom parser.)*

Flow: **Compose → Preview → Send.**
- `config.max_recipients` (default **500**) is a hard cap, enforced at preview and send — a guard against pasting the wrong list.
- Preview resolves recipients via `config.recipient_class` (IDs by primary key, emails by email attribute) and shows: resolved count, unknown inputs, duplicates removed, recipients skipped by `config.broadcast_skip_if` (optional lambda — e.g. host-level "no emails" flags), and the rendered email for the first recipient.
- **Send test to me** — sends the rendered email to `current_admin`'s email, not logged against the broadcast.
- **Send** requires typing the recipient count to confirm. The broadcast and all its `BroadcastRecipient` rows (`pending`, or `skipped` with reason) are created in one transaction (form token prevents double-submit), status → `sending`.
- Delivery: one fan-out ActiveJob enqueues one job per recipient (`perform_all_later`; host's ActiveJob adapter, TRMNL = Sidekiq). At this scale preview runs synchronously in the request; no batching or throttling is needed. Sends via `RailsMails::BroadcastMailer < ActionMailer::Base`, **text/plain only**, no layout — so it reads like a 1:1 email.
- **At-most-once:** each job atomically flips its recipient row `pending → sending` (conditional update); if that update matches nothing it exits. After the send it marks `sent` and links the `mail_log`. A job that dies after the provider accepted the mail leaves the row in `sending`; it is shown as "unknown — check provider" and never auto-resent. A missed email is preferred over a duplicate. *(Builder-check call.)*
- **Failures:** permanent errors (provider rejects recipient/input — e.g. `Postmark::InactiveRecipientError`, `Postmark::ApiInputError`; configurable via `config.permanent_delivery_errors`) → `failed` immediately, also written to `mail_logs` with `status: "failed"`. Anything else (timeouts, 5xx, 429) → row back to `pending`, retried with backoff up to 5 attempts, then `failed`. *(Builder-check call.)*
- **Cancel** button on a sending broadcast: flips remaining `pending` rows to `cancelled`; in-flight jobs see that and exit. **Retry failed** button re-queues `failed` rows. *(Builder-check call.)*
- Broadcast flips to `sent` when no rows are `pending` or `sending`.

### Retention

- `config.retain_for` (default `nil` = keep forever). When set, `rake rails_mails:purge` deletes older rows in batches; hosts schedule it (TRMNL: sidekiq-cron). Broadcast records are kept.

### Install

`bundle add rails_mails` → `rails g rails_mails:install` generates migrations + `config/initializers/rails_mails.rb` with every option commented. The README shows the mount line and auth setup for Devise, plus an ActiveAdmin menu snippet.

### Compatibility & packaging

- Ruby ≥ 3.2, Rails ≥ 7.1 (7.0 is EOL; GetReviews would need its planned upgrade first). CI matrix: Rails 7.1, 7.2, 8.0, 8.1 × SQLite + Postgres.
- Dependencies: `rails` (railties, actionmailer, activerecord, activejob) and `liquid >= 5.6, < 6`.
- Tests: Minitest with an engine dummy app (Rails' engine default; fewer dependencies).
- Gemspec author `ryanckulp`, homepage `https://github.com/ryanckulp/rails_mails`, MIT license, CHANGELOG, README.

### TRMNL integration (follow-up PR in `trmnl/core`, after the gem's first release)

Add gem, run installer, mount inside the admin `authenticated` block, ActiveAdmin sidebar item + user-page link, initializer with TRMNL senders, merge fields and `liquid_environment: -> { TRMNL::Liquid.new }`, `recipient_class: "User"`, `redact_mailers` kept at default, purge schedule if retention is set.

## Later (not v1)

- Message-stream picker + unsubscribe handling for announcement-style sends.
- ActiveAdmin resource generator (approach C).

## Left to the builder

Internal class layout, exact CSS, pagination mechanics, HTML-to-text conversion details, job class names, migration file split, generator internals, how the form token is implemented.
