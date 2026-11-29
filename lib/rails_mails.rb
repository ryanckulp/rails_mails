require "liquid"
require "rails_mails/version"
require "rails_mails/configuration"
require "rails_mails/message_serializer"
require "rails_mails/recipient_resolver"
require "rails_mails/template_renderer"
require "rails_mails/broadcast_sender"
require "rails_mails/purge"
require "rails_mails/engine"

module RailsMails
  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end

    def reset_config!
      @config = Configuration.new
    end
  end
end
