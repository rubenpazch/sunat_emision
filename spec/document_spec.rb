RSpec.describe SunatEmision::Document do
  it "takes symbols or the JSON an app keeps" do
    kept = described_class.new(JSON.parse(JSON.generate(data)))
    expect(kept.data).to eq(document.data)
    expect(kept.file_name).to eq("20000000001-03-B001-1")
  end

  it "takes BigDecimal amounts as well as text" do
    amounts = data
    amounts[:totals] = amounts[:totals].transform_values { |value| BigDecimal(value) }
    expect(described_class.new(amounts)).to be_valid
  end

  it "gives the text of the QR" do
    expect(document.qr_text("abc=")).to eq("20000000001|03|B001|1|18.00|118.00|2026-12-23|-|-|abc=")
    expect(factura.qr_text("abc=")).to include("|6|20999999990|")
  end

  it "writes the amount in words, or uses the one given" do
    expect(document.legend).to eq("CIENTO DIECIOCHO CON 00/100 SOLES")
    expect(document(legend: { text: "MI TEXTO" }).legend).to eq("MI TEXTO")
    words = { "0.50" => "CERO CON 50/100", "21" => "VEINTIUNO CON", "100" => "CIEN CON", "1001" => "MIL UNO CON", "21000" => "VEINTIÚN MIL CON",
              "31531.10" => "TREINTA Y UN MIL QUINIENTOS TREINTA Y UNO CON 10/100", "1000000" => "UN MILLÓN CON", "2500000" => "DOS MILLONES QUINIENTOS MIL CON" }
    words.each { |amount, text| expect(SunatEmision::AmountInWords.call(amount)).to start_with(text) }
    expect(SunatEmision::AmountInWords.call("5", "USD")).to eq("CINCO CON 00/100 DÓLARES AMERICANOS")
  end

  it "checks a RUC by its last digit" do
    expect(%w[20000000001 20100070970].map { |ruc| SunatEmision::Ruc.valid?(ruc) }).to all(be(true))
    expect([ "20000000002", "30000000001", "2000000000", nil ].map { |ruc| SunatEmision::Ruc.valid?(ruc) }).to all(be(false))
  end
end
