module RailsMails
  MessageContext = Struct.new(:mailer, :action, :recipient, :broadcast_id) do
    def self.for(message)
      message.instance_variable_get(:@rails_mails_context)
    end
  end
end
