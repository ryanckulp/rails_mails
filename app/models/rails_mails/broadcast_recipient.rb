module RailsMails
  class BroadcastRecipient < ApplicationRecord
    self.table_name = RailsMails.config.table_names.fetch(:broadcast_recipients)

    STATUSES = %w[pending sending sent failed skipped cancelled].freeze

    belongs_to :broadcast, class_name: "RailsMails::Broadcast", inverse_of: :recipients
    belongs_to :recipient, polymorphic: true, optional: true
    belongs_to :mail_log, class_name: "RailsMails::MailLog", optional: true

    # A row stuck in "sending" is shown as "unknown - check provider".
    def stale_sending?
      status == "sending" && updated_at < 15.minutes.ago
    end
  end
end
