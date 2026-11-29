module RailsMails
  module Observer
    module_function

    def delivered_email(message)
      config = RailsMails.config
      return if config.exclude&.call(message)

      if message.perform_deliveries == false
        LogWriter.write(message, status: :suppressed) if config.log_suppressed
      else
        LogWriter.write(message, status: :delivered)
      end
    rescue StandardError => e
      Rails.error.report(e, handled: true)
    end
  end
end
