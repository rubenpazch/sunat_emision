module SunatEmision
  # A receipt with the codes of SUNAT, before knowing who sends it. It is a plain
  # hash (README, «El comprobante»), so an app can keep it as JSON; amounts are
  # strings or BigDecimal, never Float.
  class Document
    attr_reader :data

    def initialize(data)
      @data = stringify(data)
    end

    def [](name) = data[name.to_s]

    def type = self[:type]
    def series = self[:series].to_s
    def number = self[:number]
    def full_number = "#{series}-#{number}"
    def issued_on = self[:issued_on].to_s
    def currency = self[:currency] || "PEN"
    def issuer = self[:issuer] || {}
    # nil: a boleta to somebody who did not identify themselves
    def customer = self[:customer]
    def lines = self[:lines] || []
    def advances = self[:advances] || []
    def payment = self[:payment]
    def modifies = self[:modifies]

    def factura? = type == Catalogs::FACTURA
    def boleta? = type == Catalogs::BOLETA
    def credit_note? = type == Catalogs::CREDIT_NOTE
    def on_credit? = payment&.fetch("terms", nil) == "credit"
    def installments = on_credit? ? payment["installments"] || [] : []

    def total(name) = amount((self[:totals] || {})[name.to_s])
    def legend = self.dig("legend", "text") || AmountInWords.call(total(:payable), currency)
    def dig(*path) = data.dig(*path)

    # As SUNAT names its file
    def file_name = "#{issuer['ruc']}-#{type}-#{full_number}"

    def errors = Validator.new(self).errors
    def valid? = errors.empty?

    def validate!
      found = errors
      raise InvalidDocument, found if found.any?

      self
    end

    def amount(value) = BigDecimal(value.to_s.empty? ? "0" : value.to_s)

    # What the printed QR carries, in the order SUNAT sets
    # @param digest [String] Result#digest
    def qr_text(digest)
      [ issuer["ruc"], type, series, number, format("%.2f", total(:igv)), format("%.2f", total(:payable)), issued_on,
        customer&.fetch("document_type", nil) || "-", customer&.fetch("document_number", nil) || "-", digest ].join("|")
    end

    private

    def stringify(value)
      case value
      when Hash then value.to_h { |key, item| [ key.to_s, stringify(item) ] }
      when Array then value.map { |item| stringify(item) }
      else value
      end
    end
  end
end
