# rails_mails Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A public Rails engine gem that logs every delivered email to the database and lets admins send small plaintext 1:1 broadcasts, with its own mountable admin UI.

**Architecture:** A mountable, namespace-isolated engine (`RailsMails::Engine`). Capture is an ActionMailer observer plus an `after_action` that stashes context on the `Mail::Message`. Broadcasts are a per-recipient ledger table driven by ActiveJob. The UI is server-rendered ERB with inline CSS. All configuration lives in one `RailsMails.configure` block.

**Tech Stack:** Ruby ≥ 3.2, Rails ≥ 7.1 (railties, actionpack, actionmailer, activerecord, activejob), Liquid ≥ 5.6 < 6, Nokogiri (via Rails), Minitest, SQLite + Postgres in CI.

**Spec:** `docs/superpowers/specs/2026-11-29-rails-mails-design.md`. Read it before starting any task.

## Global Constraints

- Gem name `rails_mails`, module `RailsMails`, author `ryanckulp`, homepage/source `https://github.com/ryanckulp/rails_mails`, license MIT. Leave `spec.email` out. Ryan adds it if he wants it.
- `required_ruby_version >= 3.2`. Runtime deps only: `railties`, `actionpack`, `actionmailer`, `activerecord`, `activejob` (all `>= 7.1`), `liquid >= 5.6, < 6`. No Kaminari/Pagy, no JS or CSS build tooling, no asset pipeline dependency.
- Default table names: `mail_logs`, `mail_broadcasts`, `mail_broadcast_recipients`. Every model reads its name from `RailsMails.config.table_names`.
- Redacted body text, exact: `[redacted by rails_mails]`.
- Defaults: `max_recipients = 500`, `max_delivery_attempts = 5`, `log_suppressed = true`, `redact_mailers = ["Devise::Mailer"]`, `default_view = :text`, `html_preview = true`, `block_remote_images = false`, `retain_for = nil`, `parent_controller = "ActionController::Base"`, `per_page = 50`.
- Every configurable behavior is an attribute of `RailsMails::Configuration` and appears, commented, in the generated initializer. No settings are stored in the DB.
- The engine refuses every request (403) unless `config.authorize` returns truthy.
- Email HTML is only ever rendered inside `<iframe sandbox srcdoc="…">` with an empty `sandbox` attribute, never inline.
- Logging never raises into delivery: rescue, `Rails.error.report`, swallow.
- Tests: Minitest, engine dummy app at `test/dummy`. `bin/rails test` must pass on SQLite. CI also runs Postgres.
- New repo: commit straight to `main`. Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Addresses with display names or mixed case** (`"Jane <Jane@X.com>"`): the log stores `jane@x.com`-style plain addresses as given (no names, no brackets), the recipient lookup matches case-insensitively, and the broadcast resolver accepts `Name <addr>` and uppercase input. Tests go in Tasks 3 and 6.
2. **Encoded or non-UTF-8 parts** (quoted-printable, base64, ISO-8859-1): bodies are stored as decoded UTF-8, never raw MIME. Test goes in Task 3.
3. **A log whose recipient record has been deleted**: the show page renders "deleted" and doesn't 500. A broadcast recipient deleted before its job runs is marked `failed` with "recipient no longer exists". Tests go in Tasks 5 and 7.
4. **Code reloading in development / registering twice**: the observer and `after_action` hook are installed once per process. Registering again never double-logs. Test goes in Task 4.
5. **Nil merge values**: `{{ first_name | default: "there" }}` with `first_name => nil` renders "there". `{{ first_name }}` with nil renders empty and is not treated as an unknown variable. A key missing from the hash is an error. Test goes in Task 6.

---

### Task 1: Gem scaffold, configuration object, CI

**Files:**
- Create (via generator): `rails_mails.gemspec`, `lib/rails_mails.rb`, `lib/rails_mails/engine.rb`, `lib/rails_mails/version.rb`, `test/dummy/**`, `Rakefile`, `Gemfile`
- Create: `lib/rails_mails/configuration.rb`, `test/rails_mails/configuration_test.rb`, `test/support/config_helper.rb`, `.github/workflows/ci.yml`, `gemfiles/rails_7_1.gemfile`, `gemfiles/rails_7_2.gemfile`, `gemfiles/rails_8_0.gemfile`, `gemfiles/rails_8_1.gemfile`, `LICENSE`, `.gitignore`
- Modify: `test/dummy/config/database.yml`, `test/test_helper.rb`

