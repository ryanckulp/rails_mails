module RailsMails
  module LogWriter
    module_function

    # Never raises: a logging failure must not affect delivery.
    def write(message, status:, error: nil)
      context = MessageContext.for(message)
      attrs = MessageSerializer.call(message, redacted: redact?(message, context))
      attrs.merge!(
        mailer: context&.mailer,
        action: context&.action,
        status: status.to_s,
        broadcast_id: context&.broadcast_id,
        error: error
      )
      recipient = context&.recipient || lookup_recipient(attrs[:to])
      attrs[:recipient] = recipient if recipient

      log = MailLog.create!(attrs)
      message.instance_variable_set(:@rails_mails_log_id, log.id)
      log
    rescue StandardError => e
      Rails.error.report(e, handled: true)
      nil
    end

    def redact?(message, context)
      config = RailsMails.config
      Array(config.redact_mailers).include?(context&.mailer) || !!config.redact&.call(message)
    end

    def lookup_recipient(to)
      klass_name = RailsMails.config.recipient_class
      return nil if klass_name.blank?
      addresses = to.to_s.split(",").map(&:strip).reject(&:empty?)
      return nil unless addresses.one?

      klass = klass_name.to_s.constantize
      column = klass.connection.quote_column_name(RailsMails.config.recipient_email_attribute)
      klass.where("LOWER(#{klass.quoted_table_name}.#{column}) = ?", addresses.first.downcase).first
    end
  end
end
