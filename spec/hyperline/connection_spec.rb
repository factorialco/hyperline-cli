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

  it 'retries a rate limited read whose body is not valid JSON' do
    stub = stub_request(:get, url).to_return(rate_limited.merge(body: 'Too many requests'))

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

  describe 'the wait before a retry' do
    let(:waits) { [] }

    before do
      allow(described_class).to receive(:rand).and_return(0.5)
      allow(Time).to receive(:now).and_return(Time.utc(2026, 1, 1, 12, 0, 0))
      allow_any_instance_of(Faraday::Retry::Middleware).to receive(:sleep) { |_, seconds| waits << seconds }
    end

    def retry_after(headers)
      stub_request(:get, url).to_return(rate_limited.merge(headers: json.merge(headers)), found)
      products.get('itm_001')
      waits
    end

    it 'lasts until the rate limit resets, plus some jitter' do
      expect(retry_after('x-ratelimit-reset' => '2026-01-01T12:00:07.000Z')).to eq([7.5])
    end

    it 'allows for a clock that runs behind the API' do
      expect(retry_after('x-ratelimit-reset' => '2026-01-01T12:00:12.000Z')).to eq([12.5])
    end

    it 'follows a Retry-After in seconds or as a date' do
      expect(retry_after('Retry-After' => '3')).to eq([3.5])
      expect(retry_after('Retry-After' => 'Thu, 01 Jan 2026 12:00:04 GMT')).to eq([3.5, 4.5])
    end

    it 'falls back to the backoff when the reset has passed or cannot be read' do
      expect(retry_after('x-ratelimit-reset' => '2026-01-01T11:59:58.000Z')).to match([be_between(0.5, 0.75)])
      expect(retry_after('x-ratelimit-reset' => 'soon').last).to be_between(0.5, 0.75)
    end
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
