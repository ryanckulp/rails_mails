# RailsMails

A mountable Rails engine that does two jobs:

1. **Mail log.** Every email your app hands to its delivery method is written to a table, so an admin can answer "did we send this user that email, and what did it say?" without opening Postmark or SendGrid.
2. **Broadcasts.** An admin writes a short plaintext message, pastes a list of user IDs or emails, picks an approved "send as" address, and the gem sends one 1:1 transactional email per user, with per-recipient tracking.

It ships its own small server-rendered admin UI, so it works with ActiveAdmin, Administrate, or no admin framework at all. No JavaScript build, asset pipeline, or pagination gem is required.

Requires Ruby 3.2+ and Rails 7.1+.

## Install

```bash
bundle add rails_mails
rails g rails_mails:install
rails db:migrate
```

The generator creates migrations and `config/initializers/rails_mails.rb`, with every option present and commented. Table names default to `mail_logs`, `mail_broadcasts` and `mail_broadcast_recipients`. If `mail_logs` is already taken in your app, pass different names to the generator; they are written to the initializer's `config.table_names`, which must match the migrations.

## Mount and authorize

The engine refuses every request with a 403 unless `config.authorize` returns truthy, so it is never open by accident. Do both: mount it behind your own auth, and set `config.authorize`.

With Devise, in `config/routes.rb`:

```ruby
authenticated :user, ->(u) { u.admin? } do
  mount RailsMails::Engine => "/admin/mails"
end
```

And in `config/initializers/rails_mails.rb`:

```ruby
config.authorize = ->(controller) { controller.current_user&.admin? }
```

Sending broadcasts can be gated separately, so support staff can read logs without being able to email your user base:

```ruby
config.authorize_broadcasts = ->(controller) { controller.current_user&.superadmin? }
```

It defaults to `config.authorize`. Broadcast links are hidden when it fails.

### ActiveAdmin

Add a menu item in `config/initializers/active_admin.rb`:

```ruby
config.namespace :admin do |admin|
  admin.build_menu do |menu|
    menu.add label: "Mail Logs", url: "/admin/mails"
  end
end
```

To link from a user page, use the deep-link helper:

```ruby
rails_mails.mail_logs_path(to: user.email)
```

## What gets logged

The gem registers a Mail observer (plus an interceptor that watches the delivery method), so it sees mail from every mailer: yours, Devise's, and other gems'. Mail sent with raw `Mail.deliver` is logged too, with no mailer name.

- A `delivered` row means the delivery method accepted the message (its `deliver!` returned). If the delivery method raises, nothing is logged as delivered: normally the error propagates and no row is written; if your app sets `raise_delivery_errors = false` (so Mail swallows the error), the row is written as `failed` with the error.
- Mail suppressed with `perform_deliveries = false` is logged with status `suppressed` when `config.log_suppressed` is true (the default), which answers "why didn't I get it?". Set it to `false` to skip those.
- Rows are immutable: there is no edit or delete in the UI, and no `updated_at`.
- Bodies are stored as text (and HTML when present). Attachments are stored as filenames and content types only.
- Logging never raises into delivery: any error while writing a log row is reported through `Rails.error.report` and swallowed.

The log records what the app handed to the provider, not what the provider did with it afterwards (bounces are not tracked).

To associate a log with a record explicitly, call `rails_mails_recipient(user)` inside a mailer action. Otherwise, when `config.recipient_class` is set and the message has exactly one `to` address, the gem looks the record up by `config.recipient_email_attribute`.

To check whether something was already sent:

```ruby
RailsMails::MailLog.sent?(to: user.email, mailer: "UserMailer", action: "welcome", since: 1.day.ago)
```

## Redaction

Password-reset, unlock and confirmation emails contain working token links. Anyone who can read the log could use them, so by default `Devise::Mailer` (and any subclass of it, matched by class ancestry) is logged with full metadata (to, subject, mailer, action, time, status) but the body is replaced with `[redacted by rails_mails]`. Support still sees "reset email sent at 14:02" without being handed an account takeover.

Add your own mailers with `config.redact_mailers`, or use `config.redact` for finer cases such as magic links:

```ruby
config.redact_mailers = ["Devise::Mailer", "MagicLinkMailer"]
config.redact = ->(message) { message.subject.to_s.include?("sign-in link") }
```

