require "digest"

module RailsMails
  # Creates, cancels and retries broadcasts. Everything the admin previewed is re-checked
  # here on the server: recipients are re-resolved and every message re-rendered.
  module BroadcastSender
    class Invalid < StandardError
      attr_reader :errors

      def initialize(errors)
        @errors = Array(errors)
        super(@errors.join("; "))
      end
    end

    MAX_RENDER_ERRORS = 3
    CONTENT_FIELDS = %i[from reply_to subject body recipients].freeze

    Preview = Data.define(:errors, :resolved, :renderer, :sample)

    class << self
      def create!(params:, admin:)
        attrs = normalize(params)
        key = attrs[:idempotency_key].to_s.strip
        if key.present? && (existing = Broadcast.find_by(idempotency_key: key))
          return existing
        end

        errors, resolved, renderer = check(attrs)
        errors << "Missing form token; reload the page and preview again" if key.blank?
        if resolved
          sendable = resolved.sendable
          if resolved.over_limit
            errors << "Too many recipients: #{sendable.size} (max #{RailsMails.config.max_recipients})"
          end
          if sendable.any? && attrs[:confirm_count].to_s.strip.to_i != sendable.size
            errors << "Confirmation count does not match: type #{sendable.size} to send to #{sendable.size} people"
          end
          if renderer && renderer.errors.empty? && !resolved.over_limit
            errors.concat(render_errors(renderer, sendable))
          end
        end
        raise Invalid.new(errors) if errors.any?

        broadcast = persist!(attrs, resolved, key, admin)
        return broadcast unless broadcast.previously_new_record?

        begin
          BroadcastFanoutJob.perform_later(broadcast.id)
        rescue StandardError => e
          # The ledger is committed; its rows stay pending and the broadcast page offers Resume.
          Rails.error.report(e, handled: true)
        end
        broadcast
      end

      # Fingerprint of what the admin previewed. The form carries it next to the idempotency
      # key; a re-preview whose content no longer matches gets a fresh key, so a changed
      # broadcast is never mistaken for a double-submit of the one already sent.
      def content_digest(params)
        attrs = normalize(params)
        Digest::SHA256.hexdigest(CONTENT_FIELDS.map { |field| attrs[field].to_s }.to_json)
      end

      # Same validation as create! minus idempotency_key/confirm_count. Writes nothing.
      def preview(params:)
        attrs = normalize(params)
        errors, resolved, renderer = check(attrs)
        sample = nil
        if resolved
          sendable = resolved.sendable
          if resolved.over_limit
            errors << "Too many recipients: #{sendable.size} (max #{RailsMails.config.max_recipients})"
          elsif renderer.errors.empty?
            errors.concat(render_errors(renderer, sendable))
            if errors.empty?
              sample = begin
                renderer.render(sendable.first)
              rescue StandardError => e
                errors << e.message
                nil
              end
            end
          end
        end
        Preview.new(errors: errors, resolved: resolved, renderer: renderer, sample: sample)
      end

      def cancel!(broadcast)
        now = Time.current
        Broadcast.transaction do
          if Broadcast.where(id: broadcast.id, status: "sending").update_all(status: "cancelled", updated_at: now) == 1
            BroadcastRecipient.where(broadcast_id: broadcast.id, status: "pending").update_all(status: "cancelled", updated_at: now)
          end
        end
        broadcast.reload
      end

      def retry_failed!(broadcast)
        cancelled = Invalid.new([ "Broadcast was cancelled; failed recipients can't be retried" ])
        raise cancelled if Broadcast.where(id: broadcast.id).pick(:status) == "cancelled"

        now = Time.current
        requeued = Broadcast.transaction do
          count = BroadcastRecipient.where(broadcast_id: broadcast.id, status: "failed")
            .update_all(status: "pending", attempts: 0, error: nil, updated_at: now)
          if count.positive? &&
              Broadcast.where(id: broadcast.id).where.not(status: "cancelled").update_all(status: "sending", updated_at: now) != 1
            raise cancelled # rolls the rows back too
          end
          count
        end
        BroadcastFanoutJob.perform_later(broadcast.id) if requeued.positive?
        broadcast.reload
      end

      # Re-enqueues the fan-out for a sending broadcast whose pending rows have no job (the
      # fan-out failed to enqueue, jobs were lost, or the adapter could not schedule a retry).
      # Safe to repeat: every delivery job claims its row, so nothing is sent twice.
      def resume!(broadcast)
        status = Broadcast.where(id: broadcast.id).pick(:status)
        raise Invalid.new([ "Broadcast was cancelled; it can't be resumed" ]) if status == "cancelled"
        unless status == "sending" && BroadcastRecipient.where(broadcast_id: broadcast.id, status: "pending").exists?
          raise Invalid.new([ "Nothing to resume: no pending recipients" ])
        end

        BroadcastFanoutJob.perform_later(broadcast.id)
        broadcast.reload
      end

      # Sends the first sendable recipient's rendering to the admin. Not tied to a broadcast.
      def send_test!(params:, admin:)
        attrs = normalize(params)
        errors, resolved, renderer = check(attrs)
        to = admin ? RailsMails.config.admin_email.call(admin).to_s.strip : ""
        errors << "No email address for the current admin" if to.empty?
        raise Invalid.new(errors) if errors.any?

        subject, body = begin
          renderer.render(resolved.sendable.first)
        rescue StandardError => e # TemplateRenderer::Error, or a raising merge_fields lambda
          raise Invalid.new([ e.message ])
        end
        begin
          BroadcastMailer.compose(to: to, from: attrs[:from], reply_to: attrs[:reply_to].to_s.strip.presence,
                                  subject: subject, body: body).deliver_now
        rescue StandardError => e
          raise Invalid.new([ "Test send failed: #{e.class}: #{e.message}" ])
        end
      end

      private

      def normalize(params)
        hash = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h
        hash.with_indifferent_access
      end

      # Checks shared by create! and send_test!. Returns [errors, resolved, renderer].
      def check(attrs)
        config = RailsMails.config
        errors = []
        senders = Array(config.senders)

        if senders.empty?
          errors << "Broadcasts are disabled: no senders configured"
        elsif !senders.include?(attrs[:from])
          errors << "From must be one of the configured senders"
        end
        errors << "Subject can't be blank" if attrs[:subject].to_s.strip.empty?
        errors << "Body can't be blank" if attrs[:body].to_s.strip.empty?
        errors << "Reply-to is not a valid email address" unless valid_reply_to?(attrs[:reply_to])

        renderer = TemplateRenderer.new(subject: attrs[:subject], body: attrs[:body])
        errors.concat(renderer.errors)

        resolved = nil
        if config.recipient_class.blank?
          errors << "Broadcasts are disabled: no recipient_class configured"
        else
          resolved = RecipientResolver.call(attrs[:recipients])
          errors << "No recipients to send to" if resolved.sendable.empty?
        end

        [ errors, resolved, renderer ]
      end

      def valid_reply_to?(value)
        value = value.to_s.strip
        return true if value.empty?

        addresses = Mail::AddressList.new(value).addresses
        addresses.any? && addresses.all? { |a| a.address.to_s.include?("@") }
      rescue Mail::Field::ParseError
        false
      end

      def render_errors(renderer, records)
        errors = []
        records.each do |record|
          renderer.render(record)
        rescue StandardError => e # TemplateRenderer::Error, or a raising merge_fields lambda
          errors << "Could not render for recipient #{record.id}: #{e.message}"
        end
        extra = errors.size - MAX_RENDER_ERRORS
        errors = errors.first(MAX_RENDER_ERRORS)
        errors << "...and #{extra} more recipients that could not be rendered" if extra.positive?
        errors
      end

      # Writes the broadcast and its whole ledger atomically. A concurrent submit with the
      # same key loses on the unique index and gets the existing broadcast back.
      def persist!(attrs, resolved, key, admin)
        Broadcast.transaction(requires_new: true) do
          broadcast = Broadcast.create!(
            subject: attrs[:subject], body: attrs[:body], from: attrs[:from],
            reply_to: attrs[:reply_to].to_s.strip.presence, status: "sending",
            recipient_count: resolved.sendable.size, idempotency_key: key,
            sent_by_id: admin_id(admin), sent_by_label: admin_label(admin)
          )
          now = Time.current
          rows = resolved.sendable.map { |record| ledger_row(broadcast, record, "pending", nil, now) } +
            resolved.skipped.map { |record, reason| ledger_row(broadcast, record, "skipped", reason, now) }
          BroadcastRecipient.insert_all!(rows)
          broadcast
        end
      rescue ActiveRecord::RecordNotUnique
        Broadcast.find_by(idempotency_key: key) || raise
      end

      def ledger_row(broadcast, record, status, skip_reason, now)
        {
          broadcast_id: broadcast.id, recipient_type: record.class.polymorphic_name, recipient_id: record.id,
          email: record.public_send(RailsMails.config.recipient_email_attribute).to_s.strip,
          status: status, skip_reason: skip_reason, attempts: 0, created_at: now, updated_at: now
        }
      end

      def admin_id(admin)
        id = admin.id if admin.respond_to?(:id)
        id if id.is_a?(Integer)
      end

      def admin_label(admin)
        return nil unless admin

        RailsMails.config.admin_email.call(admin).to_s.presence
      end
    end
  end
end
