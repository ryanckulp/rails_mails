module RailsMails
  # Renders broadcast subject/body Liquid templates for a recipient, strictly.
  class TemplateRenderer
    class Error < StandardError; end

    def initialize(subject:, body:)
      @sources = { subject: subject.to_s, body: body.to_s }
      @templates = {}
      @errors = []
      parse
    end

    attr_reader :errors

    def render(record)
      raise Error, @errors.join("; ") if @errors.any?

      vars = variables(record)
      [ render_one(:subject, vars), render_one(:body, vars) ]
    end

    def variables(record)
      RailsMails.config.merge_fields.call(record).transform_keys(&:to_s)
        .transform_values { |v| v.nil? ? nil : v.to_s }
    end

    private

    LABELS = { subject: "Subject", body: "Body" }.freeze

    def parse
      environment = RailsMails.config.liquid_environment.call
      @sources.each do |key, src|
        @templates[key] = Liquid::Template.parse(src, environment: environment, error_mode: :strict)
      rescue Liquid::Error => e
        @errors << "#{LABELS[key]}: #{e.message}"
      end
    end

    def render_one(key, vars)
      @templates.fetch(key).render!(vars, strict_variables: true, strict_filters: true)
    rescue Liquid::Error => e
      raise Error, "#{LABELS[key]}: #{e.message}"
    rescue StandardError => e
      raise Error, "#{LABELS[key]}: #{e.class}: #{e.message}"
    end
  end
end
