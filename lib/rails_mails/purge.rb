module RailsMails
  # Retention. Deletes old mail logs in batches. Rows are read-only models, so this uses
  # SQL deletes rather than destroy. Broadcasts and their recipient ledger are kept.
  module Purge
    BATCH_SIZE = 1_000

    def self.batch_size
      BATCH_SIZE
    end

    def self.call(older_than: RailsMails.config.retain_for)
      return 0 if older_than.nil?
      unless older_than.respond_to?(:ago)
        raise ArgumentError, "retain_for must be an ActiveSupport::Duration (e.g. 90.days), got #{older_than.inspect}"
      end

      deleted = 0
      RailsMails::MailLog.where(created_at: ...older_than.ago).in_batches(of: batch_size) do |batch|
        deleted += batch.delete_all
      end
      deleted
    end
  end
end
