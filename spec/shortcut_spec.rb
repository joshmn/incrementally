# frozen_string_literal: true

RSpec.describe Incrementally::Shortcut do
  let(:headers) { { 'content-type' => 'text/html; charset=utf-8', 'etag' => 'original' } }
  let(:body) { ['<html><body>Héllo</bo', 'dy></html>'] }
  let(:response) { [200, headers, body] }
  let(:middleware) { described_class.new(->(_) { response }, Dir.tmpdir, 'KeyJ') }

  def request
    middleware.call(Rack::MockRequest.env_for('/page', 'REMOTE_ADDR' => '127.0.0.1',
                                               'SCRIPT_NAME' => '/store',
                                               'action_dispatch.content_security_policy_nonce_generator' => ->(_) { 'abc' }))
  end

  it 'preserves the mount point and nonce and updates the HTML byte count' do
    _, result, parts = request
    html = parts.join
    expect(html).to include('data-key="KeyJ"', 'data-url="/store/__incrementally__/reload"', 'nonce="abc"', 'Héllo')
    expect(result.fetch('content-length')).to eq(html.bytesize.to_s)
    expect(result).not_to have_key('etag')
  end

  it 'leaves downloads and compressed responses alone' do
    headers['content-disposition'] = 'attachment'
    expect(request).to equal(response)
    headers.delete('content-disposition')
    headers['content-encoding'] = 'gzip'
    expect(request).to equal(response)
  end

  context 'with a streaming response' do
    let(:body) { Enumerator.new { raise 'stream consumed' } }

    it 'leaves the stream alone' do
      expect(request).to equal(response)
    end
  end
end
