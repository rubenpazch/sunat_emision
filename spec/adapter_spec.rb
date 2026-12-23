RSpec.describe SunatEmision do
  it "changes who sends with a name" do
    expect(described_class.adapter("nubefact", ruc: Receipts::RUC, url: "https://x.pe", token: "t")).to be_a(SunatEmision::Adapters::Nubefact)
    expect(described_class.adapter(:sunat, ruc: Receipts::RUC, certificate: certificate)).to be_a(SunatEmision::Adapters::Sunat)
    expect { described_class.adapter(:otro) }.to raise_error(ArgumentError, /sunat, ose, nubefact, simulated/)
  end

  it "answers the same questions whoever sends" do
    SunatEmision::ADAPTERS.each_value { |adapter| expect(adapter.instance_methods).to include(:send_document, :check, :files) }
  end

  it "simulates, checking the receipt too" do
    simulated = described_class.adapter(:simulated)
    expect(simulated.send_document(document)).to have_attributes(status: "accepted", ticket: "SIM-20000000001-03-B001-1")
    expect(simulated.check(document)).to be_accepted
    expect(simulated.files(document)).to be_empty
    expect { simulated.send_document(document(number: 0)) }.to raise_error(SunatEmision::InvalidDocument)
    expect(simulated.send_document(document).inspect).to include("accepted")
  end
end
