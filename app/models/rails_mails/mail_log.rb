module RailsMails
  class MailLog < ApplicationRecord
    self.table_name = RailsMails.config.table_names.fetch(:mail_logs)

    STATUSES = %w[delivered suppressed failed].freeze

    belongs_to :recipient, polymorphic: true, optional: true
    belongs_to :broadcast, class_name: "RailsMails::Broadcast", optional: true

    scope :search, ->(q) {
      like = "%#{sanitize_sql_like(q.to_s.downcase, "!")}%"
      where("LOWER(#{quoted_column(:to)}) LIKE :q ESCAPE '!' OR LOWER(#{quoted_column(:subject)}) LIKE :q ESCAPE '!'", q: like)
    }
    scope :for_mailer_action, ->(value) {
      mailer, action = value.to_s.split("#", 2)
      where(mailer: mailer, action: action)
    }
    # Exact address within the ", "-joined `to` column; portable across databases. Addresses
    # are stored downcased, so the column is compared as-is: the equality arm (single-recipient
    # mail, the common case) can use the `to` index; the LIKE arms find multi-recipient rows.
    scope :to_address, ->(address) {
      a = address.to_s.strip.downcase
      col = quoted_column(:to)
      esc = sanitize_sql_like(a, "!")
      where("#{col} = :a OR #{col} LIKE :first ESCAPE '!' OR #{col} LIKE :last ESCAPE '!' OR #{col} LIKE :mid ESCAPE '!'",
            a: a, first: "#{esc}, %", last: "%, #{esc}", mid: "%, #{esc}, %")
    }
    scope :with_status, ->(status) { where(status: status) }
    scope :between, ->(from_date, to_date) {
      where(created_at: from_date.to_date.beginning_of_day..to_date.to_date.end_of_day)
    }

    def self.quoted_column(name)
      "#{quoted_table_name}.#{connection.quote_column_name(name)}"
    end

    def self.sent?(to:, mailer:, action:, since:)
      address = to.to_s.strip.downcase
      return false if address.empty?

      pattern = "%#{sanitize_sql_like(address, "!")}%"
      where(mailer: mailer, action: action, created_at: since..)
        .where("#{quoted_column(:to)} LIKE ? ESCAPE '!'", pattern)
        .pluck(:to)
        .any? { |value| value.to_s.downcase.split(",").map(&:strip).include?(address) }
    end

    # Rows are immutable once written.
    def readonly?
      persisted? || super
    end
  end
end
