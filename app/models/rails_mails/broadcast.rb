module RailsMails
  class Broadcast < ApplicationRecord
    self.table_name = RailsMails.config.table_names.fetch(:broadcasts)

    STATUSES = %w[sending sent cancelled].freeze

    has_many :recipients, class_name: "RailsMails::BroadcastRecipient", foreign_key: :broadcast_id, inverse_of: :broadcast, dependent: :delete_all
    has_many :mail_logs, class_name: "RailsMails::MailLog", foreign_key: :broadcast_id, inverse_of: :broadcast

    def counts_by_status
      recipients.group(:status).count
    end

    def finalize_if_done!
      return unless status == "sending"
      return if recipients.where(status: %w[pending sending]).exists?

      update!(status: "sent")
    end
  end
end
