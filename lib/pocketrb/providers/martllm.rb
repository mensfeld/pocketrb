# frozen_string_literal: true

module Pocketrb
  module Providers
    # MartLLM API provider for multi-model access through its OpenAI-compatible gateway
    class MartLLM < OpenRouter
      # MartLLM API base URL
      API_URL = "https://api.martllm.com/v1"

      # Provider name
      # @return [Symbol]
      def name
        :martllm
      end

      # Default model (MartLLM sells no Claude models; this one takes tool calls)
      # @return [String]
      def default_model
        "deepseek/deepseek-v4-flash"
      end

      # Available chat models, read from the public model list (no API key is sent)
      # @return [Array<String>] model IDs
      # @raise [ProviderError] if the list cannot be read
      def available_models
        response = Faraday.get("#{API_URL}/models")
        raise ProviderError, "#{api_label} model list error: HTTP #{response.status}" unless response.success?

        models = JSON.parse(response.body)["data"]
        Array(models).filter_map { |model| model["id"] if model.is_a?(Hash) }
      rescue Faraday::Error, JSON::ParserError => e
        raise ProviderError, "#{api_label} model list error: #{e.message}"
      end

      protected

      # Validate that a MartLLM API key is configured
      # @return [void]
      # @raise [ConfigurationError] if API key is missing
      def validate_config!
        require_api_key!(:martllm_api_key)
      end

      private

      # Provider label used in error messages
      # @return [String]
      def api_label
        "MartLLM"
      end

      # Build Faraday HTTP client with the MartLLM key and no app attribution headers
      # @return [Faraday::Connection]
      def client
        @client ||= Faraday.new(url: API_URL) do |f|
          f.headers["Content-Type"] = "application/json"
          f.headers["Authorization"] = "Bearer #{api_key(:martllm_api_key)}"
          f.adapter Faraday.default_adapter
        end
      end
    end
  end
end
