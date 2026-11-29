module RailsMails
  # Turns pasted text (ids and/or email addresses) into recipient records.
  class RecipientResolver
    Result = Data.define(:sendable, :skipped, :unknown, :duplicates, :over_limit)

    TOKEN_SPLIT = /[\s,;]+/
    NAME_WORD = /(?!\d+(?=[\s<,;]|\z))(?![^\s,;<>"]*@)[^\s,;<>"]+/
    NAMED_ADDRESS = /(?<![^\s,;])(?:"[^"]*"\s*|(?:#{NAME_WORD}\s*)*)<([^<>]+)>/

    def self.call(raw_input)
      new(raw_input).call
    end

    def initialize(raw_input)
      @raw = raw_input.to_s
    end

    def call
      config = RailsMails.config
      seen = {}
      records = []
      unknown = []
      duplicates = 0

      tokens.each do |token|
        record = find(token)
        if record.nil?
          unknown << token
        elsif seen[record.id]
          duplicates += 1
        else
          seen[record.id] = true
          records << record
        end
      end

      sendable = []
      skipped = []
      records.each do |record|
        reason = config.broadcast_skip_if&.call(record)
        if reason
          skipped << [ record, reason == true ? "skipped by rule" : reason.to_s ]
        else
          sendable << record
        end
      end

      Result.new(sendable: sendable, skipped: skipped, unknown: unknown, duplicates: duplicates,
                 over_limit: sendable.size > config.max_recipients)
    end

    private

    def tokens
      # Reduce `Display Name <addr>` to just the address. Quoted names may contain
      # commas; unquoted names are words that are neither all-digit ids nor contain "@",
      # so ids and emails written before a name are never swallowed.
      @raw.gsub(NAMED_ADDRESS) { " #{Regexp.last_match(1).strip} " }
        .split(TOKEN_SPLIT).reject(&:blank?)
    end

    def model
      RailsMails.config.recipient_class.to_s.constantize
    end

    def find(token)
      if token.match?(/\A\d+\z/)
        model.find_by(model.primary_key => token)
      elsif token.include?("@")
        column = model.connection.quote_column_name(RailsMails.config.recipient_email_attribute)
        model.where("LOWER(#{model.quoted_table_name}.#{column}) = ?", token.downcase).first
      end
    end
  end
end
