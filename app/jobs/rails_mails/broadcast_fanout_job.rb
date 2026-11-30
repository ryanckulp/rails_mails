module RailsMails
  # Enqueues one delivery job per pending recipient. Safe to run more than once:
  # each delivery job claims its row atomically, so duplicate jobs send nothing.
  class BroadcastFanoutJob < ActiveJob::Base
    queue_as { RailsMails.config.queue_name }

    def perform(broadcast_id)
      broadcast = Broadcast.find_by(id: broadcast_id)
      return unless broadcast&.status == "sending"

      ids = broadcast.recipients.where(status: "pending").order(:id).pluck(:id)
      ActiveJob.perform_all_later(ids.map { |id| BroadcastDeliveryJob.new(id) }) if ids.any?
      # Nothing pending (e.g. every recipient skipped) means the broadcast is already done.
      broadcast.finalize_if_done!
    end
  end
end
