require "test_helper"

class RailsMails::TemplateRendererTest < ActiveSupport::TestCase
  def renderer(subject: "S", body: "B") = RailsMails::TemplateRenderer.new(subject: subject, body: body)
  def user(name) = User.new(email: "a@x.com", first_name: name)

  test "default filter" do
    r = renderer(body: "Hi {{ first_name | default: \"there\" }}")
    assert_equal [ "S", "Hi Ana" ], r.render(user("Ana"))
    assert_equal [ "S", "Hi there" ], r.render(user(nil))
  end

  test "nil-valued key renders empty without error" do
    assert_equal [ "S", "Hi " ], renderer(body: "Hi {{ first_name }}").render(user(nil))
  end

  test "undefined variable raises" do
    assert_raises(RailsMails::TemplateRenderer::Error) { renderer(body: "{{ last_name }}").render(user("A")) }
  end

  test "undefined filter raises with readable message" do
    e = assert_raises(RailsMails::TemplateRenderer::Error) { renderer(subject: "{{ first_name | shout }}").render(user("A")) }
    assert_match(/shout/, e.message)
  end

  test "syntax errors are reported" do
    assert_not_empty renderer(body: "{% if %}").errors
    assert_empty renderer.errors
  end

  test "render raises on syntax error" do
    assert_raises(RailsMails::TemplateRenderer::Error) { renderer(body: "{% if %}").render(user("A")) }
  end

  test "variables stringifies keys" do
    with_rails_mails_config(merge_fields: ->(u) { { first_name: u.first_name } }) do
      assert_equal({ "first_name" => "Z" }, renderer.variables(user("Z")))
    end
  end

  test "custom liquid environment filters" do
    env = Liquid::Environment.build { |e| e.register_filter(Module.new { def shout(s) = s.to_s.upcase }) }
    with_rails_mails_config(liquid_environment: -> { env }) do
      assert_equal [ "S", "ANA" ], renderer(body: "{{ first_name | shout }}").render(user("Ana"))
    end
  end

  test "merge field values are coerced to strings" do
    with_rails_mails_config(merge_fields: ->(u) { { "first_name" => u } }) do
      u = user("A")
      assert_equal u.to_s, renderer(body: "{{ first_name }}").render(u).last
      assert_raises(RailsMails::TemplateRenderer::Error) { renderer(body: "{{ first_name.email }}").render(u) }
    end
  end

  test "errors raised by custom filters become Error" do
    env = Liquid::Environment.build { |e| e.register_filter(Module.new { def boom(_s) = raise("kaput") }) }
    with_rails_mails_config(liquid_environment: -> { env }) do
      e = assert_raises(RailsMails::TemplateRenderer::Error) { renderer(subject: "{{ first_name | boom }}").render(user("A")) }
      assert_match(/Subject: .*kaput/, e.message)
    end
  end
end
