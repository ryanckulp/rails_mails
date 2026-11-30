# A custom mailer that does not inherit Devise::Mailer but includes its helpers.
class DeviseHelpersMailer < ActionMailer::Base
  include Devise::Mailers::Helpers

  default from: "from@example.com"

  def magic_link(user)
    mail(to: user.email, subject: "Sign in") { |f| f.text { render plain: "Token: secret-token" } }
  end
end
