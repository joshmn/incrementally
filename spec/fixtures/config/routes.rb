# frozen_string_literal: true

Rails.application.routes.draw do
  get '/label', to: 'labels#show'
end
