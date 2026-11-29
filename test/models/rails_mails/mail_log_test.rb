require "test_helper"

class RailsMails::MailLogTest < ActiveSupport::TestCase
  def create_log(**attrs)
    RailsMails::MailLog.create!({ mailer: "UserMailer", action: "welcome", status: "delivered", to: "b@x.com, a@x.com", subject: "Hi" }.merge(attrs))
  end

  test "sent? matches inside comma-joined to within the window" do
    create_log
    assert RailsMails::MailLog.sent?(to: "A@x.com", mailer: "UserMailer", action: "welcome", since: 1.day.ago)
    assert_not RailsMails::MailLog.sent?(to: "a@x.com", mailer: "UserMailer", action: "welcome", since: 1.day.from_now)
    assert_not RailsMails::MailLog.sent?(to: "z@x.com", mailer: "UserMailer", action: "welcome", since: 1.day.ago)
  end

  test "persisted rows are read-only" do
    log = create_log
    assert_raises(ActiveRecord::ReadOnlyRecord) { log.update!(subject: "Changed") }
  end

  test "scopes" do
    log = create_log
    assert_includes RailsMails::MailLog.search("hi"), log
    assert_includes RailsMails::MailLog.for_mailer_action("UserMailer#welcome"), log
    assert_includes RailsMails::MailLog.with_status("delivered"), log
    assert_includes RailsMails::MailLog.between(Date.current, Date.current), log
    assert_empty RailsMails::MailLog.with_status("failed")
  end
end
