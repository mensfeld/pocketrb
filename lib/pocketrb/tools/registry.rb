# frozen_string_literal: true

module Pocketrb
  module Tools
    # Registry for managing available tools
    class Registry
      attr_reader :context

      # Initialize tools registry
      # @param context [Hash] Context to pass to tool instances (defaults to empty hash)
      def initialize(context = {})
        @tools = {}
        @context = context
      end

      # Register a tool instance
      # @param tool [Base] Tool instance
      def register(tool)
        raise ArgumentError, "Tool must inherit from Tools::Base" unless tool.is_a?(Base)

        @tools[tool.name] = tool
        Pocketrb.logger.debug("Registered tool: #{tool.name}")
      end

      # Register a tool class (will be instantiated with context)
      # @param klass [Class] Tool class
      def register_class(klass)
        tool = klass.new(@context)
        register(tool)
      end

      # Unregister a tool
      # @param name [String] Tool name
      def unregister(name)
        @tools.delete(name)
      end

      # Get a tool by name
      # @param name [String] Tool name
      # @return [Base, nil]
      def get(name)
        @tools[name]
      end

      # Check if a tool exists
      # @param name [String] Tool name
      # @return [Boolean]
      def exists?(name)
        @tools.key?(name)
      end

      # Get all tool names
      # @return [Array<String>]
      def names
        @tools.keys
      end

      # Get all available tool definitions (for LLM)
      # @param filter_unavailable [Boolean] Exclude unavailable tools
      # @return [Array<Hash>]
      def definitions(filter_unavailable: true)
        tools = filter_unavailable ? available_tools : @tools.values
        tools.map(&:to_definition)
      end

      # Get Anthropic-format definitions
      # @param filter_unavailable [Boolean] Exclude unavailable tools (defaults to true)
      # @return [Array<Hash>] Tool definitions in Anthropic format
      def anthropic_definitions(filter_unavailable: true)
        tools = filter_unavailable ? available_tools : @tools.values
        tools.map(&:to_anthropic_definition)
      end

      # Execute a tool
      # @param name [String] Tool name
      # @param arguments [Hash] Tool arguments
      # @return [String] Result
      # @raise [ToolError] if the tool is unknown, unavailable, or raised a StandardError or ScriptError
      def execute(name, arguments)
        tool = get(name)
        raise ToolError, "Unknown tool: #{name}" unless tool
        raise ToolError, "Tool #{name} is not available" unless tool.available?

        start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        begin
          # Convert string keys to symbols and filter to known parameters
          args = arguments.transform_keys(&:to_sym)
          args = filter_arguments(tool, args)
          result = tool.execute(**args)

          duration = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time) * 1000).to_i
          Pocketrb.logger.debug("Tool #{name} executed in #{duration}ms")

          result
        rescue StandardError, ScriptError => e
          Pocketrb.logger.error("Tool #{name} failed: #{e.message}")
          raise ToolError, "Tool execution failed: #{e.message}"
        end
      end

      # Get only available tools
      # @return [Array<Base>]
      def available_tools
        @tools.values.select(&:available?)
      end

      # Number of registered tools
      # @return [Integer]
      def size
        @tools.size
      end

      # Clear all tools
      def clear!
        @tools.clear
      end

      # Update context for all tools
      # @param new_context [Hash] New context values to merge
      # @return [void]
      def update_context(new_context)
        @context = @context.merge(new_context)
        @tools.each_value { |tool| tool.instance_variable_set(:@context, @context) }
      end

      # Register default core tools
      def register_defaults!
        [
          ReadFile,
          WriteFile,
          EditFile,
          ListDir,
          Exec,
          Jobs,
          Cron,
          WebSearch,
          WebFetch,
          Think,
          Message,
          SendFile,
          BrowserAdvanced,
          Memory
        ].each { |klass| register_class(klass) }
      end

      private

      # Filter arguments to only include those defined in tool's parameter schema.
      # This prevents LLM from passing unexpected arguments like 'description'.
      # @param tool [Base] tool instance with parameter schema
      # @param args [Hash] raw arguments from LLM
      # @return [Hash] filtered arguments matching the schema
      def filter_arguments(tool, args)
        schema = tool.parameters
        return args unless schema.is_a?(Hash) && schema[:properties]

        allowed_keys = schema[:properties].keys.map(&:to_sym)
        filtered = args.slice(*allowed_keys)

        # Log filtered out keys for debugging
        removed = args.keys - filtered.keys
        Pocketrb.logger.debug("Filtered out unknown arguments for #{tool.name}: #{removed.join(", ")}") if removed.any?

        filtered
      end
    end
  end
end
