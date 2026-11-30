module RailsMails
  # Delivers one broadcast email. At-most-once: the job first claims its ledger row with a
  # single conditional UPDATE (pending -> sending). If nothing was claimed it exits, so a
  # duplicate, retried or late job can never send twice. A row only returns to `pending`
  # after an error that means the mail was not handed off. Hand-off is detected at the
  # delivery-method boundary by RailsMails::DeliveryTracker (a Mail interceptor): once
  # `deliver!` returned, the row is `sent` even if something later raises. Errors after which the provider may have accepted it
  # (`ambiguous_delivery_errors`, e.g. a read timeout) leave the row in `sending`
  # ("unknown - check provider") rather than risking a resend.
  #
  # Delivery error precedence: handed off -> sent; permanent -> failed; ambiguous -> left
  # sending; else retried. No hand-off and no error with perform_deliveries false -> failed.
  #
  # No ActiveJob retry_on: retries are bookkept on the row itself.
  class BroadcastDeliveryJob < ActiveJob::Base
    queue_as { RailsMails.config.queue_name }

    def perform(broadcast_recipient_id)
      # Not claimed: another job owns (or finished) the row. Still finalize, in case it was last.
      return finalize_for(broadcast_recipient_id) unless claim(broadcast_recipient_id)

      begin
        row = BroadcastRecipient.find(broadcast_recipient_id)
        broadcast = row.broadcast
        record = broadcast && find_recipient(row)
      rescue StandardError => e
        # Nothing has been handed off yet, so this is a plain failure, not "unknown".
        Rails.error.report(e, handled: true)
        mark(broadcast_recipient_id, status: "failed", error: describe(e))
        return finalize_for(broadcast_recipient_id)
      end
      return mark(row.id, status: "failed", error: "broadcast no longer exists") unless broadcast

      begin
        deliver(row, broadcast, record)
      ensure
        broadcast.finalize_if_done!
      end
    end

    private

    def claim(id)
      attempts = BroadcastRecipient.arel_table[:attempts]
      BroadcastRecipient.where(id: id, status: "pending")
        .update_all(status: "sending", attempts: attempts + 1, updated_at: Time.current) == 1
    end

    # Moves a row we own (status "sending") to its next state.
    def mark(row_id, **attrs)
      BroadcastRecipient.where(id: row_id, status: "sending").update_all(attrs.merge(updated_at: Time.current)) == 1
    end

    def mark_sent(row, mail_log_id)
      mark(row.id, status: "sent", error: nil, mail_log_id: mail_log_id)
    end

    def finalize_for(row_id)
      BroadcastRecipient.find_by(id: row_id)&.broadcast&.finalize_if_done!
    rescue StandardError => e
      Rails.error.report(e, handled: true)
    end

    def deliver(row, broadcast, record)
      # A cancel that landed after the claim: nothing has been sent yet, so honour it.
      return mark(row.id, status: "cancelled") if broadcast.status == "cancelled"
      return mark(row.id, status: "failed", error: "recipient no longer exists") unless record
      return mark(row.id, status: "failed", error: "recipient has no email address") if row.email.blank?

      message = nil
      begin
        subject, body = TemplateRenderer.new(subject: broadcast.subject, body: broadcast.body).render(record)
        mail = BroadcastMailer.compose(
          to: row.email, from: broadcast.from, reply_to: broadcast.reply_to,
          subject: subject, body: body, recipient: record, broadcast_id: broadcast.id
        )
        message = mail.message
      rescue TemplateRenderer::Error => e
        # Deterministic: retrying would fail the same way. Nothing was sent.
        return mark(row.id, status: "failed", error: e.message)
      rescue StandardError => e
        # Failed while building; nothing was sent.
        return handle_failure(row, e, nil)
      end

      begin
        mail.deliver_now
      rescue StandardError => e
        # The delivery method returned, so the provider accepted the mail; whatever raised
        # afterwards (a host notification subscriber, observer or callback) must never
        # cause a resend. A `delivered` log row means the same thing (observers run after
        # hand-off); our own `suppressed` row does not, so suppression is checked first.
        if handed_off?(message)
          Rails.error.report(e, handled: true)
          return mark_sent(row, log_id(message))
        elsif message.perform_deliveries == false
          Rails.error.report(e, handled: true)
          return mark_suppressed(row, message)
        elsif logged_delivered?(message)
          Rails.error.report(e, handled: true)
          return mark_sent(row, log_id(message))
        end
        return handle_failure(row, e, message) if permanent?(e) || !ambiguous?(e)

        # Outcome unknown: never resend and never claim it failed. Nothing is logged to
        # mail_logs (rows there mean delivered); the row stays "sending" with the error.
        Rails.error.report(e, handled: true)
        return mark(row.id, error: "unknown outcome: #{describe(e)}")
      end

      if handed_off?(message)
        mark_sent(row, log_id(message))
      elsif message.perform_deliveries == false
        mark_suppressed(row, message)
      else
        # Delivered without passing our tracker (e.g. an interceptor swapped the delivery
        # method). We cannot tell, so never resend and never claim it was sent.
        mark(row.id, error: "unknown outcome: delivery hand-off was not observed", mail_log_id: log_id(message))
      end
    end

    # A host interceptor or global setting suppressed it: nothing was sent. No retry.
    def mark_suppressed(row, message)
      mark(row.id, status: "failed", error: "suppressed by host (perform_deliveries = false)", mail_log_id: log_id(message))
    end

    def handed_off?(message)
      DeliveryTracker.handed_off?(message)
    end

    def log_id(message)
      message.instance_variable_get(:@rails_mails_log_id)
    end

    def logged_delivered?(message)
      log_id(message) && message.instance_variable_get(:@rails_mails_log_status) == "delivered"
    end

    def handle_failure(row, error, message)
      Rails.error.report(error, handled: true)
      description = describe(error)

      if permanent?(error) || row.attempts >= RailsMails.config.max_delivery_attempts
        log = message && LogWriter.write(message, status: "failed", error: description)
        mark(row.id, status: "failed", error: description, mail_log_id: log&.id)
      elsif mark(row.id, status: "pending", error: description)
        # Only re-enqueue once the row is claimable again.
        schedule_retry(row, description)
      end
    end

    RETRY_NOT_SCHEDULED = "retry not scheduled: queue adapter cannot delay jobs; use Resume".freeze

    # An adapter that cannot delay jobs (e.g. :inline raises NotImplementedError) or a failed
    # enqueue leaves the row pending with a note; Resume on the broadcast page re-queues it.
    # Enqueuing without a delay is not an option: on :inline that would recurse immediately.
    def schedule_retry(row, description)
      return if self.class.set(wait: (row.attempts**4 + 15).seconds).perform_later(row.id)

      note_retry_not_scheduled(row, description)
    rescue NotImplementedError, StandardError => e
      Rails.error.report(e, handled: true)
      note_retry_not_scheduled(row, description)
    end

    def note_retry_not_scheduled(row, description)
      BroadcastRecipient.where(id: row.id, status: "pending")
        .update_all(error: "#{RETRY_NOT_SCHEDULED} (last error: #{description})", updated_at: Time.current)
    end

    def describe(error)
      DeliveryTracker.describe(error)
    end

    def permanent?(error)
      matches?(error, RailsMails.config.permanent_delivery_errors)
    end

    def ambiguous?(error)
      matches?(error, RailsMails.config.ambiguous_delivery_errors)
    end

    # Matches the error's class or any ancestor by name, so subclasses count too.
    def matches?(error, class_names)
      names = Array(class_names).map(&:to_s)
      error.class.ancestors.any? { |mod| mod.name && names.include?(mod.name) }
    end

    def find_recipient(row)
      klass = row.recipient_type.to_s.safe_constantize
      return nil unless klass.is_a?(Class) && klass < ActiveRecord::Base

      klass.find_by(klass.primary_key => row.recipient_id)
    end
  end
end
