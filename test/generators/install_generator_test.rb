require "test_helper"
require "rails/generators/test_case"
require "generators/rails_mails/install/install_generator"

class InstallGeneratorTest < Rails::Generators::TestCase
  tests RailsMails::Generators::InstallGenerator
  destination File.expand_path("../../tmp/generator", __dir__)
  setup :prepare_destination

  test "writes migration and initializer with custom table name" do
    run_generator %w[--mail-logs-table=rm_logs]

    migration = Dir[File.join(destination_root, "db/migrate/*_create_rails_mails_tables.rb")].first
    assert migration, "migration not generated"
    content = File.read(migration)
    assert_includes content, "create_table :rm_logs"
    assert_includes content, "create_table :mail_broadcasts"
    assert_includes content, "create_table :mail_broadcast_recipients"
    assert_match(/add_index :mail_broadcast_recipients, \[:broadcast_id, :recipient_type, :recipient_id\], unique: true/, content)

    assert_file "config/initializers/rails_mails.rb" do |init|
      assert_match(/config\.table_names/, init)
      assert_includes init, "rm_logs"
    end
  end

  test "initializer lists every configuration attribute" do
    run_generator
    init = File.read(File.join(destination_root, "config/initializers/rails_mails.rb"))
    RailsMails::Configuration::ATTRIBUTES.each do |name|
      assert_match(/^\s*(# )?config\.#{name} =/, init, "#{name} missing from initializer")
    end
  end
end
