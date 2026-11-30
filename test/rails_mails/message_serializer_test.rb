require "test_helper"
require "mail"

class RailsMails::MessageSerializerTest < ActiveSupport::TestCase
  def serialize(message, **opts)
    RailsMails::MessageSerializer.call(message, **opts)
  end

  test "stores text and html parts and plain addresses" do
    m = Mail.new do
      to "Jane <a@x.com>, b@x.com"
      from "Sender <s@x.com>"
      subject "Hi"
      text_part { body "plain" }
      html_part { content_type "text/html; charset=UTF-8"; body "<p>html</p>" }
    end
    r = serialize(m)
    assert_equal "a@x.com, b@x.com", r[:to]
    assert_equal "s@x.com", r[:from]
    assert_nil r[:cc]
    assert_equal "plain", r[:text_body]
    assert_equal "<p>html</p>", r[:html_body]
    assert_equal "Hi", r[:subject]
  end

  test "addresses are stored downcased" do
    m = Mail.new(to: "Jane <Jane@X.com>", cc: "C@x.com", bcc: "B@X.com", from: "S@X.com", reply_to: "R@X.com")
    r = serialize(m)
    assert_equal [ "jane@x.com", "c@x.com", "b@x.com", "s@x.com", "r@x.com" ], r.values_at(:to, :cc, :bcc, :from, :reply_to)
  end

  test "derives text from html-only message" do
    m = Mail.new do
      to "a@x.com"
      content_type "text/html; charset=UTF-8"
      body "<p>Your <strong>1 Year warranty</strong> is active</p><style>p{}</style>"
    end
    r = serialize(m)
    assert_equal "Your **1 Year warranty** is active", r[:text_body]
    assert_includes r[:html_body], "<strong>"
  end

  test "decodes ISO-8859-1 quoted-printable text to UTF-8" do
    raw = "To: a@x.com\r\nContent-Type: text/plain; charset=ISO-8859-1\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\ncaf=E9\r\n"
    r = serialize(Mail.new(raw))
    assert_equal Encoding::UTF_8, r[:text_body].encoding
    assert_includes r[:text_body], "café"
  end

  test "records attachment metadata only" do
    m = Mail.new do
      to "a@x.com"
      text_part { body "hi" }
    end
    m.add_file(filename: "report.pdf", content: "%PDF-bytes")
    r = serialize(m)
    assert_equal [ { "filename" => "report.pdf", "content_type" => "application/pdf" } ], r[:attachments]
    refute_includes r.to_s, "PDF-bytes"
  end

  test "redacted replaces bodies" do
    m = Mail.new do
      to "a@x.com"
      subject "S"
      text_part { body "secret" }
      html_part { body "<p>secret</p>" }
    end
    r = serialize(m, redacted: true)
    assert_equal "[redacted by rails_mails]", r[:text_body]
    assert_equal "[redacted by rails_mails]", r[:html_body]
    assert_equal "S", r[:subject]
    assert_equal "a@x.com", r[:to]
  end

  test "redacted keeps html nil when none" do
    r = serialize(Mail.new { to "a@x.com"; body "secret" }, redacted: true)
    assert_equal "[redacted by rails_mails]", r[:text_body]
    assert_nil r[:html_body]
  end

  test "provider message id" do
    m = Mail.new { to "a@x.com"; body "x" }
    m["X-PM-Message-Id"] = "abc"
    assert_equal "abc", serialize(m)[:provider_message_id]
  end
end
