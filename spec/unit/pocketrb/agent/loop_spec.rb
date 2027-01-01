# frozen_string_literal: true

require "spec_helper"
require "ruby_llm"

RSpec.describe Pocketrb::Agent::Loop do
  let(:workspace) { Dir.mktmpdir("pocketrb-loop") }
  let(:image_path) { File.join(workspace, "photo.png").tap { |p| File.binwrite(p, "\x89PNG\r\n\x1a\nfake") } }
  let(:provider) { Pocketrb::Providers::Anthropic.new }
  let(:requests) { [] }
  let(:agent) { build_agent(provider: provider) }

  def build_agent(provider: Pocketrb::Providers::Anthropic.new, **)
    described_class.new(
      bus: Pocketrb::Bus::MessageBus.new,
      provider: provider,
      workspace: workspace,
      enable_compaction: false,
      **
    )
  end

  def inbound(content, media: [], metadata: {})
    Pocketrb::Bus::InboundMessage.new(
      channel: :cli, sender_id: "user", chat_id: "chat", content: content, media: media, metadata: metadata
    )
  end

  def script_provider(*responses)
    allow(provider).to receive(:chat) do |messages:, **|
      requests << messages.dup
      response = responses.shift
      raise response if response.is_a?(Exception)

      response
    end
  end

  def history_roles(request)
    request.reject { |m| m.role == Pocketrb::Providers::Role::SYSTEM }.map(&:role)
  end

  def tool_call(id, name, arguments = {})
    Pocketrb::Providers::ToolCall.new(id: id, name: name, arguments: arguments)
  end

  def tool_response(*calls)
    Pocketrb::Providers::LLMResponse.new(content: nil, tool_calls: calls, stop_reason: :tool_use)
  end

  def text_response(content)
    Pocketrb::Providers::LLMResponse.new(content: content)
  end

  def empty_response
    Pocketrb::Providers::LLMResponse.new(content: nil, stop_reason: :end_turn)
  end

  def tool_messages(messages)
    messages.select { |m| m.role == Pocketrb::Providers::Role::TOOL }
  end

  def order_tool
    Class.new(Pocketrb::Tools::Base) do
      def name
        "order"
      end

      def description
        "Returns its n"
      end

      def parameters
        { type: "object", properties: { n: { type: "integer" } }, required: ["n"] }
      end

      def execute(n:)
        "result-#{n}"
      end
    end.new
  end

  before do
    ENV["ANTHROPIC_API_KEY"] = "test-key"
    stub_request(:post, "https://api.anthropic.com/v1/messages")
      .to_return(
        status: 200,
        body: {
          "content" => [{ "type" => "text", "text" => "Got it" }],
          "stop_reason" => "end_turn",
          "usage" => { "input_tokens" => 1, "output_tokens" => 1 },
          "model" => "claude-sonnet-5-5"
        }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
  end

  after do
    ENV.delete("ANTHROPIC_API_KEY")
    FileUtils.rm_rf(workspace)
  end

  describe "#process_message" do
    it "sends an image and a non-image attachment to the provider" do
      media = [
        Pocketrb::Bus::Media.new(type: :image, path: image_path, mime_type: "image/png", filename: "photo.png"),
        Pocketrb::Bus::Media.new(type: :file, path: "/tmp/missing.pdf", mime_type: "application/pdf",
                                 filename: "report.pdf")
      ]

      response = agent.process_message(inbound("What is this?", media: media))

      expect(response.content).to eq("Got it")
      expect(WebMock).to(have_requested(:post, "https://api.anthropic.com/v1/messages").with do |req|
        JSON.parse(req.body)["messages"] == [
          {
            "role" => "user",
            "content" => [
              { "type" => "text", "text" => "What is this?" },
              { "type" => "image",
                "source" => { "type" => "base64", "media_type" => "image/png", "data" => "iVBORw0KGgpmYWtl" } },
              { "type" => "text", "text" => "[Attached: report.pdf (application/pdf)]" }
            ]
          }
        ]
      end)
    end

    it "sends earlier media as text after the session is reloaded from storage" do
      media = [Pocketrb::Bus::Media.new(type: :image, path: image_path, mime_type: "image/png", filename: "photo.png")]
      agent.process_message(inbound("First", media: media))

      build_agent.process_message(inbound("Second"))

      expect(WebMock).to(have_requested(:post, "https://api.anthropic.com/v1/messages").with do |req|
        JSON.parse(req.body)["messages"] == [
          { "role" => "user", "content" => "First\n[Previous image: photo.png]" },
          { "role" => "assistant", "content" => [{ "type" => "text", "text" => "Got it" }] },
          { "role" => "user", "content" => "Second" }
        ]
      end)
    end
  end

  describe "tool execution errors" do
    let(:provider) { instance_double(Pocketrb::Providers::Base) }

    before do
      allow(provider).to receive(:default_model).and_return("test-model")
    end

    def failing_tool(error, message)
      tool = Class.new(Pocketrb::Tools::Base) do
        def name
          "failing"
        end

        def description
          "Fails when executed"
        end
      end.new

      allow(tool).to receive(:execute).and_raise(error, message)
      tool
    end

    def incomplete_tool
      Class.new(Pocketrb::Tools::Base) do
        def name
          "incomplete"
        end

        def description
          "Defines no execute"
        end
      end.new
    end

    def noop_tool
      Class.new(Pocketrb::Tools::Base) do
        def name
          "noop"
        end

        def description
          "Takes no arguments"
        end

        def execute
          "done"
        end
      end.new
    end

    it "returns an error result to the model when a tool raises LoadError" do
      agent.register_tool(failing_tool(LoadError, "cannot load such file -- some_optional_gem_not_installed"))
      script_provider(
        tool_response(tool_call("t1", "failing")),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(["t1"])
      expect(tool_msgs.first.content).to eq(
        "Tool error: Tool execution failed: cannot load such file -- some_optional_gem_not_installed"
      )
    end

    it "returns an error result when a tool does not implement execute" do
      agent.register_tool(incomplete_tool)
      script_provider(
        tool_response(tool_call("t1", "incomplete")),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(["t1"])
      expect(tool_msgs.first.content).to match(/\ATool error: Tool execution failed: .*#execute must be implemented\z/)
    end

    it "publishes a failed tool event and returns the session to idle when a tool raises LoadError" do
      tool_events = []
      state_events = []
      agent.bus.subscribe(:tool) { |event| tool_events << event }
      agent.bus.subscribe(:state) { |event| state_events << event }
      agent.register_tool(failing_tool(LoadError, "boom"))
      script_provider(
        tool_response(tool_call("t1", "failing")),
        text_response("handled")
      )

      agent.process_message(inbound("go"))

      expect(tool_events.size).to eq(1)
      expect(tool_events.first.success?).to be false
      expect(tool_events.first.error).to eq("Tool execution failed: boom")
      expect(tool_events.first.result).to be_nil
      expect(state_events.map { |e| [e.from_state, e.to_state] }).to eq([%i[idle processing], %i[processing idle]])
    end

    it "gives every tool call its own result when the middle call of three fails" do
      agent.register_tool(order_tool)
      agent.register_tool(failing_tool(LoadError, "middle failed"))
      script_provider(
        tool_response(
          tool_call("t1", "order", { "n" => 1 }),
          tool_call("t2", "failing"),
          tool_call("t3", "order", { "n" => 3 })
        ),
        text_response("handled")
      )

      agent.process_message(inbound("go"))

      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(%w[t1 t2 t3])
      expect(tool_msgs.map(&:content)).to eq(
        ["result-1", "Tool error: Tool execution failed: middle failed", "result-3"]
      )
    end

    it "keeps the session history paired for the next turn after a tool failure" do
      agent.register_tool(failing_tool(LoadError, "boom"))
      script_provider(
        tool_response(tool_call("t1", "failing")),
        text_response("first reply"),
        text_response("second reply")
      )

      agent.process_message(inbound("go"))
      response = agent.process_message(inbound("next"))

      expect(response.content).to eq("second reply")
      history = requests.last.reject { |m| m.role == Pocketrb::Providers::Role::SYSTEM }
      expect(history.map(&:role)).to eq(%w[user assistant tool assistant user])
      expect(history[1].tool_calls.map(&:id)).to eq(["t1"])
      expect(history[2].tool_call_id).to eq("t1")
      expect(history[2].content).to eq("Tool error: Tool execution failed: boom")
    end

    it "returns an error result and skips the tool when arguments are invalid JSON" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(tool_call("t1", "order", "{n: 1}")),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(["t1"])
      expect(tool_msgs.first.content).to eq("Tool error: invalid JSON arguments")
    end

    it "returns an error result and skips the tool when arguments parse to a non-object" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(tool_call("t1", "order", "null")),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(["t1"])
      expect(tool_msgs.first.content).to eq("Tool error: arguments must be a JSON object")
    end

    it "runs the valid calls when other calls of the same response have invalid arguments" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(
          tool_call("t1", "order", { "n" => 1 }),
          tool_call("t2", "order", "{n: 2}"),
          tool_call("t3", "order", "[1, 2]")
        ),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:tool_call_id)).to eq(%w[t1 t2 t3])
      expect(tool_msgs.map(&:content)).to eq(
        ["result-1", "Tool error: invalid JSON arguments", "Tool error: arguments must be a JSON object"]
      )
    end

    it "keeps the session history paired for the next turn after invalid arguments" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(tool_call("t1", "order", "null")),
        text_response("first reply"),
        text_response("second reply")
      )

      agent.process_message(inbound("go"))
      response = agent.process_message(inbound("next"))

      expect(response.content).to eq("second reply")
      history = requests.last.reject { |m| m.role == Pocketrb::Providers::Role::SYSTEM }
      expect(history.map(&:role)).to eq(%w[user assistant tool assistant user])
      expect(history[1].tool_calls.first.arguments).to eq({})
      expect(history[2].tool_call_id).to eq("t1")
      expect(history[2].content).to eq("Tool error: arguments must be a JSON object")
    end

    it "runs a tool called with empty string or nil arguments" do
      agent.register_tool(noop_tool)
      script_provider(
        tool_response(tool_call("t1", "noop", ""), tool_call("t2", "noop", nil)),
        text_response("handled")
      )

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("handled")
      tool_msgs = tool_messages(requests.last)
      expect(tool_msgs.map(&:content)).to eq(%w[done done])
    end

    it "lets Interrupt through" do
      agent.register_tool(failing_tool(Interrupt, "user interrupt"))
      script_provider(tool_response(tool_call("t1", "failing")))

      expect { agent.process_message(inbound("go")) }.to raise_error(Interrupt)
    end

    it "lets SystemExit through" do
      agent.register_tool(failing_tool(SystemExit, "exit"))
      script_provider(tool_response(tool_call("t1", "failing")))

      expect { agent.process_message(inbound("go")) }.to raise_error(SystemExit)
    end

    describe "#run" do
      it "handles the next inbound message after a tool failure" do
        agent.register_tool(failing_tool(LoadError, "cannot load such file -- some_optional_gem_not_installed"))
        script_provider(
          tool_response(tool_call("t1", "failing")),
          text_response("first"),
          text_response("second")
        )
        agent.bus.publish_inbound(inbound("one"))
        agent.bus.publish_inbound(inbound("two"))

        contents = []
        Sync do
          task = agent.run
          begin
            contents << agent.bus.consume_outbound.content
            contents << agent.bus.consume_outbound.content
          ensure
            task.stop
          end
        end

        expect(contents).to eq(%w[first second])
      end
    end
  end

  describe "history window" do
    def single_calls(from, to)
      (from..to).map { |i| tool_response(tool_call("t#{i}", "order", { "n" => i })) }
    end

    def fill_and_next
      agent.register_tool(order_tool)
      agent.process_message(inbound("fill"))
      agent.process_message(inbound("next"))
      requests.last.reject { |m| m.role == Pocketrb::Providers::Role::SYSTEM }
    end

    def orphan_results(history)
      call_ids = history.filter_map { |m| m.tool_calls&.map(&:id) }.flatten
      tool_messages(history).reject { |m| call_ids.include?(m.tool_call_id) }
    end

    it "drops the leading orphan result when the cut splits a tool pair" do
      script_provider(*single_calls(1, 26), text_response("done"), text_response("next reply"))

      history = fill_and_next

      expect(orphan_results(history)).to be_empty
      expect(history.first.tool_calls.map(&:id)).to eq(["t3"])
    end

    it "drops all orphan results when the cut splits a parallel call's results" do
      script_provider(
        tool_response(
          tool_call("t1", "order", { "n" => 1 }),
          tool_call("t2", "order", { "n" => 2 }),
          tool_call("t3", "order", { "n" => 3 })
        ),
        *single_calls(4, 27),
        empty_response,
        text_response("next reply")
      )

      history = fill_and_next

      expect(orphan_results(history)).to be_empty
      expect(history.first.tool_calls.map(&:id)).to eq(["t4"])
    end

    it "sends only the current message when the whole window is orphan results" do
      script_provider(
        tool_response(*(1..60).map { |i| tool_call("t#{i}", "order", { "n" => i }) }),
        empty_response,
        text_response("next reply")
      )

      history = fill_and_next

      expect(history.map(&:role)).to eq(["user"])
    end

    it "keeps a window that already starts on a complete tool pair" do
      script_provider(*single_calls(1, 26), empty_response, text_response("next reply"))

      history = fill_and_next

      expect(history.size).to eq(51)
      expect(history.first.tool_calls.map(&:id)).to eq(["t2"])
    end
  end

  describe "provider errors" do
    it "raises and returns the session to idle when the provider fails on the first call" do
      states = []
      agent.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }
      script_provider(Pocketrb::ProviderError.new("provider down"), text_response("second"))

      expect { agent.process_message(inbound("go")) }
        .to raise_error(Pocketrb::ProviderError, "provider down")
      expect(states).to eq([%i[idle processing], %i[processing idle]])

      response = agent.process_message(inbound("next"))

      expect(response.content).to eq("second")
      expect(history_roles(requests.last)).to eq(%w[user user])
      expect(requests.last.none? { |m| m.content.to_s.include?("provider down") }).to be true
    end

    it "keeps the tool pair in the history when the provider fails after a tool result" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(tool_call("t1", "order", { "n" => 1 })),
        Pocketrb::ProviderError.new("provider down"),
        text_response("second")
      )

      expect { agent.process_message(inbound("go")) }.to raise_error(Pocketrb::ProviderError)

      response = agent.process_message(inbound("next"))

      expect(response.content).to eq("second")
      expect(history_roles(requests.last)).to eq(%w[user assistant tool user])
    end

    it "lets Interrupt through and returns the session to idle" do
      states = []
      agent.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }
      script_provider(Interrupt.new)

      expect { agent.process_message(inbound("go")) }.to raise_error(Interrupt)
      expect(states).to eq([%i[idle processing], %i[processing idle]])
    end

    it "publishes one idle event when the turn ends at the iteration limit" do
      limited = build_agent(max_iterations: 2)
      limited.register_tool(order_tool)
      states = []
      limited.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }
      script_provider(
        tool_response(tool_call("t1", "order", { "n" => 1 })),
        tool_response(tool_call("t2", "order", { "n" => 2 }))
      )

      limited.process_message(inbound("go"))

      expect(states).to eq([%i[idle processing], %i[processing idle]])
    end

    it "answers a failed turn with the error reply and serves the next message" do
      allow(Pocketrb.logger).to receive(:error)
      script_provider(
        Pocketrb::ProviderError.new("provider down\nrequest body: sk-secret"),
        text_response("second")
      )
      agent.bus.publish_inbound(inbound("one", metadata: { message_id: "m1" }))
      agent.bus.publish_inbound(inbound("two", metadata: { message_id: "m2" }))

      replies = []
      Sync do
        task = agent.run
        begin
          replies << agent.bus.consume_outbound
          replies << agent.bus.consume_outbound
        ensure
          task.stop
        end
      end

      expect(replies.map(&:content)).to eq(
        ["Sorry, an error occurred while processing your message. Please try again.", "second"]
      )
      expect(replies.map { |r| [r.channel, r.chat_id, r.reply_to] }).to eq(
        [[:cli, "chat", "m1"], [:cli, "chat", "m2"]]
      )
      expect(Pocketrb.logger).to have_received(:error).with(a_string_including("sk-secret"))
      expect(history_roles(requests.last)).to eq(%w[user user])
    end

    it "returns the session to idle when the task is stopped mid-turn" do
      started = Async::Queue.new
      release = Async::Queue.new
      allow(provider).to receive(:chat) do
        started.enqueue(true)
        release.dequeue
        text_response("never")
      end
      states = []
      agent.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }
      agent.bus.publish_inbound(inbound("one"))

      Sync do
        task = agent.run
        started.dequeue
        task.stop
      end

      expect(states).to eq([%i[idle processing], %i[processing idle]])
      expect(agent.bus.pending_outbound?).to be false
    end

    it "keeps the loop running when publishing a reply fails" do
      allow(Pocketrb.logger).to receive(:error)
      script_provider(text_response("first"), text_response("second"))
      allow(agent.bus).to receive(:publish_outbound).and_wrap_original do |original, message|
        raise Pocketrb::Error, "bus down" if message.content == "first"

        original.call(message)
      end
      agent.bus.publish_inbound(inbound("one"))
      agent.bus.publish_inbound(inbound("two"))

      contents = []
      Sync do
        task = agent.run
        begin
          contents << agent.bus.consume_outbound.content
        ensure
          task.stop
        end
      end

      expect(contents).to eq(["second"])
    end
  end

  describe "truncated tool call" do
    def stub_truncated_then_good
      stub_request(:post, "https://api.openai.com/v1/responses")
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            "id" => "resp_1",
            "object" => "response",
            "status" => "incomplete",
            "incomplete_details" => { "reason" => "max_output_tokens" },
            "model" => "gpt-4o",
            "output" => [
              { "type" => "function_call", "id" => "fc_1", "call_id" => "call_1",
                "name" => "read_file", "arguments" => '{"path": "a' }
            ],
            "usage" => { "input_tokens" => 1, "output_tokens" => 1 }
          }.to_json
        )
        .to_return(
          status: 200,
          headers: { "Content-Type" => "application/json" },
          body: {
            "id" => "resp_2",
            "object" => "response",
            "model" => "gpt-4o",
            "output" => [
              { "type" => "message", "role" => "assistant",
                "content" => [{ "type" => "output_text", "text" => "second reply" }] }
            ],
            "usage" => { "input_tokens" => 1, "output_tokens" => 1 }
          }.to_json
        )
    end

    it "raises ToolCallTruncatedError and returns the session to idle" do
      stub_truncated_then_good
      ruby_agent = build_agent(
        provider: Pocketrb::Providers::RubyLLMProvider.new(openai_api_key: "test-key"),
        model: "gpt-4o"
      )
      states = []
      ruby_agent.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }

      expect { ruby_agent.process_message(inbound("go")) }.to raise_error(RubyLLM::ToolCallTruncatedError)

      expect(states).to eq([%i[idle processing], %i[processing idle]])
    end

    it "answers a truncated tool call with the error reply and serves the next message" do
      stub_truncated_then_good
      ruby_agent = build_agent(
        provider: Pocketrb::Providers::RubyLLMProvider.new(openai_api_key: "test-key"),
        model: "gpt-4o"
      )
      allow(Pocketrb.logger).to receive(:error)
      ruby_agent.bus.publish_inbound(inbound("one"))
      ruby_agent.bus.publish_inbound(inbound("two"))

      contents = []
      Sync do
        task = ruby_agent.run
        begin
          contents << ruby_agent.bus.consume_outbound.content
          contents << ruby_agent.bus.consume_outbound.content
        ensure
          task.stop
        end
      end

      expect(contents).to eq(
        ["Sorry, an error occurred while processing your message. Please try again.", "second reply"]
      )
    end
  end

  describe "empty final answer" do
    let(:provider) { instance_double(Pocketrb::Providers::Base) }

    before do
      allow(provider).to receive(:default_model).and_return("test-model")
    end

    it "does not store an empty final answer after a tool call" do
      agent.register_tool(order_tool)
      script_provider(
        tool_response(tool_call("t1", "order", { "n" => 1 })),
        empty_response,
        text_response("second")
      )

      response = agent.process_message(inbound("go"))
      expect(response.content).to eq("")

      agent.process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user assistant tool user])
      expect(tool_messages(requests.last).map(&:content)).to eq(["result-1"])
    end

    it "does not store an empty final answer that follows a user turn directly" do
      script_provider(empty_response, text_response("second"))

      response = agent.process_message(inbound("go"))
      expect(response.content).to eq("")

      agent.process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user user])
    end

    it "does not store a final answer whose content is an empty string" do
      script_provider(text_response(""), text_response("second"))

      agent.process_message(inbound("go"))
      agent.process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user user])
    end

    it "does not store a final answer whose content is whitespace" do
      script_provider(text_response("\n\n"), text_response("second"))

      response = agent.process_message(inbound("go"))
      expect(response.content).to eq("\n\n")

      agent.process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user user])
    end

    it "returns and stores a final answer with invalid UTF-8 bytes" do
      broken = "price 5 \xE2\x82"
      script_provider(text_response(broken), text_response("second"))

      response = agent.process_message(inbound("go"))
      expect(response.content.bytes).to eq(broken.bytes)

      agent.process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user assistant user])
      assistant_turn = requests.last.find { |m| m.role == Pocketrb::Providers::Role::ASSISTANT }
      expect(assistant_turn.content.bytes).to eq(broken.bytes)
    end

    it "replies with an empty message and returns the session to idle" do
      states = []
      agent.bus.subscribe(:state) { |event| states << [event.from_state, event.to_state] }
      script_provider(empty_response)

      response = agent.process_message(inbound("go"))

      expect(response.content).to eq("")
      expect(states).to eq([%i[idle processing], %i[processing idle]])
    end

    it "keeps the stored session free of the empty turn after a reload" do
      script_provider(empty_response, text_response("second"))
      agent.process_message(inbound("go"))

      build_agent(provider: provider).process_message(inbound("next"))

      expect(history_roles(requests.last)).to eq(%w[user user])
    end
  end
end
