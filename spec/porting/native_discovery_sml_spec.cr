require "spec"
require "../../src/porting/native_discovery"

private def load_sml_language : TreeSitter::Language?
  if directory = ENV["PORTING_GRAMMAR_DIR"]? || ENV["CHIASMUS_GRAMMAR_DIR"]?
    Porting::NativeDiscovery.register_grammar_directory(directory)
  end
  Porting::NativeDiscovery.load_language("sml")
end

describe "native SML discovery" do
  it "extracts qualified module, type, constructor and function declarations" do
    pending! "sml grammar not available" unless load_sml_language

    source = <<-SML
      signature DEMO =
        sig
          type 'a channel
          exception Closed
          val send : 'a channel * 'a -> unit
          val recv : 'a channel -> 'a
        end

      structure Demo : DEMO =
        struct
          type 'a channel = int
          datatype 'a option = NONE | SOME of 'a
          fun send (c, x) = let fun helper y = y in helper x end
          fun recv c = case c of _ => raise Closed
        end

      functor MapFn (X : DEMO) =
        struct
          fun map f x = f x
        end
      SML

    result = Porting::NativeDiscovery.discover_file("sml", source, "demo.sml")
    ids = result.items.map(&.id)

    ids.should contain("demo.sml::interface::DEMO")
    ids.should contain("demo.sml::type::DEMO.channel")
    ids.should contain("demo.sml::constructor::DEMO.Closed")
    ids.should contain("demo.sml::function::DEMO.send")
    ids.should contain("demo.sml::function::DEMO.recv")
    ids.should contain("demo.sml::namespace::Demo")
    ids.should contain("demo.sml::type::Demo.channel")
    ids.should contain("demo.sml::type::Demo.option")
    ids.should contain("demo.sml::constructor::Demo.NONE")
    ids.should contain("demo.sml::constructor::Demo.SOME")
    ids.should contain("demo.sml::function::Demo.send")
    ids.should contain("demo.sml::function::Demo.recv")
    ids.should contain("demo.sml::namespace::MapFn")
    ids.should contain("demo.sml::function::MapFn.map")
    ids.should_not contain("demo.sml::function::Demo.helper")
  end

  it "parses SML/NJ signature files and keeps declarations in their owner scope" do
    pending! "sml grammar not available" unless load_sml_language

    source = <<-SML
      signature EVENT =
        sig
          type 'a event
          val wrap : ('a event * ('a -> 'b)) -> 'b event
          val sync : 'a event -> 'a
        end
      SML

    result = Porting::NativeDiscovery.discover_file("sml", source, "event-sig.sml")
    ids = result.items.map(&.id)

    ids.should contain("event-sig.sml::interface::EVENT")
    ids.should contain("event-sig.sml::type::EVENT.event")
    ids.should contain("event-sig.sml::function::EVENT.wrap")
    ids.should contain("event-sig.sml::function::EVENT.sync")
  end
end
