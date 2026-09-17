# frozen_string_literal: true

module Incrementally
  class Shortcut
    PATH = '/__incrementally__/reload'

    def initialize(app, root, key)
      @app = app
      @controls = Controls.new(root)
      @key = key == true ? 'Period' : ERB::Util.html_escape(key)
      @script = File.read(File.join(__dir__, 'shortcut.js'))
    end

    def call(headers)
      request = ActionDispatch::Request.new(headers)
      return reload(request) if request.post? && request.path_info == PATH

      status, response, body = result = @app.call(headers)
      return result unless status == 200 && request.get? && request.local?
      return result unless response['content-type']&.match?(%r{\Atext/html(?:;|\z)}i)
      return result if response['content-encoding'] || response['content-disposition'] || !body.respond_to?(:to_ary)

      html = body.to_ary.join
      body.close if body.respond_to?(:close)
      if (offset = html.rindex(%r{</body>}i))
        html.insert(offset, tag(request))
        response = response.dup
        response.delete('etag')
        response['content-length'] = html.bytesize.to_s
      end

      [status, response, [html]]
    end

    private

    def reload(request)
      unless request.local? && request.origin == request.base_url && request.get_header('HTTP_X_INCREMENTALLY') == 'reload'
        return [403, {}, []]
      end

      @controls.request
      [204, {}, []]
    end

    def tag(request)
      url = ERB::Util.html_escape(request.script_name + PATH)
      nonce = request.content_security_policy_nonce
      attribute = %( nonce="#{ERB::Util.html_escape(nonce)}") if nonce

      %(<script data-key="#{@key}" data-url="#{url}"#{attribute}>#{@script}</script>)
    end
  end
end