HTML bodies are only ever shown inside `<iframe sandbox srcdoc="...">` with an empty `sandbox` attribute (no scripts, no same-origin access, no top navigation), never inline in the admin page.

## Configuration reference

Everything is configured in `config/initializers/rails_mails.rb`. Nothing is stored in the database. The admin UI has a read-only Settings page showing the effective values (procs are shown as "custom").

| Option | Default | Description |
|---|---|---|
| `authorize` | `nil` | Required. `->(controller) { ... }`; the engine returns 403 unless it is truthy. |
| `authorize_broadcasts` | falls back to `authorize` | Separate gate for composing, sending and cancelling broadcasts. |
| `parent_controller` | `"ActionController::Base"` | Controller the engine inherits from (so `current_user` etc. are available). |
| `current_admin` | calls `current_user` if the controller has it | `->(controller) { ... }` returning the admin record; used for "sent by". |
| `admin_email` | `->(admin) { admin.email }` | Address used for "Send test to me". |
| `log_suppressed` | `true` | Log mail suppressed with `perform_deliveries = false` as `suppressed`. |
| `exclude` | `nil` | `->(message) { ... }`; skip logging when truthy. |
| `redact_mailers` | `["Devise::Mailer"]` | Mailer classes (and subclasses) whose bodies are redacted. |
| `redact` | `nil` | `->(message) { ... }`; redact the body when truthy. |
| `recipient_class` | `nil` | Model name of your recipients, e.g. `"User"`. Required for broadcasts; also used to associate logs. |
| `recipient_email_attribute` | `:email` | Attribute holding the email address. |
| `table_names` | `{ mail_logs: "mail_logs", broadcasts: "mail_broadcasts", broadcast_recipients: "mail_broadcast_recipients" }` | Must match your migrations. |
| `default_view` | `:text` | Default body tab in the log viewer (`:text` or `:html`). |
| `html_preview` | `true` | Set `false` to hide the HTML view entirely. |
| `block_remote_images` | `false` | Strip remote images from HTML previews. |
| `per_page` | `50` | Rows per page. |
| `senders` | `[]` | Allowed From addresses, e.g. `["Support <support@example.com>"]`. An empty list disables broadcasts. |
| `merge_fields` | `->(_recipient) { {} }` | Returns a hash of Liquid variables for a recipient (values are coerced to strings). |
| `liquid_environment` | `-> { Liquid::Environment.default }` | Returns the `Liquid::Environment` used to parse templates. |
| `max_recipients` | `500` | Hard cap per broadcast. |
| `broadcast_skip_if` | `nil` | `->(recipient) { ... }`; return a reason string to skip a recipient. |
| `permanent_delivery_errors` | `["Postmark::InactiveRecipientError", "Postmark::ApiInputError"]` | Exception class names meaning the provider rejected this recipient; marked failed, not retried. |
| `ambiguous_delivery_errors` | `["Net::ReadTimeout", "Net::WriteTimeout", "Postmark::TimeoutError", "EOFError", "Errno::ECONNRESET", "Errno::EPIPE", "OpenSSL::SSL::SSLError"]` | Exception class names after which the provider may have accepted the mail; the recipient is left "unknown", never retried. |
| `max_delivery_attempts` | `5` | Attempts before a recipient is marked failed. |
| `retain_for` | `nil` | Purge logs older than this (e.g. `1.year`); `nil` keeps everything. |

## Broadcasts

Broadcasts are for **transactional notices to a small, specific group**: "users with plugin X enabled, here is a change to your account". Typical size is a few dozen, never thousands. They are not for feature announcements or marketing, and v1 sends everything through your normal (transactional) delivery settings.

Configure the minimum:

```ruby
config.recipient_class = "User"
config.senders = ["Support <support@example.com>"]
config.merge_fields = ->(user) { { "first_name" => user.first_name } }
```

The compose form takes a From (chosen from `config.senders`), an optional Reply-To, a subject, a plaintext body, and a list of recipients (IDs or emails separated by commas, spaces or newlines). Every entry must resolve to a `recipient_class` record; unknown entries are listed and not sent.

### Merge fields

