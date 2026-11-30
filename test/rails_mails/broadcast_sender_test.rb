require "test_helper"

class SenderRaisingDelivery
  def initialize(_settings = {}); end

  def deliver!(_mail)
    raise "smtp down"
  end
end

class RailsMails::BroadcastSenderTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  Sender = RailsMails::BroadcastSender

  Admin = Struct.new(:id, :email)

  setup do
    RailsMails::BroadcastRecipient.delete_all
    RailsMails::Broadcast.delete_all
    RailsMails::MailLog.delete_all
    User.delete_all
    ActionMailer::Base.deliveries.clear
    @a = User.create!(email: "a@x.com", first_name: "Ann")
    @b = User.create!(email: "b@x.com", first_name: "Bob")
    @off = User.create!(email: "off@x.com", first_name: "Off", emails_off: true)
    @admin = Admin.new(7, "admin@example.com")
  end

  # Runs enqueued jobs, including the ones they enqueue (fan-out -> deliveries).
  def drain_jobs
    10.times do
      break if enqueued_jobs.empty?
      perform_enqueued_jobs
    end
    assert_empty enqueued_jobs
  end

  def params(**overrides)
    {
      from: "Support <support@example.com>", reply_to: "", subject: "Hi {{ first_name }}",
      body: "Hello {{ first_name }}", recipients: "a@x.com #{@b.id} off@x.com",
      idempotency_key: "key-1", confirm_count: "2"
    }.merge(overrides)
  end

  def assert_invalid(pattern, **overrides)
    error = assert_raises(Sender::Invalid) { Sender.create!(params: params(**overrides), admin: @admin) }
    assert(error.errors.any? { |e| e.match?(pattern) }, "expected #{pattern.inspect} in #{error.errors.inspect}")
    assert_equal 0, RailsMails::Broadcast.count
    assert_no_enqueued_jobs
    error
  end

  test "creates the broadcast, ledger rows and one fan-out job" do
    broadcast = nil
    assert_enqueued_with(job: RailsMails::BroadcastFanoutJob) do
      broadcast = Sender.create!(params: params, admin: @admin)
    end
    assert_enqueued_jobs 1
    assert_equal "sending", broadcast.status
    assert_equal 2, broadcast.recipient_count
    assert_equal 7, broadcast.sent_by_id
    assert_equal "admin@example.com", broadcast.sent_by_label
    assert_equal "Support <support@example.com>", broadcast.from
    assert_nil broadcast.reply_to
    assert_equal "Hi {{ first_name }}", broadcast.subject
    rows = broadcast.recipients.order(:id).map { |r| [ r.recipient, r.email, r.status, r.skip_reason, r.attempts ] }
    assert_equal [
      [ @a, "a@x.com", "pending", nil, 0 ],
      [ @b, "b@x.com", "pending", nil, 0 ],
      [ @off, "off@x.com", "skipped", "emails off", 0 ]
    ], rows
  end

  test "skipped users are never enqueued for delivery" do
    broadcast = Sender.create!(params: params, admin: @admin)
    perform_enqueued_jobs(only: RailsMails::BroadcastFanoutJob)
    skipped_id = broadcast.recipients.find_by!(status: "skipped").id
    delivery_ids = enqueued_jobs.select { |j| j["job_class"] == "RailsMails::BroadcastDeliveryJob" }.map { |j| j["arguments"].first }
    assert_equal broadcast.recipients.where(status: "pending").pluck(:id).sort, delivery_ids.sort
    assert_not_includes delivery_ids, skipped_id

    drain_jobs
    assert_equal %w[a@x.com b@x.com], ActionMailer::Base.deliveries.flat_map(&:to).sort
    assert_equal "skipped", broadcast.recipients.find(skipped_id).status
    assert_equal "sent", broadcast.reload.status
  end

  test "wrong confirm_count is invalid" do
    assert_invalid(/confirm/i, confirm_count: "3")
    assert_invalid(/confirm/i, confirm_count: "")
  end

  test "from not in senders is invalid" do
    assert_invalid(/from/i, from: "Evil <evil@example.com>")
  end

  test "no senders configured is invalid" do
    with_rails_mails_config(senders: []) { assert_invalid(/sender/i) }
  end

  test "renderer errors are invalid" do
    assert_invalid(/Body/, body: "Hello {{ nope }}")
    assert_invalid(/Subject/, subject: "{% if %}")
  end

  test "a merge_fields lambda that raises is invalid, not a crash" do
    with_rails_mails_config(merge_fields: ->(u) { raise "boom" if u.first_name == "Bob"; { "first_name" => u.first_name } }) do
      assert_invalid(/recipient #{@b.id}: boom/)
    end
  end

  test "blank subject or body is invalid" do
    assert_invalid(/subject/i, subject: " ")
    assert_invalid(/body/i, body: "")
  end

  test "over the recipient limit is invalid" do
    with_rails_mails_config(max_recipients: 1) { assert_invalid(/too many/i) }
  end

  test "no sendable recipients is invalid" do
    assert_invalid(/no recipients/i, recipients: "off@x.com nobody@x.com", confirm_count: "0")
  end

  test "missing idempotency key is invalid" do
    assert_invalid(/form token/i, idempotency_key: "")
  end

  test "malformed reply_to is invalid" do
    assert_invalid(/reply-to/i, reply_to: "not an <address")
  end

  test "server re-resolves recipients rather than trusting a preview" do
    @b.update!(emails_off: true)
    assert_invalid(/confirm/i)
  end

  test "same idempotency key twice creates one broadcast and one fan-out" do
    first = Sender.create!(params: params, admin: @admin)
    second = Sender.create!(params: params(subject: "Changed"), admin: @admin)
    assert_equal first, second
    assert_equal 1, RailsMails::Broadcast.count
    assert_enqueued_jobs 1
  end

  test "a duplicate key that loses the unique-index race returns the existing broadcast" do
    existing = Sender.create!(params: params, admin: @admin)
    clear_enqueued_jobs
    lookups = 0
    original = RailsMails::Broadcast.method(:find_by)
    fake = ->(*args, **kw) { (lookups += 1) == 1 ? nil : original.call(*args, **kw) }
    result = RailsMails::Broadcast.stub(:find_by, fake) { Sender.create!(params: params, admin: @admin) }
    assert_equal existing, result
    assert_equal 1, RailsMails::Broadcast.count
    assert_equal 3, RailsMails::BroadcastRecipient.count
    assert_no_enqueued_jobs
  end

  test "params may use string keys" do
    broadcast = Sender.create!(params: params.transform_keys(&:to_s), admin: @admin)
    assert_equal 2, broadcast.recipients.where(status: "pending").count
  end

  test "preview validates like create! minus key and count, and writes nothing" do
    result = Sender.preview(params: params(idempotency_key: "", confirm_count: ""))
    assert_empty result.errors
    assert_equal [ "Hi Ann", "Hello Ann" ], result.sample
    assert_equal 2, result.resolved.sendable.size
    assert_equal 0, RailsMails::Broadcast.count
    assert_no_enqueued_jobs

    assert_match(/reply-to/i, Sender.preview(params: params(reply_to: "not an <address")).errors.join)
    assert_match(/senders/i, Sender.preview(params: params(from: "x@y.com")).errors.join)
    assert_match(/too many/i, with_rails_mails_config(max_recipients: 1) { Sender.preview(params: params).errors.join })
    assert_nil Sender.preview(params: params(body: "{{ nope }}")).sample
    assert Sender.preview(params: params(body: "{{ nope }}")).errors.any?
  end

  test "cancel! cancels pending rows and the broadcast" do
    broadcast = Sender.create!(params: params, admin: @admin)
    Sender.cancel!(broadcast)
    assert_equal "cancelled", broadcast.reload.status
    assert_equal({ "cancelled" => 2, "skipped" => 1 }, broadcast.counts_by_status)
  end

  test "cancel! leaves a finished broadcast alone" do
    broadcast = Sender.create!(params: params, admin: @admin)
    drain_jobs
    assert_equal "sent", broadcast.reload.status
    Sender.cancel!(broadcast)
    assert_equal "sent", broadcast.reload.status
  end

  test "retry_failed! re-queues only failed rows" do
    broadcast = Sender.create!(params: params, admin: @admin)
    clear_enqueued_jobs
    a_row = broadcast.recipients.find_by!(recipient_id: @a.id)
    b_row = broadcast.recipients.find_by!(recipient_id: @b.id)
    a_row.update_columns(status: "failed", attempts: 5, error: "boom")
    b_row.update_columns(status: "sent")
    broadcast.update!(status: "sent")

    assert_enqueued_with(job: RailsMails::BroadcastFanoutJob, args: [ broadcast.id ]) { Sender.retry_failed!(broadcast) }
    assert_equal "sending", broadcast.reload.status
    a_row.reload
    assert_equal [ "pending", 0, nil ], [ a_row.status, a_row.attempts, a_row.error ]
    assert_equal "sent", b_row.reload.status
    assert_equal "skipped", broadcast.recipients.find_by!(recipient_id: @off.id).status

    drain_jobs
    assert_equal [ "a@x.com" ], ActionMailer::Base.deliveries.flat_map(&:to)
    assert_equal "sent", broadcast.reload.status
  end

  test "retry_failed! refuses a cancelled broadcast" do
    broadcast = Sender.create!(params: params, admin: @admin)
    clear_enqueued_jobs
    row = broadcast.recipients.find_by!(recipient_id: @a.id)
    row.update_columns(status: "failed")
    Sender.cancel!(broadcast)
    error = assert_raises(Sender::Invalid) { Sender.retry_failed!(broadcast) }
    assert_match(/cancelled/, error.message)
    assert_equal "cancelled", broadcast.reload.status
    assert_equal "failed", row.reload.status
    assert_no_enqueued_jobs
  end

  test "resume! re-enqueues the fan-out for pending rows; already-claimed rows are never resent" do
    broadcast = Sender.create!(params: params, admin: @admin)
    clear_enqueued_jobs # the original fan-out job was lost
    a_row = broadcast.recipients.find_by!(recipient_id: @a.id)
    a_row.update_columns(status: "sent")

    assert_enqueued_with(job: RailsMails::BroadcastFanoutJob, args: [ broadcast.id ]) { Sender.resume!(broadcast) }
    Sender.resume!(broadcast) # pressing it twice is harmless
    drain_jobs
    assert_equal [ "b@x.com" ], ActionMailer::Base.deliveries.flat_map(&:to)
    assert_equal "sent", broadcast.reload.status
  end

  test "resume! refuses a cancelled broadcast" do
    broadcast = Sender.create!(params: params, admin: @admin)
    clear_enqueued_jobs
    Sender.cancel!(broadcast)
    error = assert_raises(Sender::Invalid) { Sender.resume!(broadcast) }
    assert_match(/cancelled/, error.message)
    assert_no_enqueued_jobs
  end

  test "resume! with nothing pending raises Invalid" do
    broadcast = Sender.create!(params: params, admin: @admin)
    drain_jobs
    error = assert_raises(Sender::Invalid) { Sender.resume!(broadcast) }
    assert_match(/pending/, error.message)
    assert_no_enqueued_jobs
  end

  test "a fan-out enqueue failure after commit still returns the broadcast, recoverable with resume!" do
    broadcast = RailsMails::BroadcastFanoutJob.stub(:perform_later, ->(*) { raise "queue down" }) do
      Sender.create!(params: params, admin: @admin)
    end
    assert broadcast.persisted?
    assert_equal 2, broadcast.recipients.where(status: "pending").count
    assert_no_enqueued_jobs
    Sender.resume!(broadcast)
    drain_jobs
    assert_equal %w[a@x.com b@x.com], ActionMailer::Base.deliveries.flat_map(&:to).sort
  end

  test "retry_failed! with nothing failed does nothing" do
    broadcast = Sender.create!(params: params, admin: @admin)
    drain_jobs
    Sender.retry_failed!(broadcast)
    assert_equal "sent", broadcast.reload.status
    assert_no_enqueued_jobs
  end

  test "send_test! delivers the first recipient's rendering to the admin, not logged against a broadcast" do
    Sender.send_test!(params: params, admin: @admin)
    mail = ActionMailer::Base.deliveries.sole
    assert_equal [ "admin@example.com" ], mail.to
    assert_equal "Hi Ann", mail.subject
    assert_equal "Hello Ann", mail.body.decoded
    assert_equal 0, RailsMails::Broadcast.count
    assert_nil RailsMails::MailLog.sole.broadcast_id
  end

  test "send_test! turns delivery errors into Invalid" do
    ActionMailer::Base.add_delivery_method :rails_mails_sender_raising, SenderRaisingDelivery
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :rails_mails_sender_raising
    error = assert_raises(Sender::Invalid) { Sender.send_test!(params: params, admin: @admin) }
    assert_match(/Test send failed: RuntimeError: smtp down/, error.message)
  ensure
    ActionMailer::Base.delivery_method = original
  end

  test "over the limit skips rendering every recipient" do
    calls = 0
    fields = ->(u) { calls += 1; { "first_name" => u.first_name } }
    with_rails_mails_config(max_recipients: 1, merge_fields: fields) { assert_invalid(/too many/i) }
    assert_equal 0, calls
  end

  test "send_test! validates from and templates" do
    assert_raises(Sender::Invalid) { Sender.send_test!(params: params(from: "x@y.com"), admin: @admin) }
    assert_raises(Sender::Invalid) { Sender.send_test!(params: params(body: "{{ nope }}"), admin: @admin) }
    assert_raises(Sender::Invalid) { Sender.send_test!(params: params, admin: Admin.new(1, nil)) }
    assert_empty ActionMailer::Base.deliveries
  end
end
