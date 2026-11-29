require "rails/generators"
require "rails/generators/migration"

module RailsMails
  module Generators
    class InstallGenerator < Rails::Generators::Base
      include Rails::Generators::Migration

      source_root File.expand_path("templates", __dir__)
      desc "Creates the rails_mails migration and initializer."

      class_option :mail_logs_table, type: :string, default: "mail_logs"
      class_option :broadcasts_table, type: :string, default: "mail_broadcasts"
      class_option :broadcast_recipients_table, type: :string, default: "mail_broadcast_recipients"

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

      def migration_version
        "[#{ActiveRecord::Migration.current_version}]"
      end
    end
  end
end
