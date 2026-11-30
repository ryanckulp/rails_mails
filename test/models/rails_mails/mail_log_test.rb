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
    assert_not RailsMails::MailLog.sent?(to: " ", mailer: "UserMailer", action: "welcome", since: 1.day.ago)
  end

  test "to_address compares the stored (downcased) column directly so the to index is usable" do
    log = create_log(to: "a@x.com")
    multi = create_log(to: "b@x.com, a@x.com")
    sql = RailsMails::MailLog.to_address("A@x.com").to_sql
    assert_no_match(/LOWER\(/i, sql)
    assert_equal [ log, multi ].sort_by(&:id), RailsMails::MailLog.to_address("A@x.com").order(:id).to_a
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

  test "sent? and search handle underscore and percent in addresses" do
    log = create_log(to: "john_doe@x.com")
    assert RailsMails::MailLog.sent?(to: "john_doe@x.com", mailer: "UserMailer", action: "welcome", since: 1.day.ago)
    assert_not RailsMails::MailLog.sent?(to: "johnXdoe@x.com", mailer: "UserMailer", action: "welcome", since: 1.day.ago)
    assert_includes RailsMails::MailLog.search("john_doe"), log
    assert_empty RailsMails::MailLog.search("johnXdoe")
    assert_empty RailsMails::MailLog.search("%")
  end
end
