module RailsMails
  class Configuration
    DEFAULTS = {
      authorize: nil,
      authorize_broadcasts: nil,
      parent_controller: "ActionController::Base",
      current_admin: -> { ->(c) { c.respond_to?(:current_user, true) ? c.send(:current_user) : nil } },
      admin_email: -> { ->(admin) { admin.respond_to?(:email) ? admin.email : nil } },
      log_suppressed: true,
      exclude: nil,
      # Devise::Mailers::Helpers catches custom Devise mailers that don't inherit Devise::Mailer.
      redact_mailers: -> { [ "Devise::Mailer", "Devise::Mailers::Helpers" ] },
      redact: nil,
      recipient_class: nil,
      recipient_email_attribute: :email,
      table_names: -> { { mail_logs: "mail_logs", broadcasts: "mail_broadcasts", broadcast_recipients: "mail_broadcast_recipients" } },
      default_view: :text,
      html_preview: true,
      block_remote_images: false,
      senders: -> { [] },
      merge_fields: -> { ->(_r) { {} } },
      liquid_environment: -> { -> { Liquid::Environment.default } },
      max_recipients: 500,
      broadcast_skip_if: nil,
      permanent_delivery_errors: -> { [ "Postmark::InactiveRecipientError", "Postmark::ApiInputError" ] },
      # Raised once the request may already have reached the provider.
      ambiguous_delivery_errors: -> {
        [ "Net::ReadTimeout", "Net::WriteTimeout", "Postmark::TimeoutError", "EOFError",
          "Errno::ECONNRESET", "Errno::EPIPE", "OpenSSL::SSL::SSLError" ]
      },
      max_delivery_attempts: 5,
      queue_name: "default",
      retain_for: nil,
      per_page: 50
    }.freeze

    ATTRIBUTES = DEFAULTS.keys.freeze

    attr_accessor(*(ATTRIBUTES - [ :authorize_broadcasts ]))
    attr_writer :authorize_broadcasts

    def initialize
      DEFAULTS.each do |name, default|
        # Lambdas in DEFAULTS are factories for fresh mutable defaults.
        value = default.is_a?(Proc) ? default.call : default
        instance_variable_set(:"@#{name}", value)
      end
    end

    def authorize_broadcasts
      @authorize_broadcasts || authorize
    end

    # Rows for the Settings page: [name, display value], Procs masked.
    def to_display
      ATTRIBUTES.map do |name|
        value = instance_variable_get(:"@#{name}")
        shown = name == :authorize_broadcasts && value.nil? ? "same as authorize" : display_value(value)
        [ name.to_s, shown ]
      end
    end

    private

    def display_value(value)
      case value
      when nil then "not set"
      when Proc then "custom"
      when String then value
      else value.inspect
      end
    end
  end
end
