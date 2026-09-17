# frozen_string_literal: true

class PagesController < ActionController::Base
  def show
    render html: '<html><body>Hello</body></html>'.html_safe
  end
end