**Interfaces:**
- Produces: `RailsMails.configure { |config| }`, `RailsMails.config -> RailsMails::Configuration`, `RailsMails.reset_config!`. Test helper `with_rails_mails_config(**attrs) { }` restores the previous config afterwards.
- `RailsMails::Configuration` attributes (with defaults): `authorize` (nil), `authorize_broadcasts` (nil; reader falls back to `authorize`), `parent_controller` ("ActionController::Base"), `current_admin` (`->(c) { c.respond_to?(:current_user, true) ? c.send(:current_user) : nil }`), `admin_email` (`->(admin) { admin.respond_to?(:email) ? admin.email : nil }`), `log_suppressed` (true), `exclude` (nil), `redact_mailers` (["Devise::Mailer"]), `redact` (nil), `recipient_class` (nil), `recipient_email_attribute` (:email), `table_names` ({ mail_logs: "mail_logs", broadcasts: "mail_broadcasts", broadcast_recipients: "mail_broadcast_recipients" }), `default_view` (:text), `html_preview` (true), `block_remote_images` (false), `senders` ([]), `merge_fields` (`->(_r) { {} }`), `liquid_environment` (`-> { Liquid::Environment.default }`), `max_recipients` (500), `broadcast_skip_if` (nil), `permanent_delivery_errors` (["Postmark::InactiveRecipientError", "Postmark::ApiInputError"]), `max_delivery_attempts` (5), `retain_for` (nil), `per_page` (50).
- `Configuration#to_display -> Array<[String, String]>`: every attribute name with its value; Procs shown as `"custom"`, nil as `"not set"`. The Settings page (Task 5) uses it.
- `Configuration::ATTRIBUTES -> Array<Symbol>`: the full list above. Task 2 uses it to check the initializer template is complete.

- [ ] **Step 1: Scaffold**

Run in `/Users/ryanckulp/Documents/code/rails_mails` (the spec and plan are already there):
`git init -b main && rails _8.1.1_ plugin new . --mountable --name=rails_mails --database=sqlite3 --skip-git --skip-asset-pipeline --skip-javascript --skip-hotwire --skip-action-cable --skip-active-storage --skip-action-text --skip-action-mailbox --skip-jbuilder --skip-system-test --dummy-path=test/dummy`
Expected: the generator finishes and `bin/rails test` runs with 0 failures.

- [ ] **Step 2: Fill in the gemspec**

Use the Global Constraints values. Remove the generator's TODO placeholders. Set `spec.files` to `Dir["{app,config,db,lib}/**/*", "LICENSE", "README.md", "CHANGELOG.md"]`. Add metadata keys `source_code_uri`, `changelog_uri` and `rubygems_mfa_required = "true"`. Development deps: `sqlite3`, `pg`, `puma`.

- [ ] **Step 3: Write the failing tests** in `test/rails_mails/configuration_test.rb`

```ruby
test "defaults" do
  c = RailsMails::Configuration.new
  assert_nil c.authorize
  assert_equal 500, c.max_recipients
  assert_equal 5, c.max_delivery_attempts
  assert_equal ["Devise::Mailer"], c.redact_mailers
  assert_equal "mail_logs", c.table_names[:mail_logs]
  assert_equal :text, c.default_view
  assert c.log_suppressed
end

test "authorize_broadcasts falls back to authorize" do
  c = RailsMails::Configuration.new
  gate = ->(_) { true }
  c.authorize = gate
  assert_same gate, c.authorize_broadcasts
end

test "to_display masks procs and nils" do
  c = RailsMails::Configuration.new
  c.authorize = ->(_) { true }
  row = c.to_display.to_h
  assert_equal "custom", row["authorize"]
  assert_equal "not set", row["recipient_class"]
  assert_equal "500", row["max_recipients"]
end

test "configure yields and reset restores defaults" do
  RailsMails.configure { |c| c.max_recipients = 3 }
  assert_equal 3, RailsMails.config.max_recipients
  RailsMails.reset_config!
  assert_equal 500, RailsMails.config.max_recipients
end
```

- [ ] **Step 4: Run** `bin/rails test test/rails_mails/configuration_test.rb`. Expected: FAIL with `uninitialized constant RailsMails::Configuration`.

- [ ] **Step 5: Implement** `RailsMails::Configuration` in `lib/rails_mails/configuration.rb` and the module methods in `lib/rails_mails.rb`. `lib/rails_mails.rb` requires `liquid`.

- [ ] **Step 6: Set up the dummy app and CI**
  - `test/dummy/config/database.yml` uses `ENV.fetch("DB", "sqlite3")`, with `postgresql` as the alternative (database `rails_mails_test`, host from `ENV["PGHOST"]`).
  - Each `gemfiles/rails_X_Y.gemfile` does `eval_gemfile "../Gemfile"` and pins `rails "~> X.Y.0"`.
  - `.github/workflows/ci.yml` runs a matrix of Ruby `["3.2", "3.4"]` × the four gemfiles × `DB` `[sqlite3, postgresql]`. It excludes Ruby 3.2 + Rails 8.1 only if bundling fails for that combination. Runs `bin/rails db:schema:load test` with a `postgres:16` service.

- [ ] **Step 7: Run** `bin/rails test`. Expected: PASS.

- [ ] **Step 8: Commit** with `feat: scaffold rails_mails engine and configuration`, including the spec and plan docs.

---

### Task 2: Migrations, install generator, models

**Files:**
- Create: `lib/generators/rails_mails/install/install_generator.rb`, `lib/generators/rails_mails/install/templates/create_rails_mails_tables.rb.tt`, `lib/generators/rails_mails/install/templates/rails_mails.rb.tt` (initializer), `app/models/rails_mails/application_record.rb`, `app/models/rails_mails/mail_log.rb`, `app/models/rails_mails/broadcast.rb`, `app/models/rails_mails/broadcast_recipient.rb`
- Create: `test/generators/install_generator_test.rb`, `test/models/rails_mails/mail_log_test.rb`, `test/models/rails_mails/broadcast_test.rb`
- Create (by running the generator into the dummy app): `test/dummy/db/migrate/*_create_rails_mails_tables.rb`, `test/dummy/config/initializers/rails_mails.rb`, `test/dummy/db/schema.rb`
- Create: `test/dummy/app/models/user.rb` plus its migration (`email` string, `first_name` string, `emails_off` boolean default false)

