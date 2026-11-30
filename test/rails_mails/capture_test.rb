require "test_helper"

class RaisingDelivery
  def initialize(_settings = {}); end

  def deliver!(_mail)
    raise "smtp down"
  end
end

class FlakyDelivery
  def initialize(_settings = {})
    @calls = 0
  end

  def deliver!(_mail)
    @calls += 1
    raise Errno::ECONNREFUSED if @calls == 1
  end
end

class CaptureTest < ActiveSupport::TestCase
  setup do
    RailsMails::MailLog.delete_all
    User.delete_all
    @user = User.create!(email: "jane@x.com", first_name: "Jane")
  end

  test "delivered mail is logged with context and recipient" do
    TestMailer.welcome(@user).deliver_now
    log = RailsMails::MailLog.sole
    assert_equal "TestMailer", log.mailer
    assert_equal "welcome", log.action
    assert_equal "delivered", log.status
    assert_equal @user, log.recipient
    assert_equal "Welcome", log.subject
    assert_equal "Hello Jane", log.text_body
  end

  test "sets the log id on the message" do
    message = TestMailer.welcome(@user).deliver_now
    assert_equal RailsMails::MailLog.sole.id, message.instance_variable_get(:@rails_mails_log_id)
  end

  test "perform_deliveries false logs suppressed" do
    TestMailer.switched_off(@user).deliver_now
    assert_equal "suppressed", RailsMails::MailLog.sole.status
  end

  test "suppressed is skipped when log_suppressed is false" do
    with_rails_mails_config(log_suppressed: false) { TestMailer.switched_off(@user).deliver_now }
    assert_equal 0, RailsMails::MailLog.count
  end

  test "Devise::Mailer bodies are redacted but subject kept" do
    Devise::Mailer.reset_password_instructions(@user).deliver_now
    log = RailsMails::MailLog.sole
    assert_equal "[redacted by rails_mails]", log.text_body
    assert_equal "Reset password", log.subject
  end

  test "redact lambda redacts" do
    with_rails_mails_config(redact: ->(m) { m.subject == "Welcome" }) { TestMailer.welcome(@user).deliver_now }
    assert_equal "[redacted by rails_mails]", RailsMails::MailLog.sole.text_body
  end

  test "exclude lambda skips logging" do
    with_rails_mails_config(exclude: ->(m) { m.subject == "skip" }) { TestMailer.skipped(@user).deliver_now }
    assert_equal 0, RailsMails::MailLog.count
  end

  test "explicit recipient wins" do
    other = User.create!(email: "other@x.com", first_name: "Other")
    TestMailer.explicit(@user, other).deliver_now
    assert_equal other, RailsMails::MailLog.sole.recipient
  end

  test "recipient lookup is case-insensitive and handles display names" do
    TestMailer.to_named("Jane <JANE@x.com>").deliver_now
    assert_equal @user, RailsMails::MailLog.sole.recipient
  end

  test "no recipient lookup with multiple to addresses" do
    TestMailer.to_named("jane@x.com, other@x.com").deliver_now
    assert_nil RailsMails::MailLog.sole.recipient
  end

  test "delivery method that raises writes no row and propagates" do
    ActionMailer::Base.add_delivery_method :rails_mails_raising, RaisingDelivery
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :rails_mails_raising
    begin
      assert_raises(RuntimeError) { TestMailer.welcome(@user).deliver_now }
    ensure
      ActionMailer::Base.delivery_method = original
    end
    assert_equal 0, RailsMails::MailLog.count
  end

  test "with raise_delivery_errors false a raising delivery method is logged failed, not delivered" do
    ActionMailer::Base.add_delivery_method :rails_mails_raising, RaisingDelivery
    original_method = ActionMailer::Base.delivery_method
    original_raise = ActionMailer::Base.raise_delivery_errors
    ActionMailer::Base.delivery_method = :rails_mails_raising
    ActionMailer::Base.raise_delivery_errors = false
    begin
      assert_nothing_raised { TestMailer.welcome(@user).deliver_now }
    ensure
      ActionMailer::Base.delivery_method = original_method
      ActionMailer::Base.raise_delivery_errors = original_raise
    end
    log = RailsMails::MailLog.sole
    assert_equal "failed", log.status
    assert_equal "RuntimeError: smtp down", log.error
    assert_equal "TestMailer", log.mailer
  end

  test "a delivered message is flagged as handed off" do
    message = TestMailer.welcome(@user).deliver_now
    assert RailsMails::DeliveryTracker.handed_off?(message)
    assert_nil RailsMails::DeliveryTracker.delivery_error(message)
  end

  test "re-delivering the same message after a failure clears the earlier error" do
    mail = Mail.new(to: "jane@x.com", from: "a@x.com", subject: "Retry", body: "hi")
    mail.delivery_method FlakyDelivery
    assert_raises(Errno::ECONNREFUSED) { mail.deliver }
    assert_empty RailsMails::MailLog.all

    mail.deliver
    log = RailsMails::MailLog.sole
    assert_equal "delivered", log.status
    assert_nil log.error
    assert RailsMails::DeliveryTracker.handed_off?(mail)
    assert_nil RailsMails::DeliveryTracker.delivery_error(mail)
  end

  test "a to list longer than 255 characters is truncated at an address boundary" do
    addresses = (1..30).map { |i| "person#{i}@example.com" }
    mail = Mail.new(from: "a@x.com", to: addresses.join(", "), subject: "Many", body: "b")
    mail.delivery_method :test
    mail.deliver
    to = RailsMails::MailLog.sole.to
    assert_operator to.length, :<=, 255
    assert to.split(", ").all? { |a| addresses.include?(a) }, to
    assert_equal "person1@example.com", to.split(", ").first
  end

  test "database failure never breaks delivery" do
    RailsMails::MailLog.stub(:create!, ->(*) { raise "db down" }) do
      assert_nothing_raised { TestMailer.welcome(@user).deliver_now }
    end
    assert_equal 0, RailsMails::MailLog.count
  end

  test "serializer failure never breaks delivery" do
    RailsMails::MessageSerializer.stub(:call, ->(*, **) { raise "boom" }) do
      assert_nothing_raised { TestMailer.welcome(@user).deliver_now }
    end
    assert_equal 0, RailsMails::MailLog.count
  end

  test "raw Mail deliver is logged with no mailer" do
    mail = Mail.new(from: "a@x.com", to: "jane@x.com", subject: "Raw", body: "raw body")
    mail.delivery_method :test
    mail.deliver
    log = RailsMails::MailLog.sole
    assert_nil log.mailer
    assert_equal "Raw", log.subject
  end

  test "install_capture! is idempotent" do
    RailsMails::Engine.install_capture!
    RailsMails::Engine.install_capture!
    TestMailer.welcome(@user).deliver_now
    assert_equal 1, RailsMails::MailLog.count
  end

  test "broadcast id is captured from the mailer" do
    TestMailer.broadcasted(@user).deliver_now
    assert_equal 42, RailsMails::MailLog.last.broadcast_id
  end

  test "MessageContext.for returns nil without context" do
    assert_nil RailsMails::MessageContext.for(Mail.new)
  end

  test "subclasses of a redacted mailer are redacted" do
    CustomDeviseMailer.reset_password_instructions(@user).deliver_now
    assert_equal "[redacted by rails_mails]", RailsMails::MailLog.sole.text_body
  end

  test "mailers including Devise::Mailers::Helpers are redacted by default" do
    DeviseHelpersMailer.magic_link(@user).deliver_now
    log = RailsMails::MailLog.sole
    assert_equal "[redacted by rails_mails]", log.text_body
    assert_equal "Sign in", log.subject
  end

  test "LogWriter.write records failed status and error" do
    message = Mail.new(from: "a@x.com", to: "jane@x.com", subject: "F", body: "f")
    log = RailsMails::LogWriter.write(message, status: "failed", error: "boom")
    assert_equal "failed", log.status
    assert_equal "boom", log.error
    assert_equal log, RailsMails::MailLog.sole
  end

  test "recipient lookup failure still writes the row" do
    with_rails_mails_config(recipient_class: "NoSuchModel") { TestMailer.welcome(@user).deliver_now }
    log = RailsMails::MailLog.sole
    assert_nil log.recipient
    assert_equal "delivered", log.status
  end
end
