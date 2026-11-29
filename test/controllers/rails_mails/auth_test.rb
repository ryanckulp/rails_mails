require "test_helper"

class RailsMails::AuthTest < ActionDispatch::IntegrationTest
  test "refuses when authorize is nil" do
    with_rails_mails_config(authorize: nil) do
      get "/admin/mails"
      assert_response :forbidden
      assert_equal "Forbidden", response.body
    end
  end

  test "refuses when authorize returns false" do
    with_rails_mails_config(authorize: ->(_) { false }) do
      get "/admin/mails"
      assert_response :forbidden
    end
  end

  test "allows when authorize returns true" do
    with_rails_mails_config(authorize: ->(_) { true }) do
      get "/admin/mails"
      assert_response :success
    end
  end

  test "hides Broadcasts link when authorize_broadcasts fails" do
    with_rails_mails_config(authorize: ->(_) { true }, authorize_broadcasts: ->(_) { false }) do
      get "/admin/mails"
      assert_response :success
      assert_no_match "Broadcasts", response.body
    end
  end
end
