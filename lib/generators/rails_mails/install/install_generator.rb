require "rails/generators"
require "rails/generators/migration"

module RailsMails
  module Generators
    class InstallGenerator < Rails::Generators::Base
      include Rails::Generators::Migration

      RECIPIENT_ID_TYPES = %w[bigint uuid string].freeze

      source_root File.expand_path("templates", __dir__)
      desc "Creates the rails_mails migration and initializer."

      class_option :mail_logs_table, type: :string, default: "mail_logs"
      class_option :broadcasts_table, type: :string, default: "mail_broadcasts"
      class_option :broadcast_recipients_table, type: :string, default: "mail_broadcast_recipients"
      class_option :recipient_id_type, type: :string, enum: RECIPIENT_ID_TYPES,
                   desc: "Column type for recipient_id (defaults to your generators' primary_key_type, else bigint)"

      def self.next_migration_number(dirname)
        next_migration_number = current_migration_number(dirname) + 1
        ActiveRecord::Migration.next_migration_number(next_migration_number)
      end

      def create_migration_file
        migration_template "create_rails_mails_tables.rb.tt", "db/migrate/create_rails_mails_tables.rb"
      end

      def create_initializer
        template "rails_mails.rb.tt", "config/initializers/rails_mails.rb"
      end

      private

      def mail_logs_table = options[:mail_logs_table]
      def broadcasts_table = options[:broadcasts_table]
      def broadcast_recipients_table = options[:broadcast_recipients_table]

      # recipient_id must match the host's primary keys (e.g. UUIDs), like ActiveStorage's
      # install does for record_id.
      def recipient_id_type
        type = options[:recipient_id_type].presence ||
          Rails.application&.config&.generators&.options&.dig(:active_record, :primary_key_type)
        (type || :bigint).to_s
      end

      def migration_version
        "[#{ActiveRecord::Migration.current_version}]"
      end
    end
  end
end
