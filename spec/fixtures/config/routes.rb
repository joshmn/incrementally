# frozen_string_literal: true

Rails.application.routes.draw do
  get '/page', to: 'pages#show'
  get '/label', to: 'labels#show'
end
