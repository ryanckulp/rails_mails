require "test_helper"

class RailsMails::RecipientResolverTest < ActiveSupport::TestCase
  setup do
    User.delete_all
    @u1 = User.create!(email: "a@x.com", first_name: "A")
    @u2 = User.create!(email: "b@x.com", first_name: "B")
    @jane = User.create!(email: "jane@x.com", first_name: "Jane")
  end

  test "resolves ids and emails, counting duplicates and unknowns" do
    r = RailsMails::RecipientResolver.call("#{@u1.id}, #{@u2.id}\n#{@u2.id} jane@X.com, Jane <jane@x.com> nobody@x.com abc")
    assert_equal [ @u1.id, @u2.id, @jane.id ], r.sendable.map(&:id)
    assert_equal 2, r.duplicates
    assert_equal [ "nobody@x.com", "abc" ], r.unknown
    assert_empty r.skipped
    assert_not r.over_limit
  end

  test "moves skipped recipients with reason" do
    @u1.update!(emails_off: true)
    r = RailsMails::RecipientResolver.call("a@x.com b@x.com")
    assert_equal [ @u2.id ], r.sendable.map(&:id)
    assert_equal [ [ @u1, "emails off" ] ], r.skipped
  end

  test "true from skip rule gives default reason" do
    with_rails_mails_config(broadcast_skip_if: ->(_u) { true }) do
      r = RailsMails::RecipientResolver.call("a@x.com")
      assert_equal "skipped by rule", r.skipped.first.last
    end
  end

  test "over_limit when sendable exceeds max_recipients" do
    with_rails_mails_config(max_recipients: 2) do
      assert RailsMails::RecipientResolver.call("a@x.com b@x.com jane@x.com").over_limit
      assert_not RailsMails::RecipientResolver.call("a@x.com b@x.com").over_limit
    end
  end

  test "display names with several words or quoted commas" do
    r = RailsMails::RecipientResolver.call("Jane Q Public <jane@x.com>")
    assert_equal [ @jane.id ], r.sendable.map(&:id)
    assert_empty r.unknown
    r = RailsMails::RecipientResolver.call('"Doe, Jane" <jane@x.com>')
    assert_equal [ @jane.id ], r.sendable.map(&:id)
    assert_empty r.unknown
    r = RailsMails::RecipientResolver.call("#{@u1.id}, Jane Q Public <jane@x.com>; b@x.com")
    assert_equal [ @u1.id, @jane.id, @u2.id ], r.sendable.map(&:id)
    assert_empty r.unknown
  end

  test "names never swallow preceding ids or emails" do
    r = RailsMails::RecipientResolver.call("#{@u1.id} #{@u2.id} Jane <jane@x.com>")
    assert_equal [ @u1.id, @u2.id, @jane.id ], r.sendable.map(&:id)
    assert_empty r.unknown
    r = RailsMails::RecipientResolver.call("b@x.com Jane Q <jane@x.com>")
    assert_equal [ @u2.id, @jane.id ], r.sendable.map(&:id)
    assert_empty r.unknown
  end

  test "huge numeric token is unknown" do
    r = RailsMails::RecipientResolver.call("99999999999999999999")
    assert_equal [ "99999999999999999999" ], r.unknown
  end

  test "blank input" do
    r = RailsMails::RecipientResolver.call(nil)
    assert_empty r.sendable
  end
end
