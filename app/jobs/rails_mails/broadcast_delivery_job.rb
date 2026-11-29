module RailsMails
  # Delivers one broadcast email. At-most-once: the job first claims its ledger row with a
  # single conditional UPDATE (pending -> sending). If nothing was claimed it exits, so a
  # duplicate, retried or late job can never send twice. A row only returns to `pending`
  # after an error that means the mail was not handed off. Errors after which the provider
  # may have accepted it (`ambiguous_delivery_errors`, e.g. a read timeout) and anything
  # that goes wrong after a successful hand-off leave the row in `sending`
  # ("unknown - check provider") rather than risking a resend.
  #
  # Delivery error precedence: permanent -> failed; ambiguous -> left sending; else retried.
  #
  # No ActiveJob retry_on: retries are bookkept on the row itself.
  class BroadcastDeliveryJob < ActiveJob::Base
    queue_as :default

    def perform(broadcast_recipient_id)
      return unless claim(broadcast_recipient_id)

      row = BroadcastRecipient.find(broadcast_recipient_id)
      broadcast = row.broadcast
      return mark(row, status: "failed", error: "broadcast no longer exists") unless broadcast

      begin
        deliver(row, broadcast)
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
    def mark(row, **attrs)
      BroadcastRecipient.where(id: row.id, status: "sending").update_all(attrs.merge(updated_at: Time.current)) == 1
    end

    def mark_sent(row, mail_log_id)
      mark(row, status: "sent", error: nil, mail_log_id: mail_log_id)
    end

    def deliver(row, broadcast)
      # A cancel that landed after the claim: nothing has been sent yet, so honour it.
      return mark(row, status: "cancelled") if broadcast.status == "cancelled"

      record = find_recipient(row)
      return mark(row, status: "failed", error: "recipient no longer exists") unless record
      return mark(row, status: "failed", error: "recipient has no email address") if row.email.blank?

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
        return mark(row, status: "failed", error: e.message)
      rescue StandardError => e
        # Failed while building; nothing was sent.
        return handle_failure(row, e, nil)
      end

      begin
        mail.deliver_now
      rescue StandardError => e
        # Observers only run after the delivery method returned, so a log id means the
        # provider accepted the mail and something later raised. Never resend it.
        if (log_id = message.instance_variable_get(:@rails_mails_log_id))
          Rails.error.report(e, handled: true)
          return mark_sent(row, log_id)
        end
        return handle_failure(row, e, message) if permanent?(e) || !ambiguous?(e)

        # Outcome unknown: never resend and never claim it failed. Nothing is logged to
        # mail_logs (rows there mean delivered); the row stays "sending" with the error.
        Rails.error.report(e, handled: true)
        return mark(row, error: "unknown outcome: #{describe(e)}")
      end

      mark_sent(row, message.instance_variable_get(:@rails_mails_log_id))
    end

    def handle_failure(row, error, message)
      Rails.error.report(error, handled: true)
      description = describe(error)

      if permanent?(error) || row.attempts >= RailsMails.config.max_delivery_attempts
        log = message && LogWriter.write(message, status: "failed", error: description)
        mark(row, status: "failed", error: description, mail_log_id: log&.id)
      elsif mark(row, status: "pending", error: description)
        # Only re-enqueue once the row is claimable again.
        self.class.set(wait: (row.attempts**4 + 15).seconds).perform_later(row.id)
      end
    end

    def describe(error)
      "#{error.class}: #{error.message}"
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
