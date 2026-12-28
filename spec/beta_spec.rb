# Against SUNAT's public test service, with made-up receipts and a certificate
# made on the spot: SUNAT_BETA=1 bundle exec rspec spec/beta_spec.rb
RSpec.describe "SUNAT beta", :beta do
  let(:sunat) { SunatEmision.adapter(:sunat, ruc: Receipts::RUC, certificate: certificate, environment: :beta) }
  let(:number) { rand(1..9_999_999) }
  let(:today) { { number: number, issued_on: Date.today.iso8601 } }
  let(:due) { [ { amount: "50.00", due_on: (Date.today + 30).iso8601 }, { amount: "30.00", due_on: (Date.today + 60).iso8601 } ] }

  it "accepts each kind of receipt without observations" do
    mixed = [ [ "118.00", "10" ], [ "50.00", "20" ], [ "30.00", "30" ] ]
    company = { type: "01", series: "F001" }
    receipts = {
      "boleta" => document(**today), "boleta con DNI" => document(customer: Receipts::PERSON, lines: [ [ "900.00", "10" ] ], **today),
      "boleta mixta" => document(lines: mixed, **today), "boleta exonerada" => document(lines: [ [ "50.00", "20" ] ], **today),
      "boleta con anticipos" => document(lines: [ [ "350.00", "10" ] ], advances: [ advance("150.00"), advance("50.00", number: 8) ], **today),
      "boleta exonerada con anticipo" => document(lines: [ [ "350.00", "20" ] ], advances: [ advance("150.00", discount: "05") ], **today),
      "boleta ya pagada" => document(lines: [ [ "118.00", "10" ] ], advances: [ advance("118.00") ], **today),
      "boleta con descuento" => with_discount(document(**today)), "factura con descuento" => with_discount(factura(**today)),
      "factura" => factura(**today), "factura al crédito" => factura(payment: { terms: "credit", installments: due }, **today),
      "factura con anticipo" => factura(lines: [ [ "590.00", "10" ] ], advances: [ advance("200.00", **company) ], **today),
      "nota de boleta" => credit_note(**today), "nota de boleta mixta" => credit_note(lines: mixed, **today),
      "nota de factura" => credit_note(of: "F001", type: "01", series: "FC01", customer: Receipts::COMPANY, **today)
    }
    results = receipts.transform_values { |receipt| sunat.send_document(receipt).then { |result| [ result.status, result.code, result.observations, (result.message unless result.accepted?) ] } }
    expect(results).to eq(receipts.transform_values { [ "accepted", "0", [], nil ] })
  end
end
