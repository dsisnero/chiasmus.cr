require "spec"
require "../../src/porting/native_discovery"

private def load_rust_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("rust")
end

describe "native Rust discovery" do
  it "indexes type aliases" do
    next pending "rust grammar not available" unless load_rust_language

    source = "pub type BoxError = Box<dyn std::error::Error + Send + Sync>;\n"

    result = Porting::NativeDiscovery.discover_file("rust", source, "src/error.rs")
    ids = result.items.map(&.id)

    ids.should contain("src/error.rs::type::BoxError")
  end

  it "indexes constants regardless of naming convention" do
    next pending "rust grammar not available" unless load_rust_language

    source = <<-RS
      pub const Flux1: &str = "black-forest-labs/FLUX.1-dev";
      pub const MAX_LEN: usize = 8;
      RS

    result = Porting::NativeDiscovery.discover_file("rust", source, "src/providers/huggingface.rs")
    ids = result.items.map(&.id)

    ids.should contain("src/providers/huggingface.rs::const::Flux1")
    ids.should contain("src/providers/huggingface.rs::const::MAX_LEN")
  end
end
