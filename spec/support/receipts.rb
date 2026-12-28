# Made-up receipts; the RUC of the issuer is the one of SUNAT's test service
module Receipts
  RUC = "20000000001".freeze
  COMPANY = { document_type: "6", document_number: "20999999990", name: "Ñandú & Hijos S.A.C.", address: "Av. Ficticia 1, Cusco" }.freeze
  PERSON = { document_type: "1", document_number: "99999999", name: "Persona Ficticia" }.freeze
  KEY = OpenSSL::PKey::RSA.new(2048)

  def certificate(key: KEY, from: Time.now - 60, to: Time.now + 86_400, subject: "/C=PE/CN=#{RUC}")
    SunatEmision::Certificate.new(self_signed(key: key, from: from, to: to, subject: subject), key)
  end

  def self_signed(key: KEY, from: Time.now - 60, to: Time.now + 86_400, subject: "/C=PE/CN=#{RUC}")
    OpenSSL::X509::Certificate.new.tap do |made|
      made.version = 2
      made.serial = 1
      made.subject = made.issuer = OpenSSL::X509::Name.parse(subject)
      made.public_key = key
      made.not_before = from
      made.not_after = to
      made.sign(key, OpenSSL::Digest.new("SHA256"))
    end
  end

  # @param lines [Array<Array>] [total with IGV, affectation]
  def data(type: "03", series: "B001", number: 1, customer: nil, lines: [ [ "118.00", "10" ] ], advances: [], **more)
    items = lines.map.with_index(1) { |(total, affectation), index| item(index, total, affectation) }
    value = ->(affectation) { sum(items.select { |line| line[:affectation] == affectation }, :value) }
    off = ->(code) { sum(advances.select { |advance| advance[:discount] == code }, :value) }
    gross = sum(items, :total)
    {
      type: type, series: series, number: number, issued_on: "2026-12-23", currency: "PEN", operation: "0101",
      issuer: { ruc: RUC, legal_name: "Empresa de Prueba S.A.C.", trade_name: "La Prueba", address: "Calle Ficticia 125", ubigeo: "080101", establishment_code: "0001" },
      customer: customer, lines: items,
      totals: { taxable: money(value["10"] - off["04"]), exempt: money(value["20"] - off["05"]), unaffected: money(value["30"] - off["06"]),
                igv: money(sum(items, :igv) - sum(advances, :igv)), igv_rate: "18.00", advances: money(sum(advances, :total)),
                gross: money(gross), payable: money(gross - sum(advances, :total)) },
      advances: advances
    }.merge(more)
  end

  def item(index, total, affectation = "10")
    total = BigDecimal(total)
    value = affectation == "10" ? (total / BigDecimal("1.18")).round(2) : total
    { code: "P#{index}", description: "Montura <#{index}> & estuche", unit: "NIU", quantity: 2, unit_price: money(total / 2), unit_value: format("%.10f", value / 2),
      value: money(value), igv: money(total - value), total: money(total), affectation: affectation }
  end

  # 118.00 less 11.80, IGV included: 100.00 less 10.00 without it
  def discounted
    { code: "P1", description: "Montura", unit: "NIU", quantity: 3, unit_price: "35.4000000000", unit_value: "33.3333333333", discount: "10.00",
      value: "90.00", igv: "16.20", total: "106.20", affectation: "10" }
  end

  def with_discount(receipt)
    totals = receipt.data["totals"].merge("taxable" => "90.00", "igv" => "16.20", "gross" => "106.20", "payable" => "106.20")
    SunatEmision::Document.new(receipt.data.merge("lines" => [ discounted ], "totals" => totals))
  end

  def advance(total, type: "03", series: "B001", number: 7, discount: "04")
    value = discount == "04" ? (BigDecimal(total) / BigDecimal("1.18")).round(2) : BigDecimal(total)
    { type: type, series: series, number: number, value: money(value), igv: money(BigDecimal(total) - value), total: money(BigDecimal(total)), discount: discount }
  end

  def document(**options) = SunatEmision::Document.new(data(**options))
  def factura(**options) = document(type: "01", series: "F001", customer: COMPANY, payment: { terms: "cash" }, **options)

  def credit_note(of: "B001", type: "03", series: "BC01", **options)
    document(type: "07", series: series, modifies: { type: type, series: of, number: 5, reason_code: "01", reason: "Anulación" }, **options)
  end

  def cdr_xml(reference: "B001-1", code: "0", description: "Ha sido aceptada", notes: [])
    <<~XML
      <ar:ApplicationResponse xmlns:ar="urn:a" xmlns:cbc="urn:b" xmlns:cac="urn:c">#{notes.map { |note| "<cbc:Note>#{note}</cbc:Note>" }.join}
      <cac:DocumentResponse><cac:Response><cbc:ReferenceID>#{reference}</cbc:ReferenceID><cbc:ResponseCode>#{code}</cbc:ResponseCode>
      <cbc:Description>#{description}</cbc:Description></cac:Response></cac:DocumentResponse></ar:ApplicationResponse>
    XML
  end

  def cdr_zip(**options) = Base64.strict_encode64(SunatEmision::ZipFile.pack("R-1.xml", cdr_xml(**options)))

  # Answers in order what it is given, and keeps what was asked
  class FakeHttp
    attr_reader :asked

    def initialize(*answers)
      @answers = answers
      @asked = []
    end

    def add(*answers) = @answers.concat(answers)

    def post(url, body, headers) = answer(url: url, body: body, headers: headers)
    def get(url) = answer(url: url)

    private

    def answer(request)
      @asked << request
      reply = @answers.shift or raise "Nothing left to answer #{request[:url]}"
      raise reply if reply.is_a?(Exception)

      reply.is_a?(Hash) ? SunatEmision::Http::Response.new(reply["codigo"] ? 400 : 200, JSON.generate(reply)) : reply
    end
  end

  def soap(content, status = 200)
    SunatEmision::Http::Response.new(status, %(<S:Envelope xmlns:S="http://schemas.xmlsoap.org/soap/envelope/"><S:Body>#{content}</S:Body></S:Envelope>))
  end

  def soap_fault(code, text, detail = nil)
    soap("<S:Fault><faultcode>#{code}</faultcode><faultstring>#{text}</faultstring>#{"<detail><message>#{detail}</message></detail>" if detail}</S:Fault>", 500)
  end

  private

  def sum(items, name) = items.sum(BigDecimal("0")) { |line| BigDecimal(line[name]) }
  def money(amount) = format("%.2f", amount)
end
