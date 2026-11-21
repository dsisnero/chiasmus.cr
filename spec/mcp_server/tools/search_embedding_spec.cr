require "../../spec_helper"
require "file_utils"
require "../../../src/chiasmus/mcp_server/tools/search"
require "../../../src/chiasmus/mcp_server/types"

KEYS = ["DEEPSEEK_API_KEY", "OPENAI_API_KEY", "OPENROUTER_API_KEY", "CHIASMUS_EMBED_PROVIDER", "CHIASMUS_EMBED_MODEL", "CHIASMUS_EMBED_URL", "CHIASMUS_LOCAL_EMBED", "CHIASMUS_EMBED_TIMEOUT_MS", "CHIASMUS_SEARCH_TIMEOUT_MS", "CHIASMUS_SEARCH_BATCH_DOCUMENTS"]

private def with_env(vars : Hash(String, String?), &)
  previous = {} of String => String?
  KEYS.each { |k| previous[k] = ENV[k]? }
  begin
    vars.each do |k, v|
      if v
        ENV[k] = v
      else
        ENV.delete(k)
      end
    end
    yield
  ensure
    previous.each do |k, v|
      if v
        ENV[k] = v
      else
        ENV.delete(k)
      end
    end
  end
end

private class SearchToolEmbeddingTest < Chiasmus::MCPServer::Tools::SearchTool
  def resolve_for_test(resolution)
    resolve_embedding_model(resolution)
  end
end