**Interfaces:**
- Consumes: `RailsMails.config.table_names`, `Configuration::ATTRIBUTES` (Task 1).
- Produces:
  - `rails g rails_mails:install [--mail-logs-table=NAME] [--broadcasts-table=NAME] [--broadcast-recipients-table=NAME]` writes one migration and the initializer. Custom table names are written into both.
  - Migration columns follow the spec table exactly. Additions: `mail_logs.error` text; `mail_broadcasts.idempotency_key` string with a unique index (the double-submit guard); `mail_broadcast_recipients` gets `skip_reason` string. Text columns (`text_body`, `html_body`, `body`, `error`) use `limit: 16_777_215` so MySQL gets MEDIUMTEXT. No DB-level foreign keys (`foreign_key: false` on every reference), so retention purges never fail on `mail_broadcast_recipients.mail_log_id`. `mail_logs` has `created_at` only (`t.datetime :created_at, null: false`).
  - `RailsMails::MailLog`: `STATUSES = %w[delivered suppressed failed]`, `belongs_to :recipient, polymorphic: true, optional: true`, `belongs_to :broadcast, optional: true`. `readonly?` is true once persisted. `self.sent?(to:, mailer:, action:, since:) -> Boolean` (`to` matches inside the comma-joined column with a LIKE on the downcased address). Scopes `search(q)` (to/subject LIKE), `for_mailer_action("UserMailer#welcome")`, `with_status(s)`, `between(from_date, to_date)`.
  - `RailsMails::Broadcast`: `STATUSES = %w[sending sent cancelled]`, `has_many :recipients, class_name: "RailsMails::BroadcastRecipient"`, `has_many :mail_logs`. `counts_by_status -> Hash{String=>Integer}`. `finalize_if_done!` sets `sent` when no recipients are `pending` or `sending`.
  - `RailsMails::BroadcastRecipient`: `STATUSES = %w[pending sending sent failed skipped cancelled]`, `belongs_to :broadcast`, `belongs_to :recipient, polymorphic: true, optional: true`, `belongs_to :mail_log, optional: true`. `stale_sending?` returns true when `status == "sending"` and `updated_at < 15.minutes.ago` (shown as "unknown — check provider").

- [ ] **Step 1: Write the failing generator test.** In a temp destination it runs `rails_mails:install --mail-logs-table=rm_logs` and asserts:
  - the migration contains `create_table :rm_logs`, `create_table :mail_broadcasts`, and the unique index on `[:broadcast_id, :recipient_type, :recipient_id]`
  - the initializer contains `config.table_names` with `rm_logs`
  - **every** name in `RailsMails::Configuration::ATTRIBUTES` appears in the initializer as `# config.<name> =` or `config.<name> =`. This is the "everything in one place" guarantee.
- [ ] **Step 2: Write the failing model tests:**
  - `sent?` is true for `to: "a@x.com"` against a row whose `to` is `"b@x.com, a@x.com"`, and false outside the `since` window.
  - A persisted MailLog raises `ActiveRecord::ReadOnlyRecord` on update.
  - `finalize_if_done!` leaves the broadcast `sending` while any recipient is `pending`, and sets `sent` once all are `sent`/`failed`/`skipped`.
  - `stale_sending?` is true for a row in `sending` with `updated_at` 16 minutes ago.
- [ ] **Step 3: Run** `bin/rails test test/generators test/models`. Expected: FAIL (generator and models missing).
- [ ] **Step 4: Implement** the generator, templates and models. Models set `self.table_name = RailsMails.config.table_names.fetch(:…)`. The initializer template groups options under headings: Access, Logging, Redaction, Display, Broadcasts, Retention, Tables. Each option gets a one-line comment and its default.
- [ ] **Step 5: Run the generator into the dummy app** (`cd test/dummy && bin/rails g rails_mails:install && bin/rails db:migrate`) and commit the resulting files. In the dummy initializer, set `config.recipient_class = "User"`, `config.senders = ["Support <support@example.com>"]`, `config.merge_fields = ->(u) { { "first_name" => u.first_name } }`, `config.broadcast_skip_if = ->(u) { u.emails_off? && "emails off" }`.
- [ ] **Step 6: Run** `bin/rails test`. Expected: PASS.
- [ ] **Step 7: Commit** with `feat: install generator, migrations and models`.

---

### Task 3: Message serializer (pure Mail → attributes)

**Files:**
- Create: `lib/rails_mails/message_serializer.rb`, `test/rails_mails/message_serializer_test.rb`

