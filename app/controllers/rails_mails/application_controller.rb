module RailsMails
  class ApplicationController < RailsMails.config.parent_controller.constantize
    protect_from_forgery with: :exception

    layout "rails_mails/application"

    before_action :rails_mails_authorize!
    helper RailsMails::ApplicationHelper
    helper_method :can_broadcast?

    private

    def rails_mails_authorize!
      return if RailsMails.config.authorize&.call(self)

      render plain: "Forbidden", status: :forbidden
    end

    def can_broadcast?
      config = RailsMails.config
      !!(Array(config.senders).any? && config.recipient_class && config.authorize_broadcasts&.call(self))
    end
  end
end
