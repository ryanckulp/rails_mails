module RailsMails
  # Mail interceptor that records what happened at the delivery-method boundary, so the
  # observer and the broadcast job never have to guess:
  #
  # - `handed_off?(message)`: the delivery method's `deliver!` returned.
  # - `delivery_error(message)`: it raised (recorded, then re-raised). Mail swallows the
  #   error when `raise_delivery_errors` is false and still informs observers, so without
  #   this the observer would log a failed send as delivered.
  #
  # The delivery-method object is created per message (Mail dups the default, ActionMailer
  # builds a fresh one), so the singleton wrapper affects only this mail. If an interceptor
  # that runs after this one swaps the delivery method, neither flag is set and callers
  # fall back to treating the outcome as unobserved.
  module DeliveryTracker
    module_function

    def delivering_email(message)
      delivery = message.delivery_method
      return if delivery.nil? || delivery.instance_variable_get(:@rails_mails_tracked)

      original = delivery.method(:deliver!)
      delivery.define_singleton_method(:deliver!) do |mail|
        result = begin
          original.call(mail)
        rescue StandardError => e # recorded, then re-raised unchanged
          mail.instance_variable_set(:@rails_mails_delivery_error, e)
          raise
        end
        mail.instance_variable_set(:@rails_mails_handed_off, true)
        result
      end
      delivery.instance_variable_set(:@rails_mails_tracked, true)
    rescue StandardError => e
      Rails.error.report(e, handled: true)
    end

    def handed_off?(message)
      message.instance_variable_get(:@rails_mails_handed_off) == true
    end

    def delivery_error(message)
      message.instance_variable_get(:@rails_mails_delivery_error)
    end

    def describe(error)
      "#{error.class}: #{error.message}"
    end
  end
end
