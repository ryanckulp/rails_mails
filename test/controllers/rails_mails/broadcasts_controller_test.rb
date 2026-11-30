require "test_helper"

class RailsMails::BroadcastsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  HELP = "For transactional notices to a specific group of users (e.g. a change to their account, plugin or device). Not for feature announcements or marketing."
  B = RailsMails::Broadcast

  setup do
    User.delete_all
    RailsMails::MailLog.delete_all
    B.delete_all
    RailsMails::BroadcastRecipient.delete_all
    @admin = User.create!(email: "admin@example.com", first_name: "Ada")
    @u1 = User.create!(email: "one@example.com", first_name: "One")
    @u2 = User.create!(email: "two@example.com", first_name: "Two")
    ActionMailer::Base.deliveries.clear
    @scope = RailsMails.config.authorize
    RailsMails.config.authorize = ->(_) { true }
    @admin_lambda = RailsMails.config.current_admin
    RailsMails.config.current_admin = ->(_) { User.find_by(email: "admin@example.com") }
  end

  teardown do
    RailsMails.config.authorize = @scope
    RailsMails.config.current_admin = @admin_lambda
  end

  def form(**over)
    { from: "Support <support@example.com>", subject: "Hi {{ first_name }}", body: "Hello {{ first_name }}",
      recipients: "#{@u1.id}\n#{@u2.email}\nghost@nowhere.com" }.merge(over)
  end

  def make_broadcast(status: "sending", **attrs)
    B.create!({ subject: "S", body: "B", from: "Support <support@example.com>", status: status,
                recipient_count: 1, idempotency_key: SecureRandom.uuid }.merge(attrs))
  end

  def make_row(broadcast, status, **attrs)
    RailsMails::BroadcastRecipient.create!({ broadcast: broadcast, recipient: User.create!(email: SecureRandom.hex(3) + "@x.com"), email: "one@example.com", status: status, attempts: 0 }.merge(attrs))
  end

  test "every broadcast route is forbidden when authorize_broadcasts is false" do
    b = make_broadcast
    with_rails_mails_config(authorize_broadcasts: ->(_) { false }) do
      get "/admin/mails/broadcasts"
      assert_response :forbidden
      get "/admin/mails/broadcasts/new"
      assert_response :forbidden
      get "/admin/mails/broadcasts/#{b.id}"
      assert_response :forbidden
      post "/admin/mails/broadcasts/preview", params: form
      assert_response :forbidden
      post "/admin/mails/broadcasts", params: form
      assert_response :forbidden
      post "/admin/mails/broadcasts/test_send", params: form
      assert_response :forbidden
      post "/admin/mails/broadcasts/#{b.id}/cancel"
      assert_response :forbidden
      post "/admin/mails/broadcasts/#{b.id}/retry_failed"
      assert_response :forbidden
      post "/admin/mails/broadcasts/#{b.id}/resume"
      assert_response :forbidden
    end
  end

  test "forbidden when senders are empty" do
    with_rails_mails_config(senders: []) do
      get "/admin/mails/broadcasts/new"
      assert_response :forbidden
    end
  end

  test "senders set to nil disables broadcasts instead of erroring" do
    with_rails_mails_config(senders: nil) do
      get "/admin/mails"
      assert_response :success
      assert_select "nav a", text: "Broadcasts", count: 0
      get "/admin/mails/broadcasts/new"
      assert_response :forbidden
    end
  end

  test "nav shows Broadcasts link when allowed" do
    get "/admin/mails"
    assert_select "nav a", text: "Broadcasts"
    with_rails_mails_config(authorize_broadcasts: ->(_) { false }) do
      get "/admin/mails"
      assert_select "nav a", text: "Broadcasts", count: 0
    end
  end

  test "new shows form, help text and variables" do
    get "/admin/mails/broadcasts/new"
    assert_response :success
    assert_includes response.body, HELP
    assert_match "{{ first_name }}", response.body
    assert_select "select[name=from] option", text: "Support <support@example.com>"
  end

  test "preview shows counts, unknown tokens, render and carries a key" do
    assert_no_difference -> { B.count } do
      post "/admin/mails/broadcasts/preview", params: form
    end
    assert_response :success
    assert_match "2 recipients", response.body
    assert_match "ghost@nowhere.com", response.body
    assert_includes response.body, HELP
    assert_match "Hi One", response.body
    assert_select "input[name=idempotency_key][value]"
    assert_select "input[type=submit][value='Send test to me']"
    assert_select "input[type=submit][value=Send]"
    assert_match "Type 2 to send to 2 people", response.body
  end

  def preview_key_and_digest
    [ css_select("#preview_idempotency_key").first["value"], css_select("#preview_content_digest").first["value"] ]
  end

  test "preview carries an existing idempotency key forward when the content is unchanged" do
    post "/admin/mails/broadcasts/preview", params: form
    key, digest = preview_key_and_digest
    post "/admin/mails/broadcasts/preview", params: form(idempotency_key: key, content_digest: digest)
    assert_select "input[name=idempotency_key][value='#{key}']", count: 3
  end

  test "re-previewing changed content issues a fresh key, so the changed broadcast is not dropped" do
    post "/admin/mails/broadcasts/preview", params: form
    key, digest = preview_key_and_digest
    post "/admin/mails/broadcasts", params: form(idempotency_key: key, content_digest: digest, confirm_count: "2")
    assert_equal 1, B.count

    changed = form(body: "Changed {{ first_name }}")
    post "/admin/mails/broadcasts/preview", params: changed.merge(idempotency_key: key, content_digest: digest)
    new_key, _ = preview_key_and_digest
    assert_not_equal key, new_key
    post "/admin/mails/broadcasts", params: changed.merge(idempotency_key: new_key, confirm_count: "2")
    assert_equal 2, B.count
    assert_equal "Changed {{ first_name }}", B.order(:id).last.body
  end

  test "a key posted without a content digest is not reused" do
    post "/admin/mails/broadcasts/preview", params: form(idempotency_key: "abc-123")
    assert_select "input[name=idempotency_key][value=abc-123]", count: 0
  end

  test "preview lists skipped users with reasons" do
    @u2.update!(emails_off: true)
    post "/admin/mails/broadcasts/preview", params: form
    assert_match "1 recipient", response.body
    assert_match "emails off", response.body
  end

  test "preview with unknown variable shows error and no Send button" do
    post "/admin/mails/broadcasts/preview", params: form(body: "Hello {{ nope }}")
    assert_response :success
    assert_match "nope", response.body
    assert_select "input[type=submit][value=Send]", count: 0
    assert_select "input[type=submit][value='Send test to me']", count: 0
  end

  test "preview with zero sendable has no Send button" do
    post "/admin/mails/broadcasts/preview", params: form(recipients: "ghost@nowhere.com")
    assert_select "input[type=submit][value=Send]", count: 0
  end

  test "preview over the limit shows message and no Send button" do
    with_rails_mails_config(max_recipients: 1) do
      post "/admin/mails/broadcasts/preview", params: form
      assert_match "Too many recipients", response.body
      assert_select "input[type=submit][value=Send]", count: 0
    end
  end

  test "preview escapes the body as text" do
    post "/admin/mails/broadcasts/preview", params: form(body: "<script>alert(1)</script> {{ first_name }}")
    assert_no_match "<script>alert(1)", response.body
    assert_match "&lt;script&gt;", response.body
  end

  test "create with right count redirects and enqueues" do
    assert_difference -> { B.count }, 1 do
      assert_enqueued_jobs 1, only: RailsMails::BroadcastFanoutJob do
        post "/admin/mails/broadcasts", params: form(idempotency_key: "k1", confirm_count: "2")
      end
    end
    b = B.last
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    assert_equal "admin@example.com", b.sent_by_label
  end

  test "create is idempotent on the key" do
    2.times { post "/admin/mails/broadcasts", params: form(idempotency_key: "k2", confirm_count: "2") }
    assert_equal 1, B.count
  end

  test "create with wrong count is 422 with error and no broadcast" do
    assert_no_difference -> { B.count } do
      post "/admin/mails/broadcasts", params: form(idempotency_key: "k3", confirm_count: "5")
    end
    assert_response 422
    assert_match "Confirmation count does not match", response.body
    assert_select "input[type=submit][value=Send]"
    assert_select "input[name=confirm_count]"
    assert_select "input[name=idempotency_key][value=k3]", minimum: 1
  end

  test "reusing a key redirects with an already-submitted notice" do
    post "/admin/mails/broadcasts", params: form(idempotency_key: "k5", confirm_count: "2")
    post "/admin/mails/broadcasts", params: form(idempotency_key: "k5", confirm_count: "2")
    follow_redirect!
    assert_match "already submitted", response.body
    assert_equal 1, B.count
  end

  test "preview validates reply-to like create" do
    post "/admin/mails/broadcasts/preview", params: form(reply_to: "not an email")
    assert_match "Reply-to", response.body
    assert_select "input[type=submit][value=Send]", count: 0
  end

  test "extra params do not trip unpermitted-parameter raising" do
    original = ActionController::Parameters.action_on_unpermitted_parameters
    ActionController::Parameters.action_on_unpermitted_parameters = :raise
    post "/admin/mails/broadcasts/preview", params: form(commit: "Preview", authenticity_token: "x")
    assert_response :success
  ensure
    ActionController::Parameters.action_on_unpermitted_parameters = original
  end

  test "index shows pending and cancelled counts" do
    b = make_broadcast
    make_row(b, "pending")
    make_row(b, "cancelled")
    get "/admin/mails/broadcasts"
    assert_match "pending: 1", response.body
    assert_match "cancelled: 1", response.body
  end

  test "show renders body as plain text without bolding" do
    b = make_broadcast(body: "a **b**\nc")
    get "/admin/mails/broadcasts/#{b.id}"
    assert_match "a **b**<br>c", response.body
  end

  test "test_send delivers to the admin and creates no broadcast" do
    assert_no_difference -> { B.count } do
      post "/admin/mails/broadcasts/test_send", params: form(idempotency_key: "k4")
    end
    assert_response :success
    assert_equal [ "admin@example.com" ], ActionMailer::Base.deliveries.last.to
    assert_match "Test email sent", response.body
  end

  test "test_send failure shows the error" do
    post "/admin/mails/broadcasts/test_send", params: form(body: "{{ nope }}")
    assert_response :success
    assert_equal 0, ActionMailer::Base.deliveries.size
    assert_match "nope", response.body
  end

  test "index lists broadcasts with counts" do
    b = make_broadcast(subject: "Listed one")
    make_row(b, "sent")
    get "/admin/mails/broadcasts"
    assert_response :success
    assert_match "Listed one", response.body
  end

  test "show lists recipients, links logs, and flags unknown outcomes" do
    b = make_broadcast
    log = RailsMails::MailLog.create!(to: "one@example.com", subject: "S", status: "delivered")
    make_row(b, "sent", mail_log: log)
    make_row(b, "sending", email: "stale@example.com", updated_at: 1.hour.ago)
    make_row(b, "sending", email: "ambig@example.com", error: "unknown outcome: <b>timeout</b>")
    make_row(b, "sending", email: "fresh@example.com")
    make_row(b, "failed", email: "bad@example.com", error: "<i>boom</i>")
    get "/admin/mails/broadcasts/#{b.id}"
    assert_response :success
    assert_select "a[href='/admin/mails/mail_logs/#{log.id}']"
    assert_equal 2, response.body.scan("unknown — check provider").size
    assert_match "&lt;i&gt;boom&lt;/i&gt;", response.body
    assert_no_match "<i>boom</i>", response.body
    assert_select "form[action$='/cancel']"
    assert_select "form[action$='/retry_failed']"
  end

  test "retry failed button hidden on cancelled broadcasts" do
    b = make_broadcast(status: "cancelled")
    make_row(b, "failed", error: "x")
    get "/admin/mails/broadcasts/#{b.id}"
    assert_select "form[action$='/retry_failed']", count: 0
    assert_select "form[action$='/cancel']", count: 0
  end

  test "cancel changes state and redirects" do
    b = make_broadcast
    row = make_row(b, "pending")
    post "/admin/mails/broadcasts/#{b.id}/cancel"
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    assert_equal "cancelled", b.reload.status
    assert_equal "cancelled", row.reload.status
  end

  test "retry_failed requeues and redirects" do
    b = make_broadcast(status: "sent")
    row = make_row(b, "failed", error: "x")
    assert_enqueued_jobs 1, only: RailsMails::BroadcastFanoutJob do
      post "/admin/mails/broadcasts/#{b.id}/retry_failed"
    end
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    assert_equal "pending", row.reload.status
    assert_equal "sending", b.reload.status
  end

  test "resume button shows only on a sending broadcast with pending rows" do
    b = make_broadcast
    make_row(b, "pending")
    get "/admin/mails/broadcasts/#{b.id}"
    assert_select "form[action$='/resume']", count: 1
    sent = make_broadcast(status: "sent")
    make_row(sent, "sent")
    get "/admin/mails/broadcasts/#{sent.id}"
    assert_select "form[action$='/resume']", count: 0
    cancelled = make_broadcast(status: "cancelled")
    make_row(cancelled, "cancelled")
    get "/admin/mails/broadcasts/#{cancelled.id}"
    assert_select "form[action$='/resume']", count: 0
  end

  test "resume re-enqueues the fan-out and redirects" do
    b = make_broadcast
    make_row(b, "pending")
    assert_enqueued_with(job: RailsMails::BroadcastFanoutJob, args: [ b.id ]) do
      post "/admin/mails/broadcasts/#{b.id}/resume"
    end
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    follow_redirect!
    assert_match "re-queued", response.body
  end

  test "resume on a cancelled broadcast redirects with a flash" do
    b = make_broadcast(status: "cancelled")
    make_row(b, "cancelled")
    post "/admin/mails/broadcasts/#{b.id}/resume"
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    follow_redirect!
    assert_match "was cancelled", response.body
  end

  test "retry_failed on a cancelled broadcast redirects with a flash" do
    b = make_broadcast(status: "cancelled")
    make_row(b, "failed", error: "x")
    post "/admin/mails/broadcasts/#{b.id}/retry_failed"
    assert_redirected_to "/admin/mails/broadcasts/#{b.id}"
    follow_redirect!
    assert_match "was cancelled", response.body
  end
end
