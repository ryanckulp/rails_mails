require "test_helper"

class RailsMails::BroadcastTest < ActiveSupport::TestCase
  setup do
    @broadcast = RailsMails::Broadcast.create!(subject: "S", body: "B", status: "sending", recipient_count: 2)
  end

  def add(status, n)
    @broadcast.recipients.create!(recipient_type: "User", recipient_id: n, email: "u#{n}@x.com", status: status)
  end

  test "finalize_if_done! waits for pending recipients" do
    add("pending", 1)
    add("sent", 2)
    @broadcast.finalize_if_done!
    assert_equal "sending", @broadcast.reload.status
  end

  test "finalize_if_done! marks sent when nothing pending or sending" do
    add("sent", 1)
    add("failed", 2)
    add("skipped", 3)
    @broadcast.finalize_if_done!
    assert_equal "sent", @broadcast.reload.status
    assert_equal({ "sent" => 1, "failed" => 1, "skipped" => 1 }, @broadcast.counts_by_status)
  end

  test "finalize_if_done! never overwrites a status changed elsewhere" do
    add("sent", 1)
    stale = RailsMails::Broadcast.find(@broadcast.id)
    RailsMails::Broadcast.where(id: @broadcast.id).update_all(status: "cancelled")
    stale.finalize_if_done!
    assert_equal "cancelled", @broadcast.reload.status
  end

  test "finalize_if_done! updates the in-memory status" do
    add("sent", 1)
    @broadcast.finalize_if_done!
    assert_equal "sent", @broadcast.status
    assert_not @broadcast.changed?
  end

  test "stale_sending?" do
    r = add("sending", 1)
    assert_not r.stale_sending?
    r.update_columns(updated_at: 16.minutes.ago)
    assert r.stale_sending?
  end
end
