# frozen_string_literal: true

RSpec.describe Pocketrb::Providers::TrustedRouter do
  let(:endpoint) { "https://api.trustedrouter.com/v1/chat/completions" }
  let(:provider) { described_class.new(trustedrouter_api_key: "test-key") }
  let(:messages) { [Pocketrb::Providers::Message.user("Hello")] }

  let(:mock_response) do
    {
      "choices" => [
        {
          "message" => { "role" => "assistant", "content" => "Hi there!" },
          "finish_reason" => "stop"
        }
      ],
      "usage" => { "prompt_tokens" => 10, "completion_tokens" => 5 },
      "model" => "anthropic/claude-sonnet-5.5"
    }
  end

  before do
    stub_request(:post, endpoint).to_return(status: 200, body: mock_response.to_json)
  end

  describe "#name" do
    it "returns trustedrouter" do
      expect(provider.name).to eq(:trustedrouter)
    end
  end

  describe "#default_model" do
    it "returns the default model" do
      expect(provider.default_model).to eq("anthropic/claude-sonnet-5.5")
    end
  end

  describe "#available_models" do
    let(:models_url) { "https://api.trustedrouter.com/v1/models?output_modalities=text&view=compact" }

    it "reads the public model list without sending the API key" do
      stub_request(:get, models_url)
        .to_return(status: 200, body: { "data" => [{ "id" => "openai/gpt-6-luna" }, nil, { "name" => "no id" }] }.to_json)

      expect(provider.available_models).to eq(["openai/gpt-6-luna"])
      expect(WebMock).to(have_requested(:get, models_url)
        .with { |req| !req.headers.key?("Authorization") })
    end

    it "raises ProviderError when the list cannot be read" do
      stub_request(:get, models_url).to_return(status: 503, body: "")

      expect { provider.available_models }
        .to raise_error(Pocketrb::ProviderError, /TrustedRouter model list error: HTTP 503/)
    end

    it "raises ProviderError when the list is not JSON" do
      stub_request(:get, models_url).to_return(status: 200, body: "<html>")

      expect { provider.available_models }
        .to raise_error(Pocketrb::ProviderError, /TrustedRouter model list error/)
    end
  end

  describe "configuration" do
    context "without API key" do
      it "raises ConfigurationError, also when an OpenRouter key is set" do
        expect do
          described_class.new(openrouter_api_key: "other-key")
        end.to raise_error(Pocketrb::ConfigurationError, /trustedrouter_api_key/)
      end
    end

    context "with API key from environment" do
      around do |example|
        ENV["TRUSTEDROUTER_API_KEY"] = "env-key"
        example.run
      ensure
        ENV.delete("TRUSTEDROUTER_API_KEY")
      end

      it "sets authorization header" do
        described_class.new({}).chat(messages: messages)

        expect(WebMock).to have_requested(:post, endpoint)
          .with(headers: { "Authorization" => "Bearer env-key" })
      end
    end
  end

  describe "#chat" do
    it "sends the request to TrustedRouter with its own key" do
      provider = described_class.new(trustedrouter_api_key: "test-key", openrouter_api_key: "other-key")
      response = provider.chat(messages: messages)

      expect(response.content).to eq("Hi there!")
      expect(response.usage.input_tokens).to eq(10)
      expect(WebMock).to have_requested(:post, endpoint)
        .with(headers: { "Authorization" => "Bearer test-key" })
    end

    it "does not send app attribution headers" do
      provider = described_class.new(trustedrouter_api_key: "test-key", app_name: "MyApp", site_url: "https://example.com")
      provider.chat(messages: messages)

      expect(WebMock).to(have_requested(:post, endpoint)
        .with { |req| !req.headers.key?("Http-Referer") && !req.headers.key?("X-Title") })
    end

    it "uses custom model when specified" do
      provider.chat(messages: messages, model: "openai/gpt-6-luna")

      expect(WebMock).to(have_requested(:post, endpoint)
        .with { |req| JSON.parse(req.body)["model"] == "openai/gpt-6-luna" })
    end

    context "with API error" do
      before do
        stub_request(:post, endpoint).to_return(status: 401, body: { "error" => "Invalid API key" }.to_json)
      end

      it "raises ProviderError" do
        expect do
          provider.chat(messages: messages)
        end.to raise_error(Pocketrb::ProviderError, /TrustedRouter API error: Invalid API key/)
      end
    end
  end

  describe "#chat_stream" do
    it "streams from TrustedRouter" do
      stub_request(:post, endpoint)
        .to_return(status: 200, body: "data: #{{ "choices" => [{ "delta" => { "content" => "Hi" } }] }.to_json}\n\ndata: [DONE]\n\n")

      expect(provider.chat_stream(messages: messages).content).to eq("Hi")
    end
  end
end
