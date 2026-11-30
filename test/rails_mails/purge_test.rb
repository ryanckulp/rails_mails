require "test_helper"

class RailsMails::PurgeTest < ActionDispatch::IntegrationTest
  setup do
    RailsMails::BroadcastRecipient.delete_all
    RailsMails::Broadcast.delete_all
    RailsMails::MailLog.delete_all
    User.delete_all
  end

  def log_aged(days, **attrs)
    RailsMails::MailLog.create!({ to: "a@x.com", subject: "S", status: "delivered", created_at: days.days.ago }.merge(attrs))
  end

  test "deletes only rows older than retain_for and returns the count" do
    old = log_aged(31)
    recent = log_aged(29)
    with_rails_mails_config(retain_for: 30.days) do
      assert_equal 1, RailsMails::Purge.call
    end
    assert_not RailsMails::MailLog.exists?(old.id)
    assert RailsMails::MailLog.exists?(recent.id)
  end

  test "is a no-op returning 0 when retain_for is nil" do
    log_aged(400)
    with_rails_mails_config(retain_for: nil) do
      assert_equal 0, RailsMails::Purge.call
    end
    assert_equal 1, RailsMails::MailLog.count
  end

  test "a bare Integer retain_for raises a clear ArgumentError instead of guessing units" do
    log_aged(400)
    error = assert_raises(ArgumentError) { RailsMails::Purge.call(older_than: 90) }
    assert_match(/Duration.*90\.days/, error.message)
    assert_equal 1, RailsMails::MailLog.count
  end

  test "deletes across batches" do
    3.times { log_aged(40) }
    RailsMails::Purge.stub(:batch_size, 2) do
      assert_equal 3, RailsMails::Purge.call(older_than: 30.days)
    end
  end

  test "keeps broadcasts and recipients, and the broadcast page still renders" do
    user = User.create!(email: "one@example.com", first_name: "One")
    log = log_aged(40, to: user.email)
    broadcast = RailsMails::Broadcast.create!(subject: "S", body: "B", from: "Support <support@example.com>",
                                              status: "sent", recipient_count: 1, idempotency_key: SecureRandom.uuid)
    row = RailsMails::BroadcastRecipient.create!(broadcast: broadcast, recipient: user, email: user.email,
                                                 status: "sent", attempts: 1, mail_log_id: log.id)
    assert_equal 1, RailsMails::Purge.call(older_than: 30.days)
    assert_equal 1, RailsMails::Broadcast.count
    assert_equal log.id, row.reload.mail_log_id

    with_rails_mails_config(authorize: ->(_) { true }) do
      get "/admin/mails/broadcasts/#{broadcast.id}"
      assert_response :success
      assert_includes response.body, "one@example.com"
    end
  end
end
