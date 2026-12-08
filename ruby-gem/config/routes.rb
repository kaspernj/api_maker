ApiMaker::Engine.routes.draw do
  post "commands" => "commands#create"

  get "session_statuses" => "session_statuses#show", format: false
  resources :session_statuses, only: :create
end
