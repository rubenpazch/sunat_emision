module SunatEmision
  # What SUNAT would refuse, told before sending it. Its test service lets
  # through several of these (wrong totals, RUC of the customer), production does not.
  class Validator
    BOLETA_IDENTIFIED_ABOVE = 700
    CENT = BigDecimal("0.01")
    AMOUNT = /\A\d{1,12}(\.\d{1,10})?\z/

    def initialize(document)
      @document = document
      @errors = []
    end

    # @return [Array<String>] in Spanish; empty: it can be sent
    def errors
      @errors = []
      check_number
      check_issuer
      check_customer
      check_lines
      # The sums need every amount to be a number
      if @errors.empty? && amounts_are_numbers
        check_line_amounts
        check_advances
        check_totals
        check_payment
      end
      check_credit_note if document.credit_note?
      @errors
    end

    private

    attr_reader :document

    def fail_if(condition, message)
      @errors << message if condition
    end

    def check_number
      return fail_if(true, "El tipo de comprobante #{document.type.inspect} no se puede emitir") unless Catalogs::TYPES.include?(document.type)

      letters = { Catalogs::FACTURA => "F", Catalogs::BOLETA => "B" }.fetch(document.type, "FB")
      fail_if(!document.series.match?(/\A[#{letters}][A-Z0-9]{3}\z/), "La serie #{document.series.inspect} no es válida para este comprobante")
      fail_if(!document.number.is_a?(Integer) || !document.number.between?(1, 99_999_999), "El número debe ser un entero de 1 a 99999999")
      fail_if(!date(document.issued_on), "La fecha de emisión no es válida")
      fail_if(!Catalogs::CURRENCIES.include?(document.currency), "La moneda #{document.currency.inspect} no se puede usar")
    end

    def check_issuer
      issuer = document.issuer
      fail_if(!Ruc.valid?(issuer["ruc"]), "El RUC del emisor no es válido")
      fail_if(blank?(issuer["legal_name"]), "Falta la razón social del emisor")
      fail_if(!issuer.fetch("establishment_code", "0000").to_s.match?(/\A\d{4}\z/), "El código de establecimiento debe tener 4 dígitos")
      fail_if(!blank?(issuer["ubigeo"]) && !issuer["ubigeo"].to_s.match?(/\A\d{6}\z/), "El ubigeo debe tener 6 dígitos")
    end

    def check_customer
      customer = document.customer
      if customer.nil?
        fail_if(document.factura?, "Una factura necesita un cliente con RUC")
        return
      end
      type, number = customer.values_at("document_type", "document_number")
      format = Catalogs::CUSTOMER_FORMATS[type]
      fail_if(document.factura? && type != Catalogs::RUC, "Una factura necesita un cliente con RUC")
      fail_if(format.nil?, "El tipo de documento del cliente #{type.inspect} no se puede usar")
      fail_if(format && !number.to_s.match?(format), "El número de documento del cliente no es válido")
      fail_if(type == Catalogs::RUC && number.to_s.match?(format) && !Ruc.valid?(number), "El RUC del cliente no es válido")
      fail_if(blank?(customer["name"]), "Falta el nombre del cliente")
    end

    def check_lines
      fail_if(document.lines.empty?, "El comprobante no tiene productos ni servicios")
      document.lines.each.with_index(1) do |line, index|
        fail_if(blank?(line["description"]), "Falta la descripción de la línea #{index}")
        fail_if(blank?(line["unit"]), "Falta la unidad de medida de la línea #{index}")
        fail_if(!Catalogs::BY_AFFECTATION.key?(line["affectation"]), "La afectación al IGV de la línea #{index} no se puede usar")
      end
    end

    def amounts_are_numbers
      totals = document[:totals] || {}
      values = document.lines.flat_map { |line| line.values_at("quantity", "unit_price", "unit_value", "value", "igv", "total") } +
               document.lines.filter_map { |line| line["discount"] } +
               totals.values_at("payable", "gross", "igv", "igv_rate") + totals.values_at("taxable", "exempt", "unaffected", "advances").compact +
               document.advances.flat_map { |advance| advance.values_at("value", "igv", "total") } +
               document.installments.map { |installment| installment["amount"] }
      fine = values.all? { |value| !value.is_a?(Float) && number_text(value).match?(AMOUNT) }
      fail_if(!fine, "Hay importes vacíos, negativos o que no son números exactos")
      fine
    end

    def check_line_amounts
      rate = document.total(:igv_rate) / 100
      document.lines.each.with_index(1) do |line, index|
        quantity, price, unit_value, value, igv, total = line.values_at("quantity", "unit_price", "unit_value", "value", "igv", "total").map { |item| document.amount(item) }
        discount = document.amount(line["discount"])
        before = quantity * unit_value
        taxed = line["affectation"] == "10"
        fail_if(discount.positive? && document.credit_note?, "Una nota de crédito no lleva descuentos: su valor unitario va ya descontado (línea #{index})")
        fail_if(discount.positive? && discount >= before, "El descuento de la línea #{index} debe ser menor que su valor")
        fail_if(!quantity.positive?, "La cantidad de la línea #{index} debe ser mayor que 0")
        fail_if(!close?(quantity * price, total) || !close?(before - discount, value) || value + igv != total, "Los importes de la línea #{index} no cuadran")
        fail_if(!close?(taxed ? value * rate : 0, igv), "El IGV de la línea #{index} no corresponde a su valor")
      end
    end

    def check_advances
      fail_if(document.credit_note? && document.advances.any?, "Una nota de crédito no descuenta anticipos")
      document.advances.each do |advance|
        name = "#{advance['series']}-#{advance['number']}"
        fail_if(advance["type"] != document.type, "El anticipo #{name} debe ser del mismo tipo de comprobante")
        fail_if(!Catalogs::BY_ADVANCE.key?(advance["discount"]), "El descuento del anticipo #{name} no es válido")
        fail_if(document.amount(advance["value"]) + document.amount(advance["igv"]) != document.amount(advance["total"]), "Los importes del anticipo #{name} no cuadran")
      end
    end

    # The totals add up the lines, less the advances of each kind
    def check_totals
      lines = document.lines
      Catalogs::TAXES.each do |tax|
        expected = sum(lines.select { |line| line["affectation"] == tax.affectation }, "value") -
                   sum(document.advances.select { |advance| advance["discount"] == tax.advance }, "value")
        fail_if(expected.negative?, "Los anticipos superan lo vendido (#{tax.name})")
        fail_if(document.total(tax.total) != expected, "El total #{tax.name} no es la suma de sus líneas menos los anticipos")
      end
      advances = sum(document.advances, "total")
      fail_if(document.total(:igv) != sum(lines, "igv") - sum(document.advances, "igv"), "El IGV total no es la suma de las líneas menos los anticipos")
      fail_if(document.total(:gross) != sum(lines, "total"), "El importe total no es la suma de las líneas")
      fail_if(document.total(:advances) != advances, "El total de anticipos no es su suma")
      fail_if(document.total(:payable) != document.total(:gross) - advances, "El importe a pagar no es el total menos los anticipos")
      fail_if(document.boleta? && document.customer.nil? && document.total(:gross) > BOLETA_IDENTIFIED_ABOVE,
              "Una boleta de más de S/ #{BOLETA_IDENTIFIED_ABOVE} necesita el nombre y documento del cliente")
    end

    def check_payment
      return unless document.factura?
      return fail_if(true, "Una factura dice si es al contado o al crédito") unless %w[cash credit].include?(document.payment&.fetch("terms", nil))
      return unless document.on_credit?

      fail_if(document.installments.empty?, "Una factura al crédito necesita sus cuotas")
      fail_if(document.installments.any? { |installment| !document.amount(installment["amount"]).positive? }, "Cada cuota debe ser mayor que 0")
      fail_if(sum(document.installments, "amount") > document.total(:payable), "Las cuotas suman más que el importe a pagar")
      issued = date(document.issued_on)
      fail_if(document.installments.any? { |installment| (due = date(installment["due_on"])).nil? || due <= issued }, "Las cuotas vencen después de la fecha de emisión")
    end

    def check_credit_note
      original = document.modifies
      return fail_if(true, "Una nota de crédito dice qué comprobante modifica") unless original

      letter = { Catalogs::FACTURA => "F", Catalogs::BOLETA => "B" }[original["type"]]
      fail_if(letter.nil?, "Una nota de crédito modifica una factura o una boleta")
      fail_if(letter && (!document.series.start_with?(letter) || !original["series"].to_s.start_with?(letter)), "La serie de la nota y la del comprobante que modifica deben empezar con #{letter}")
      fail_if(!original["number"].to_s.match?(/\A[1-9]\d{0,7}\z/), "El número del comprobante que se modifica no es válido")
      fail_if(!Catalogs::CREDIT_REASONS.key?(original["reason_code"]), "El motivo de la nota de crédito no se puede usar")
      fail_if(blank?(original["reason"]), "Falta el motivo de la nota de crédito")
    end

    def sum(items, name) = items.sum(BigDecimal("0")) { |item| document.amount(item[name]) }
    def close?(one, other) = (one - other).abs <= CENT
    def blank?(value) = value.to_s.strip.empty?
    def number_text(value) = value.is_a?(BigDecimal) ? value.to_s("F") : value.to_s

    def date(text)
      Date.iso8601(text.to_s)
    rescue Date::Error
      nil
    end
  end
end
