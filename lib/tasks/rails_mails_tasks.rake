namespace :rails_mails do
  desc "Delete mail logs older than config.retain_for (no-op when nil)"
  task purge: :environment do
    puts "rails_mails: purged #{RailsMails::Purge.call} mail logs"
  end
end
