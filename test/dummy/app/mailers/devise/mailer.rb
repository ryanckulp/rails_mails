# Stand-in for the real Devise::Mailer; the dummy app does not load Devise.
module Devise
  class Mailer < ActionMailer::Base
    default from: "from@example.com"

    def reset_password_instructions(user)
      mail(to: user.email, subject: "Reset password") { |f| f.text { render plain: "Token: secret-token" } }
    end
  end
end
