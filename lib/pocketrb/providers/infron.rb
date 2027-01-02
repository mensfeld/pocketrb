# frozen_string_literal: true

module Pocketrb
  module Providers
    # Chat completions through Infron, using vendor-prefixed model IDs.
    class Infron < OpenRouter
      # Infron's OpenAI-compatible endpoint.
      API_URL = "https://llm.onerouter.pro/v1"

      # Provider identifier.
      # @return [Symbol]
      def name
        :infron
      end

      # Default chat model.
      # @return [String]
      def default_model
        "openai/gpt-4o-mini"
      end

      # List chat models from the public catalog without sending credentials.
      # @return [Array<String>] model IDs with their vendor prefixes
      # @raise [ProviderError] if the catalog cannot be read
      def available_models
        response = Faraday.get("#{API_URL}/models")
        raise ProviderError, "#{api_label} model list error: HTTP #{response.status}" unless response.success?

        catalog = JSON.parse(response.body)
        unless catalog.is_a?(Hash) && catalog["data"].is_a?(Array)
          raise ProviderError, "#{api_label} model list error: expected a data array"
        end

        catalog["data"].filter_map { |entry| chat_model_id(entry) }.uniq
      rescue Faraday::Error, JSON::ParserError
        raise ProviderError, "#{api_label} model list error: could not read catalog"
      end

      protected

      # Ensure chat requests have an Infron key.
      # @return [void]
      # @raise [ConfigurationError] when no key is configured
      def validate_config!
        return unless api_key(:infron_api_key).to_s.strip.empty?

        raise ConfigurationError, "infron_api_key is required for #{self.class.name}"
      end

      private

      # The catalog also contains media and embedding models with OpenAI endpoints.
      # @param entry [Object] a catalog record
      # @return [String, nil] the ID of a usable chat model
      def chat_model_id(entry)
        return unless entry.is_a?(Hash) && entry["category_type"] == "LLM"
        return if entry["deprecated"] || entry["is_display_only"]

        endpoints = entry["supported_endpoint_types"]
        return unless endpoints.is_a?(Array) && endpoints.include?("openai")

        id = entry["id"]
        id if id.is_a?(String) && !id.strip.empty?
      end

      # Label for provider errors.
      # @return [String]
      def api_label
        "Infron"
      end

      # Use only the Infron credential, without OpenRouter attribution headers.
      # @return [Faraday::Connection]
      def client
        @client ||= Faraday.new(url: API_URL) do |f|
          f.headers["Content-Type"] = "application/json"
          f.headers["Authorization"] = "Bearer #{api_key(:infron_api_key)}"
          f.adapter Faraday.default_adapter
        end
      end
    end
  end
end
