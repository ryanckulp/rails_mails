module RailsMailsConfigHelper
  # Temporarily sets configuration attributes, restoring them afterwards.
  def with_rails_mails_config(**attrs)
    config = RailsMails.config
    previous = attrs.keys.to_h { |name| [ name, config.public_send(name) ] }
    attrs.each { |name, value| config.public_send(:"#{name}=", value) }
    yield
  ensure
    previous&.each { |name, value| config.public_send(:"#{name}=", value) }
  end
end
