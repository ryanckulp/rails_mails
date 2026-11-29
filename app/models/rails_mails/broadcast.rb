module RailsMails
  class Broadcast < ApplicationRecord
    self.table_name = RailsMails.config.table_names.fetch(:broadcasts)

    STATUSES = %w[sending sent cancelled].freeze

    has_many :recipients, class_name: "RailsMails::BroadcastRecipient", foreign_key: :broadcast_id, inverse_of: :broadcast, dependent: :delete_all
    has_many :mail_logs, class_name: "RailsMails::MailLog", foreign_key: :broadcast_id, inverse_of: :broadcast

    def counts_by_status
      recipients.group(:status).count
    end

    # Flips sending -> sent once no row is pending or sending. A single conditional UPDATE,
    # so it never overwrites a concurrent cancel or races a retry that re-queued rows.
    def finalize_if_done!
      unfinished = BroadcastRecipient.where(broadcast_id: id, status: %w[pending sending])
      updated = self.class.where(id: id, status: "sending").where(unfinished.arel.exists.not)
        .update_all(status: "sent", updated_at: Time.current)
      return unless updated == 1

      self.status = "sent"
      clear_attribute_changes([ :status ])
    end
  end
end