**Interfaces:**
- Produces: `RailsMails::MessageSerializer.call(message, redacted: false) -> Hash`. Keys: `to cc bcc from reply_to subject text_body html_body attachments message_id provider_message_id`.
  - Addresses: `Array(message[field]&.addrs).map(&:address).join(", ")`, or nil when empty. Plain addresses only.
  - `html_body`: decoded UTF-8 HTML part (or the body when the content type is `text/html`).
  - `text_body`: decoded UTF-8 text part. If there's no text part, derive it from the HTML: Nokogiri, drop `script`/`style`/`head`, newline after `br p div li tr h1-h6`, wrap `strong`/`b` contents in `**…**`, squeeze 3+ newlines to 2, strip.
  - `attachments`: `[{ "filename" => , "content_type" => }]`.
  - `provider_message_id`: `message["X-PM-Message-Id"]&.value`.
  - `redacted: true` replaces both bodies with `"[redacted by rails_mails]"` (or nil html when there was none).
  - Decoding: `part.decoded`, then `force_encoding(part.charset || "UTF-8")`, then `encode("UTF-8", invalid: :replace, undef: :replace)`.

- [ ] **Step 1: Write the failing tests** (build messages with `Mail.new`):
  - Multipart text+html: both bodies stored. `to` is `"a@x.com, b@x.com"` for input `"Jane <a@x.com>, b@x.com"` (Review Focus 1).
  - HTML-only `<p>Your <strong>1 Year warranty</strong> is active</p><style>p{}</style>` → text_body `"Your **1 Year warranty** is active"`.
  - A quoted-printable ISO-8859-1 text part containing `café` → `text_body.encoding == Encoding::UTF_8` and it includes `"café"` (Review Focus 2).
  - An attachment `report.pdf` → `attachments == [{ "filename" => "report.pdf", "content_type" => "application/pdf" }]`, with no attachment bytes stored anywhere.
  - `redacted: true` → both bodies equal `"[redacted by rails_mails]"`, and subject/to are kept.
  - The header `X-PM-Message-Id: abc` → `provider_message_id == "abc"`.
- [ ] **Step 2: Run** `bin/rails test test/rails_mails/message_serializer_test.rb`. Expected: FAIL (constant missing).
- [ ] **Step 3: Implement** `MessageSerializer.call` as specified.
- [ ] **Step 4: Run** the same command. Expected: PASS.
- [ ] **Step 5: Commit** with `feat: serialize mail messages for logging`.

---

### Task 4: Capture hooks (observer, mailer context, redaction, recipient lookup)

