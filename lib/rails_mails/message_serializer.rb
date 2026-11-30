require "nokogiri"

module RailsMails
  # Pure function: Mail::Message -> hash of MailLog attributes.
  module MessageSerializer
    REDACTED = "[redacted by rails_mails]".freeze
    BLOCK_TAGS = %w[br p div li tr h1 h2 h3 h4 h5 h6].freeze

    module_function

    def call(message, redacted: false)
      html = html_body(message)
      text = text_body(message, html)
      if redacted
        text = REDACTED
        html = REDACTED if html
      end

      {
        to: addresses(message, :to),
        cc: addresses(message, :cc),
        bcc: addresses(message, :bcc),
        from: addresses(message, :from),
        reply_to: addresses(message, :reply_to),
        subject: message.subject,
        text_body: text,
        html_body: html,
        attachments: message.attachments.map { |a| { "filename" => a.filename, "content_type" => a.mime_type } },
        message_id: message.message_id,
        provider_message_id: message["X-PM-Message-Id"]&.value
      }
    end

    # Plain addresses, downcased so lookups can compare the column directly (and use its index).
    def addresses(message, field)
      list = Array(message[field]&.addrs).map(&:address).compact
      list.empty? ? nil : list.join(", ").downcase
    end

    def html_body(message)
      part = message.html_part || (message.mime_type == "text/html" && !message.multipart? ? message : nil)
      part && decode(part)
    end

    def text_body(message, html)
      part = message.text_part || (message.mime_type == "text/plain" && !message.multipart? ? message : nil)
      part ||= message unless message.multipart? || html
      return decode(part) if part
      html && html_to_text(html)
    end

    def decode(part)
      raw = part.decoded.to_s.dup
      # Mail usually transcodes to UTF-8 already; only re-tag when the bytes are not valid UTF-8.
      raw.force_encoding(part.charset || "UTF-8") unless raw.encoding == Encoding::UTF_8 && raw.valid_encoding?
      raw.encode("UTF-8", invalid: :replace, undef: :replace)
    rescue ArgumentError, Encoding::ConverterNotFoundError
      part.decoded.to_s.dup.force_encoding("UTF-8").scrub
    end

    def html_to_text(html)
      doc = Nokogiri::HTML(html)
      doc.css("script, style, head").each(&:remove)
      doc.css("strong, b").each { |n| n.content = "**#{n.content}**" }
      doc.css(BLOCK_TAGS.join(",")).each { |n| n.add_next_sibling(Nokogiri::XML::Text.new("\n", doc)) }
      doc.text.gsub(/\n{3,}/, "\n\n").strip
    end
  end
end
