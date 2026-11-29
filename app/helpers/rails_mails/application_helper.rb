module RailsMails
  module ApplicationHelper
    def rails_mails_body_text(text)
      escaped = ERB::Util.html_escape(text.to_s)
      escaped = escaped.gsub(/\*\*(.+?)\*\*/m) { "<strong>#{$1}</strong>" }
      escaped.gsub(/\r\n|\r|\n/, "<br>").html_safe
    end

    # Plaintext with line breaks; escaped, no formatting.
    def rails_mails_plain_text(text)
      ERB::Util.html_escape(text.to_s).gsub(/\r\n|\r|\n/, "<br>").html_safe
    end

    def rails_mails_iframe(html)
      doc = html.to_s
      if RailsMails.config.block_remote_images
        meta = %(<meta http-equiv="Content-Security-Policy" content="img-src data:">)
        doc = doc.match?(/<head[^>]*>/i) ? doc.sub(/(<head[^>]*>)/i) { "#{$1}#{meta}" } : meta + doc
      end
      tag.iframe(sandbox: "", srcdoc: doc, class: "rm-frame", title: "Email HTML preview")
    end

    # Returns [records, has_next].
    def rails_mails_pagination(scope, page)
      per = RailsMails.config.per_page
      records = scope.offset((page - 1) * per).limit(per + 1).to_a
      [ records.first(per), records.size > per ]
    end

    def rails_mails_time(time)
      time&.in_time_zone&.strftime("%Y-%m-%d %H:%M:%S %Z")
    end

    def rails_mails_status_class(status)
      "rm-status rm-#{status}"
    end

    def rails_mails_recipient_link(log)
      return "-" if log.recipient_type.blank?

      label = "#{log.recipient_type} ##{log.recipient_id}"
      return label unless log.recipient_type.safe_constantize

      record = log.recipient
      return "#{label} (deleted)" if record.nil?

      begin
        link_to label, main_app.polymorphic_path(record)
      rescue NoMethodError, ActionController::UrlGenerationError
        label
      end
    rescue ActiveRecord::ActiveRecordError
      "#{label} (deleted)"
    end

    def rails_mails_broadcast_link(log)
      return "-" unless log.broadcast_id

      label = "Broadcast ##{log.broadcast_id}"
      can_broadcast? ? link_to(label, broadcast_path(log.broadcast_id)) : label
    end

    # Keys of merge_fields for a sample recipient, or [] when there is none.
    def rails_mails_merge_field_names
      klass = RailsMails.config.recipient_class.to_s.safe_constantize
      sample = klass&.first
      sample ? RailsMails.config.merge_fields.call(sample).keys.map(&:to_s) : []
    rescue StandardError
      []
    end

    def rails_mails_unknown_outcome?(row)
      row.status == "sending" && (row.stale_sending? || row.error.to_s.start_with?("unknown outcome"))
    end
  end
end
