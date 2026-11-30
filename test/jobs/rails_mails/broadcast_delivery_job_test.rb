require "test_helper"

class FakePermanentError < StandardError; end
class FakePermanentSubError < FakePermanentError; end

# Delivery method whose behaviour each test sets.
class ScriptedDelivery
  class << self
    attr_accessor :error, :after_accept
  end

  def initialize(_settings = {}); end

  def deliver!(mail)
    self.class.after_accept&.call(mail)
    raise self.class.error if self.class.error
  end
end

class RailsMails::BroadcastDeliveryJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  Job = RailsMails::BroadcastDeliveryJob

  setup do
    RailsMails::BroadcastRecipient.delete_all
    RailsMails::Broadcast.delete_all
    RailsMails::MailLog.delete_all
    User.delete_all
    ActionMailer::Base.deliveries.clear
    @jane = User.create!(email: "jane@x.com", first_name: "Jane")
    @joe = User.create!(email: "joe@x.com", first_name: "Joe")
    @broadcast = RailsMails::Broadcast.create!(
      subject: "Hi {{ first_name }}", body: "Hello {{ first_name }}", from: "Support <support@example.com>",
      reply_to: "help@example.com", status: "sending", recipient_count: 2
    )
    @row = add(@jane)
    @other = add(@joe)
  end

  def add(user, status: "pending", attempts: 0)
    @broadcast.recipients.create!(recipient: user, email: user.email, status: status, attempts: attempts)
  end

  def with_delivery_error(error)
    ActionMailer::Base.add_delivery_method :rails_mails_scripted, ScriptedDelivery
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :rails_mails_scripted
    ScriptedDelivery.error = error
    yield
  ensure
    ScriptedDelivery.error = nil
    ActionMailer::Base.delivery_method = original
  end

  test "has no ActiveJob retry_on of its own" do
    assert_empty Job.rescue_handlers
  end

  test "sends the rendered mail, marks sent and links the mail log" do
    Job.perform_now(@row.id)
    mail = ActionMailer::Base.deliveries.sole
    assert_equal [ "jane@x.com" ], mail.to
    assert_equal "Hi Jane", mail.subject
    assert_equal "Hello Jane", mail.body.decoded
    assert_equal [ "help@example.com" ], mail.reply_to
    @row.reload
    log = RailsMails::MailLog.sole
    assert_equal [ "sent", 1, log.id ], [ @row.status, @row.attempts, @row.mail_log_id ]
    assert_equal @broadcast.id, log.broadcast_id
    assert_equal @jane, log.recipient
  end

  test "performing twice for the same id sends exactly one email" do
    Job.perform_now(@row.id)
    Job.perform_now(@row.id)
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal 1, @row.reload.attempts
  end

  test "a row already sending (crashed job) is never resent" do
    @row.update_columns(status: "sending", attempts: 1)
    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
    assert_equal [ "sending", 1 ], [ @row.reload.status, @row.attempts ]
    assert_equal 0, RailsMails::MailLog.count
  end

  test "rows in a terminal state are never sent" do
    %w[sent failed skipped cancelled].each do |status|
      @row.update_columns(status: status)
      Job.perform_now(@row.id)
    end
    assert_empty ActionMailer::Base.deliveries
  end

  test "a missing recipient row is a no-op" do
    assert_nothing_raised { Job.perform_now(0) }
  end

  test "permanent error fails the row and writes a failed mail log" do
    with_rails_mails_config(permanent_delivery_errors: [ "FakePermanentError" ]) do
      with_delivery_error(FakePermanentError.new("inactive recipient")) do
        assert_no_enqueued_jobs { Job.perform_now(@row.id) }
      end
    end
    @row.reload
    assert_equal "failed", @row.status
    assert_match "inactive recipient", @row.error
    log = RailsMails::MailLog.sole
    assert_equal "failed", log.status
    assert_match "inactive recipient", log.error
    assert_equal @broadcast.id, log.broadcast_id
    assert_equal @jane, log.recipient
    assert_equal log.id, @row.mail_log_id
  end

  test "a failed delivery is never recorded as sent when the host disables raise_delivery_errors" do
    original = ActionMailer::Base.raise_delivery_errors
    ActionMailer::Base.raise_delivery_errors = false
    with_rails_mails_config(permanent_delivery_errors: [ "FakePermanentError" ]) do
      with_delivery_error(FakePermanentError.new("rejected")) { Job.perform_now(@row.id) }
    end
    assert_equal "failed", @row.reload.status
    assert_equal [ "failed" ], RailsMails::MailLog.pluck(:status)
  ensure
    ActionMailer::Base.raise_delivery_errors = original
  end

  test "permanent error list also matches subclasses" do
    with_rails_mails_config(permanent_delivery_errors: [ "FakePermanentError" ]) do
      with_delivery_error(FakePermanentSubError.new("nope")) { Job.perform_now(@row.id) }
    end
    assert_equal "failed", @row.reload.status
  end

  test "a pre-send transient error puts the row back to pending and re-enqueues with a wait" do
    freeze_time do
      with_delivery_error(Errno::ECONNREFUSED.new) do
        assert_enqueued_with(job: Job, args: [ @row.id ], at: 16.seconds.from_now) { Job.perform_now(@row.id) }
      end
    end
    @row.reload
    assert_equal [ "pending", 1 ], [ @row.status, @row.attempts ]
    assert_match "Errno::ECONNREFUSED", @row.error
    assert_equal 0, RailsMails::MailLog.count
    assert_equal "sending", @broadcast.reload.status
  end

  test "Net::OpenTimeout (connection never established) is transient, not ambiguous" do
    with_delivery_error(Net::OpenTimeout.new) do
      assert_enqueued_with(job: Job, args: [ @row.id ]) { Job.perform_now(@row.id) }
    end
    assert_equal "pending", @row.reload.status
  end

  test "an ambiguous error leaves the row sending: no retry, no failure, no mail log" do
    with_delivery_error(Net::ReadTimeout.new) do
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    end
    @row.reload
    assert_equal [ "sending", 1 ], [ @row.status, @row.attempts ]
    assert_match(/\Aunknown outcome: Net::ReadTimeout/, @row.error)
    assert_nil @row.mail_log_id
    assert_equal 0, RailsMails::MailLog.count
    assert_equal "sending", @broadcast.reload.status

    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
  end

  test "ambiguous errors match subclasses and are configurable" do
    with_rails_mails_config(ambiguous_delivery_errors: [ "FakePermanentError" ]) do
      with_delivery_error(FakePermanentSubError.new("?")) { Job.perform_now(@row.id) }
    end
    assert_equal "sending", @row.reload.status
  end

  test "an ambiguous row keeps the broadcast sending after the rest finish" do
    with_delivery_error(Net::WriteTimeout.new) { Job.perform_now(@row.id) }
    Job.perform_now(@other.id)
    assert_equal "sent", @other.reload.status
    assert_equal "sending", @row.reload.status
    assert_equal "sending", @broadcast.reload.status
  end

  test "permanent wins over ambiguous" do
    with_rails_mails_config(permanent_delivery_errors: [ "Net::ReadTimeout" ]) do
      with_delivery_error(Net::ReadTimeout.new) { Job.perform_now(@row.id) }
    end
    assert_equal "failed", @row.reload.status
  end

  test "the re-enqueued job can claim the row and send" do
    with_delivery_error(Errno::ECONNREFUSED.new) { Job.perform_now(@row.id) }
    perform_enqueued_jobs
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal [ "sent", 2 ], [ @row.reload.status, @row.attempts ]
  end

  test "a queue adapter that cannot delay jobs leaves the row pending with a Resume hint, without raising" do
    no_delay = Object.new
    def no_delay.perform_later(*) = raise(NotImplementedError, "Use a queueing backend to enqueue jobs in the future.")
    reports = []
    subscriber = Object.new
    subscriber.define_singleton_method(:report) { |error, **| reports << error }
    Rails.error.subscribe(subscriber)
    begin
      Job.stub(:set, ->(**) { no_delay }) do
        with_delivery_error(Errno::ECONNREFUSED.new) do
          assert_nothing_raised { Job.perform_now(@row.id) }
        end
      end
    ensure
      Rails.error.unsubscribe(subscriber) if Rails.error.respond_to?(:unsubscribe)
    end
    @row.reload
    assert_equal "pending", @row.status
    assert_match(/\Aretry not scheduled: queue adapter cannot delay jobs; use Resume \(last error: Errno::ECONNREFUSED/, @row.error)
    assert(reports.any? { |e| e.is_a?(NotImplementedError) })
  end

  test "a delayed re-enqueue that fails to enqueue also leaves a Resume hint" do
    not_enqueued = Object.new
    def not_enqueued.perform_later(*) = false
    Job.stub(:set, ->(**) { not_enqueued }) do
      with_delivery_error(Errno::ECONNREFUSED.new) { Job.perform_now(@row.id) }
    end
    assert_equal "pending", @row.reload.status
    assert_match(/retry not scheduled/, @row.error)
  end

  test "backoff grows with attempts" do
    @row.update_columns(attempts: 2)
    freeze_time do
      with_delivery_error(Errno::ECONNREFUSED.new) do
        assert_enqueued_with(job: Job, at: (3**4 + 15).seconds.from_now) { Job.perform_now(@row.id) }
      end
    end
  end

  test "the attempt reaching max_delivery_attempts fails the row" do
    @row.update_columns(attempts: 4)
    with_delivery_error(Errno::ECONNREFUSED.new) do
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    end
    @row.reload
    assert_equal [ "failed", 5 ], [ @row.status, @row.attempts ]
    assert_equal "failed", RailsMails::MailLog.sole.status
  end

  test "recipient destroyed before perform fails the row" do
    @jane.destroy!
    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
    assert_equal [ "failed", "recipient no longer exists" ], [ @row.reload.status, @row.error ]
  end

  test "a template that no longer renders fails the row without sending" do
    @broadcast.update_columns(body: "Hello {{ nope }}")
    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
    assert_equal "failed", @row.reload.status
    assert_match "Body", @row.error
  end

  test "an error after delivery succeeded leaves the row sending and never resends" do
    job = Job.new(@row.id)
    job.stub(:mark_sent, ->(*) { raise ActiveRecord::ConnectionNotEstablished }) do
      assert_raises(ActiveRecord::ConnectionNotEstablished) { job.perform_now }
    end
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal "sending", @row.reload.status
    assert_no_enqueued_jobs only: Job
    Job.perform_now(@row.id)
    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test "an error raised after the observer logged the mail as delivered marks it sent, not retried" do
    ScriptedDelivery.after_accept = ->(mail) { RailsMails::LogWriter.write(mail, status: :delivered) }
    with_delivery_error(Net::ReadTimeout.new) do
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    end
    log = RailsMails::MailLog.sole
    assert_equal "delivered", log.status
    @row.reload
    assert_equal [ "sent", log.id ], [ @row.status, @row.mail_log_id ]
  ensure
    ScriptedDelivery.after_accept = nil
  end

  test "a host deliver.action_mailer subscriber raising after an accepted send never resends" do
    subscriber = ActiveSupport::Notifications.subscribe("deliver.action_mailer") { raise "subscriber boom" }
    begin
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end
    assert_equal 1, ActionMailer::Base.deliveries.size
    @row.reload
    assert_equal "sent", @row.status
    Job.perform_now(@row.id)
    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test "a host Mail observer registered before ours raising after an accepted send never resends" do
    observer = Object.new
    def observer.delivered_email(_mail) = raise("observer boom")
    Mail.class_variable_get(:@@delivery_notification_observers).unshift(observer)
    begin
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    ensure
      Mail.unregister_observer(observer)
    end
    assert_equal 1, ActionMailer::Base.deliveries.size
    assert_equal "sent", @row.reload.status
    assert_equal 0, RailsMails::MailLog.count
  end

  test "perform_deliveries = false from a host interceptor fails the row as suppressed, no retry" do
    interceptor = Object.new
    def interceptor.delivering_email(mail) = mail.perform_deliveries = false
    Mail.register_interceptor(interceptor)
    begin
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    ensure
      Mail.unregister_interceptor(interceptor)
    end
    assert_empty ActionMailer::Base.deliveries
    @row.reload
    assert_equal [ "failed", "suppressed by host (perform_deliveries = false)" ], [ @row.status, @row.error ]
    log = RailsMails::MailLog.sole
    assert_equal "suppressed", log.status
    assert_equal log.id, @row.mail_log_id
  end

  test "suppressed by a host interceptor plus a raising host observer is failed as suppressed, never sent" do
    interceptor = Object.new
    def interceptor.delivering_email(mail) = mail.perform_deliveries = false
    observer = Object.new
    def observer.delivered_email(_mail) = raise("observer boom")
    Mail.register_interceptor(interceptor)
    Mail.register_observer(observer) # runs after ours, so our suppressed log row already exists
    begin
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    ensure
      Mail.unregister_interceptor(interceptor)
      Mail.unregister_observer(observer)
    end
    assert_empty ActionMailer::Base.deliveries
    @row.reload
    assert_equal [ "failed", "suppressed by host (perform_deliveries = false)" ], [ @row.status, @row.error ]
    assert_equal "suppressed", RailsMails::MailLog.sole.status
  end

  test "a host interceptor that swaps the delivery method leaves the outcome unknown, never resent" do
    interceptor = Object.new
    def interceptor.delivering_email(mail) = mail.delivery_method(:test)
    Mail.register_interceptor(interceptor) # runs after ours, so our tracker is bypassed
    begin
      assert_no_enqueued_jobs { Job.perform_now(@row.id) }
    ensure
      Mail.unregister_interceptor(interceptor)
    end
    @row.reload
    assert_equal "sending", @row.status
    assert_equal "unknown outcome: delivery hand-off was not observed", @row.error
    Job.perform_now(@row.id)
    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  test "default ambiguous errors: connection reset and broken pipe are never retried" do
    [ Errno::ECONNRESET.new, Errno::EPIPE.new, EOFError.new ].each do |error|
      row = add(User.create!(email: "#{error.class.name.parameterize}@x.com"))
      with_delivery_error(error) do
        assert_no_enqueued_jobs { Job.perform_now(row.id) }
      end
      assert_equal "sending", row.reload.status, error.class.name
      assert_match(/\Aunknown outcome/, row.error)
    end
  end

  test "a failed claim still finalizes the broadcast" do
    @row.update_columns(status: "sent")
    @other.update_columns(status: "sent")
    Job.perform_now(@row.id)
    assert_equal "sent", @broadcast.reload.status
  end

  test "an error loading the row after the claim fails it (nothing was handed off)" do
    RailsMails::BroadcastRecipient.stub(:find, ->(*) { raise ActiveRecord::ConnectionNotEstablished, "db blip" }) do
      Job.perform_now(@row.id)
    end
    assert_empty ActionMailer::Base.deliveries
    @row.reload
    assert_equal "failed", @row.status
    assert_match "db blip", @row.error
  end

  test "an error looking up the recipient fails the row (nothing was handed off)" do
    User.stub(:find_by, ->(*) { raise ActiveRecord::ConnectionNotEstablished, "db blip" }) do
      Job.perform_now(@row.id)
    end
    assert_empty ActionMailer::Base.deliveries
    assert_equal "failed", @row.reload.status
    assert_match "db blip", @row.error
  end

  test "cancel then perform sends nothing" do
    RailsMails::BroadcastSender.cancel!(@broadcast)
    assert_equal [ "cancelled", "cancelled" ], [ @row.reload.status, @other.reload.status ]
    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
    assert_equal "cancelled", @row.reload.status
    assert_equal "cancelled", @broadcast.reload.status
  end

  test "a row claimed just before a cancel landed is cancelled, not sent" do
    @other.update_columns(status: "cancelled")
    @broadcast.update_columns(status: "cancelled")
    Job.perform_now(@row.id)
    assert_empty ActionMailer::Base.deliveries
    assert_equal "cancelled", @row.reload.status
    assert_equal "cancelled", @broadcast.reload.status
  end

  test "a job finishing after a concurrent cancel does not flip the broadcast to sent" do
    @other.update_columns(status: "sent")
    # Cancel lands while the provider is accepting the mail; the job's broadcast is stale.
    ScriptedDelivery.after_accept = ->(_mail) { RailsMails::BroadcastSender.cancel!(RailsMails::Broadcast.find(@broadcast.id)) }
    with_delivery_error(nil) { Job.perform_now(@row.id) }
    assert_equal "sent", @row.reload.status
    assert_equal "cancelled", @broadcast.reload.status
  ensure
    ScriptedDelivery.after_accept = nil
  end

  test "broadcast flips to sent once every row is sent" do
    Job.perform_now(@row.id)
    assert_equal "sending", @broadcast.reload.status
    Job.perform_now(@other.id)
    assert_equal "sent", @broadcast.reload.status
  end

  test "broadcast flips to sent when the last row fails" do
    @other.update_columns(status: "sent")
    @jane.destroy!
    Job.perform_now(@row.id)
    assert_equal "sent", @broadcast.reload.status
  end

  test "fan-out enqueues one delivery job per pending row" do
    skipped = add(User.create!(email: "s@x.com"), status: "skipped")
    RailsMails::BroadcastFanoutJob.perform_now(@broadcast.id)
    ids = enqueued_jobs.select { |j| j["job_class"] == Job.name }.map { |j| j["arguments"].first }
    assert_equal [ @row.id, @other.id ].sort, ids.sort
    assert_not_includes ids, skipped.id
  end

  test "fan-out with nothing pending finalizes the broadcast" do
    @row.update_columns(status: "skipped")
    @other.update_columns(status: "skipped")
    RailsMails::BroadcastFanoutJob.perform_now(@broadcast.id)
    assert_no_enqueued_jobs
    assert_equal "sent", @broadcast.reload.status
  end

  test "fan-out does nothing for a cancelled or missing broadcast" do
    @broadcast.update_columns(status: "cancelled")
    RailsMails::BroadcastFanoutJob.perform_now(@broadcast.id)
    RailsMails::BroadcastFanoutJob.perform_now(0)
    assert_no_enqueued_jobs
  end

  test "broadcast jobs use the configured queue" do
    with_rails_mails_config(queue_name: "within_1_minute") do
      assert_equal "within_1_minute", RailsMails::BroadcastDeliveryJob.new(1).queue_name
      assert_equal "within_1_minute", RailsMails::BroadcastFanoutJob.new(1).queue_name
    end
  end
end
