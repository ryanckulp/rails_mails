require "test_helper"

class RailsMails::ConfigurationTest < ActiveSupport::TestCase
  # Work on a fresh config so mutations never leak into the shared one.
  setup do
    @saved_config = RailsMails.config
    RailsMails.reset_config!
  end
  # Restore the exact object so the dummy initializer's settings survive for other tests.
  teardown { RailsMails.instance_variable_set(:@config, @saved_config) }

  test "defaults" do
    c = RailsMails::Configuration.new
    assert_nil c.authorize
    assert_equal 500, c.max_recipients
    assert_equal 5, c.max_delivery_attempts
    assert_equal "default", c.queue_name
    assert_equal [ "Net::ReadTimeout", "Net::WriteTimeout", "Postmark::TimeoutError", "EOFError",
                   "Errno::ECONNRESET", "Errno::EPIPE", "OpenSSL::SSL::SSLError" ], c.ambiguous_delivery_errors
    assert_equal [ "Devise::Mailer", "Devise::Mailers::Helpers" ], c.redact_mailers
    assert_equal "mail_logs", c.table_names[:mail_logs]
    assert_equal :text, c.default_view
    assert c.log_suppressed
  end

  test "authorize_broadcasts falls back to authorize" do
    c = RailsMails::Configuration.new
    gate = ->(_) { true }
    c.authorize = gate
    assert_same gate, c.authorize_broadcasts
  end

  test "to_display masks procs and nils" do
    c = RailsMails::Configuration.new
    c.authorize = ->(_) { true }
    row = c.to_display.to_h
    assert_equal "custom", row["authorize"]
    assert_equal "not set", row["recipient_class"]
    assert_equal "500", row["max_recipients"]
  end

  test "to_display shows an unset authorize_broadcasts as falling back to authorize" do
    c = RailsMails::Configuration.new
    assert_equal "same as authorize", c.to_display.to_h["authorize_broadcasts"]
    c.authorize_broadcasts = ->(_) { true }
    assert_equal "custom", c.to_display.to_h["authorize_broadcasts"]
  end

  test "to_display lists every attribute" do
    names = RailsMails::Configuration.new.to_display.map(&:first)
    assert_equal RailsMails::Configuration::ATTRIBUTES.map(&:to_s), names
  end

  test "configure yields and reset restores defaults" do
    RailsMails.configure { |c| c.max_recipients = 3 }
    assert_equal 3, RailsMails.config.max_recipients
    RailsMails.reset_config!
    assert_equal 500, RailsMails.config.max_recipients
  end

  test "with_rails_mails_config restores previous values" do
    with_rails_mails_config(max_recipients: 7) do
      assert_equal 7, RailsMails.config.max_recipients
    end
    assert_equal 500, RailsMails.config.max_recipients
  end
end
