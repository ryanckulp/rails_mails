require_relative "lib/rails_mails/version"

Gem::Specification.new do |spec|
  spec.name        = "rails_mails"
  spec.version     = RailsMails::VERSION
  spec.authors     = [ "ryanckulp" ]
  spec.homepage    = "https://github.com/ryanckulp/rails_mails"
  spec.summary     = "Mail logging and admin broadcasts for Rails, as a mountable engine."
  spec.description = "A Rails engine that logs every email your app sends, lets admins inspect them, " \
                     "and send Liquid-templated broadcast emails to your users."
  spec.license     = "MIT"

  spec.required_ruby_version = ">= 3.2"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/ryanckulp/rails_mails"
  spec.metadata["changelog_uri"] = "https://github.com/ryanckulp/rails_mails/blob/main/CHANGELOG.md"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["{app,config,db,lib}/**/*", "LICENSE", "README.md", "CHANGELOG.md"]

  spec.add_dependency "railties", ">= 7.1"
  spec.add_dependency "actionpack", ">= 7.1"
  spec.add_dependency "actionmailer", ">= 7.1"
  spec.add_dependency "activerecord", ">= 7.1"
  spec.add_dependency "activejob", ">= 7.1"
  spec.add_dependency "liquid", ">= 5.6", "< 6"

  spec.add_development_dependency "sqlite3"
  spec.add_development_dependency "pg"
  spec.add_development_dependency "puma"
  spec.add_development_dependency "minitest-mock"
end