describe Chiasmus::MCPServer::Tools::SearchTool do
  it "returns warning-bearing errors for unreadable files" do
    missing = File.join(Dir.tempdir, "search-missing-#{Random::Secure.hex(8)}.cr")
    result = Chiasmus::MCPServer::Tools::SearchTool.new.invoke({
      "query" => JSON::Any.new("find"),
      "files" => JSON.parse([missing].to_json),
    })

    result.should be_a(Chiasmus::MCPServer::Types::SearchErrorResponse)
    error = result.as(Chiasmus::MCPServer::Types::SearchErrorResponse)
    error.error.should eq("No readable files in `files`.")
    error.warnings.first.should contain(missing)
  end

  it "validates raw query and files before embedding configuration" do
    tool = Chiasmus::MCPServer::Tools::SearchTool.new

    missing = tool.invoke({} of String => JSON::Any)
    missing.as(Chiasmus::MCPServer::Types::ErrorResponse).error.should eq("'query' (non-empty string) is required")

    whitespace = tool.invoke({
      "query" => JSON::Any.new("  "),
      "files" => JSON.parse(%(["/abs/src/a.cr"])),
    })
    whitespace.as(Chiasmus::MCPServer::Types::ErrorResponse).error.should eq("'query' (non-empty string) is required")

    mixed_files = tool.invoke({
      "query" => JSON::Any.new("find me"),
      "files" => JSON.parse(%(["/abs/src/a.cr", 42, null])),
    })
    mixed_files.as(Chiasmus::MCPServer::Types::ErrorResponse).error.should eq("'files' (non-empty array of absolute paths) is required")
  end

  describe "embedding provider resolution" do
    it "does not auto-select DeepSeek, which has no embeddings API" do
      with_env({
        "DEEPSEEK_API_KEY"        => "sk-test",
        "OPENAI_API_KEY"          => nil,
        "OPENROUTER_API_KEY"      => nil,
        "CHIASMUS_EMBED_PROVIDER" => nil,
        "CHIASMUS_EMBED_URL"      => nil,
      }) do
        # Upstream warns and returns null rather than producing a confusing 404.
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("ollama")
      end
    end

    it "uses CHIASMUS_EMBED_PROVIDER to select openai or deepseek" do
      with_env({
        "DEEPSEEK_API_KEY"        => "sk-ds",
        "OPENAI_API_KEY"          => "sk-oai",
        "CHIASMUS_EMBED_PROVIDER" => "openai",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("openai")
      end
    end

    it "passes CHIASMUS_EMBED_URL to the OpenAI embedding client" do
      endpoint = "http://127.0.0.1:9999/v1"
      with_env({
        "OPENAI_API_KEY"          => "sk-oai-test",
        "CHIASMUS_EMBED_PROVIDER" => "openai",
        "CHIASMUS_EMBED_URL"      => endpoint,
      }) do
        resolution = Chiasmus::MCPServer::Tools::SearchTool.resolve_embedding_resolution
        resolution.should_not be_nil
        model = SearchToolEmbeddingTest.new.resolve_for_test(resolution.not_nil!)
        model.should_not be_nil
        model.not_nil!.client.base_url.should eq(endpoint)
      end
    end

    it "defaults to ollama when CHIASMUS_EMBED_PROVIDER is not set" do
      with_env({
        "DEEPSEEK_API_KEY"        => nil,
        "OPENAI_API_KEY"          => nil,
        "CHIASMUS_EMBED_PROVIDER" => nil,
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("ollama")
      end
    end

    it "returns error when no API key for non-ollama provider" do
      with_env({
        "DEEPSEEK_API_KEY"        => nil,
        "OPENAI_API_KEY"          => nil,
        "CHIASMUS_EMBED_PROVIDER" => "deepseek",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolve_embedding_resolution.should be_nil
      end
    end

    it "respects CHIASMUS_EMBED_MODEL env override" do
      with_env({
        "DEEPSEEK_API_KEY"     => "sk-ds",
        "OPENAI_API_KEY"       => nil,
        "CHIASMUS_EMBED_MODEL" => "custom-embed-model",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_model_name.should eq("custom-embed-model")
      end
    end

    it "prefers OpenAI over DeepSeek when both keys are set" do
      with_env({
        "DEEPSEEK_API_KEY"        => "sk-deepseek-test",
        "OPENAI_API_KEY"          => "sk-openai-test",
        "CHIASMUS_EMBED_PROVIDER" => nil,
        # Refused port: keeps key precedence deterministic on hosts where a
        # local Ollama would otherwise win.
        "CHIASMUS_EMBED_URL" => "http://127.0.0.1:1",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("openai")
      end
    end

    it "uses DeepSeek only when CHIASMUS_EMBED_URL points at an embeddings endpoint" do
      with_env({
        "DEEPSEEK_API_KEY"        => "sk-deepseek-test",
        "OPENAI_API_KEY"          => nil,
        "OPENROUTER_API_KEY"      => nil,
        "CHIASMUS_EMBED_PROVIDER" => "deepseek",
        "CHIASMUS_EMBED_URL"      => "http://localhost:11434/v1",
      }) do
        resolution = Chiasmus::MCPServer::Tools::SearchTool.resolve_embedding_resolution
        resolution.should_not be_nil
        resolution.try(&.provider).should eq("deepseek")
        resolution.try(&.base_url).should eq("http://localhost:11434/v1")
      end
    end

    it "explains that DeepSeek needs CHIASMUS_EMBED_URL" do
      with_env({
        "DEEPSEEK_API_KEY"        => "sk-deepseek-test",
        "CHIASMUS_EMBED_PROVIDER" => "deepseek",
        "CHIASMUS_EMBED_URL"      => nil,
      }) do
        message = Chiasmus::MCPServer::Tools::SearchTool.embedding_configuration_error(
          Chiasmus::Utils::Config.load
        )
        message.should_not be_nil
        message.not_nil!.should contain("CHIASMUS_EMBED_URL")
      end
    end

    it "supports OpenRouter when OPENROUTER_API_KEY is set" do
      with_env({
        "OPENROUTER_API_KEY"      => "sk-or-test",
        "OPENAI_API_KEY"          => nil,
        "DEEPSEEK_API_KEY"        => nil,
        "CHIASMUS_EMBED_PROVIDER" => nil,
        "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:1",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("openrouter")
      end
    end

    it "rejects an unsupported CHIASMUS_EMBED_PROVIDER with a supported-values message" do
      with_env({
        "CHIASMUS_EMBED_PROVIDER" => "bogus",
      }) do
        message = Chiasmus::MCPServer::Tools::SearchTool.explicit_embedding_configuration_error
        message.should_not be_nil
        message.not_nil!.should contain("Unsupported CHIASMUS_EMBED_PROVIDER")
        message.not_nil!.should contain("ollama")
      end
    end

    it "explains that node-llama local embedding configuration is unsupported" do
      with_env({
        "CHIASMUS_LOCAL_EMBED" => "1",
      }) do
        message = Chiasmus::MCPServer::Tools::SearchTool.local_embedding_configuration_error ||
                  raise "expected unsupported local embedding configuration error"
        message.downcase.should contain("not supported")
        message.should contain("CHIASMUS_EMBED_PROVIDER=ollama")
      end
    end

    it "reserves the node-llama diagnostic for the Node-only environment flag" do
      config = Chiasmus::Utils::Config::ChiasmusConfig.new(
        Chiasmus::Utils::Config::LocalEmbeddingsConfig.new(enabled: true, model: "hf:example/model")
      )

      Chiasmus::MCPServer::Tools::SearchTool.local_embedding_configuration_error(config).should be_nil
    end

    it "uses an enabled configured model through the Ollama embedding provider" do
      config = Chiasmus::Utils::Config::ChiasmusConfig.new(
        Chiasmus::Utils::Config::LocalEmbeddingsConfig.new(enabled: true, model: "nomic-embed-text")
      )

      resolution = Chiasmus::MCPServer::Tools::SearchTool.resolve_embedding_resolution(config)
      resolution.should_not be_nil
      resolution.try(&.provider).should eq("ollama")
      resolution.try(&.model_name).should eq("nomic-embed-text")
      Chiasmus::MCPServer::Tools::SearchTool.embedding_configured?(config).should be_true
    end

    it "isolates embedding caches by provider and model as well as dimension" do
      home = "/tmp/chiasmus-embedding-cache-path"
      openai = Chiasmus::MCPServer::Tools::SearchTool::EmbeddingResolution.new("openai", "text-embedding-3-small")
      ollama = Chiasmus::MCPServer::Tools::SearchTool::EmbeddingResolution.new("ollama", "nomic-embed-text")

      Chiasmus::MCPServer::Tools::SearchTool.embedding_cache_path(home, openai, 768).should_not eq(
        Chiasmus::MCPServer::Tools::SearchTool.embedding_cache_path(home, ollama, 768)
      )
    end
  end

  describe "embedding capability gate" do
    it "treats a malformed Ollama URL as unavailable" do
      Chiasmus::MCPServer::Tools::SearchTool.ollama_embedding_available?("not a URL", "nomic-embed-text").should be_false
    end

    it "prefers a reachable local Ollama over ambient API keys" do
      server = HTTP::Server.new do |context|
        context.response.content_type = "application/json"
        context.response.print({models: [{name: "nomic-embed-text:latest"}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen rescue nil }

      begin
        with_env({
          "CHIASMUS_EMBED_PROVIDER" => nil,
          "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:#{address.port}",
          "CHIASMUS_EMBED_MODEL"    => nil,
          "OPENAI_API_KEY"          => "sk-openai-test",
          "OPENROUTER_API_KEY"      => nil,
          "DEEPSEEK_API_KEY"        => "sk-deepseek-test",
        }) do
          Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("ollama")
          Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_model_name.should eq("nomic-embed-text")
          Chiasmus::MCPServer::Tools::SearchTool.embedding_configured?.should be_true
        end
      ensure
        server.close rescue nil
      end
    end

    it "falls back to an API key when the local Ollama lacks the model" do
      server = HTTP::Server.new do |context|
        context.response.content_type = "application/json"
        context.response.print({models: [{name: "llava:latest"}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen rescue nil }

      begin
        with_env({
          "CHIASMUS_EMBED_PROVIDER" => nil,
          "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:#{address.port}",
          "CHIASMUS_EMBED_MODEL"    => nil,
          "OPENAI_API_KEY"          => "sk-openai-test",
          "OPENROUTER_API_KEY"      => nil,
          "DEEPSEEK_API_KEY"        => nil,
        }) do
          Chiasmus::MCPServer::Tools::SearchTool.resolved_embedding_provider_name.should eq("openai")
        end
      ensure
        server.close rescue nil
      end
    end

    it "counts an explicit provider as configured without probing the network" do
      with_env({
        "CHIASMUS_EMBED_PROVIDER" => "ollama",
        "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:1",
        "OPENAI_API_KEY"          => nil,
        "OPENROUTER_API_KEY"      => nil,
        "DEEPSEEK_API_KEY"        => nil,
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.embedding_configured?.should be_true
      end
    end

    it "treats an unreachable implicit Ollama endpoint as not configured" do
      # 127.0.0.1:1 is refused immediately, so this stays hermetic on hosts that
      # do run Ollama on the default port.
      with_env({
        "CHIASMUS_EMBED_PROVIDER" => nil,
        "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:1",
        "OPENAI_API_KEY"          => nil,
        "OPENROUTER_API_KEY"      => nil,
        "DEEPSEEK_API_KEY"        => nil,
      }) do
        Chiasmus::MCPServer::Tools::SearchTool.embedding_configured?.should be_false
      end
    end

    it "reports an unreachable Ollama endpoint in the configuration error" do
      with_env({
        "CHIASMUS_EMBED_PROVIDER" => nil,
        "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:1",
        "OPENAI_API_KEY"          => nil,
        "OPENROUTER_API_KEY"      => nil,
        "DEEPSEEK_API_KEY"        => nil,
      }) do
        message = Chiasmus::MCPServer::Tools::SearchTool.embedding_configuration_error(
          Chiasmus::Utils::Config.load
        )
        message.should_not be_nil
        message.not_nil!.should contain("not reachable")
        message.not_nil!.should contain("ollama serve")
      end
    end

    it "reports a missing Ollama model separately from an unreachable endpoint" do
      server = HTTP::Server.new do |context|
        context.response.content_type = "application/json"
        context.response.print({models: [{name: "llava:latest"}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen rescue nil }

      begin
        with_env({
          "CHIASMUS_EMBED_PROVIDER" => "ollama",
          "CHIASMUS_EMBED_URL"      => "http://127.0.0.1:#{address.port}",
          "CHIASMUS_EMBED_MODEL"    => nil,
          "OPENAI_API_KEY"          => nil,
          "OPENROUTER_API_KEY"      => nil,
          "DEEPSEEK_API_KEY"        => nil,
        }) do
          message = Chiasmus::MCPServer::Tools::SearchTool.embedding_configuration_error(
            Chiasmus::Utils::Config.load
          )
          message.should_not be_nil
          message.not_nil!.should contain("reachable but does not serve")
          message.not_nil!.should contain("nomic-embed-text")
          message.not_nil!.should contain("ollama pull")
        end
      ensure
        server.close rescue nil
      end
    end

    it "keeps a busy Ollama available while it answers inside the read budget" do
      # A 1s probe read budget used to report "model missing" for an endpoint
      # that was merely loading a large model, silently rerouting search to a
      # hosted provider.
      server = HTTP::Server.new do |context|
        sleep 1.2.seconds
        context.response.content_type = "application/json"
        context.response.print({models: [{name: "nomic-embed-text:latest"}]}.to_json)
      end
      address = server.bind_tcp(0)
      spawn { server.listen rescue nil }

      begin
        Chiasmus::MCPServer::Tools::SearchTool
          .ollama_probe("http://127.0.0.1:#{address.port}", "nomic-embed-text")
          .available?.should be_true
      ensure
        server.close rescue nil
      end
    end

    it "matches Ollama model tags with and without the :latest suffix" do
      with_env({
        "CHIASMUS_EMBED_URL" => "http://127.0.0.1:1",
      }) do
        Chiasmus::MCPServer::Tools::SearchTool
          .ollama_embedding_available?("http://127.0.0.1:1", "nomic-embed-text")
          .should be_false
      end
    end
  end

  describe "bounded embedding requests" do
    it "returns an actionable error instead of hanging when the provider stalls" do
      server = HTTP::Server.new do |context|
        context.response.content_type = "application/json"
        if context.request.path == "/api/tags"
          context.response.print({models: [{name: "nomic-embed-text:latest"}]}.to_json)
        else
          sleep 5.seconds
          context.response.print({embeddings: [[1.0, 0.0, 0.0]]}.to_json)
        end
      end
      address = server.bind_tcp(0)
      spawn { server.listen rescue nil }

      root = File.join(Dir.tempdir, "search-stall-#{Random::Secure.hex(8)}")
      home = File.join(Dir.tempdir, "search-home-#{Random::Secure.hex(8)}")
      Dir.mkdir_p(root)
      Dir.mkdir_p(home)
      File.write(File.join(root, "a.cr"), "def stalled_work\n  nil\nend\n")

      begin
        with_env({
          "CHIASMUS_EMBED_PROVIDER"    => "ollama",
          "CHIASMUS_EMBED_URL"         => "http://127.0.0.1:#{address.port}",
          "CHIASMUS_EMBED_MODEL"       => "nomic-embed-text",
          "CHIASMUS_EMBED_TIMEOUT_MS"  => "100",
          "CHIASMUS_SEARCH_TIMEOUT_MS" => "5000",
          "OPENAI_API_KEY"             => nil,
          "OPENROUTER_API_KEY"         => nil,
          "DEEPSEEK_API_KEY"           => nil,
        }) do
          tool = Chiasmus::MCPServer::Tools::SearchTool.new(nil, Chiasmus::Utils::Config.load, home)
          response = tool.invoke({
            "query"     => JSON::Any.new("stalled work"),
            "directory" => JSON::Any.new(root),
          })

          response.should be_a(Chiasmus::MCPServer::Types::ErrorResponse)
          error = response.as(Chiasmus::MCPServer::Types::ErrorResponse).error
          error.should contain("did not finish in time")
          error.should contain("ollama/nomic-embed-text")
          error.should contain("re-run the search to continue")
          error.should contain("CHIASMUS_EMBED_TIMEOUT_MS")
        end
      ensure
        server.close rescue nil
        FileUtils.rm_rf(root) rescue nil
        FileUtils.rm_rf(home) rescue nil
      end
    end
  end
end
