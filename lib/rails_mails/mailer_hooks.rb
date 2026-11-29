require "active_support/concern"

module RailsMails
  # Included into ActionMailer::Base. Records which mailer/action built a message so the
  # observer can attribute the delivered mail.
  module MailerHooks
    extend ActiveSupport::Concern

    included do
      after_action :rails_mails_capture_context
    end

    # Call from a mailer action to attribute the mail to a specific record.
    def rails_mails_recipient(record)
      @rails_mails_explicit_recipient = record
    end

    private

    def rails_mails_capture_context
      context = MessageContext.new(
        self.class.name,
        action_name,
        @rails_mails_explicit_recipient,
        @rails_mails_broadcast_id
      )
      message.instance_variable_set(:@rails_mails_context, context)
    rescue StandardError => e
      Rails.error.report(e, handled: true)
    end
  end
end
