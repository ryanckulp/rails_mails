require "test_helper"

class RailsMails::BroadcastMailerTest < ActiveSupport::TestCase
  setup do
    RailsMails::MailLog.delete_all
    User.delete_all
    ActionMailer::Base.deliveries.clear
    @user = User.create!(email: "jane@x.com", first_name: "Jane")
    @broadcast = RailsMails::Broadcast.create!(subject: "Hi", body: "Hello", from: "Support <support@example.com>", status: "sending")
  end

  def compose(**overrides)
    RailsMails::BroadcastMailer.compose(
      to: "jane@x.com", from: "Support <support@example.com>", reply_to: "help@example.com",
      subject: "Hi Jane", body: "Hello Jane,\nthings changed.", recipient: @user, broadcast_id: @broadcast.id,
      **overrides
    )
  end

  test "builds a text/plain only message with no layout" do
    message = compose.message
    assert_not message.multipart?
    assert_nil message.html_part
    assert_match %r{\Atext/plain}, message.content_type
    assert_equal [ "jane@x.com" ], message.to
    assert_equal [ "support@example.com" ], message.from
    assert_equal "Support <support@example.com>", message[:from].value
    assert_equal [ "help@example.com" ], message.reply_to
    assert_equal "Hi Jane", message.subject
    assert_equal "Hello Jane,\nthings changed.", message.body.decoded.gsub("\r\n", "\n")
  end

  test "blank reply_to is omitted" do
    assert_nil compose(reply_to: "").message.reply_to
    assert_nil compose(reply_to: nil).message.reply_to
  end

  test "delivery logs the broadcast id and recipient" do
    compose.deliver_now
    assert_equal 1, ActionMailer::Base.deliveries.size
    log = RailsMails::MailLog.last
    assert_equal @broadcast.id, log.broadcast_id
    assert_equal @user, log.recipient
    assert_equal "RailsMails::BroadcastMailer", log.mailer
    assert_equal "compose", log.action
    assert_equal "delivered", log.status
  end

  test "without broadcast_id the log has none" do
    compose(broadcast_id: nil, recipient: nil).deliver_now
    assert_nil RailsMails::MailLog.last.broadcast_id
  end

  test "delivery errors raise even when the host disables raise_delivery_errors" do
    original = ActionMailer::Base.raise_delivery_errors
    ActionMailer::Base.raise_delivery_errors = false
    assert compose.message.raise_delivery_errors
    assert_not TestMailer.welcome(@user).message.raise_delivery_errors
  ensure
    ActionMailer::Base.raise_delivery_errors = original
  end
end
