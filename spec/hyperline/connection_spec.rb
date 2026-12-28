# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Hyperline::Connection do
  let(:url) { 'https://api.hyperline.co/v1/products/itm_001' }
  let(:json) { { 'Content-Type' => 'application/json' } }
  let(:rate_limited) { { status: 429, headers: json, body: '{"message":"Too many requests"}' } }
  let(:found) { { status: 200, headers: json, body: '{"id":"itm_001"}' } }
  let(:products) { build_client.products }

  it 'retries a rate limited read and returns the answer' do
    stub = stub_request(:get, url).to_return(rate_limited, found)

    expect(products.get('itm_001')).to eq('id' => 'itm_001')
    expect(stub).to have_been_requested.twice
  end

  it 'retries a read the server failed to answer' do
    stub = stub_request(:get, url).to_return({ status: 503, body: '' }, found)

    expect(products.get('itm_001')).to eq('id' => 'itm_001')
    expect(stub).to have_been_requested.twice
  end

  it 'raises RateLimitError with the message once max_retries is spent' do
    stub = stub_request(:get, url).to_return(rate_limited)

    expect { products.get('itm_001') }.to raise_error(
      Hyperline::RateLimitError,
      'Too many requests'
    )
    expect(stub).to have_been_requested.times(4)
  end

  it 'makes a single call when max_retries is 0' do
    stub = stub_request(:get, url).to_return(rate_limited)
    client = Hyperline::Client.new(api_key: 'test_key_123', max_retries: 0)

    expect { client.products.get('itm_001') }.to raise_error(Hyperline::RateLimitError)
    expect(stub).to have_been_requested.once
  end

  it 'does not wait for a Retry-After longer than the rate limit window' do
    stub = stub_request(:get, url).to_return(rate_limited.merge(headers: json.merge('Retry-After' => '60')))

    expect { products.get('itm_001') }.to raise_error(Hyperline::RateLimitError)
    expect(stub).to have_been_requested.once
  end

  it 'does not retry a read the API answered with an error' do
    stub = stub_request(:get, url).to_return(status: 404, headers: json, body: '{}')

    expect { products.get('itm_001') }.to raise_error(Hyperline::NotFoundError)
    expect(stub).to have_been_requested.once
  end
end
