module SunatEmision
  # Codes of SUNAT (Anexo 8, RS 097-2012 and its changes)
  module Catalogs
    FACTURA = "01"
    BOLETA = "03"
    CREDIT_NOTE = "07"
    TYPES = [ FACTURA, BOLETA, CREDIT_NOTE ].freeze

    # Catalog 06: the document of the customer
    WITHOUT_DOCUMENT = "-"
    DNI = "1"
    RUC = "6"
    CUSTOMER_FORMATS = {
      DNI => /\A\d{8}\z/, "4" => /\A[A-Z0-9]{8,12}\z/, RUC => /\A\d{11}\z/, "7" => /\A[A-Z0-9]{5,12}\z/
    }.freeze

    # Catalog 07 (affectation of a line) with its tax of catalog 05 and the code
    # of the discount of an advance (53)
    Tax = Struct.new(:affectation, :id, :name, :type, :advance, :total, keyword_init: true)
    TAXES = [
      Tax.new(affectation: "10", id: "1000", name: "IGV", type: "VAT", advance: "04", total: "taxable"),
      Tax.new(affectation: "20", id: "9997", name: "EXO", type: "VAT", advance: "05", total: "exempt"),
      Tax.new(affectation: "30", id: "9998", name: "INA", type: "FRE", advance: "06", total: "unaffected")
    ].freeze
    BY_AFFECTATION = TAXES.to_h { |tax| [ tax.affectation, tax ] }.freeze
    BY_ADVANCE = TAXES.to_h { |tax| [ tax.advance, tax ] }.freeze

    # Catalog 12, for the receipt of an advance
    ADVANCE_TYPES = { FACTURA => "02", BOLETA => "03" }.freeze

    # Catalog 09: why a credit note is issued
    CREDIT_REASONS = {
      "01" => "Anulación de la operación", "02" => "Anulación por error en el RUC", "03" => "Corrección por error en la descripción",
      "04" => "Descuento global", "05" => "Descuento por ítem", "06" => "Devolución total", "07" => "Devolución por ítem",
      "08" => "Bonificación", "09" => "Disminución en el valor", "10" => "Otros conceptos"
    }.freeze

    CURRENCIES = %w[PEN USD].freeze
    INTERNAL_SALE = "0101" # catalog 51
  end
end