**Files:**
- Create: `lib/rails_mails/message_context.rb`, `lib/rails_mails/mailer_hooks.rb`, `lib/rails_mails/observer.rb`, `lib/rails_mails/log_writer.rb`
- Modify: `lib/rails_mails/engine.rb`
- Create: `test/dummy/app/mailers/test_mailer.rb` (actions `welcome(user)`, `switched_off(user)` which sets `message.perform_deliveries = false`, `explicit(user, other)` which calls `rails_mails_recipient(other)`), `test/dummy/app/mailers/devise/mailer.rb` (a stand-in `Devise::Mailer < ActionMailer::Base` with action `reset_password_instructions`; the dummy app doesn't load Devise), `test/rails_mails/capture_test.rb`

**Interfaces:**
- Consumes: `MessageSerializer.call` (Task 3), `MailLog` (Task 2), config attributes (Task 1).
- Produces:
  - `RailsMails::MessageContext = Struct.new(:mailer, :action, :recipient, :broadcast_id)`. It's attached as `message.instance_variable_set(:@rails_mails_context, ctx)` and read via `RailsMails::MessageContext.for(message) -> MessageContext | nil`.
  - `RailsMails::MailerHooks` (concern, included into `ActionMailer::Base` via `ActiveSupport.on_load(:action_mailer)`): `after_action :rails_mails_capture_context` and the instance method `rails_mails_recipient(record)`. Mailers can set `@rails_mails_broadcast_id` (Task 7 uses this).
  - `RailsMails::LogWriter.write(message, status:, error: nil) -> MailLog | nil`. Builds attributes from serializer + context + redaction + recipient lookup. Lookup: if there's no explicit recipient, `recipient_class` is set and exactly one `to` address, then `klass.where("LOWER(#{attr}) = ?", addr.downcase).first`. After creating, it sets `message.instance_variable_set(:@rails_mails_log_id, log.id)`. It rescues `StandardError` → `Rails.error.report(e, handled: true)` → returns nil.
  - `RailsMails::Observer.delivered_email(message)`: returns if `config.exclude&.call(message)`. When `perform_deliveries` is false it writes `suppressed` only if `log_suppressed`. Otherwise it writes `delivered`.
  - Redaction applies when the context mailer is in `redact_mailers` or `config.redact&.call(message)`.
  - The engine registers with `initializer "rails_mails.capture"`. It guards with a module-level flag so registering twice is a no-op. Observer and hooks live in `lib/` (not autoloaded), so code reloading never re-registers them.

- [ ] **Step 1: Write the failing tests** (use `deliver_now` with the `:test` delivery method):
  - `TestMailer.welcome(user).deliver_now` → one MailLog with `mailer "TestMailer"`, `action "welcome"`, `status "delivered"`, `recipient == user`.
  - `switched_off` → one row with `status "suppressed"`. With `log_suppressed: false`, zero rows.
  - `Devise::Mailer.reset_password_instructions(user).deliver_now` → `text_body == "[redacted by rails_mails]"`, subject kept.
  - `config.exclude = ->(m) { m.subject == "skip" }` → no row.
  - `explicit(user, other)` → `recipient == other`.
  - Recipient lookup is case-insensitive: the user's email is `jane@x.com` and the mail goes to `"Jane <JANE@x.com>"` → `recipient == user` (Review Focus 1).
  - A delivery method that raises → no row, and the error propagates.
  - `MailLog.stub(:create!, ->(*) { raise "db down" })` → `deliver_now` still succeeds, with zero rows.
  - A raw `Mail.new(...).deliver` (no ActionMailer) through the `:test` method → row with `mailer: nil`.
  - Calling `RailsMails::Engine.install_capture!` a second time, then delivering once → exactly one row (Review Focus 4).
- [ ] **Step 2: Run** `bin/rails test test/rails_mails/capture_test.rb`. Expected: FAIL.
- [ ] **Step 3: Implement** the four files and `RailsMails::Engine.install_capture!` (idempotent), called from the engine initializer. Register the observer on `ActionMailer::Base` (covers ActionMailer) and also on `Mail` itself (`Mail.register_observer`) for raw sends. Keep one shared observer object so the "once" guard covers both.
- [ ] **Step 4: Run** `bin/rails test`. Expected: PASS.
- [ ] **Step 5: Commit** with `feat: capture delivered mail into mail_logs`.

> Note for the implementer: `ActionMailer::Base.register_observer` already ends up calling `Mail.register_observer`. Check this in Rails source before adding a second registration, and make sure a raw `Mail.deliver` is still logged exactly once.

---

### Task 5: Admin shell: auth gate, layout, Settings, log index & show

**Files:**
- Create: `app/controllers/rails_mails/application_controller.rb`, `app/controllers/rails_mails/mail_logs_controller.rb`, `app/controllers/rails_mails/settings_controller.rb`, `app/views/layouts/rails_mails/application.html.erb`, `app/views/rails_mails/mail_logs/index.html.erb`, `app/views/rails_mails/mail_logs/show.html.erb`, `app/views/rails_mails/settings/show.html.erb`, `app/helpers/rails_mails/application_helper.rb`
- Modify: `config/routes.rb`, `test/dummy/config/routes.rb` (`mount RailsMails::Engine => "/admin/mails"`)
- Create: `test/controllers/rails_mails/auth_test.rb`, `test/controllers/rails_mails/mail_logs_controller_test.rb`

**Interfaces:**
- Consumes: config (Task 1), MailLog scopes (Task 2).
- Produces:
  - Routes: `root "mail_logs#index"`, `resources :mail_logs, only: %i[index show]`, `resource :settings, only: :show`. Task 8 adds broadcast routes.
  - `RailsMails::ApplicationController < RailsMails.config.parent_controller.constantize`. It has `before_action :rails_mails_authorize!` (403 plain text "Forbidden" unless `config.authorize&.call(self)` is truthy), `helper_method :can_broadcast?` (`config.senders.any? && config.recipient_class && config.authorize_broadcasts&.call(self)`), and `layout "rails_mails/application"`. It skips CSRF only if the parent lacks it (keeps `protect_from_forgery with: :exception`).
  - Helpers:
    - `rails_mails_body_text(text) -> SafeBuffer`: `h(text)`, then `**x**` → `<strong>x</strong>`, newlines → `<br>`.
    - `rails_mails_iframe(html) -> SafeBuffer`: `<iframe sandbox="" srcdoc="<escaped>" …>`. When `block_remote_images`, it prepends `<meta http-equiv="Content-Security-Policy" content="img-src data:">` to the srcdoc.
    - `rails_mails_pagination(scope, page) -> [records, has_next]`: offset pagination with `per_page`, fetching `per_page + 1` to detect the next page.
  - Index params: `q`, `to` (exact address contained in `to`, the deep-link from host user pages), `mailer_action`, `status`, `from_date`, `to_date`, `page`.
  - Layout: inline `<style>`, nav links to Logs, Broadcasts (only if `can_broadcast?`) and Settings. Timestamps are shown in `Time.zone`.

- [ ] **Step 1: Write the failing auth tests:**
  - With `authorize` nil → GET `/admin/mails` returns 403.
  - With `->(_) { false }` → 403. With `->(_) { true }` → 200.
  - With `authorize_broadcasts: ->(_) { false }` → the page body has no "Broadcasts" link.
- [ ] **Step 2: Write the failing log tests:**
  - Index lists the newest first.
  - `?q=warranty` filters by subject. `?to=a@x.com` filters. `?status=suppressed` filters.
  - With 51 rows → there's a "Next" link and page 2 shows 1 row.
  - Show with `html_body` `"<script>alert(1)</script><p>Hi</p>"` and `?view=html` → the response contains `sandbox=""` and `srcdoc=`, and no literal `<script>alert(1)` outside the escaped srcdoc. With `?view=text`, `**Hi**` in text_body renders `<strong>Hi</strong>`.
  - `html_preview: false` → no HTML toggle, and `?view=html` falls back to text.
  - A log whose `recipient_id` points at a deleted User → 200 with "deleted" (Review Focus 3).
  - The Settings page lists `max_recipients` `500` and `authorize` `custom`.
- [ ] **Step 3: Run** `bin/rails test test/controllers`. Expected: FAIL.
- [ ] **Step 4: Implement** the controllers, views, helpers and routes as specified. The show page lists metadata (mailer#action, status, to/cc/bcc/from/reply_to, subject, message ids, attachments, recipient link via `main_app.polymorphic_path(record)` when routable, otherwise `"#{type} ##{id}"`, and the broadcast link) and the body view toggle. There are no edit or destroy actions.
- [ ] **Step 5: Run** `bin/rails test`. Expected: PASS.
- [ ] **Step 6: Commit** with `feat: admin shell, settings and mail log screens`.

---

### Task 6: Broadcast building blocks: recipient resolver and Liquid renderer

**Files:**
- Create: `lib/rails_mails/recipient_resolver.rb`, `lib/rails_mails/template_renderer.rb`, `test/rails_mails/recipient_resolver_test.rb`, `test/rails_mails/template_renderer_test.rb`

**Interfaces:**
- Consumes: config `recipient_class`, `recipient_email_attribute`, `max_recipients`, `broadcast_skip_if`, `merge_fields`, `liquid_environment`.
- Produces:
  - `RailsMails::RecipientResolver.call(raw_input) -> Result` with `Result = Data.define(:sendable, :skipped, :unknown, :duplicates, :over_limit)`:
    - `sendable`: Array of records.
    - `skipped`: Array of `[record, reason]`.
    - `unknown`: Array of input tokens.
    - `duplicates`: Integer.
    - `over_limit`: true when `sendable.size > max_recipients`.

    Tokens split on `/[\s,;]+/`. `Name <addr>` is reduced to `addr` first. All-digit tokens are IDs. Tokens containing `@` are emails (downcased, case-insensitive lookup). Anything else is unknown. Duplicates are counted after resolving to records. `broadcast_skip_if` returning a truthy string (or `true` → `"skipped by rule"`) moves the record to `skipped`.
  - `RailsMails::TemplateRenderer.new(subject:, body:)`:
    - `#errors -> Array<String>`: Liquid syntax errors, found at parse time.
    - `#render(record) -> [subject, body]`: raises `RailsMails::TemplateRenderer::Error` on undefined variables or filters.
    - `#variables(record) -> Hash`: `merge_fields.call(record).transform_keys(&:to_s)`.
    - Parse uses `Liquid::Template.parse(src, environment: config.liquid_environment.call, error_mode: :strict)`. Render uses `render!(vars, strict_variables: true, strict_filters: true)`.

- [ ] **Step 1: Write the failing resolver tests:**
  - Input `"1, 2\n2 jane@X.com, Jane <jane@x.com> nobody@x.com abc"` (users 1, 2 and jane with id 3) → sendable ids `[1, 2, 3]`, `duplicates == 2`, `unknown == ["nobody@x.com", "abc"]` (Review Focus 1).
  - A user with `emails_off: true` → in `skipped` with reason `"emails off"`.
  - `max_recipients: 2` with 3 sendable → `over_limit`.
- [ ] **Step 2: Write the failing renderer tests:**
  - `"Hi {{ first_name | default: \"there\" }}"`: first_name `"Ana"` → `"Hi Ana"`, nil → `"Hi there"`.
  - `"Hi {{ first_name }}"` with nil → `"Hi "` and no error (Review Focus 5).
  - `"{{ last_name }}"` → raises `TemplateRenderer::Error`.
  - `"{{ first_name | shout }}"` → raises.
  - `"{% if %}"` → `errors` is not empty.
  - A custom `liquid_environment` that registers filter `shout` → `"{{ first_name | shout }}"` renders `"ANA"`. This proves the trmnl-liquid hook works.
- [ ] **Step 3: Run** `bin/rails test test/rails_mails/recipient_resolver_test.rb test/rails_mails/template_renderer_test.rb`. Expected: FAIL.
- [ ] **Step 4: Implement** both classes.
- [ ] **Step 5: Run** the same command. Expected: PASS.
- [ ] **Step 6: Commit** with `feat: broadcast recipient resolver and liquid renderer`.

---

### Task 7: Broadcast delivery: mailer, jobs, ledger state

**Files:**
- Create: `app/mailers/rails_mails/broadcast_mailer.rb`, `app/jobs/rails_mails/broadcast_fanout_job.rb`, `app/jobs/rails_mails/broadcast_delivery_job.rb`, `lib/rails_mails/broadcast_sender.rb`
- Create: `test/mailers/rails_mails/broadcast_mailer_test.rb`, `test/jobs/rails_mails/broadcast_delivery_job_test.rb`, `test/rails_mails/broadcast_sender_test.rb`

**Interfaces:**
- Consumes: resolver + renderer (Task 6), models (Task 2), `LogWriter` and the `@rails_mails_log_id` / `@rails_mails_broadcast_id` contract (Task 4).
- Produces:
  - `RailsMails::BroadcastMailer.compose(to:, from:, reply_to:, subject:, body:, recipient: nil, broadcast_id: nil)`: text/plain only, no layout (`mail(...) { |f| f.text { render plain: body } }`). It calls `rails_mails_recipient(recipient)` and sets `@rails_mails_broadcast_id`.
  - `RailsMails::BroadcastSender.create!(params:, admin:) -> Broadcast`. `params` keys: `from subject body reply_to recipients idempotency_key confirm_count`. It:
    - re-resolves recipients;
    - validates `from ∈ config.senders`, no renderer errors, not `over_limit`, and `confirm_count.to_i == sendable.size`;
    - creates the broadcast (`status "sending"`, `sent_by_id`, `sent_by_label` via `admin_email`) and the recipient rows (`pending`, plus `skipped` with `skip_reason`) in one transaction;
    - enqueues `BroadcastFanoutJob`.

    It raises `RailsMails::BroadcastSender::Invalid` with messages on validation failure. A duplicate `idempotency_key` returns the existing broadcast and enqueues nothing.
  - `BroadcastSender.cancel!(broadcast)`: pending → cancelled, broadcast → `cancelled`. `BroadcastSender.retry_failed!(broadcast)`: failed → pending with `attempts 0`, broadcast → `sending`, enqueues fan-out.
  - `BroadcastSender.send_test!(params:, admin:)`: renders for the first sendable record and delivers to `config.admin_email.call(admin)` with no `broadcast_id`.
  - `BroadcastFanoutJob#perform(broadcast_id)`: `ActiveJob.perform_all_later` of a `BroadcastDeliveryJob` for each `pending` recipient id.
  - `BroadcastDeliveryJob#perform(broadcast_recipient_id)`:
    1. `update_all(status: "sending", attempts: attempts + 1, updated_at: now)` where `status = "pending"`. If 0 rows changed → return.
    2. Recipient record gone → `failed`, `"recipient no longer exists"`.
    3. Render and build `mail = BroadcastMailer.compose(...)`. Then `message = mail.message`, then `mail.deliver_now`.
    4. Success → `sent`, `mail_log_id` read from `message.instance_variable_get(:@rails_mails_log_id)`.
    5. Error whose class name is in `permanent_delivery_errors` → `failed` with the error message, plus `LogWriter.write(message, status: "failed", error:)`.
    6. Other `StandardError`: if `attempts >= max_delivery_attempts` → same as permanent. Otherwise → back to `pending` and `self.class.set(wait: (attempts**4 + 15).seconds).perform_later(id)`.
    7. Always ends with `broadcast.finalize_if_done!`.

    The job class itself has no ActiveJob `retry_on` (it does its own bookkeeping).

- [ ] **Step 1: Write the failing tests:**
  - The mailer produces a message with no html part, content type `text/plain`, from/to/reply_to set, and `MailLog.last.broadcast_id` set after delivery.
  - Sender: wrong `confirm_count` → `Invalid`. `from` not in senders → `Invalid`. Same `idempotency_key` twice → one broadcast and one fan-out enqueued (`assert_enqueued_jobs 1`). A skipped user gets a row with `skip_reason "emails off"` and is never enqueued.
  - Delivery job: performing it twice for the same id → exactly one email in `ActionMailer::Base.deliveries`. A row already `sending` (simulating a crashed job) → the job sends nothing.
  - A delivery method raising `Class.new(StandardError)` named via `permanent_delivery_errors` → recipient `failed` and a MailLog with `status "failed"`.
  - A generic `Net::ReadTimeout` → recipient back to `pending`, `attempts 1`, and the job re-enqueued with a wait. At `attempts == 5` → `failed`.
  - The recipient's user is destroyed before perform → `failed` / `"recipient no longer exists"` (Review Focus 3).
  - Cancel: with 2 pending → both `cancelled`; then performing the job for one of them sends nothing.
  - `retry_failed!` re-queues only `failed` rows, not `skipped`.
  - Once every row is `sent` → broadcast `sent`.
- [ ] **Step 2: Run** `bin/rails test test/mailers test/jobs test/rails_mails/broadcast_sender_test.rb`. Expected: FAIL.
- [ ] **Step 3: Implement** the mailer, jobs and sender as specified. Jobs inherit `ActiveJob::Base` with `queue_as :default`.
- [ ] **Step 4: Run** `bin/rails test`. Expected: PASS.
- [ ] **Step 5: Commit** with `feat: broadcast delivery with per-recipient ledger`.

---

### Task 8: Broadcast screens

**Files:**
- Create: `app/controllers/rails_mails/broadcasts_controller.rb`, `app/views/rails_mails/broadcasts/index.html.erb`, `new.html.erb`, `_form.html.erb`, `_preview.html.erb`, `show.html.erb`
- Modify: `config/routes.rb`
- Create: `test/controllers/rails_mails/broadcasts_controller_test.rb`

**Interfaces:**
- Consumes: `BroadcastSender`, `RecipientResolver`, `TemplateRenderer` (Tasks 6–7). `can_broadcast?` (Task 5).
- Produces:
  - Routes: `resources :broadcasts, only: %i[index new create show] { collection { post :preview; post :test_send }; member { post :cancel; post :retry_failed } }`.
  - Every action has `before_action { head :forbidden unless can_broadcast? }`.
  - `new`: the form. From select (`config.senders`), reply-to, subject, body, recipients textarea. It shows the available variables from `merge_fields.call(sample)` keys when a sample record exists, and this help text exactly: "For transactional notices to a specific group of users (e.g. a change to their account, plugin or device). Not for feature announcements or marketing."
  - `preview`: re-renders the form with a preview panel showing:
    - resolved count, unknown tokens, duplicates count and skipped (with reasons);
    - renderer errors, or the rendered subject/body for the first sendable record;
    - an over-limit message;
    - a hidden `idempotency_key` (`SecureRandom.uuid`, generated on first preview, carried forward);
    - a "Send test to me" button (posts to `test_send`);
    - a `confirm_count` field labelled "Type N to send to N people", plus a Send button.

    Send is hidden when there are errors, it's over the limit, or there are zero sendable records.
  - `create`: `BroadcastSender.create!`, then redirects to show. On `Invalid` it re-renders the preview with the errors.
  - `show`: subject/body/from/sent_by, counts by status, and the recipient table. `stale_sending?` rows show "unknown — check provider". The table links each recipient's MailLog. There's a Cancel button while `sending` and a "Retry failed" button when any row is `failed`.
  - `index`: the newest broadcasts with counts.

- [ ] **Step 1: Write the failing tests:**
  - With `authorize_broadcasts` false → every broadcast route returns 403.
  - With `senders` empty → 403.
  - `preview` shows "2 recipients", lists the unknown token, and includes the help text.
  - `preview` with `{{ nope }}` shows an error and no Send button.
  - `create` with the right `confirm_count` → redirects to show, with 1 broadcast and its jobs enqueued.
  - `create` with the wrong count → 422 with the error.
  - `test_send` → `ActionMailer::Base.deliveries.last.to == [admin email]`, and no Broadcast is created.
  - `cancel` and `retry_failed` change state and redirect.
- [ ] **Step 2: Run** `bin/rails test test/controllers/rails_mails/broadcasts_controller_test.rb`. Expected: FAIL.
- [ ] **Step 3: Implement** the controller, views and routes as specified.
- [ ] **Step 4: Run** `bin/rails test`. Expected: PASS.
- [ ] **Step 5: Commit** with `feat: broadcast compose, preview and tracking screens`.

---

### Task 9: Retention, README, release readiness

**Files:**
- Create: `lib/tasks/rails_mails_tasks.rake` (replacing the generator's stub), `lib/rails_mails/purge.rb`, `test/rails_mails/purge_test.rb`, `README.md`, `CHANGELOG.md`

**Interfaces:**
- Produces:
  - `RailsMails::Purge.call(older_than: RailsMails.config.retain_for) -> Integer` (rows deleted). It's a no-op returning 0 when nil. It deletes `MailLog` rows with `created_at < older_than.ago` in batches of 1,000 via `in_batches.delete_all`, and never touches broadcasts or broadcast recipients. Broadcast recipients keep their `mail_log_id`; the show page already treats a missing log as plain text.
  - The rake task `rails_mails:purge` runs `Purge.call` and prints `"rails_mails: purged N mail logs"`.

- [ ] **Step 1: Write the failing tests:**
  - With `retain_for: 30.days`, rows aged 31 and 29 days → returns 1, and the 29-day row remains.
  - With `retain_for: nil` → returns 0.
  - A broadcast recipient whose MailLog was purged → its broadcast show page still returns 200.
- [ ] **Step 2: Run** `bin/rails test test/rails_mails/purge_test.rb`. Expected: FAIL.
- [ ] **Step 3: Implement** `Purge` and the rake task.
- [ ] **Step 4: Write the README.** Sections:
  - what it does, with the two jobs;
  - install (`bundle add rails_mails`, `rails g rails_mails:install`, `rails db:migrate`);
  - mounting with Devise (`authenticated :user, ->(u) { u.admin? } do mount RailsMails::Engine => "/admin/mails" end`) plus `config.authorize`;
  - an ActiveAdmin menu snippet (`menu.add label: "Mail Logs", url: "/admin/mails"`) and the deep link `rails_mails.mail_logs_path(to: user.email)`;
  - the configuration reference (every attribute, mirroring the initializer);
  - redaction defaults and why;
  - broadcasts (transactional only; Liquid merge fields; the trmnl-liquid-style `liquid_environment` example);
  - how at-most-once delivery works and what "unknown — check provider" means;
  - retention;
  - Postmark notes (provider message id; message streams are a future feature).

  `CHANGELOG.md` gets a `0.1.0` entry.
- [ ] **Step 5: Run** `bin/rails test && gem build rails_mails.gemspec`. Expected: all tests pass, and `rails_mails-0.1.0.gem` builds with no warnings about missing files. Then remove the .gem file.
- [ ] **Step 6: Commit** with `feat: retention purge, README and changelog`.

---

## Not in this plan

- Creating `github.com/ryanckulp/rails_mails` and pushing, and publishing to RubyGems. These are outward-facing, so ask Ryan first.
- The TRMNL core integration PR (a separate follow-up per the spec).
- Message-stream picker / unsubscribe handling, and the ActiveAdmin resource generator (spec "Later").
