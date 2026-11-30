require "action_mailer"
require "mail"
require "rails_mails/message_context"
require "rails_mails/mailer_hooks"
require "rails_mails/log_writer"
require "rails_mails/delivery_tracker"
require "rails_mails/observer"

module RailsMails
  class Engine < ::Rails::Engine
    isolate_namespace RailsMails

    @capture_installed = false

    # ActionMailer::Base.register_observer/register_interceptor delegate to Mail, so a single
    # registration on Mail covers ActionMailer mail and raw Mail#deliver exactly once.
    def self.install_capture!
      return if @capture_installed
      @capture_installed = true
      Mail.register_interceptor(RailsMails::DeliveryTracker)
      Mail.register_observer(RailsMails::Observer)
    end

    initializer "rails_mails.capture" do
      ActiveSupport.on_load(:action_mailer) { include RailsMails::MailerHooks }
      RailsMails::Engine.install_capture!
    end
  end
end
