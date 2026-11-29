class TestMailer < ApplicationMailer
  def welcome(user)
    mail(to: user.email, subject: "Welcome") { |f| f.text { render plain: "Hello #{user.first_name}" } }
  end

  def switched_off(user)
    # mail() resets perform_deliveries from the class setting, so flip it afterwards.
    mail(to: user.email, subject: "Off") { |f| f.text { render plain: "Off" } }
    message.perform_deliveries = false
  end

  def explicit(user, other)
    rails_mails_recipient(other)
    mail(to: user.email, subject: "Explicit") { |f| f.text { render plain: "Explicit" } }
  end

  def to_named(address)
    mail(to: address, subject: "Named") { |f| f.text { render plain: "Named" } }
  end

  def skipped(user)
    mail(to: user.email, subject: "skip") { |f| f.text { render plain: "skip" } }
  end

  def broadcasted(user)
    @rails_mails_broadcast_id = 42
    mail(to: user.email, subject: "Broadcast") { |f| f.text { render plain: "Broadcast" } }
  end
end
