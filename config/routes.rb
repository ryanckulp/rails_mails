RailsMails::Engine.routes.draw do
  root "mail_logs#index"
  resources :mail_logs, only: %i[index show]
  resource :settings, only: :show
end
