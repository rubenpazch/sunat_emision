module SunatEmision
  # The receipt in UBL 2.1, without its signature. The order of the elements is
  # the one of the standard: SUNAT refuses another.
  class XmlBuilder
    UBL = "urn:oasis:names:specification:ubl:schema:xsd:".freeze
    NAMESPACES = {
      "xmlns:cac" => "#{UBL}CommonAggregateComponents-2", "xmlns:cbc" => "#{UBL}CommonBasicComponents-2",
      "xmlns:ds" => "http://www.w3.org/2000/09/xmldsig#", "xmlns:ext" => "#{UBL}CommonExtensionComponents-2"
    }.freeze
    SIGNATURE_ID = "SignatureSP".freeze
    CASH = "Contado".freeze
    CREDIT = "Credito".freeze

    def initialize(document)
      @document = document
    end

    # @return [String]
    def call
      builder = Nokogiri::XML::Builder.new(encoding: "UTF-8") do |xml|
        @xml = xml
        xml.public_send(root, { "xmlns" => "#{UBL}#{root}-2" }.merge(NAMESPACES)) { content }
      end
      builder.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML)
    end

    private

    attr_reader :document, :xml

    def root = document.credit_note? ? "CreditNote" : "Invoice"
    def cac = xml["cac"]
    def cbc = xml["cbc"]

    def content
      xml["ext"].UBLExtensions { xml["ext"].UBLExtension { xml["ext"].ExtensionContent } }
      heading
      original if document.credit_note?
      advance_references
      signature
      issuer
      customer
      payment_terms if document.factura?
      advances
      totals
      document.lines.each.with_index(1) { |item, index| line(item, index) }
    end

    def heading
      cbc.UBLVersionID "2.1"
      cbc.CustomizationID "2.0"
      cbc.ID document.full_number
      cbc.IssueDate document.issued_on
      cbc.IssueTime document[:issued_at] if document[:issued_at]
      cbc.DueDate document.installments.last["due_on"] if document.on_credit?
      cbc.InvoiceTypeCode document.type, listID: document[:operation] || Catalogs::INTERNAL_SALE unless document.credit_note?
      cbc.Note document.legend, languageLocaleID: "1000"
      cbc.DocumentCurrencyCode document.currency
    end

    def original
      modified = document.modifies
      number = "#{modified['series']}-#{modified['number']}"
      cac.DiscrepancyResponse do
        cbc.ReferenceID number
        cbc.ResponseCode modified["reason_code"]
        cbc.Description modified["reason"]
      end
      cac.BillingReference { cac.InvoiceDocumentReference { cbc.ID number; cbc.DocumentTypeCode modified["type"] } }
    end

    def advance_references
      document.advances.each.with_index(1) do |advance, index|
        cac.AdditionalDocumentReference do
          cbc.ID "#{advance['series']}-#{advance['number']}"
          cbc.DocumentTypeCode Catalogs::ADVANCE_TYPES.fetch(advance["type"])
          cbc.DocumentStatusCode index
          cac.IssuerParty { cac.PartyIdentification { cbc.ID document.issuer["ruc"], schemeID: Catalogs::RUC } }
        end
      end
    end

    def signature
      cac.Signature do
        cbc.ID SIGNATURE_ID
        cac.SignatoryParty do
          cac.PartyIdentification { cbc.ID document.issuer["ruc"] }
          cac.PartyName { cbc.Name document.issuer["legal_name"] }
        end
        cac.DigitalSignatureAttachment { cac.ExternalReference { cbc.URI "##{SIGNATURE_ID}" } }
      end
    end

    def issuer
      data = document.issuer
      cac.AccountingSupplierParty do
        cac.Party do
          cac.PartyIdentification { cbc.ID data["ruc"], schemeID: Catalogs::RUC }
          cac.PartyName { cbc.Name data["trade_name"] } if present?(data["trade_name"])
          cac.PartyLegalEntity do
            cbc.RegistrationName data["legal_name"]
            cac.RegistrationAddress do
              cbc.ID data["ubigeo"] if present?(data["ubigeo"])
              cbc.AddressTypeCode data["establishment_code"] || "0000"
              cac.AddressLine { cbc.Line data["address"] } if present?(data["address"])
              cac.Country { cbc.IdentificationCode "PE" }
            end
          end
        end
      end
    end

    def customer
      data = document.customer || { "document_type" => Catalogs::WITHOUT_DOCUMENT, "document_number" => "-", "name" => "CLIENTES VARIOS" }
      cac.AccountingCustomerParty do
        cac.Party do
          cac.PartyIdentification { cbc.ID data["document_number"], schemeID: data["document_type"] }
          cac.PartyLegalEntity do
            cbc.RegistrationName data["name"]
            cac.RegistrationAddress { cac.AddressLine { cbc.Line data["address"] } } if present?(data["address"])
          end
        end
      end
    end

    # Asked of facturas since 2021 (RS 193-2020)
    def payment_terms
      return terms(CASH) unless document.on_credit?

      terms(CREDIT, document.installments.sum(BigDecimal("0")) { |installment| document.amount(installment["amount"]) })
      document.installments.each.with_index(1) { |item, index| terms(format("Cuota%03d", index), item["amount"], item["due_on"]) }
    end

    def terms(name, amount = nil, due_on = nil)
      cac.PaymentTerms do
        cbc.ID "FormaPago"
        cbc.PaymentMeansID name
        money(:Amount, amount) if amount
        cbc.PaymentDueDate due_on if due_on
      end
    end

    # What was already paid with its own receipt: it is deducted before the taxes
    def advances
      document.advances.each.with_index(1) { |advance, index| cac.PrepaidPayment { cbc.ID index; money(:PaidAmount, advance["total"]) } }
      document.advances.each do |advance|
        base = lines_value(Catalogs::BY_ADVANCE.fetch(advance["discount"]).affectation)
        cac.AllowanceCharge do
          cbc.ChargeIndicator false
          cbc.AllowanceChargeReasonCode advance["discount"]
          cbc.MultiplierFactorNumeric format("%.5f", document.amount(advance["value"]) / base)
          money(:Amount, advance["value"])
          money(:BaseAmount, base)
        end
      end
    end

    def totals
      cac.TaxTotal do
        money(:TaxAmount, document.total(:igv))
        used = document.lines.map { |line| line["affectation"] }.uniq
        Catalogs::TAXES.select { |tax| used.include?(tax.affectation) }.each do |tax|
          subtotal(tax, document.total(tax.total), tax.affectation == "10" ? document.total(:igv) : 0)
        end
      end
      cac.LegalMonetaryTotal do
        unless document.credit_note?
          money(:LineExtensionAmount, document.lines.sum(BigDecimal("0")) { |line| document.amount(line["value"]) })
          money(:TaxInclusiveAmount, document.total(:gross))
          money(:PrepaidAmount, document.total(:advances)) if document.advances.any?
        end
        money(:PayableAmount, document.total(:payable))
      end
    end

    def subtotal(tax, base, amount, line: nil)
      cac.TaxSubtotal do
        money(:TaxableAmount, base)
        money(:TaxAmount, amount)
        cac.TaxCategory do
          if line
            cbc.Percent tax.affectation == "10" ? format("%.2f", document.total(:igv_rate)) : "0.00"
            cbc.TaxExemptionReasonCode tax.affectation
          end
          cac.TaxScheme { cbc.ID tax.id; cbc.Name tax.name; cbc.TaxTypeCode tax.type }
        end
      end
    end

    def line(item, index)
      name, quantity = document.credit_note? ? %i[CreditNoteLine CreditedQuantity] : %i[InvoiceLine InvoicedQuantity]
      cac.public_send(name) do
        cbc.ID index
        cbc.public_send(quantity, plain(item["quantity"]), unitCode: item["unit"])
        money(:LineExtensionAmount, item["value"])
        cac.PricingReference { cac.AlternativeConditionPrice { cbc.PriceAmount price(item["unit_price"]), currencyID: document.currency; cbc.PriceTypeCode "01" } }
        discount(item) if document.amount(item["discount"]).positive?
        cac.TaxTotal do
          money(:TaxAmount, item["igv"])
          subtotal(Catalogs::BY_AFFECTATION.fetch(item["affectation"]), item["value"], item["igv"], line: item)
        end
        cac.Item do
          cbc.Description item["description"]
          cac.SellersItemIdentification { cbc.ID item["code"] } if present?(item["code"])
        end
        cac.Price { cbc.PriceAmount plain(item["unit_value"]), currencyID: document.currency }
      end
    end

    # Of the line, before the IGV: catalog 53, code 00
    def discount(item)
      base = document.amount(item["quantity"]) * document.amount(item["unit_value"])
      cac.AllowanceCharge do
        cbc.ChargeIndicator false
        cbc.AllowanceChargeReasonCode "00"
        cbc.MultiplierFactorNumeric format("%.5f", document.amount(item["discount"]) / base)
        money(:Amount, item["discount"])
        money(:BaseAmount, base)
      end
    end

    # With cents, and the other decimals only if it has them
    def price(value)
      amount = document.amount(value)
      amount == amount.round(2) ? format("%.2f", amount) : amount.to_s("F")
    end

    def money(name, amount)
      cbc.public_send(name, format("%.2f", document.amount(amount)), currencyID: document.currency)
    end

    def lines_value(affectation)
      document.lines.sum(BigDecimal("0")) { |line| line["affectation"] == affectation ? document.amount(line["value"]) : 0 }
    end

    def plain(value) = value.is_a?(BigDecimal) ? value.to_s("F") : value.to_s
    def present?(value) = !value.to_s.strip.empty?
  end
end
