# frozen_string_literal: true

require "thor"

module Pocketrb
  # Command-line interface
  class CLI < Thor
    include Thor::Actions

    class << self
      # Configures Thor to exit with error status on command failure
      # @return [Boolean] true to exit on failure
      def exit_on_failure?
        true
      end

      # Runs the CLI, printing configuration errors without a backtrace
      # @param given_args [Array<String>] command-line arguments
      # @param config [Hash] Thor configuration
      # @return [void]
      def start(given_args = ARGV, config = {})
        super
      rescue ConfigurationError => e
        Thor::Base.shell.new.error("Error: #{e.message}")
        exit 1
      end
    end

    # Global options available to all commands
    class_option :workspace, type: :string, aliases: "-w",
                             desc: "Workspace directory for file access (default: current directory)"
    class_option :memory_dir, type: :string, aliases: "-M",
                              desc: "Memory/persona directory (default: same as workspace)"
    class_option :verbose, type: :boolean, aliases: "-v",
                           desc: "Enable verbose output"
    class_option :quiet, type: :boolean, aliases: "-q",
                         desc: "Suppress non-essential output"

    # Register subcommands
    desc "config SUBCOMMAND", "Manage configuration"
    subcommand "config", CLI::Config

    desc "cron SUBCOMMAND", "Manage scheduled jobs"
    subcommand "cron", CLI::Cron

    # Register individual commands by delegating to their classes
    desc "version", "Show version"
    # Displays the current Pocketrb version
    # @return [void]
    def version
      invoke CLI::Version, :call, [], options
    end

    desc "skills", "List available skills"
    # Lists available skills from the workspace
    # @return [void]
    def skills
      invoke CLI::Skills, :call, [], options
    end

    desc "plans", "List active plans"
    # Lists all active execution plans
    # @return [void]
    def plans
      invoke CLI::Plans, :call, [], options
    end

    desc "init", "Initialize a new Pocketrb workspace"
    # Initializes a new Pocketrb workspace with configuration
    # @return [void]
    def init
      invoke CLI::Init, :call, [], options
    end

    desc "chat", "Interactive chat mode (single session)"
    option :model, type: :string, aliases: "-m", desc: "Model to use"
    option :provider, type: :string, aliases: "-p", desc: "LLM provider"
    option :system_prompt, type: :string, aliases: "-s", desc: "Custom system prompt"
    # Starts an interactive chat session
    # @return [void]
    def chat
      invoke CLI::Chat, :call, [], options
    end

    desc "start", "Start the agent in continuous mode"
    option :model, type: :string, aliases: "-m", desc: "Model to use"
    option :provider, type: :string, aliases: "-p", desc: "LLM provider (anthropic, openrouter, trustedrouter, martllm, openai_compatible, ruby_llm, claude_cli)"
    option :channel, type: :string, aliases: "-c", default: "cli", desc: "Channel to connect to"
    # Starts the agent in continuous mode with CLI channel
    # @return [void]
    def start
      invoke CLI::Start, :call, [], options
    end

    desc "telegram", "Run as a Telegram bot"
    option :model, type: :string, aliases: "-m", desc: "Model to use"
    option :provider, type: :string, aliases: "-p", desc: "LLM provider"
    option :token, type: :string, aliases: "-t", desc: "Telegram bot token (or TELEGRAM_BOT_TOKEN env)"
    option :allowed_users, type: :array, aliases: "-u", desc: "Allowed usernames or user IDs"
    option :enable_cron, type: :boolean, default: true, desc: "Enable cron/scheduling service"
    option :autonomous, type: :boolean, default: false, desc: "Skip permission prompts (for sandboxed environments)"
    # Runs the agent as a Telegram bot
    # @return [void]
    def telegram
      invoke CLI::Telegram, :call, [], options
    end

    desc "whatsapp", "Run as a WhatsApp bot (requires Node.js bridge)"
    option :model, type: :string, aliases: "-m", desc: "Model to use"
    option :provider, type: :string, aliases: "-p", desc: "LLM provider"
    option :bridge_url, type: :string, default: "ws://localhost:3001", desc: "WhatsApp bridge WebSocket URL"
    option :allowed_users, type: :array, aliases: "-u", desc: "Allowed phone numbers"
    # Runs the agent as a WhatsApp bot
    # @return [void]
    def whatsapp
      invoke CLI::WhatsApp, :call, [], options
    end

    desc "gateway", "Start the gateway with all services"
    option :model, type: :string, aliases: "-m", desc: "Model to use"
    option :provider, type: :string, aliases: "-p", desc: "LLM provider"
    option :telegram_token, type: :string, desc: "Telegram bot token"
    option :telegram_users, type: :array, desc: "Allowed Telegram users"
    option :whatsapp_bridge, type: :string, desc: "WhatsApp bridge URL (default: ws://localhost:3001)"
    option :whatsapp_users, type: :array, desc: "Allowed WhatsApp numbers"
    option :heartbeat_interval, type: :numeric, default: 1800, desc: "Heartbeat interval in seconds"
    option :enable_cron, type: :boolean, default: true, desc: "Enable cron service"
    option :enable_heartbeat, type: :boolean, default: true, desc: "Enable heartbeat service"
    option :autonomous, type: :boolean, default: false, desc: "Skip permission prompts (for sandboxed environments)"
    # Starts the gateway with all configured services
    # @return [void]
    def gateway
      invoke CLI::Gateway, :call, [], options
    end
  end
end
