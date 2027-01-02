# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Enhancement: Add the `infron` provider with separate credentials and chat model discovery from the public [Infron catalog](https://llm.onerouter.pro/v1/models).
- Enhancement: Add `trustedrouter` provider for the [TrustedRouter](https://trustedrouter.com/) gateway, configured with `trustedrouter_api_key` or `TRUSTEDROUTER_API_KEY`

### Removed

- Maintenance: Remove the `ANTHROPIC_OAUTH_TOKEN` (`anthropic_oauth_token`) authentication from the `anthropic` provider and the `claude_max_proxy` provider. Anthropic's terms do not permit third-party apps to route requests through Claude subscription (Free, Pro, Max) credentials. The `anthropic` provider now requires `ANTHROPIC_API_KEY`; for subscription use, use the `claude_cli` provider, which runs the official `claude` binary

### Fixed

- Fix: `RubyLLMProvider#chat` returns the provider's tool call ID (for example `toolu_...`) instead of RubyLLM's internal UUID, which ruby_llm 2.2 assigns to `ToolCall#id`. Requires `ruby_llm` 2.2 or later
- Fix: CLI commands print a configuration error (an unknown provider, a missing API key) as `Error: <message>` on stderr and exit with status 1, instead of a Ruby backtrace
- Fix: `Providers::Anthropic#chat(thinking: true)` sends adaptive thinking (`thinking: { type: "adaptive" }`) instead of `type: "enabled"` with `budget_tokens`, which Claude Opus 4.7 and later and all Claude 5 models reject with HTTP 400. `thinking: true` now needs a model with adaptive thinking (Claude 4.6 and later): Claude 4.5 and earlier models return HTTP 400 with it
- Fix: `pocketrb gateway` runs its channels at the same time, so WhatsApp, cron and heartbeat start when Telegram is enabled, and a failing channel is logged without stopping the others. Each channel consumes its own outbound messages (`MessageBus#consume_outbound(channel)`), so replies reach WhatsApp while Telegram runs; a reply for a channel that is not running (or any reply when no channel runs) is dropped with a warning. Without `--whatsapp-bridge` and without the `websocket-client-simple` gem, it skips WhatsApp with a warning instead of exiting; an explicit `--whatsapp-bridge` still raises `Pocketrb::MissingDependencyError`
- Fix: The agent loop sends a message's media to the provider instead of raising `NoMethodError` (`image?` on a Hash), sends the current message once instead of twice, and keeps the text of earlier media messages after a session is reloaded from storage
- Fix: `pocketrb start --provider` help lists all providers instead of only `anthropic` and `openrouter`
- Fix: The `openrouter` and `openai_compatible` providers send user attachments as chat completions content parts instead of raw `media` blocks, which the API rejected: JPEG, PNG, GIF and WebP images as `image_url`, PDFs as `file`, and audio as `input_audio`. Other attachments, audio with no known format, and files that cannot be read are sent as an `[attachment: <name>]` text part
- Fix: Earlier audio, video and file attachments in the conversation history are labeled by their type (`[Previous audio: voice.ogg]`, `[Previous file: doc.pdf]`) instead of all as `[Previous image: ...]`
- Fix: A tool that raises a `LoadError` (for example a missing optional gem), `NotImplementedError` or another `ScriptError` returns an error to the model instead of stopping the agent loop and leaving the conversation unusable. `Tools::Registry#execute` raises `Pocketrb::ToolError` for these
- Fix: A tool call whose arguments are invalid JSON or a JSON value that is not an object (`null`, an array, a string, a number or a boolean) returns an error to the model (`invalid JSON arguments` / `arguments must be a JSON object`) instead of running the tool with empty arguments or aborting the turn with no reply; the tool does not run and the turn continues. A call whose arguments are missing now runs the tool with empty arguments instead of aborting the turn. The `ruby_llm` provider reports the same errors, except `null` and `[]` arguments, which ruby_llm hands over as `{}` and still run the tool with empty arguments, and arguments cut off at the output token limit, which ruby_llm rejects before pocketrb sees them so the turn still ends there, with an error reply
- Fix: A final answer with no text (empty or whitespace-only) is no longer stored in the session, and the `anthropic` provider omits blank assistant text from its requests, dropping the turn when nothing else is left. The Anthropic API rejects a non-final assistant turn whose text is empty or whitespace, so every later request in a session that ended a turn without text failed, including sessions saved earlier
- Fix: Conversation history that is cut to the most recent messages no longer starts with a tool result whose tool call was cut off, which providers reject (seen with context compaction turned off)
- Fix: When a provider request fails during a turn, the user gets a short error reply instead of silence, `pocketrb chat` prints `Error: <message>` and keeps running, and the session state returns to `idle`

## [0.3.0] - 2026-11-10

### Changed

- Enhancement: Add `openai_compatible` provider for any OpenAI chat completions server (vLLM, llama.cpp, llamafile, LM Studio, Ollama), configured with `openai_compatible_base_url` and an optional `openai_compatible_api_key`
- Enhancement: Add Ruby warning category opt-in to test helpers
- Maintenance: Add `fugit` as a runtime dependency, so cron expressions work without installing it separately
- Maintenance: Require Ruby 4.0+ (`required_ruby_version` was `>= 3.2.0`; Ruby 3.2 is EOL and CI tests only Ruby 4.0)
- Maintenance: Document `@return [Boolean]` on predicate methods to satisfy yard-lint 1.13.0
- Maintenance: Remove unused runtime dependencies `anthropic`, `pastel`, `tty-markdown` and `tty-prompt`, allow `json` 3.x (`web_fetch` converts a body without a charset to UTF-8, and tool-call arguments with a duplicate key keep the last value, as on json 2.x) and drop the duplicate `playwright-ruby-client` entry from the `Gemfile`
- Maintenance: Remove the leftover `README_ANALYSIS.md`, the placeholder WhatsApp bridge link from the README and list all providers under `chat --provider`

### Fixed

- Fix: `pocketrb whatsapp` without the `websocket-client-simple` gem raises `Pocketrb::MissingDependencyError` (a `LoadError`) that says to add the gem, instead of a bare `LoadError` (#14)
- Fix: Cron jobs with a cron expression run on that schedule instead of every minute when `fugit` was not installed
- Fix: `web_fetch` replaces invalid bytes in the response body, so such a page no longer fails with `invalid byte sequence` (declared charset) or raises `JSON::GeneratorError` in the next provider request (no charset)
- Fix: `Providers::OpenRouter#chat_stream` no longer raises `FrozenError` on the first streamed chunk
- Fix: `InboundMessage#has_media?` returns `false` instead of `nil` when media is `nil`
- Fix: Replace retired default models with `claude-sonnet-5-5` (Anthropic, config) and `anthropic/claude-sonnet-5.5` (OpenRouter)
- Fix: `Providers::Anthropic` does not send `temperature` to models that reject it (Opus 4.7+, Sonnet 5+, Haiku 5+, Fable and Mythos, dated IDs included)
- Fix: `Providers::Anthropic::MODELS` lists `claude-opus-5-5`, `claude-sonnet-5-5` and `claude-haiku-5-5` with their 1M context window, so compaction no longer triggers at 200K
- Fix: `Providers::RubyLLMProvider` no longer crashes on every call: rewritten on `ruby_llm` 2.x (dependency now `~> 2.0`), sends the whole history (assistant and tool messages included) in one request per turn, passes tool definitions, returns tool calls to the agent loop and streams through `chat_stream`
- Fix: `ClaudeCLI` model aliases report current model IDs; OpenRouter popular models drop IDs OpenRouter no longer serves

## [0.2.0] - 2026-03-30

### Added

- Rolling summaries in context compaction — prior summary is preserved and incorporated into new summaries across compaction cycles, preventing progressive context loss
- Pressure-based compaction thresholds — compaction triggers when estimated tokens exceed a configurable percentage of the model's context window (`context_pressure`, default 70%)
- Background (non-blocking) compaction via `schedule_compaction` with mutex-based thread safety and `wait_for_compaction` for clean shutdown
- Compaction callbacks (`on_compact`) — fires after successful compaction with summary text and compacted message count
- Separate compaction model configuration (`compaction_model` config key, `POCKETRB_COMPACTION_MODEL` env var) to use a cheaper/faster model for summaries
- `context_pressure` configuration (`compaction_pressure` config key, `POCKETRB_COMPACTION_PRESSURE` env var)
- `Providers::Base#context_window` method (default 200K); `Providers::Anthropic` overrides using MODELS hash

## [0.1.0] - 2026-02-04

### Added

- Initial release
- Core infrastructure with MessageBus for async message passing
- Multi-LLM provider support (Anthropic API, Anthropic OAuth/Max, OpenRouter, RubyLLM, ClaudeCLI)
- Agent loop with tool execution and iteration handling
- Session management with JSONL persistence
- Context compaction for long conversations (40 messages / 50K tokens threshold)
- Core tools: read_file, write_file, edit_file, list_dir, exec, web_search, web_fetch, think, plan
- Simple JSON-based memory system with keyword matching (no external dependencies)
- Memory tool for storing/recalling facts, preferences, and context
- Multi-channel support: CLI, Telegram, WhatsApp (via bridge)
- Skills system with SKILL.md files and runtime creation
- Built-in skills: proactive, reflection
- Planning system for complex multi-step tasks
- Cron service for scheduled tasks
- Job queue for long-running background commands
- Vision support for image analysis (Claude providers)
- Browser automation tools (Playwright integration)
- File sending capabilities (Telegram)
- CLI commands: chat, telegram, whatsapp, gateway, config, skills, cron, jobs
- Configuration management with workspace and global configs
- Persona support (separate memory from workspace)
