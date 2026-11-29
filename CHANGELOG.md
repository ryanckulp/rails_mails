# Changelog

## 0.1.0

Initial release.

- Mail log: every email delivered by a Rails app (including Devise and other gems' mailers) is recorded, with a built-in admin UI (list, search, filters, text/HTML view in a sandboxed iframe).
- Redaction of sensitive mailers (`Devise::Mailer` by default) while keeping metadata.
- Broadcasts: transactional 1:1 emails to a pasted list of users, with Liquid merge fields, preview, test send, typed-count confirmation, per-recipient tracking, cancel and retry-failed.
- At-most-once delivery with an explicit "unknown - check provider" state.
- Retention: `rails_mails:purge` rake task driven by `config.retain_for`.
- Install generator with a fully commented initializer.
