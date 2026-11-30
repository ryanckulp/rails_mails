# rails_mails configuration. Every option is listed here with its default;
# uncomment and change what you need. Nothing is stored in the database.
RailsMails.configure do |config|
  # ---- Access ----------------------------------------------------------
  # Required: the engine returns 403 unless this returns truthy. Receives the controller.
  # config.authorize = ->(controller) { controller.current_user&.admin? }
  # Separate check for sending broadcasts (nil means same as config.authorize).
  # config.authorize_broadcasts = nil
  # Controller the engine inherits from.
  # config.parent_controller = "ActionController::Base"
  # Returns the admin record for the current request (used for "sent by").
  # config.current_admin = ->(controller) { controller.send(:current_user) }
  # Returns the email address used for test sends from an admin record.
  # config.admin_email = ->(admin) { admin.email }

  # ---- Logging ---------------------------------------------------------
  # Log mail that a delivery interceptor suppressed.
  # config.log_suppressed = true
  # Skip logging when this returns truthy; receives the Mail::Message.
  # config.exclude = ->(message) { false }

  # ---- Redaction -------------------------------------------------------
  # Mailer classes or modules whose mail bodies are replaced with "[redacted by rails_mails]".
  # Matched by ancestry, so subclasses and mailers including a listed module count too.
  # config.redact_mailers = ["Devise::Mailer", "Devise::Mailers::Helpers"]
  # Custom redaction; receives the message and returns truthy to redact.
  # config.redact = ->(message) { false }

  # ---- Display ---------------------------------------------------------
  # Default body tab in the log viewer (:text or :html).
  # config.default_view = :text
  # Allow sandboxed HTML previews.
  # config.html_preview = true
  # Block remote images (and all other remote loads) in HTML previews.
  # config.block_remote_images = false
  # Rows per page.
  # config.per_page = 50

  # ---- Broadcasts ------------------------------------------------------
  # Model name of your recipients, e.g. "User".
  # config.recipient_class = "User"
  # Attribute on the recipient holding the email address.
  # config.recipient_email_attribute = :email
  # Allowed From addresses for broadcasts.
  # config.senders = ["Support <support@example.com>"]
  # Liquid merge fields for each recipient.
  # config.merge_fields = ->(recipient) { { "first_name" => recipient.first_name } }
  # Returns a Liquid::Environment (to register custom filters/tags).
  # config.liquid_environment = -> { Liquid::Environment.default }
  # Maximum recipients per broadcast.
  # config.max_recipients = 500
  # Return a reason string to skip a recipient (falsy to send).
  # config.broadcast_skip_if = ->(recipient) { recipient.emails_off? && "emails off" }
  # Exception class names treated as permanent delivery failures (no retry).
  # config.permanent_delivery_errors = ["Postmark::InactiveRecipientError", "Postmark::ApiInputError"]
  # Exception class names after which the provider may have accepted the mail: the recipient is left "unknown", never retried.
  # config.ambiguous_delivery_errors = ["Net::ReadTimeout", "Net::WriteTimeout", "Postmark::TimeoutError", "EOFError",
  #                                     "Errno::ECONNRESET", "Errno::EPIPE", "OpenSSL::SSL::SSLError"]
  # Attempts before a recipient is marked failed.
  # config.max_delivery_attempts = 5

  # ActiveJob queue for broadcast jobs. Use a queue your workers process.
  # config.queue_name = "default"

  # ---- Retention -------------------------------------------------------
  # Purge logs older than this Duration (e.g. 90.days or 1.year); nil keeps everything.
  # config.retain_for = nil

  # ---- Tables ----------------------------------------------------------
  # Must match the names used in the migration.
  config.recipient_class = "User"
  config.senders = [ "Support <support@example.com>" ]
  config.merge_fields = ->(u) { { "first_name" => u.first_name } }
  config.broadcast_skip_if = ->(u) { u.emails_off? && "emails off" }

  config.table_names = { mail_logs: "mail_logs", broadcasts: "mail_broadcasts", broadcast_recipients: "mail_broadcast_recipients" }
end
