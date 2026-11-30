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
    assert_match(/add_index :mail_broadcast_recipients, \[ :broadcast_id, :recipient_type, :recipient_id \], unique: true/, content)

    assert_file "config/initializers/rails_mails.rb" do |init|
      assert_match(/config\.table_names/, init)
      assert_includes init, "rm_logs"
    end
  end

  def migration_content
    File.read(Dir[File.join(destination_root, "db/migrate/*_create_rails_mails_tables.rb")].first)
  end

  def recipient_reference_lines(content)
    content.lines.grep(/t\.references :recipient,/)
  end

  test "recipient_id columns are bigint by default" do
    run_generator
    lines = recipient_reference_lines(migration_content)
    assert_equal 2, lines.size
    lines.each { |line| assert_includes line, "type: :bigint" }
  end

  test "recipient_id columns follow the host's primary_key_type generator setting" do
    options = Rails.application.config.generators.options[:active_record]
    previous = options[:primary_key_type]
    options[:primary_key_type] = :uuid
    run_generator
    lines = recipient_reference_lines(migration_content)
    assert_equal 2, lines.size
    lines.each { |line| assert_includes line, "type: :uuid" }
  ensure
    previous.nil? ? options.delete(:primary_key_type) : options[:primary_key_type] = previous
  end

  test "--recipient-id-type overrides the generator setting" do
    run_generator %w[--recipient-id-type=string]
    recipient_reference_lines(migration_content).each { |line| assert_includes line, "type: :string" }
  end

  test "an unknown --recipient-id-type is rejected" do
    output = capture(:stderr) { run_generator %w[--recipient-id-type=float] }
    assert_match(/recipient-id-type.*bigint, uuid, string/, output)
    assert_empty Dir[File.join(destination_root, "db/migrate/*_create_rails_mails_tables.rb")]
  end

  test "long address and subject columns are text; to stays an indexed string" do
    run_generator
    content = migration_content
    %w[cc bcc subject].each { |col| assert_match(/t\.text :#{col}\b/, content, col) }
    assert_match(/t\.string :to\b/, content)
    assert_match(/add_index :mail_logs, :to\b/, content)
  end

  # rubocop-omakase wants `[ :a, :b ]`. (rubocop itself is not in the CI matrix bundles.)
  test "generated migration uses omakase array spacing" do
    run_generator
    arrays = migration_content.gsub(/Migration\[[\d.]+\]/, "")
    assert_no_match(/\[[^ \]\n]|[^ \[\n]\]/, arrays)
  end

  test "initializer lists every configuration attribute" do
    run_generator
    init = File.read(File.join(destination_root, "config/initializers/rails_mails.rb"))
    RailsMails::Configuration::ATTRIBUTES.each do |name|
      assert_match(/^\s*(# )?config\.#{name} =/, init, "#{name} missing from initializer")
    end
  end
end
