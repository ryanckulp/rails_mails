# Changelog

## 0.1.0

Initial release.

- Mail log: every email delivered by a Rails app (including Devise and other gems' mailers, and raw `Mail.deliver`) is recorded, with a built-in admin UI (list, search, filters, text/HTML view in a sandboxed iframe). A `delivered` row means the delivery method accepted the message; with `raise_delivery_errors = false`, mail whose delivery method raised is logged as `failed` with the error. Suppressed mail (`perform_deliveries = false`) is logged as `suppressed` (configurable).
- Addresses are stored downcased; `to` is an indexed string truncated at an address boundary, `cc`/`bcc`/`subject` are text.
- Redaction of sensitive mailers (`Devise::Mailer` and `Devise::Mailers::Helpers` by default, matched by ancestry) while keeping metadata.
- Broadcasts: transactional 1:1 emails to a pasted list of users, with Liquid merge fields, preview, test send, typed-count confirmation, a content-bound idempotency key, per-recipient tracking, cancel, retry-failed and resume.
- At-most-once delivery with an explicit "unknown - check provider" state; connection resets, broken pipes, EOF and SSL errors are treated as ambiguous and never retried automatically.
- Requires a persistent ActiveJob backend for broadcasts (jobs run on `config.queue_name`, default `"default"`); on adapters that cannot delay jobs, transient retries are left pending for Resume instead of crashing.
- Retention: `rails_mails:purge` rake task driven by `config.retain_for` (an `ActiveSupport::Duration`).
- Install generator with a fully commented initializer, configurable table names, and `recipient_id` typed from the host's `primary_key_type` (or `--recipient-id-type=bigint|uuid|string`).
- Supports Ruby 3.2+ and Rails 7.1 through 8.1 (tested on SQLite and PostgreSQL).
