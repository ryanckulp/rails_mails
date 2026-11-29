Rails.application.routes.draw do
  mount RailsMails::Engine => "/admin/mails"
end
