require "test_helper"

class RailsMails::MailLogsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @config_scope = RailsMails.config.authorize
    RailsMails.config.authorize = ->(_) { true }
    RailsMails::MailLog.delete_all
  end

  teardown { RailsMails.config.authorize = @config_scope }

  def make_log(**attrs)
    RailsMails::MailLog.create!({ to: "a@x.com", subject: "Hello", mailer: "UserMailer", action: "welcome", status: "delivered", text_body: "hi" }.merge(attrs))
  end

  test "index lists newest first" do
    make_log(subject: "Older one", created_at: 2.days.ago)
    make_log(subject: "Newer one", created_at: 1.hour.ago)
    get "/admin/mails/mail_logs"
    assert_response :success
    assert_operator response.body.index("Newer one"), :<, response.body.index("Older one")
  end

  test "the mailer#action filter list is cached" do
    make_log(mailer: "UserMailer", action: "welcome")
    Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new) do
      get "/admin/mails/mail_logs"
      assert_match "UserMailer#welcome", response.body
      make_log(mailer: "OrderMailer", action: "receipt")
      get "/admin/mails/mail_logs"
      assert_select "option", text: "OrderMailer#receipt", count: 0
    end
  end

  test "filters by q, to and status" do
    make_log(subject: "Warranty info", to: "a@x.com")
    make_log(subject: "Other", to: "b@x.com", status: "suppressed")
    get "/admin/mails/mail_logs", params: { q: "warranty" }
    assert_match "Warranty info", response.body
    assert_no_match "Other", response.body
    get "/admin/mails/mail_logs", params: { to: "b@x.com" }
    assert_match "Other", response.body
    assert_no_match "Warranty info", response.body
    get "/admin/mails/mail_logs", params: { status: "suppressed" }
    assert_match "Other", response.body
    assert_no_match "Warranty info", response.body
  end

  test "to filter is exact, not substring" do
    make_log(subject: "Exact", to: "a@x.com")
    make_log(subject: "Substring", to: "aa@x.com, c@x.com")
    get "/admin/mails/mail_logs", params: { to: "a@x.com" }
    assert_match "Exact", response.body
    assert_no_match "Substring", response.body
  end

  test "to filter treats underscore literally" do
    make_log(subject: "Under", to: "a_b@x.com")
    make_log(subject: "Wild", to: "axb@x.com")
    get "/admin/mails/mail_logs", params: { to: "a_b@x.com" }
    assert_match "Under", response.body
    assert_no_match "Wild", response.body
  end

  test "bad page params do not 500" do
    make_log
    [ "page[]=1", "page[a]=1", "page=99999999999999999999", "page=-3" ].each do |q|
      get "/admin/mails/mail_logs?#{q}"
      assert_response :success
    end
  end

  test "date filters apply and invalid dates are ignored" do
    make_log(subject: "Old row", created_at: Time.zone.parse("2020-01-05 12:00"))
    make_log(subject: "New row")
    get "/admin/mails/mail_logs", params: { from_date: "2020-01-01", to_date: "2020-01-10" }
    assert_match "Old row", response.body
    assert_no_match "New row", response.body
    get "/admin/mails/mail_logs", params: { from_date: "garbage", to_date: "" }
    assert_response :success
    assert_match "New row", response.body
  end

  test "paginates" do
    51.times { |i| make_log(subject: "Row #{i}", created_at: i.minutes.ago) }
    get "/admin/mails/mail_logs"
    assert_select "a", text: /Next/
    assert_select "tbody tr", 50
    get "/admin/mails/mail_logs", params: { page: 2 }
    assert_select "tbody tr", 1
    assert_select "tbody td", text: /No mail logged/, count: 0
    assert_select "a", text: /Next/, count: 0
  end

  test "show renders html only inside sandboxed iframe" do
    log = make_log(html_body: "<script>alert(1)</script><p>Hi</p>")
    get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
    assert_response :success
    assert_includes response.body, 'sandbox=""'
    assert_includes response.body, "srcdoc="
    assert_not_includes response.body, "<script>alert(1)"
  end

  test "block_remote_images adds CSP meta to srcdoc" do
    log = make_log(html_body: "<p>Hi</p>")
    with_rails_mails_config(block_remote_images: true) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_includes response.body, "Content-Security-Policy"
    end
  end

  test "csp meta goes inside head when present" do
    log = make_log(html_body: "<!DOCTYPE html><html><head><title>t</title></head><body>x</body></html>")
    with_rails_mails_config(block_remote_images: true) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_match(/srcdoc="&lt;!DOCTYPE html&gt;&lt;html&gt;&lt;head&gt;&lt;meta http-equiv/, response.body)
    end
  end

  test "csp meta is not injected into a <header> element" do
    log = make_log(html_body: "<header>Top</header><p>x</p>")
    with_rails_mails_config(block_remote_images: true) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_match(/srcdoc="&lt;meta http-equiv=&quot;Content-Security-Policy&quot;[^"]*&gt;&lt;header&gt;Top/, response.body)
    end
  end

  test "csp meta goes after the doctype and html tag when there is no head" do
    log = make_log(html_body: "<!DOCTYPE html><html lang=\"en\"><body>x</body></html>")
    with_rails_mails_config(block_remote_images: true) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_match(/srcdoc="&lt;!DOCTYPE html&gt;&lt;html lang=&quot;en&quot;&gt;&lt;meta http-equiv/, response.body)
    end
  end

  test "block_remote_images CSP blocks every remote load, not just images" do
    log = make_log(html_body: "<p>Hi</p>")
    with_rails_mails_config(block_remote_images: true) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_includes response.body, "content=&quot;default-src &#39;none&#39;; img-src data:; style-src &#39;unsafe-inline&#39;&quot;"
    end
  end

  test "the HTML toggle is hidden when the log has no html body, and view=html falls back to text" do
    log = make_log(html_body: nil, text_body: "plain only")
    get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
    assert_response :success
    assert_no_match "view=html", response.body
    assert_no_match "srcdoc", response.body
    assert_match "plain only", response.body
  end

  test "text view renders bold" do
    log = make_log(text_body: "**Hi**\nthere <b>")
    get "/admin/mails/mail_logs/#{log.id}", params: { view: "text" }
    assert_includes response.body, "<strong>Hi</strong>"
    assert_includes response.body, "&lt;b&gt;"
  end

  test "html_preview false hides toggle and falls back to text" do
    log = make_log(html_body: "<p>Hi</p>", text_body: "plain body")
    with_rails_mails_config(html_preview: false) do
      get "/admin/mails/mail_logs/#{log.id}", params: { view: "html" }
      assert_response :success
      assert_no_match "srcdoc", response.body
      assert_no_match "view=html", response.body
      assert_match "plain body", response.body
    end
  end

  test "deleted recipient renders" do
    log = make_log(recipient_type: "User", recipient_id: 987_654)
    get "/admin/mails/mail_logs/#{log.id}"
    assert_response :success
    assert_match "deleted", response.body
  end

  test "settings shows an unset authorize_broadcasts as same as authorize" do
    with_rails_mails_config(authorize_broadcasts: nil) do
      get "/admin/mails/settings"
      assert_select "tr", text: /authorize_broadcasts\s*same as authorize/
    end
  end

  test "settings lists effective configuration" do
    get "/admin/mails/settings"
    assert_response :success
    assert_match "max_recipients", response.body
    assert_match "500", response.body
    assert_match "custom", response.body
  end
end