Subject and body are [Liquid](https://shopify.github.io/liquid/) templates:

```
Hi {{ first_name | default: "there" }},
```

Variables come only from `config.merge_fields`, a hash whose values are coerced to strings; templates never get the record itself. Templates render with strict variables and strict filters, so a typo raises at preview and blocks sending.

To use extra filters or tags, return your own Liquid environment, e.g. an app-specific Liquid environment with custom filters:

```ruby
config.liquid_environment = -> { TRMNL::Liquid.new }
```

### Compose, preview, send

1. **Preview** resolves the recipients and shows the resolved count, unknown inputs, duplicates removed, recipients skipped by `broadcast_skip_if`, and the rendered email for the first recipient. **Send test to me** emails the rendered message to the current admin (not logged against the broadcast).
2. **Send** requires typing the recipient count to confirm. `config.max_recipients` is a hard cap, enforced at preview and at send, as a guard against pasting the wrong list.
3. A double-click or double-submit creates only one broadcast (the form carries an idempotency key).
4. A fan-out job enqueues one job per recipient on your ActiveJob adapter. Each email is `text/plain` with no layout, so it reads like a 1:1 message.

Broadcasts need a **persistent ActiveJob backend** (Sidekiq, Solid Queue, GoodJob, ...). The default `:async` adapter keeps jobs in memory, so a restart loses them; `:inline` cannot schedule the delayed retries used for transient errors (the recipient is left `pending` with "retry not scheduled ... use Resume").

Do not call `RailsMails::BroadcastSender.create!` inside your own database transaction: the fan-out can run before your transaction commits and find no rows.

On the broadcast page you can:

- **Cancel** a sending broadcast: remaining pending recipients become `cancelled`; in-flight jobs see that and exit.
- **Retry failed**: re-queues recipients marked `failed`.
- **Resume** a sending broadcast that still has `pending` recipients whose jobs never ran (the fan-out could not be enqueued, the queue lost jobs or restarted, or a retry could not be scheduled). It re-runs the fan-out; it is always safe, because each job claims its recipient row and nothing is sent twice.

A broadcast becomes `sent` once no recipient is pending or sending.

### At-most-once delivery, and "unknown — check provider"

A missed email is better than a duplicate, so each recipient is a row in a ledger written before anything is sent. A job claims its row with a single conditional update (`pending` to `sending`); if nothing is claimed it exits, so duplicate or retried jobs can never send twice.

- If the mail was handed to the delivery method, the row is `sent` and linked to its log, even if something later raises.
- **Permanent errors** (`permanent_delivery_errors`, e.g. the provider rejects the address) mark the recipient `failed` immediately, and a `failed` log row is written.
- **Transient errors** (nothing was handed off, e.g. `Net::OpenTimeout`, `Errno::ECONNREFUSED`, `SocketError`) put the row back to `pending` and retry with backoff, up to `max_delivery_attempts`, then `failed`.
- **Ambiguous errors** (`ambiguous_delivery_errors`, e.g. a read timeout, a connection reset or a broken pipe) mean the request may have reached the provider. The row stays `sending` and the UI shows **unknown — check provider**. The same applies when the hand-off could not be observed, and to rows stuck in `sending` for over 15 minutes. These are never retried automatically: look the recipient up at your provider and resend by hand if it never went out.

## Retention

By default logs are kept forever. Set a retention window and schedule the rake task:

```ruby
config.retain_for = 1.year
```

```bash
bin/rails rails_mails:purge   # prints "rails_mails: purged N mail logs"
```

Schedule it with whatever you use (cron, sidekiq-cron, Solid Queue recurring tasks). It deletes mail logs older than `retain_for` in batches of 1,000 and is a no-op when `retain_for` is `nil`. Broadcasts and their recipient records are kept; a recipient whose log was purged simply shows no log link. From code, `RailsMails::Purge.call(older_than: 90.days)` returns the number of rows deleted.

## Postmark notes

- The provider message id is captured from the `X-PM-Message-Id` header (set by postmark-rails after a successful send) and stored in `provider_message_id`, so you can find the message in Postmark's activity feed.
- The default `permanent_delivery_errors` and `ambiguous_delivery_errors` name Postmark exception classes. They are matched by name, so postmark-rails is not a dependency. Adjust them for other providers.
- Message streams are a future feature. Broadcasts currently use your default (transactional) stream; a broadcast stream needs unsubscribe handling, which is not built yet.

## Development

```bash
bin/rails test
```

Tests run against SQLite by default; CI also runs Postgres.

## Contributing

Bug reports and pull requests are welcome at https://github.com/ryanckulp/rails_mails.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
