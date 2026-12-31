RSpec.describe SunatEmision::Validator do
  # Changes one thing of a receipt that was right
  def errors_of(receipt)
    copy = Marshal.load(Marshal.dump(receipt.data))
    yield copy
    SunatEmision::Document.new(copy).errors
  end

  it "takes a discount only if the line adds up with it, and never in a credit note" do
    receipt = with_discount(document)
    expect(receipt.errors).to be_empty
    expect(errors_of(receipt) { |d| d["lines"][0]["discount"] = "9.00" }).to include(/línea 1 no cuadran/)
    expect(errors_of(receipt) { |d| d["lines"][0]["discount"] = "100.00" }).to include(/debe ser menor/)
    expect(errors_of(receipt) { |d| d["lines"][0]["discount"] = 10.0 }).to include(/números exactos/)
    expect(with_discount(credit_note).errors).to include(/no lleva descuentos/)
  end

  it "takes the receipts that are right" do
    receipts = [
      document, document(customer: Receipts::PERSON, lines: [ [ "900.00", "10" ] ]), document(lines: [ [ "118.00", "10" ], [ "50.00", "20" ], [ "30.00", "30" ] ]),
      document(lines: [ [ "350.00", "10" ] ], advances: [ advance("150.00") ]), factura, credit_note,
      factura(payment: { terms: "credit", installments: [ { amount: "100.00", due_on: "2027-01-22" } ] })
    ]
    expect(receipts.map(&:errors)).to all(be_empty)
  end

  {
    "type" => [ ->(d) { d["type"] = "09" }, /no se puede emitir/ ],
    "series of another type" => [ ->(d) { d["series"] = "F001" }, /serie/ ],
    "number 0" => [ ->(d) { d["number"] = 0 }, /número/ ],
    "date" => [ ->(d) { d["issued_on"] = "2026-02-30" }, /fecha/ ],
    "currency" => [ ->(d) { d["currency"] = "EUR" }, /moneda/ ],
    "RUC of the issuer" => [ ->(d) { d["issuer"]["ruc"] = "20000000002" }, /RUC del emisor/ ],
    "establishment" => [ ->(d) { d["issuer"]["establishment_code"] = "1" }, /establecimiento/ ],
    "ubigeo" => [ ->(d) { d["issuer"]["ubigeo"] = "0801" }, /ubigeo/ ],
    "document of the customer" => [ ->(d) { d["customer"] = { "document_type" => "1", "document_number" => "123", "name" => "X" } }, /documento del cliente/ ],
    "unknown document of the customer" => [ ->(d) { d["customer"] = { "document_type" => "Z", "document_number" => "123", "name" => "X" } }, /tipo de documento/ ],
    "RUC of the customer" => [ ->(d) { d["customer"] = { "document_type" => "6", "document_number" => "20999999993", "name" => "X" } }, /RUC del cliente/ ],
    "customer without a name" => [ ->(d) { d["customer"] = { "document_type" => "1", "document_number" => "99999999", "name" => " " } }, /nombre/ ],
    "no lines" => [ ->(d) { d["lines"] = [] }, /no tiene productos/ ],
    "line without a description" => [ ->(d) { d["lines"][0]["description"] = "" }, /descripción de la línea 1/ ],
    "affectation" => [ ->(d) { d["lines"][0]["affectation"] = "21" }, /afectación/ ],
    "Float" => [ ->(d) { d["lines"][0]["total"] = 118.0 }, /números exactos/ ],
    "negative" => [ ->(d) { d["totals"]["payable"] = "-1.00" }, /números exactos/ ],
    "not a number" => [ ->(d) { d["totals"]["igv"] = "18,00" }, /números exactos/ ],
    "quantity 0" => [ ->(d) { d["lines"][0]["quantity"] = 0 }, /cantidad de la línea 1/ ],
    "line that does not add up" => [ ->(d) { d["lines"][0]["unit_price"] = "60.00" }, /línea 1 no cuadran/ ],
    "wrong IGV" => [ ->(d) { d["lines"][0].merge!("value" => "110.00", "igv" => "8.00", "unit_value" => "55") }, /IGV de la línea 1/ ],
    "taxable" => [ ->(d) { d["totals"]["taxable"] = "99.00" }, /total IGV/ ],
    "total IGV" => [ ->(d) { d["totals"]["igv"] = "17.00" }, /IGV total/ ],
    "gross" => [ ->(d) { d["totals"]["gross"] = "120.00" }, /importe total/ ],
    "payable" => [ ->(d) { d["totals"]["payable"] = "168.00" }, /importe a pagar/ ],
    "advances that are not there" => [ ->(d) { d["totals"]["advances"] = "10.00" }, /total de anticipos/ ]
  }.each do |name, (change, message)|
    it "refuses a boleta: #{name}" do
      expect(errors_of(document, &change)).to include(message)
    end
  end

  it "asks who a boleta of more than S/ 700 is for, counting what was paid in advance" do
    expect(document(lines: [ [ "700.00", "10" ] ]).errors).to be_empty
    expect(document(lines: [ [ "700.01", "10" ] ]).errors).to include(/más de S\/ 700/)
    expect(document(lines: [ [ "900.00", "10" ] ], advances: [ advance("400.00") ]).errors).to include(/más de S\/ 700/)
  end

  it "checks the advances" do
    receipt = document(lines: [ [ "350.00", "10" ] ], advances: [ advance("150.00") ])
    expect(errors_of(receipt) { |d| d["advances"][0]["type"] = "01" }).to include(/mismo tipo/)
    expect(errors_of(receipt) { |d| d["advances"][0]["discount"] = "99" }).to include(/descuento del anticipo/)
    expect(errors_of(receipt) { |d| d["advances"][0]["igv"] = "1.00" }).to include(/anticipo B001-7 no cuadran/)
    expect(document(lines: [ [ "100.00", "10" ] ], advances: [ advance("150.00") ]).errors).not_to be_empty
    other_tax = document(lines: [ [ "118.00", "20" ] ], advances: [ advance("118.00") ])
    expect(errors_of(other_tax) { |d| d["totals"].merge!("taxable" => "0.00", "igv" => "0.00") }).to include(/superan lo vendido/)
  end

  it "asks a factura for a company and how it is paid" do
    expect(factura(customer: nil).errors).to include(/cliente con RUC/)
    expect(factura(customer: Receipts::PERSON).errors).to include(/cliente con RUC/)
    expect(factura(payment: nil).errors).to include(/contado o al crédito/)
    credit = ->(*installments) { factura(payment: { terms: "credit", installments: installments }).errors }
    expect(credit.call).to include(/necesita sus cuotas/)
    expect(credit.call({ amount: "118.01", due_on: "2027-01-22" })).to include(/suman más/)
    expect(credit.call({ amount: "0.00", due_on: "2027-01-22" })).to include(/mayor que 0/)
    expect(credit.call({ amount: "50.00", due_on: "2026-12-23" })).to include(/vencen después/)
  end

  it "asks a credit note what it cancels, one receipt of its own kind" do
    expect(credit_note(modifies: nil).errors).to include(/qué comprobante modifica/)
    expect(credit_note(of: "F001").errors).to include(/empezar con B/)
    expect(credit_note(series: "FC01").errors).to include(/empezar con B/)
    expect(errors_of(credit_note) { |d| d["modifies"]["reason_code"] = "99" }).to include(/motivo/)
    expect(errors_of(credit_note) { |d| d["modifies"]["reason"] = "" }).to include(/Falta el motivo/)
    expect(errors_of(credit_note) { |d| d["modifies"]["number"] = "x" }).to include(/número del comprobante/)
    expect(errors_of(credit_note) { |d| d["modifies"]["type"] = "07" }).to include(/una factura o una boleta/)
    expect(credit_note(lines: [ [ "300.00", "10" ] ], advances: [ advance("100.00", type: "07") ]).errors).to include(/no descuenta anticipos/)
  end

  it "says everything that is wrong at once, before sending" do
    wrong = document(number: 0, customer: { document_type: "1", document_number: "1", name: "" })
    expect { wrong.validate! }.to raise_error(SunatEmision::InvalidDocument) { |error| expect(error.errors.size).to eq(3) }
    expect(document.validate!).to be_a(SunatEmision::Document)
  end
end
