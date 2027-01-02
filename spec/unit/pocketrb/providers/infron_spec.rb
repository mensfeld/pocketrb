# frozen_string_literal: true

RSpec.describe Pocketrb::Providers::Infron do
  let(:provider) { described_class.new(infron_api_key: "infron-test", openrouter_api_key: "unrelated") }
  let(:endpoint) { "https://llm.onerouter.pro/v1/chat/completions" }
  let(:messages) { [Pocketrb::Providers::Message.user("Hello")] }
  let(:reply) do
    {
      choices: [{ message: { role: "assistant", content: "Hello back" }, finish_reason: "stop" }],
      usage: { prompt_tokens: 12, completion_tokens: 3 },
      model: "openai/gpt-4o-mini"
    }.to_json
  end

  describe "#available_models" do
    let(:catalog) { "https://llm.onerouter.pro/v1/models" }

    it "keeps distinct chat IDs and uses an unauthenticated request" do
      chat = { id: "openai/gpt-4o-mini", category_type: "LLM", supported_endpoint_types: %w[responses openai] }
      entries = [
        chat, nil, chat, chat.merge(id: ""), chat.merge(id: "retired", deprecated: true),
        chat.merge(id: "listed", is_display_only: true), chat.merge(id: "video", category_type: "Text to Video"),
        chat.merge(id: "other", supported_endpoint_types: ["responses"]), chat.merge(id: "malformed", supported_endpoint_types: "openai")
      ]
      stub_request(:get, catalog).to_return(body: { data: entries }.to_json)

      expect(provider.available_models).to eq(["openai/gpt-4o-mini"])
      expect(WebMock).to(have_requested(:get, catalog).with { |req| !req.headers.key?("Authorization") })
    end

    it "reports HTTP errors" do
      stub_request(:get, catalog).to_return(status: 503)
      expect { provider.available_models }.to raise_error(Pocketrb::ProviderError, /Infron model list error: HTTP 503/)
    end

    it "reports malformed JSON" do
      stub_request(:get, catalog).to_return(body: "<html>")
      expect { provider.available_models }.to raise_error(Pocketrb::ProviderError, /Infron model list error/)
    end

    it "rejects a malformed data array" do
      stub_request(:get, catalog).to_return(body: '{"data":{}}')
      expect { provider.available_models }.to raise_error(Pocketrb::ProviderError, /expected a data array/)
    end
  end

  describe "credentials" do
    it "does not substitute a key for another service" do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with("INFRON_API_KEY", nil).and_return(nil)
      expect { described_class.new(openrouter_api_key: "other") }.to raise_error(Pocketrb::ConfigurationError, /infron_api_key/)
    end

    it "rejects a blank key" do
      expect { described_class.new(infron_api_key: " ") }.to raise_error(Pocketrb::ConfigurationError, /infron_api_key/)
    end

    it "reads the Infron key from the environment" do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with("INFRON_API_KEY", nil).and_return("env-test")
      stub_request(:post, endpoint).with(headers: { "Authorization" => "Bearer env-test" }).to_return(body: reply)

      expect(described_class.new({}).chat(messages: messages).content).to eq("Hello back")
    end
  end

  describe "#chat" do
    it "uses the Infron endpoint, credential and model without attribution headers" do
      stub_request(:post, endpoint).to_return(body: reply)
      result = provider.chat(messages: messages)

      expect(provider.name).to eq(:infron)
      expect(result.usage.input_tokens).to eq(12)
      expect(WebMock).to(have_requested(:post, endpoint).with do |req|
        req.headers["Authorization"] == "Bearer infron-test" &&
          !req.headers.key?("Http-Referer") && !req.headers.key?("X-Title") &&
          JSON.parse(req.body)["model"] == "openai/gpt-4o-mini"
      end)
    end

    it "forwards a specified model and tool definitions unchanged" do
      tools = [{ type: "function", function: { name: "weather" } }]
      stub_request(:post, endpoint).to_return(body: reply)
      provider.chat(messages: messages, tools: tools, model: "openai/gpt-5-mini")

      expect(WebMock).to(have_requested(:post, endpoint).with do |req|
        body = JSON.parse(req.body, symbolize_names: true)
        body[:model] == "openai/gpt-5-mini" && body[:tools] == tools
      end)
    end

    it "labels errors with the provider name" do
      stub_request(:post, endpoint).to_return(status: 401, body: '{"error":"denied"}')
      expect { provider.chat(messages: messages) }.to raise_error(Pocketrb::ProviderError, /Infron API error: denied/)
    end
  end

  describe "#chat_stream" do
    it "handles streaming completion chunks" do
      chunk = { choices: [{ delta: { content: "Hi" } }] }.to_json
      stub_request(:post, endpoint).to_return(body: "data: #{chunk}\n\ndata: [DONE]\n\n")

      expect(provider.chat_stream(messages: messages).content).to eq("Hi")
    end
  end
end
