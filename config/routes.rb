RailsMails::Engine.routes.draw do
  root "mail_logs#index"
  resources :mail_logs, only: %i[index show]
  resources :broadcasts, only: %i[index new create show] do
    collection do
      post :preview
      post :test_send
    end
    member do
      post :cancel
      post :retry_failed
      post :resume
    end
  end
  resource :settings, only: :show
end
