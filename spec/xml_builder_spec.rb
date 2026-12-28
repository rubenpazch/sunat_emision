RSpec.describe SunatEmision::XmlBuilder do
  def xml_of(receipt) = Nokogiri::XML(described_class.new(receipt.validate!).call, &:strict).remove_namespaces!
  def text(xml, path) = xml.at_xpath(path)&.text

  it "writes a boleta to nobody in particular, with the establishment that sells" do
    xml = xml_of(document)
    expect(xml.root.name).to eq("Invoice")
    expect(%w[UBLVersionID CustomizationID ID IssueDate InvoiceTypeCode Note].map { |name| text(xml, "/Invoice/#{name}") })
      .to eq([ "2.1", "2.0", "B001-1", "2026-12-23", "03", "CIENTO DIECIOCHO CON 00/100 SOLES" ])
    expect(text(xml, "//AccountingCustomerParty//ID/@schemeID")).to eq("-")
    expect(text(xml, "//AccountingSupplierParty//AddressTypeCode")).to eq("0001")
    expect(text(xml, "//InvoiceLine/Item/Description")).to eq("Montura <1> & estuche")
    expect(text(xml, "//InvoiceLine/InvoicedQuantity")).to eq("2")
    expect(xml.xpath("//PaymentTerms")).to be_empty
    expect(text(xml, "/Invoice/LegalMonetaryTotal/PayableAmount")).to eq("118.00")
  end

  it "separates what pays IGV from what does not" do
    xml = xml_of(document(lines: [ [ "118.00", "10" ], [ "50.00", "20" ], [ "30.00", "30" ] ]))
    taxes = xml.xpath("/Invoice/TaxTotal/TaxSubtotal").map { |tax| %w[.//ID .//Name .//TaxTypeCode TaxableAmount TaxAmount].map { |path| tax.at_xpath(path).text } }
    expect(taxes).to eq([ %w[1000 IGV VAT 100.00 18.00], %w[9997 EXO VAT 50.00 0.00], %w[9998 INA FRE 30.00 0.00] ])
    expect(xml.xpath("//InvoiceLine//TaxExemptionReasonCode").map(&:text)).to eq(%w[10 20 30])
    expect(xml.xpath("//InvoiceLine//Percent").map(&:text)).to eq(%w[18.00 0.00 0.00])
  end

  it "says a factura is paid, or when each part is due" do
    expect(xml_of(factura).xpath("//PaymentTerms/PaymentMeansID").map(&:text)).to eq([ "Contado" ])
    xml = xml_of(factura(payment: { terms: "credit", installments: [ { amount: "50.00", due_on: "2027-01-22" }, { amount: "30.00", due_on: "2027-02-22" } ] }))
    expect(xml.xpath("//PaymentTerms").map { |terms| %w[PaymentMeansID Amount PaymentDueDate].map { |name| terms.at_xpath(name)&.text } })
      .to eq([ [ "Credito", "80.00", nil ], [ "Cuota001", "50.00", "2027-01-22" ], [ "Cuota002", "30.00", "2027-02-22" ] ])
    expect(text(xml, "/Invoice/DueDate")).to eq("2027-02-22")
  end

  it "deducts the advances, each with its receipt" do
    xml = xml_of(document(lines: [ [ "350.00", "10" ] ], advances: [ advance("150.00"), advance("50.00", number: 8) ]))
    expect(xml.xpath("//AdditionalDocumentReference").map { |ref| %w[ID DocumentTypeCode DocumentStatusCode].map { |name| ref.at_xpath(name).text } })
      .to eq([ %w[B001-7 03 1], %w[B001-8 03 2] ])
    expect(xml.xpath("//PrepaidPayment/PaidAmount").map(&:text)).to eq(%w[150.00 50.00])
    expect(xml.xpath("//AllowanceCharge/Amount").map(&:text)).to eq(%w[127.12 42.37])
    expect(%w[LineExtensionAmount TaxInclusiveAmount PrepaidAmount PayableAmount].map { |name| text(xml, "/Invoice/LegalMonetaryTotal/#{name}") })
      .to eq(%w[296.61 350.00 200.00 150.00])
  end

  it "takes the discount of a line off before the IGV" do
    xml = xml_of(with_discount(document))
    expect(%w[ChargeIndicator AllowanceChargeReasonCode MultiplierFactorNumeric Amount BaseAmount].map { |name| text(xml, "//InvoiceLine/AllowanceCharge/#{name}") })
      .to eq(%w[false 00 0.10000 10.00 100.00])
    expect(%w[LineExtensionAmount TaxTotal/TaxAmount PricingReference//PriceAmount Price/PriceAmount].map { |name| text(xml, "//InvoiceLine/#{name}") }).to eq(%w[90.00 16.20 35.40 33.3333333333])
    expect(text(xml, "/Invoice/LegalMonetaryTotal/PayableAmount")).to eq("106.20")
    expect(xml.at_xpath("//InvoiceLine/AllowanceCharge").next_element.name).to eq("TaxTotal")
  end

  it "writes a credit note over what it cancels" do
    xml = xml_of(credit_note)
    expect(xml.root.name).to eq("CreditNote")
    expect(%w[ReferenceID ResponseCode Description].map { |name| text(xml, "//DiscrepancyResponse/#{name}") }).to eq([ "B001-5", "01", "Anulación" ])
    expect(text(xml, "//BillingReference//DocumentTypeCode")).to eq("03")
    expect(text(xml, "//CreditNoteLine/CreditedQuantity")).to eq("2")
    expect(xml.xpath("//InvoiceTypeCode")).to be_empty
  end
end
