# frozen_string_literal: true

RSpec.describe Pocketrb::CLI::Chat do
  let(:workspace) { Dir.mktmpdir }
  let(:provider) { instance_double(Pocketrb::Providers::Base, context_window: 200_000) }

  def run_chat
    Pocketrb::CLI.start(["chat", "--workspace", workspace])
  end

  before do
    allow(Dir).to receive(:home).and_return(workspace)
    allow(Pocketrb::Providers::Registry).to receive(:get).and_return(provider)
    allow(provider).to receive(:default_model).and_return("test-model")
  end

  after do
    FileUtils.rm_rf(workspace)
  end

  describe "#call" do
    it "uses the Infron provider default instead of the global model" do
      allow($stdin).to receive(:gets).and_return("exit\n")
      expect { Pocketrb::CLI.start(["chat", "--workspace", workspace, "--provider", "infron"]) }
        .to output(/Pocketrb Chat - test-model/).to_stdout
    end

    it "preserves the selected Infron model" do
      allow($stdin).to receive(:gets).and_return("exit\n")
      expect { Pocketrb::CLI.start(["chat", "--workspace", workspace, "--provider", "infron", "--model", "openai/gpt-5-mini"]) }
        .to output(%r{Pocketrb Chat - openai/gpt-5-mini}).to_stdout
    end

    it "prints one error line and keeps the session running" do
      calls = 0
      allow(provider).to receive(:chat) do
        calls += 1
        raise Pocketrb::ProviderError, "provider down\nrequest body: sk-secret" if calls == 1

        Pocketrb::Providers::LLMResponse.new(content: "second")
      end
      allow($stdin).to receive(:gets).and_return("one\n", "two\n", "exit\n")

      expect { run_chat }
        .to output("Error: provider down\n").to_stderr
        .and output(/second[\s\S]*Goodbye!/).to_stdout
    end

    it "prints the first non-blank line of a multi-line error" do
      allow(provider).to receive(:chat).and_raise(Pocketrb::ProviderError, "\n  second line\nthird line")
      allow($stdin).to receive(:gets).and_return("one\n", "exit\n")

      expect { run_chat }.to output("Error: second line\n").to_stderr
    end

    it "prints the error class name when the message is blank" do
      allow(provider).to receive(:chat).and_raise(Pocketrb::ProviderError, "   ")
      allow($stdin).to receive(:gets).and_return("one\n", "exit\n")

      expect { run_chat }.to output("Error: Pocketrb::ProviderError\n").to_stderr
    end

    it "prints a scrubbed error line and logs the full message" do
      allow(Pocketrb.logger).to receive(:debug)
      allow(provider).to receive(:chat).and_raise(Pocketrb::ProviderError, "price \xE2\x82\nrequest id 42")
      allow($stdin).to receive(:gets).and_return("one\n", "exit\n")

      expect { run_chat }.to output("Error: price \uFFFD\n").to_stderr
      expect(Pocketrb.logger).to have_received(:debug)
        .with(a_string_starting_with("Chat turn failed").and(a_string_including("request id 42")))
    end

    it "stops the spinner before printing the error" do
      spinner = instance_double(TTY::Spinner)
      stderr_at_stop = nil
      allow(spinner).to receive(:auto_spin)
      allow(spinner).to receive(:stop) { stderr_at_stop = $stderr.string.dup }
      allow(TTY::Spinner).to receive(:new).and_return(spinner)
      allow(provider).to receive(:chat).and_raise(Pocketrb::ProviderError, "boom")
      allow($stdin).to receive(:gets).and_return("one\n", "exit\n")

      expect { run_chat }.to output("Error: boom\n").to_stderr
      expect(stderr_at_stop).to eq("")
    end

    it "stops the spinner and lets Interrupt through" do
      spinner = instance_double(TTY::Spinner)
      stopped = false
      allow(spinner).to receive(:auto_spin)
      allow(spinner).to receive(:stop) { stopped = true }
      allow(TTY::Spinner).to receive(:new).and_return(spinner)
      allow(provider).to receive(:chat).and_raise(Interrupt)
      allow($stdin).to receive(:gets).and_return("one\n", "exit\n")

      expect { run_chat }.to raise_error(Interrupt)
      expect(stopped).to be true
    end
  end
end
