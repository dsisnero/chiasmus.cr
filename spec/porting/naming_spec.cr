require "spec"
require "../../src/porting"

describe Porting::Naming do
  it "normalizes qualified names while preserving owner segments" do
    name = "PDFBox::COSDocument.selectEscaped"

    Porting::Naming.normalized_key(name).should eq("pdf_box.cos_document.select")
    Porting::Naming.normalized_owner(name).should eq("pdf_box.cos_document")
    Porting::Naming.normalized_simple(name).should eq("select")
  end

  it "treats a test description containing spaces and periods as a single name" do
    name = "maps A+B to C.D"

    Porting::Naming.normalized_key(name).should eq("maps_a_plus_b_to_c_d")
    Porting::Naming.normalized_owner(name).should eq("")
  end

  it "removes generic type arguments from type and owner tokens" do
    Porting::Naming.normalize_token("MultiSelect(T)").should eq("multi_select")
    Porting::Naming.normalize_token("Option(Array(T))").should eq("option")
    Porting::Naming.normalized_key("Huh.Select(T).select_option").should eq("huh.select.select_option")
  end
end
