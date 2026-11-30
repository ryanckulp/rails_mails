module RailsMails
  module Observer
    module_function

    def delivered_email(message)
      config = RailsMails.config
      return if config.exclude&.call(message)

      if (error = DeliveryTracker.delivery_error(message))
        # Only reached when raise_delivery_errors is false: Mail swallowed the error.
        LogWriter.write(message, status: :failed, error: DeliveryTracker.describe(error))
      elsif message.perform_deliveries == false
        LogWriter.write(message, status: :suppressed) if config.log_suppressed
      else
        LogWriter.write(message, status: :delivered)
      end
    rescue StandardError => e
      Rails.error.report(e, handled: true)
    end
  end
end
